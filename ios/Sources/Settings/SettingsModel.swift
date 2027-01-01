import Foundation

/// What the settings sheet shows and does. Everything goes through `AppServices`: the cap
/// (`setCacheCap(gb:)`), the cache (`cacheStore`), the sync (`syncFavorites()`), the server change
/// (`changeServer()`), and the test button through the same path as the Shuffle Favorites intent.
@MainActor final class SettingsModel: ObservableObject {
    static let capChoices = [1, 2, 5, 10]
    static let defaultCapGB = 2

    private let services: AppServices
    @Published private(set) var capGB: Int
    @Published private(set) var usedBytes: Int64 = 0
    /// Downloaded 频道 episodes: their own cap (`AppServices.episodeCapGB`) and the space the finished ones use.
    @Published private(set) var episodeCapGB: Int
    @Published private(set) var episodeUsedBytes: Int64 = 0
    @Published private(set) var playedEpisodes = 0
    /// A one-line answer to the last button (sync started, the test could not run).
    @Published var message: String?

    init(services: AppServices) {
        self.services = services
        capGB = services.cacheCapGB
        episodeCapGB = services.episodeCapGB
        refresh()
    }

    var server: String { services.serverURL?.absoluteString ?? String(localized: "Not set") }
    var capBytes: Int64 { Int64(capGB) << 30 }
    var signedIn: Bool { services.cacheStore != nil }

    /// "Used 12.3 MB / limit 2 GB" (in the phone's language); signed out, only the cap.
    var usageText: String {
        let cap = "\(capGB) GB"
        guard signedIn else { return String(localized: "Not signed in · limit \(cap)") }
        let used = ByteCountFormatter.string(fromByteCount: usedBytes, countStyle: .binary)
        return String(localized: "Used \(used) / limit \(cap)")
    }

    /// "Offline songs: 12 of 480 favorites", then why the rest are missing (the last sync's own account).
    var offlineSongsText: String {
        guard let store = services.cacheStore else { return "" }
        let n = store.cachedFavoriteCount
        guard let r = store.lastSync else { return String(localized: "Offline songs: \(n) favorites. No sync yet.") }
        switch r.outcome {
        case .notOnWiFi: return String(localized: "Offline songs: \(n) favorites. The last sync found no Wi‑Fi.")
        case .listFailed: return String(localized: "Offline songs: \(n) favorites. The last sync could not reach the server.")
        case .done:
            var why: [String] = []
            if r.skippedNoRoom > 0 { why.append(String(localized: "the phone is short of space")) }
            if r.skippedFull > 0 { why.append(String(localized: "the cache limit is full")) }
            if r.skippedNetwork > 0 { why.append(String(localized: "Wi‑Fi was lost")) }
            let base = String(localized: "Offline songs: \(n) of \(r.listed) favorites.")
            return why.isEmpty ? base : base + " " + why.joined(separator: ", ").capitalizedFirst + "."
        }
    }

    var episodesAvailable: Bool { services.episodeCache != nil }

    /// "Used 300 MB / limit 2 GB" for downloaded episodes; signed out, only the cap.
    var episodeUsageText: String {
        let cap = "\(episodeCapGB) GB"
        guard episodesAvailable else { return String(localized: "Not signed in · limit \(cap)") }
        let used = ByteCountFormatter.string(fromByteCount: episodeUsedBytes, countStyle: .binary)
        return String(localized: "Used \(used) / limit \(cap)")
    }

    /// "0.1.0 (42)": the version and the build.
    static var versionText: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
    }

    func refresh() {
        usedBytes = services.cacheStore?.usedBytes ?? 0
        capGB = services.cacheCapGB
        episodeUsedBytes = services.episodeCache?.readyBytes ?? 0
        episodeCapGB = services.episodeCapGB
        playedEpisodes = services.episodeCache?.readyItems().filter { $0.meta["played"] == .bool(true) }.count ?? 0
    }

    /// One of `capChoices`. A lower cap removes nothing: it only refuses new downloads.
    func setEpisodeCap(_ gb: Int) {
        services.setEpisodeCap(gb: gb)
        refresh()
    }

    /// Deletes the downloaded episodes listened to the end.
    func removePlayedEpisodes() {
        let n = services.episodeCache?.removePlayed() ?? 0
        refresh()
        message = String(localized: "Deleted \(n) played episodes")
    }

    /// One of `capChoices`; anything else is ignored. Saved, and applied to the cache at once (it evicts).
    func setCap(_ gb: Int) {
        services.setCacheCap(gb: gb)
        refresh()
    }

    func syncNow() {
        message = String(localized: "Syncing favorites (downloads only on Wi‑Fi)")
        Task { [weak self] in
            await self?.services.syncFavoritesNow()
            self?.refresh()
            self?.objectWillChange.send()      // the "offline songs" line reads the sync's report
        }
    }

    func clearCache() {
        services.cacheStore?.clear()
        refresh()
        message = String(localized: "Cache cleared")
    }

    /// The Test button: exactly what the Shortcuts automation runs.
    func testShuffle() async {
        do {
            let outcome = try await IntentRun.shuffleFavorites(services.intentPlayer)
            message = outcome == .alreadyPlaying ? outcome.text : nil
        } catch let e as LarkIntentError {
            message = e.text                  // the same reason the Shortcuts automation shows
        } catch {
            message = PlayerEngine.cannotPlay
        }
    }

    /// Change Server: signs out of this server and goes back to the server screen.
    func changeServer() async {
        await services.changeServer()
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
