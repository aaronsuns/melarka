import XCTest
@testable import Lark

/// Fires the downloader's events by hand.
@MainActor final class FakeEpisodeDownloader: EpisodeDownloading {
    weak var events: EpisodeDownloadEvents?
    private(set) var started: [(id: String, request: URLRequest, staging: URL)] = []
    private(set) var cancelled: [String] = []
    /// What `adopt` reports as still running from an earlier launch.
    var adopted: [String] = []

    func start(_ id: String, request: URLRequest, staging: URL) { started.append((id, request, staging)) }
    func cancel(_ id: String) { cancelled.append(id) }
    func adopt(staging: URL) async -> [String] { adopted }

    /// The download ended: writes `bytes` into the staging folder like the real downloader, then reports it.
    func finish(_ id: String, bytes: Int = 1000) throws {
        let dir = started.last { $0.id == id }!.staging
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = dir.appendingPathComponent("\(id).part")
        try Data(repeating: 7, count: bytes).write(to: f)
        events?.episodeDownloadFinished(id, file: f)
    }
}

@MainActor final class EpisodeCacheTests: XCTestCase {
    var base: URL!
    var root: URL!
    var dl: FakeEpisodeDownloader!
    var cache: EpisodeCache!
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    var signedIn = true
    var free: Int64? = 100 << 30

    let a = "aaaaaaaaaaa", b = "bbbbbbbbbbb"

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("episodes-\(UUID().uuidString)")
        root = base.appendingPathComponent("lark-episodes/5")
        dl = FakeEpisodeDownloader()
        cache = makeCache()
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: base) }

    func makeCache(cap: Int64 = EpisodeCache.defaultCap) -> EpisodeCache {
        let c = EpisodeCache(root: root, downloader: dl, capBytes: cap, now: { [unowned self] in self.clock },
                             makeRequest: { [unowned self] id in
            self.signedIn ? URLRequest(url: URL(string: "https://m.example/api/v1/episodes/\(id)/stream?kind=audio")!) : nil
        })
        c.freeBytes = { [unowned self] in self.free }
        c.progressInterval = 0
        return c
    }

    func start(_ id: String, durationS: Int = 600, title: String = "节目") throws {
        try cache.download(id: id, title: title, channel: "频道", durationS: durationS, meta: .object(["video_id": .string(id)]))
    }

    // MARK: Starting

    func testDownloadStartsABackgroundRequestIntoStaging() throws {
        try start(a)
        XCTAssertEqual(dl.started.count, 1)
        XCTAssertEqual(dl.started[0].id, a)
        XCTAssertEqual(dl.started[0].request.url?.path, "/api/v1/episodes/\(a)/stream")
        XCTAssertEqual(dl.started[0].staging, cache.stagingDir)
        XCTAssertEqual(cache.infos(), [.init(id: a, state: "downloading", pct: 0, bytes: 0)])
        XCTAssertNil(cache.localURL(episodeID: a), "not playable until it is finished")
    }

    func testAskingTwiceStartsOnce() throws {
        try start(a)
        try start(a)
        XCTAssertEqual(dl.started.count, 1)
        try dl.finish(a)
        try start(a)
        XCTAssertEqual(dl.started.count, 1, "already on the phone: nothing to do")
    }

    func testRefusals() throws {
        XCTAssertThrowsError(try start("short")) { XCTAssertEqual($0 as? EpisodeCacheError, .badID) }
        signedIn = false
        XCTAssertThrowsError(try start(a)) { XCTAssertEqual($0 as? EpisodeCacheError, .signedOut) }
        signedIn = true
        free = 600 << 20   // 600 MB free: a 3-hour episode (about 216 MB) would leave less than the 500 MB reserve
        XCTAssertThrowsError(try start(a, durationS: 3 * 3600)) { XCTAssertEqual($0 as? EpisodeCacheError, .noSpace) }
        XCTAssertTrue(dl.started.isEmpty)
        XCTAssertTrue(cache.snapshot().isEmpty, "a refused download leaves nothing behind")
    }

    func testTheCapRefusesInsteadOfEvicting() throws {
        cache = makeCache(cap: 30 << 20)   // 30 MB
        try start(a, durationS: 600)       // estimate 12 MB
        try dl.finish(a, bytes: 12 << 20)
        try start(b, durationS: 600)       // 12 MB more fits
        XCTAssertThrowsError(try start("ccccccccccc", durationS: 600)) { XCTAssertEqual($0 as? EpisodeCacheError, .full) }
        XCTAssertNotNil(cache.localURL(episodeID: a), "nothing was evicted to make room")
        XCTAssertEqual(dl.started.map(\.id), [a, b])
    }

    // MARK: Progress and finishing

    func testProgressAndFinish() throws {
        var notices = 0
        cache.observe { notices += 1 }
        try start(a)
        let n0 = notices
        cache.episodeDownloadProgress(a, written: 250, expected: 1000)
        XCTAssertEqual(cache.infos(), [.init(id: a, state: "downloading", pct: 25, bytes: 250)])
        XCTAssertGreaterThan(notices, n0)
        cache.episodeDownloadProgress(a, written: 1000, expected: 1000)
        XCTAssertEqual(cache.infos()[0].pct, 99, "100 % is only shown once the file is kept")
        try dl.finish(a, bytes: 4321)
        XCTAssertEqual(cache.infos(), [.init(id: a, state: "ready", pct: 100, bytes: 4321)])
        let url = try XCTUnwrap(cache.localURL(episodeID: a))
        XCTAssertEqual(try Data(contentsOf: url).count, 4321)
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "files")
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.stagingDir.appendingPathComponent("\(a).part").path))
        XCTAssertEqual(cache.readyBytes, 4321)
    }

    func testProgressIsThrottled() throws {
        cache.progressInterval = 10
        try start(a)
        var notices = 0
        cache.observe { notices += 1 }
        for i in 1...50 { cache.episodeDownloadProgress(a, written: Int64(i), expected: 100) }
        XCTAssertEqual(notices, 1, "one notice, then none until the interval has passed")
        clock.addTimeInterval(11)
        cache.episodeDownloadProgress(a, written: 60, expected: 100)
        XCTAssertEqual(notices, 2)
    }

    func testAFinishedEpisodeSurvivesARelaunch() throws {
        try start(a, title: "一期节目")
        try dl.finish(a)
        cache.setPosition(a, positionS: 125, played: false)
        cache = makeCache()   // a new process: same folder
        let e = try XCTUnwrap(cache.entry(a))
        XCTAssertEqual(e.state, .ready)
        XCTAssertEqual(e.title, "一期节目")
        XCTAssertEqual(e.positionS, 125)
        XCTAssertEqual(e.meta, .object(["video_id": .string(a)]), "the web's own object comes back unchanged")
        XCTAssertNotNil(cache.localURL(episodeID: a))
    }

    // MARK: Failing, removing

    func testAFailedDownloadIsReportedThenRetried() throws {
        try start(a)
        cache.episodeDownloadFailed(a, error: EpisodeDownloadError.http(status: 410))
        XCTAssertNil(cache.entry(a))
        XCTAssertEqual(cache.infos(), [.init(id: a, state: "failed", pct: 0, bytes: 0)])
        try start(a)
        XCTAssertEqual(cache.infos().map(\.state), ["downloading"], "asking again clears the failure")
        XCTAssertEqual(dl.started.count, 2)
    }

    func testRemoveStopsADownloadAndDeletesAFile() throws {
        try start(a)
        cache.remove(a)
        XCTAssertEqual(dl.cancelled, [a])
        XCTAssertTrue(cache.infos().isEmpty)
        try start(b)
        try dl.finish(b)
        let url = try XCTUnwrap(cache.localURL(episodeID: b))
        cache.remove(b)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(dl.cancelled, [a], "a finished one has nothing to cancel")
        // A late finish of the removed one is thrown away.
        try dl.finish(a)
        XCTAssertNil(cache.entry(a))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.stagingDir.appendingPathComponent("\(a).part").path))
    }

    func testRemovePlayedKeepsTheRest() throws {
        for id in [a, b] { try start(id); try dl.finish(id) }
        cache.setPosition(a, positionS: 600, played: true)
        XCTAssertEqual(cache.removePlayed(), 1)
        XCTAssertNil(cache.entry(a))
        XCTAssertNotNil(cache.entry(b))
    }

    func testPlayedStaysSetAndOnlyReadyEpisodesTakePositions() throws {
        try start(a)
        cache.setPosition(a, positionS: 30, played: false)
        XCTAssertEqual(cache.entry(a)?.positionS, 0, "a download in progress has no position")
        try dl.finish(a)
        cache.setPosition(a, positionS: 600, played: true)
        cache.setPosition(a, positionS: 10, played: false)   // started again from the top
        XCTAssertEqual(cache.entry(a)?.positionS, 10)
        XCTAssertEqual(cache.entry(a)?.played, true)
    }

    func testTheDownloadStartsFromTheWebsPosition() throws {
        try cache.download(id: a, title: "t", channel: "c", durationS: 600,
                           meta: .object(["video_id": .string(a), "position_s": .int(95), "played": .bool(false)]))
        XCTAssertEqual(cache.entry(a)?.positionS, 95)
        XCTAssertFalse(cache.entry(a)?.played ?? true)
    }

    func testAPositionIsOwedUntilTheServerTakesThatOne() throws {
        try start(a)
        try dl.finish(a)
        XCTAssertTrue(cache.unsentProgress().isEmpty)
        cache.setPosition(a, positionS: 30, played: false)
        XCTAssertEqual(cache.unsentProgress().map(\.id), [a])
        cache.setPosition(a, positionS: 45, played: false)
        cache.markSent(a, positionS: 30)                      // an older answer: 45 is still owed
        XCTAssertEqual(cache.unsentProgress().map(\.positionS), [45])
        cache.markSent(a, positionS: 45)
        XCTAssertTrue(cache.unsentProgress().isEmpty)
        cache.setPosition(a, positionS: 50, played: false)
        cache = makeCache()                                   // owed across a relaunch
        XCTAssertEqual(cache.unsentProgress().map(\.positionS), [50])
    }

    func testReadyItemsCarryTheirOwnPosition() throws {
        try start(a, title: "一期节目")
        try dl.finish(a)
        try cache.download(id: "bbbbbbbbbbb", title: "b", channel: "c", durationS: 60, meta: .null)   // still downloading
        cache.setPosition(a, positionS: 125, played: false)
        let items = cache.readyItems()
        XCTAssertEqual(items.map(\.id), [a])
        XCTAssertEqual(items[0].kind, .episode)
        XCTAssertEqual(items[0].title, "一期节目")
        XCTAssertEqual(items[0].meta["position_s"], .int(125))
        XCTAssertEqual(items[0].meta["video_id"], .string(a))
        XCTAssertEqual(PlayerEngine.resumeAt(items[0]), 125_000)
    }

    func testAFileThatDisappearedIsDropped() throws {
        try start(a)
        try dl.finish(a)
        try FileManager.default.removeItem(at: XCTUnwrap(cache.localURL(episodeID: a)))
        XCTAssertNil(cache.localURL(episodeID: a))
        XCTAssertNil(cache.entry(a))
    }

    func testCloseCancelsWhatIsRunning() throws {
        try start(a)
        try start(b)
        try dl.finish(b)
        cache.close()
        XCTAssertEqual(dl.cancelled, [a])
        XCTAssertThrowsError(try start("ccccccccccc")) { XCTAssertEqual($0 as? EpisodeCacheError, .closed) }
    }

    // MARK: Launch

    func testRelaunchKeepsDownloadsTheSystemStillRunsAndFailsTheRest() async throws {
        try start(a)
        try start(b)
        dl.adopted = [a]   // the system still has a's task
        cache = makeCache()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(cache.entry(a)?.state, .downloading)
        XCTAssertNil(cache.entry(b))
        XCTAssertEqual(Set(cache.infos().map(\.id)), [a, b])
        XCTAssertEqual(cache.infos().first { $0.id == b }?.state, "failed")
    }

    func testRelaunchKeepsAFileThatFinishedWhileTheAppWasDead() async throws {
        try start(a)
        let part = cache.stagingDir.appendingPathComponent("\(a).part")
        try FileManager.default.createDirectory(at: cache.stagingDir, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 77).write(to: part)
        cache = makeCache()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(cache.entry(a)?.state, .ready)
        XCTAssertEqual(cache.entry(a)?.bytes, 77)
    }

    func testADownloadAskedForRightAfterLaunchIsNotJudgedByTheLaunchCheck() async throws {
        cache = makeCache()
        try start(a)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(cache.entry(a)?.state, .downloading, "adopt knew nothing of it, and must not fail it")
    }

    func testUnindexedFilesAreSweptAtLaunch() throws {
        try start(a)
        try dl.finish(a)
        let orphan = root.appendingPathComponent("files/zzzzzzzzzzz.m4a")
        try Data([1]).write(to: orphan)
        cache = makeCache()
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
        XCTAssertNotNil(cache.localURL(episodeID: a))
    }

    func testTheFolderIsExcludedFromBackup() throws {
        let v = try root.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(v.isExcludedFromBackup, true)
    }
}
