import XCTest
@testable import Lark

/// A downloaded 频道 episode plays from the phone, and its position is kept there until the server has it.
final class EpisodeOfflinePlaybackTests: EngineTestCase {
    let id = "abcdefghijk"
    var files: [String: URL] = [:]
    var saved: [FakeAPI.ProgressCall] = []
    var acked: [FakeAPI.ProgressCall] = []

    override func setUp() async throws {
        try await super.setUp()
        files = [:]; saved = []; acked = []
        wire()
    }

    func wire() {
        engine.episodeFile = { [unowned self] in self.files[$0] }
        engine.episodeProgressSaved = { [unowned self] in self.saved.append(.init(id: $0, positionS: $1, played: $2)) }
        engine.episodeProgressSent = { [unowned self] in self.acked.append(.init(id: $0, positionS: $1, played: $2)) }
    }

    func playEpisode(_ ids: [String], pos: Int = 0) {
        engine.handle(.setQueue(.init(kind: .episode, items: ids.map { episode($0) }, index: 0, positionMs: pos, play: true, source: .list)))
    }

    func testADownloadedEpisodePlaysFromTheFileOffline() {
        network.isOnline = false
        files[id] = tmp("\(id).m4a")
        playEpisode([id], pos: 60_000)
        XCTAssertEqual(backend.loads.last?.0, .file(tmp("\(id).m4a")))
        XCTAssertEqual(backend.loads.last?.1, 60_000)
        XCTAssertTrue(engine.playing)
    }

    func testAnEpisodeNotOnThePhoneStreams() {
        playEpisode([id])
        XCTAssertEqual(backend.loads.last?.0, .remote(URL(string: "https://lark.test/api/v1/episodes/\(id)/stream?kind=audio")!, token: "T1"))
    }

    func testTheNextDownloadedEpisodeIsPreloadedOfflineButAStreamIsNot() {
        network.isOnline = false
        files[id] = tmp("a.m4a"); files["bbbbbbbbbbb"] = tmp("b.m4a")
        playEpisode([id, "ccccccccccc", "bbbbbbbbbbb"])
        XCTAssertEqual(backend.preloads.last, .file(tmp("b.m4a")))
    }

    func testTheCarResumesADownloadedEpisodeOffline() {
        files[id] = tmp("\(id).m4a")
        playEpisode([id], pos: 5_000)
        engine.handle(.pause(.episode))
        makeEngine(); wire()                                  // a cold launch (the car)
        network.isOnline = false
        XCTAssertTrue(engine.resumeFromDisk())
        XCTAssertEqual(engine.active, .episode)
        XCTAssertEqual(backend.loads.last?.0, .file(tmp("\(id).m4a")))
    }

    func testTheCarGetsMusicWhenTheEpisodeIsNotDownloadedOffline() {
        cache.favorites = [cachedFavorite(1, "A")]; cache.local[1] = tmp("1.m4a")
        playEpisode([id])
        engine.handle(.pause(.episode))
        makeEngine(); wire()
        network.isOnline = false
        XCTAssertTrue(engine.resumeFromDisk())
        XCTAssertEqual(backend.loads.last?.0, .file(tmp("1.m4a")))
    }

    func testEverySavedPositionIsKeptAndTheServersAnswerIsReported() async {
        files[id] = tmp("\(id).m4a")
        playEpisode([id])
        backend.start(); backend.play(to: 7_600)
        engine.handle(.pause(.episode))
        await engine.idle()
        XCTAssertEqual(saved.last, .init(id: id, positionS: 7, played: false))
        XCTAssertEqual(acked.last, .init(id: id, positionS: 7, played: false))
    }

    func testAFailedSendIsNotReportedAsSent() async {
        api.progressError = URLError(.notConnectedToInternet)
        files[id] = tmp("\(id).m4a")
        playEpisode([id])
        backend.start(); backend.play(to: 9_000)
        engine.handle(.pause(.episode))
        await engine.idle()
        XCTAssertEqual(saved.last, .init(id: id, positionS: 9, played: false))
        XCTAssertTrue(acked.isEmpty)
    }
}

/// The offline player's 下载的节目: the list, a tap plays it from where it was left, a swipe deletes it, and the
/// card follows whichever kind is playing.
final class OfflinePlayerEpisodeTests: EngineTestCase {
    var model: OfflinePlayerModel!
    var downloaded: [Item] = []
    var removed: [String] = []

    override func setUp() async throws {
        try await super.setUp()
        network.isOnline = false
        downloaded = [episode("aaaaaaaaaaa", positionS: 120, durationS: 600), episode("bbbbbbbbbbb", durationS: 900)]
        removed = []
        engine.episodeFile = { URL(fileURLWithPath: "/tmp/\($0).m4a") }
        cache.favorites = [cachedFavorite(1, "A")]; cache.local[1] = tmp("1.m4a")
        model = OfflinePlayerModel(player: engine, favorites: { [unowned self] in self.cache.cachedFavorites() }, retry: {},
                                   episodes: { [unowned self] in self.downloaded },
                                   removeEpisode: { [unowned self] id in self.removed.append(id); self.downloaded.removeAll { $0.id == id } })
        engine.onEvent = { [unowned self] e in self.model.receive(e) }
        engine.emitAll()
    }

    func testTheDownloadedEpisodesAreListed() {
        XCTAssertEqual(model.downloaded.map(\.id), ["aaaaaaaaaaa", "bbbbbbbbbbb"])
        XCTAssertEqual(OfflinePlayerModel.episodeNote(model.downloaded[0]), "8:00 left")
        XCTAssertEqual(OfflinePlayerModel.episodeNote(episode("ccccccccccc", played: true)), "Played")
    }

    func testATapPlaysItFromWhereItWasLeftAndTheCardShowsIt() {
        model.playEpisode(model.downloaded[0])
        XCTAssertEqual(engine.active, .episode)
        XCTAssertEqual(backend.loads.last?.0, .file(URL(fileURLWithPath: "/tmp/aaaaaaaaaaa.m4a")))
        XCTAssertEqual(backend.loads.last?.1, 120_000)
        backend.start()
        XCTAssertEqual(model.showing, .episode)
        XCTAssertEqual(model.current?.id, "aaaaaaaaaaa")
        XCTAssertTrue(model.playing)
        XCTAssertTrue(model.upNext.isEmpty)
    }

    func testTheEpisodeTransportDrivesTheEpisode() {
        model.playEpisode(model.downloaded[0])
        backend.start()
        model.skip(seconds: 30)
        XCTAssertEqual(backend.calls.last, "seek:150000")
        model.togglePlay()
        XCTAssertFalse(engine.playing)
        XCTAssertEqual(engine.active, .episode)
    }

    func testTappingASongTakesTheCardBack() {
        model.playEpisode(model.downloaded[0])
        backend.start()
        model.play(model.favorites[0])
        backend.start()
        XCTAssertEqual(model.showing, .track)
        XCTAssertEqual(model.current?.id, "1")
        XCTAssertTrue(model.playing)
    }

    func testASwipeDeletesIt() {
        model.remove(episode: model.downloaded[1])
        XCTAssertEqual(removed, ["bbbbbbbbbbb"])
        XCTAssertEqual(model.downloaded.map(\.id), ["aaaaaaaaaaa"])
    }

    func testTheListFollowsTheCache() {
        downloaded.append(episode("ccccccccccc"))
        model.receive(.offlineEpisodes(items: [], usedBytes: 0, capBytes: 0))
        XCTAssertEqual(model.downloaded.count, 3)
    }

    func testTheEpisodeStringsAreTranslated() {
        for (en, hans) in [("Downloaded Episodes", "下载的节目"), ("Delete from iPhone", "从 iPhone 删除"), ("Played", "已播完")] {
            XCTAssertEqual(localized(en, "zh-Hans"), hans, en)
        }
    }
}
