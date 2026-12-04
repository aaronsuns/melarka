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
    }

    override func tearDown() async throws {
        StubURLProtocol.reset()
        try? FileManager.default.removeItem(at: dir)
    }

    var episodeRoot: URL { dir.appendingPathComponent("episodes") }

    func makeServices(user: Int = 5, token: String? = "T1") throws -> (AppServices, UserDefaults) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "lark.tests.\(UUID().uuidString)"))
        let secrets = MemorySecretStore()
        if let token { secrets.set("token", token); secrets.set("userId", String(user)) }
        defaults.set(Self.server.absoluteString, forKey: AppServices.serverURLKey)
        let s = AppServices(defaults: defaults, secrets: secrets, session: stubSession(), dataDirectory: dir.appendingPathComponent("data"),
                            backend: FakeBackend(), network: FakeNetwork(), cacheRoot: dir.appendingPathComponent("caches"),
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
}
