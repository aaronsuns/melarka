import XCTest
@testable import Lark

/// `AppServices` and the episode downloads: the per-user cache, the request it makes, the cap, sign-out.
@MainActor final class EpisodeWiringTests: XCTestCase {
    var dir: URL!
    var dl: FakeEpisodeDownloader!
    static let server = URL(string: "https://episodes.lark.test/")!

    override func setUp() async throws {
        StubURLProtocol.reset()
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ep-wiring-\(UUID().uuidString)")
        dl = FakeEpisodeDownloader()
        network = FakeNetwork()
        backend = FakeBackend()
    }

    override func tearDown() async throws {
        StubURLProtocol.reset()
        try? FileManager.default.removeItem(at: dir)
    }

    var episodeRoot: URL { dir.appendingPathComponent("episodes") }

    var network = FakeNetwork()
    var backend = FakeBackend()

    func makeServices(user: Int = 5, token: String? = "T1") throws -> (AppServices, UserDefaults) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "lark.tests.\(UUID().uuidString)"))
        let secrets = MemorySecretStore()
        if let token { secrets.set("token", token); secrets.set("userId", String(user)) }
        defaults.set(Self.server.absoluteString, forKey: AppServices.serverURLKey)
        let s = AppServices(defaults: defaults, secrets: secrets, session: stubSession(), dataDirectory: dir.appendingPathComponent("data"),
                            backend: backend, network: network, cacheRoot: dir.appendingPathComponent("caches"),
                            episodeDownloader: dl, episodeRoot: episodeRoot)
        return (s, defaults)
    }

    func testTheSignedInUserGetsAnEpisodeCacheOutsideCaches() throws {
        let (s, _) = try makeServices(user: 5)
        let c = try XCTUnwrap(s.episodeCache)
        XCTAssertEqual(c.root, episodeRoot.appendingPathComponent(AppServices.serverKey(Self.server)).appendingPathComponent("5"))
        XCTAssertTrue(AppServices.defaultEpisodeRoot().path.contains("Application Support"), "iOS may purge Caches, not Application Support")
    }

    func testNoUserNoEpisodeCache() throws {
        let (s, _) = try makeServices(token: nil)
        XCTAssertNil(s.episodeCache)
    }

    func testTheDownloadRequestCarriesTheTokenAndAsksForTheAudio() throws {
        let (s, _) = try makeServices(user: 5, token: "SECRET")
        try XCTUnwrap(s.episodeCache).download(id: "aaaaaaaaaaa", title: "t", channel: "c", durationS: 60, meta: .null)
        let r = try XCTUnwrap(dl.started.first).request
        XCTAssertEqual(r.url?.host, "episodes.lark.test")
        XCTAssertEqual(r.url?.path, "/api/v1/episodes/aaaaaaaaaaa/stream")
        XCTAssertEqual(URLComponents(url: try XCTUnwrap(r.url), resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "kind" }?.value, "audio")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer SECRET")
    }

    func testTheCapComesFromSettingsAndOnlyRefusesNewDownloads() throws {
        let (s, defaults) = try makeServices()
        XCTAssertEqual(s.episodeCapGB, 2)
        XCTAssertEqual(try XCTUnwrap(s.episodeCache).capBytes, 2 << 30)
        s.setEpisodeCap(gb: 5)
        XCTAssertEqual(defaults.integer(forKey: AppServices.episodeCapKey), 5)
        XCTAssertEqual(try XCTUnwrap(s.episodeCache).capBytes, 5 << 30)
        s.setEpisodeCap(gb: 7)    // not one of the choices
        XCTAssertEqual(s.episodeCapGB, 5)
    }

    func testAnotherDownloadersSessionIsNotAdoptedByTheWrongIdentifier() throws {
        let (s, _) = try makeServices()
        var called = false
        s.episodeDownloadsWoke(identifier: "some.other.session") { called = true }
        XCTAssertTrue(called, "an unknown session is answered at once")
    }

    // MARK: Messages from the web

    func offline(_ s: AppServices, _ id: String, on: Bool, title: String = "一期节目", duration: Int = 1800) {
        s.handle(.offlineEpisode(id: id, on: on, meta: .object(["video_id": .string(id), "title": .string(title),
                                                               "channel_title": .string("某频道"), "duration_s": .int(duration)])))
    }

    func testTheWebAsksForADownloadAndNativeReportsTheList() throws {
        let (s, _) = try makeServices()
        var events: [NativeEvent] = []
        s.eventSink = { events.append($0) }
        offline(s, "aaaaaaaaaaa", on: true)
        XCTAssertEqual(dl.started.map(\.id), ["aaaaaaaaaaa"])
        let e = try XCTUnwrap(s.episodeCache?.entry("aaaaaaaaaaa"))
        XCTAssertEqual(e.title, "一期节目"); XCTAssertEqual(e.channel, "某频道"); XCTAssertEqual(e.durationS, 1800)
        XCTAssertEqual(e.meta["video_id"], .string("aaaaaaaaaaa"), "the web's own object is kept for the web")
        guard case .offlineEpisodes(let items, _, let cap)? = events.last else { return XCTFail("no list sent: \(events)") }
        XCTAssertEqual(items, [.init(id: "aaaaaaaaaaa", state: "downloading", pct: 0, bytes: 0)])
        XCTAssertEqual(cap, 2 << 30)
    }

    func testHelloAndARequestSendTheList() throws {
        let (s, _) = try makeServices()
        var events: [NativeEvent] = []
        s.eventSink = { events.append($0) }
        s.handle(.offlineEpisodes)
        s.handle(.hello(onOpen: "none"))
        XCTAssertEqual(events.filter { if case .offlineEpisodes = $0 { return true }; return false }.count, 2)
    }

    func testARefusedDownloadSaysWhy() throws {
        let (s, _) = try makeServices()
        var events: [NativeEvent] = []
        s.eventSink = { events.append($0) }
        s.setEpisodeCap(gb: 1)
        offline(s, "aaaaaaaaaaa", on: true, duration: 10 * 3600)    // about 720 MB: fits 1 GB
        offline(s, "bbbbbbbbbbb", on: true, duration: 10 * 3600)    // together over it
        XCTAssertEqual(dl.started.map(\.id), ["aaaaaaaaaaa"])
        XCTAssertTrue(events.contains(.offlineEpisodeRefused(id: "bbbbbbbbbbb", reason: "full")))
        s.handle(.offlineEpisode(id: "x", on: true, meta: .null))
        XCTAssertTrue(events.contains(.offlineEpisodeRefused(id: "x", reason: "badID")))
    }

    func testRemovingStopsAndDrops() throws {
        let (s, _) = try makeServices()
        offline(s, "aaaaaaaaaaa", on: true)
        offline(s, "aaaaaaaaaaa", on: false)
        XCTAssertEqual(dl.cancelled, ["aaaaaaaaaaa"])
        XCTAssertNil(s.episodeCache?.entry("aaaaaaaaaaa"))
    }

    func testSignedOutRefusesAndSendsAnEmptyList() throws {
        let (s, _) = try makeServices(token: nil)
        var events: [NativeEvent] = []
        s.eventSink = { events.append($0) }
        offline(s, "aaaaaaaaaaa", on: true)
        XCTAssertEqual(events, [.offlineEpisodeRefused(id: "aaaaaaaaaaa", reason: "signedOut")])
        s.sendOfflineEpisodes()
        guard case .offlineEpisodes(let items, _, _)? = events.last else { return XCTFail() }
        XCTAssertTrue(items.isEmpty)
    }

    // MARK: Playing and positions

    func testTheEnginePlaysADownloadedEpisodeFromThePhone() throws {
        let (s, _) = try makeServices()
        offline(s, "aaaaaaaaaaa", on: true)
        try dl.finish("aaaaaaaaaaa")
        network.isOnline = false
        let engine = try XCTUnwrap(s.engine)
        let item = try XCTUnwrap(s.episodeCache?.readyItems().first)
        engine.handle(.setQueue(SetQueue(kind: .episode, items: [item], index: 0, positionMs: 0, play: true, source: .list)))
        XCTAssertEqual(backend.loads.last?.0, .file(try XCTUnwrap(s.episodeCache?.localURL(episodeID: "aaaaaaaaaaa"))))
    }

    func testPositionsHeardOfflineAreSentWhenTheNetworkIsBack() async throws {
        let (s, _) = try makeServices()
        offline(s, "aaaaaaaaaaa", on: true)
        try dl.finish("aaaaaaaaaaa")
        network.isOnline = false
        let cache = try XCTUnwrap(s.episodeCache)
        cache.setPosition("aaaaaaaaaaa", positionS: 300, played: false)   // what the engine saved on the flight
        StubURLProtocol.handler = { r in (HTTPURLResponse(url: r.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!, Data()) }
        network.isOnline = true
        try await waitUntil { cache.unsentProgress().isEmpty }
        let put = try XCTUnwrap(StubURLProtocol.requests.last { $0.url?.path == "/api/v1/episodes/aaaaaaaaaaa/progress" })
        XCTAssertEqual(put.httpMethod, "PUT")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(put.httpBody)) as? [String: Any])
        XCTAssertEqual(body["position_s"] as? Int, 300)
    }

    func testAFailedSendStaysOwed() async throws {
        let (s, _) = try makeServices()
        offline(s, "aaaaaaaaaaa", on: true)
        try dl.finish("aaaaaaaaaaa")
        network.isOnline = false
        let cache = try XCTUnwrap(s.episodeCache)
        cache.setPosition("aaaaaaaaaaa", positionS: 300, played: false)
        StubURLProtocol.handler = { _ in throw URLError(.timedOut) }
        network.isOnline = true
        try await waitUntil { StubURLProtocol.requests.contains { $0.url?.path.hasSuffix("/progress") == true } }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(cache.unsentProgress().map(\.positionS), [300])
    }

    func testTheErrorScreenOffersDownloadedEpisodesWithoutFavorites() throws {
        let (s, _) = try makeServices()
        XCTAssertFalse(s.hasDownloadedEpisodes)
        offline(s, "aaaaaaaaaaa", on: true)
        XCTAssertFalse(s.hasDownloadedEpisodes, "not while it downloads")
        try dl.finish("aaaaaaaaaaa")
        XCTAssertTrue(s.hasDownloadedEpisodes)
        s.openOfflinePlayer()
        XCTAssertEqual(s.offlinePlayer?.downloaded.map(\.id), ["aaaaaaaaaaa"])
    }

    // MARK: Settings

    func testSettingsShowTheSpaceSetTheCapAndDeletePlayed() throws {
        let (s, defaults) = try makeServices()
        offline(s, "aaaaaaaaaaa", on: true); try dl.finish("aaaaaaaaaaa", bytes: 2048)
        offline(s, "bbbbbbbbbbb", on: true); try dl.finish("bbbbbbbbbbb", bytes: 1024)
        let cache = try XCTUnwrap(s.episodeCache)
        cache.setPosition("aaaaaaaaaaa", positionS: 0, played: true)
        let model = SettingsModel(services: s)
        XCTAssertEqual(model.episodeUsedBytes, 3072)
        XCTAssertEqual(model.playedEpisodes, 1)
        XCTAssertTrue(model.episodeUsageText.contains("2 GB"))
        model.setEpisodeCap(10)
        XCTAssertEqual(defaults.integer(forKey: AppServices.episodeCapKey), 10)
        XCTAssertEqual(cache.capBytes, 10 << 30)
        XCTAssertEqual(model.episodeCapGB, 10)
        model.removePlayedEpisodes()
        XCTAssertEqual(cache.readyItems().map(\.id), ["bbbbbbbbbbb"])
        XCTAssertEqual(model.episodeUsedBytes, 1024)
        XCTAssertEqual(model.playedEpisodes, 0)
        XCTAssertNotNil(model.message)
    }

    func testTheSettingsStringsAreTranslated() {
        for (en, hans) in [("Episode Limit", "节目上限"), ("Delete Played Episodes", "删除已听完的节目")] {
            XCTAssertEqual(localized(en, "zh-Hans"), hans, en)
        }
    }

    func testTheWebOpensTheOfflinePlayer() throws {
        let (s, _) = try makeServices()
        offline(s, "aaaaaaaaaaa", on: true); try dl.finish("aaaaaaaaaaa")
        XCTAssertNil(s.offlinePlayer)
        s.handle(.openOfflinePlayer)
        XCTAssertEqual(s.offlinePlayer?.downloaded.map(\.id), ["aaaaaaaaaaa"])
    }
}
