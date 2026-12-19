import XCTest
import MediaPlayer
@testable import Lark

/// The offline player plays on: with no network, a song that ends (or Next, on the screen or the lock screen or
/// the car) goes to the next song on the phone, from its local file, never to the server. Regression for
/// "offline play only plays one song".
@MainActor final class OfflineAdvanceTests: EngineTestCase {
    let ids = [1, 2, 3, 4]

    func goOffline() {
        network.isOnline = false
        cache.favorites = ids.map { trackModel($0) }
        cache.local = Dictionary(uniqueKeysWithValues: ids.map { ($0, tmp("\($0).m4a")) })
    }

    func file(_ id: Int) -> MediaSource { .file(tmp("\(id).m4a")) }

    /// The cached favorites as the offline player's list plays them (a tap on the first song).
    func startList() {
        engine.handle(.setQueue(q(ids, index: 0, pos: 0, play: true, source: .favorites)))
        backend.start()
    }

    func assertOnlyFiles(file: StaticString = #filePath, line: UInt = #line) {
        for l in backend.loads { if case .remote = l.0 { XCTFail("streamed while offline: \(l.0)", file: file, line: line) } }
        for case let p? in backend.preloads { if case .remote = p { XCTFail("preloaded a stream offline", file: file, line: line) } }
    }

    func testTheEndOfASongPlaysTheNextCachedOneFromItsFile() {
        goOffline()
        startList()
        XCTAssertEqual(backend.preloads.last, file(2))          // gapless: the next file is ready
        backend.finish()
        XCTAssertEqual(backend.loads.last?.0, file(2))
        XCTAssertEqual(backend.loads.last?.2, true)             // autoplay: a user-started song goes on by itself
        XCTAssertEqual(engine.current?.id, "2")
        backend.start(); backend.finish()
        XCTAssertEqual(backend.loads.last?.0, file(3))
        backend.start(); backend.finish()
        XCTAssertEqual(backend.loads.last?.0, file(4))
        XCTAssertTrue(engine.playing)
        assertOnlyFiles()
    }

    func testTheOfflineListKeepsPlayingThroughTheModel() async throws {
        goOffline()
        let model = OfflinePlayerModel(player: engine, favorites: { [unowned self] in self.cache.favorites }, retry: {})
        engine.onEvent = { [unowned self] e in self.sent.append(e); model.receive(e) }
        model.play(try XCTUnwrap(model.favorites.first))
        backend.start()
        backend.finish()
        XCTAssertEqual(backend.loads.count, 2)
        XCTAssertEqual(model.current?.id, "2")
        backend.start(); backend.finish()
        XCTAssertEqual(model.current?.id, "3")
        XCTAssertTrue(model.playing)
        assertOnlyFiles()
    }

    func testTheSkipNextButtonGoesToTheNextCachedSong() {
        goOffline()
        startList()
        let model = OfflinePlayerModel(player: engine, favorites: { [unowned self] in self.cache.favorites }, retry: {})
        engine.onEvent = { [unowned self] e in self.sent.append(e); model.receive(e) }
        engine.emitAll()
        model.next()
        XCTAssertEqual(backend.loads.last?.0, file(2))
        model.next()
        XCTAssertEqual(backend.loads.last?.0, file(3))
        XCTAssertEqual(engine.current?.id, "3")
        assertOnlyFiles()
    }

    func testTheLockScreenAndCarNextGoToTheNextCachedSong() {
        goOffline()
        startList()
        let remote = RemoteCommands(center: .shared(), engine: engine)
        XCTAssertEqual(remote.nextNow(), .success)
        XCTAssertEqual(backend.loads.last?.0, file(2))
        XCTAssertEqual(remote.nextNow(), .success)
        XCTAssertEqual(backend.loads.last?.0, file(3))
        assertOnlyFiles()
    }

    func testNothingWaitsForTheServerWhenOffline() async {
        goOffline()
        startList()
        backend.finish(); backend.start(); backend.finish()
        XCTAssertEqual(backend.loads.last?.0, file(3))          // no await, no server answer needed
        XCTAssertTrue(api.randomFavoritesCalls.isEmpty && api.randomTracksCalls.isEmpty && api.radioCalls.isEmpty && api.queueCalls == 0
                      && api.saveCalls.isEmpty, "the server was asked")
    }

    func testADownloadedEpisodeListPlaysOnOffline() {
        network.isOnline = false
        let files = ["aaaaaaaaaaa": tmp("a.m4a"), "bbbbbbbbbbb": tmp("b.m4a"), "ccccccccccc": tmp("c.m4a")]
        engine.episodeFile = { files[$0] }
        let items = ["aaaaaaaaaaa", "bbbbbbbbbbb", "ccccccccccc"].map { episode($0) }
        engine.handle(.setQueue(.init(kind: .episode, items: items, index: 0, positionMs: 0, play: true, source: .list)))
        backend.start()
        XCTAssertEqual(backend.preloads.last, .file(files["bbbbbbbbbbb"]!))
        backend.finish()
        XCTAssertEqual(backend.loads.last?.0, .file(files["bbbbbbbbbbb"]!))
        engine.next()
        XCTAssertEqual(backend.loads.last?.0, .file(files["ccccccccccc"]!))
        assertOnlyFiles()
    }
}

/// The same through the real AVPlayerBackend and real audio files: three 1-second songs on the phone, no
/// network. The engine must carry on by itself to the second and the third (gapless adoption included).
@MainActor final class OfflineAdvanceRealAudioTests: XCTestCase {
    var files: [URL] = []
    var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("offline-real-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try await ColdStart.audio()
    }

    override func tearDown() async throws {
        for f in files { try? FileManager.default.removeItem(at: f) }
        if let dir { try? FileManager.default.removeItem(at: dir) }
    }

    func testThreeCachedSongsPlayOnOneAfterTheOtherOffline() async throws {
        let network = FakeNetwork(); network.isOnline = false
        let cache = FakeCache(), api = FakeAPI()
        for id in 1...3 {
            let f = try makeSilentFile(seconds: 1); files.append(f)
            cache.local[id] = f
            cache.favorites.append(trackModel(id, durationMs: 1000))
        }
        let store = QueueStore(directory: dir); store.user = 1
        let events = PlayEventQueue(api: api, store: store, now: Date.init)
        let backend = AVPlayerBackend()
        let engine = PlayerEngine(backend: backend, api: api, cache: cache, store: store, events: events, network: network,
                                  now: Date.init, random: { 0 }, scheduler: MainScheduler(), nowPlaying: nil)
        var seen: [String] = []
        engine.onEvent = { if case .state(let s) = $0, s.kind == .track, s.playing, let id = s.itemId, seen.last != id { seen.append(id) } }
        engine.handle(.setQueue(q([1, 2, 3], index: 0, pos: 0, play: true, source: .favorites)))
        try await waitUntil(timeout: 20) { seen.count >= 3 }
        XCTAssertEqual(seen, ["1", "2", "3"], "backend: offline queue stopped after \(seen)")
        backend.stop()
    }
}
