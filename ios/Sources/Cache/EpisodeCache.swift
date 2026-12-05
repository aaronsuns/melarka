import Foundation
import os

/// Why a download was not started.
enum EpisodeCacheError: String, Error, Equatable {
    case badID            // not a YouTube video id
    case full             // it would go over the cap
    case noSpace          // the phone has too little free space
    case signedOut        // no request could be made (no token)
    case closed
}

/// One user's downloaded 频道 episodes: the audio of episodes the user chose to keep on the phone, for listening
/// with no network (a flight). Separate from `CacheStore` (favorite songs): its own folder, its own cap, and the
/// two never evict each other.
///
/// - `files/<id>.m4a`: a finished download. `staging/<id>.part`: a download that just ended, moved into `files/`
///   by a rename, so a file in `files/` is always complete.
/// - `index.json`: `id → Entry`, written atomically at every state change (not on progress). `file` is relative
///   to the root, because the app container's path changes across updates.
/// - The root is in Application Support, not Caches: iOS may purge Caches at any time, and these files were
///   asked for. Excluded from backup. Nothing is ever evicted silently: over the cap a download is refused
///   (`EpisodeCacheError.full`) and the user removes something.
/// - Downloads run in a background `URLSession` (`EpisodeDownloading`), so they go on with the app suspended
///   and are picked up again after a relaunch (`resume`).
@MainActor final class EpisodeCache: EpisodeDownloadEvents {
    enum State: String, Codable { case downloading, ready }

    struct Entry: Codable, Equatable {
        var id: String                  // the YouTube video id
        var state: State
        var file: String                // relative to the root; "" while downloading
        var bytes: Int64                // the size on disk when ready, an estimate while downloading
        var title: String
        var channel: String
        var durationS: Int
        var addedAt: Double             // seconds since 1970
        var positionS: Double           // where listening stopped (kept here while offline, sent when online)
        var played: Bool
        var meta: JSONValue             // the web's own Episode object, echoed back to the web
        var unsent: Bool? = nil         // positionS/played changed and the server has not taken it yet
    }

    /// What the web is told about one episode.
    struct Info: Equatable, Encodable {
        var id: String
        var state: String               // "downloading" | "ready" | "failed"
        var pct: Int                    // 0...100
        var bytes: Int64
    }

    nonisolated static let defaultCap: Int64 = 2 << 30
    /// Estimated bytes per second of an episode's audio (about 160 kbit/s), to check the cap before a download.
    static let bytesPerSecond: Int64 = 20_000
    /// Free space a download must leave on the volume.
    static let reserveBytes: Int64 = 500 << 20
    private static let log = Logger(subsystem: BuildInfo.bundleID, category: "episodes")
    nonisolated static func isEpisodeID(_ s: String) -> Bool {
        s.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil
    }

    let root: URL
    private let downloader: EpisodeDownloading
    private let makeRequest: (String) -> URLRequest?
    private let now: () -> Date
    private let fm = FileManager.default
    private var entries: [String: Entry] = [:]
    private var progress: [String: (written: Int64, expected: Int64)] = [:]
    /// Downloads that failed since they were last asked for: reported as "failed" until retried or removed.
    private(set) var failed: Set<String> = []
    private var observers: [@MainActor () -> Void] = []
    private var lastProgressNotice = Date.distantPast
    private var closed = false
    /// The downloads the index said were running when it was loaded: the only ones `resume` judges.
    private var runningAtLaunch: [String] = []
    /// Free bytes on the volume; nil when unknown (then only the cap counts).
    var freeBytes: () -> Int64? = CacheStore.volumeFreeBytes
    /// Progress is passed on at most this often (seconds).
    var progressInterval: TimeInterval = 0.5

    var capBytes: Int64
    /// Bytes held or promised: finished files and the estimates of the downloads running.
    var usedBytes: Int64 { entries.values.reduce(0) { $0 + $1.bytes } }
    /// Bytes of finished episodes only (Settings shows this).
    var readyBytes: Int64 { entries.values.reduce(0) { $0 + ($1.state == .ready ? $1.bytes : 0) } }

    private var indexURL: URL { root.appendingPathComponent("index.json") }
    private var filesDir: URL { root.appendingPathComponent("files", isDirectory: true) }
    var stagingDir: URL { root.appendingPathComponent("staging", isDirectory: true) }

    init(root: URL, downloader: EpisodeDownloading, capBytes: Int64 = EpisodeCache.defaultCap,
         now: @escaping () -> Date = Date.init, makeRequest: @escaping (String) -> URLRequest?) {
        self.root = root; self.downloader = downloader; self.capBytes = capBytes; self.now = now
        self.makeRequest = makeRequest
        downloader.events = self
        load()
        Task { await resume() }
    }

    // MARK: Reading

    /// Everything on the phone or on its way, newest first.
    func snapshot() -> [Entry] { entries.values.sorted { ($0.addedAt, $0.id) > ($1.addedAt, $1.id) } }

    func entry(_ id: String) -> Entry? { entries[id] }

    /// The downloaded file, or nil when the episode is not (fully) on the phone. A finished entry whose file has
    /// disappeared is dropped.
    func localURL(episodeID id: String) -> URL? {
        guard let e = entries[id], e.state == .ready else { return nil }
        let url = root.appendingPathComponent(e.file)
        guard fm.fileExists(atPath: url.path) else {
            entries[id] = nil
            save(); notify()
            return nil
        }
        return url
    }

    /// The state list the web is sent: every entry, plus the downloads that failed.
    func infos() -> [Info] {
        var out = snapshot().map { e -> Info in
            switch e.state {
            case .ready: return Info(id: e.id, state: "ready", pct: 100, bytes: e.bytes)
            case .downloading:
                let p = progress[e.id]
                let pct = (p?.expected ?? 0) > 0 ? Int(min(99, (p!.written * 100) / p!.expected)) : 0
                return Info(id: e.id, state: "downloading", pct: pct, bytes: p?.written ?? 0)
            }
        }
        out += failed.subtracting(entries.keys).sorted().map { Info(id: $0, state: "failed", pct: 0, bytes: 0) }
        return out
    }

    /// `fn` runs after every change (a state change at once, progress at most every `progressInterval`).
    func observe(_ fn: @escaping @MainActor () -> Void) { observers.append(fn) }

    private func notify() { for o in observers { o() } }

    // MARK: Downloading

    /// Starts keeping `id` on the phone. Already there or already on its way: nothing to do.
    func download(id: String, title: String, channel: String, durationS: Int, meta: JSONValue) throws {
        guard !closed else { throw EpisodeCacheError.closed }
        guard Self.isEpisodeID(id) else { throw EpisodeCacheError.badID }
        if let e = entries[id], e.state == .downloading || localURL(episodeID: id) != nil { return }
        let estimate = max(Int64(durationS) * Self.bytesPerSecond, 1 << 20)
        guard usedBytes + estimate <= capBytes else { throw EpisodeCacheError.full }
        if let free = freeBytes(), free - estimate < Self.reserveBytes { throw EpisodeCacheError.noSpace }
        guard let request = makeRequest(id) else { throw EpisodeCacheError.signedOut }
        failed.remove(id)
        entries[id] = Entry(id: id, state: .downloading, file: "", bytes: estimate, title: title, channel: channel,
                            durationS: durationS, addedAt: now().timeIntervalSince1970,
                            positionS: meta["position_s"]?.number ?? 0, played: meta["played"] == .bool(true), meta: meta)
        progress[id] = (0, -1)
        save()
        notify()
        downloader.start(id, request: request, staging: stagingDir)
    }

    /// Removes the episode from the phone (or stops its download).
    func remove(_ id: String) {
        failed.remove(id)
        guard let e = entries.removeValue(forKey: id) else { notify(); return }
        if e.state == .downloading { downloader.cancel(id) }
        progress[id] = nil
        if !e.file.isEmpty { try? fm.removeItem(at: root.appendingPathComponent(e.file)) }
        try? fm.removeItem(at: stagingDir.appendingPathComponent("\(id).part"))
        save()
        notify()
    }

    /// Removes every finished episode that was listened to to the end. Returns how many.
    @discardableResult
    func removePlayed() -> Int {
        let ids = entries.values.filter { $0.state == .ready && $0.played }.map(\.id)
        for id in ids { remove(id) }
        return ids.count
    }

    /// Where listening stopped, and whether it ended: kept here, so it survives with no network.
    func setPosition(_ id: String, positionS: Double, played: Bool) {
        guard var e = entries[id], e.state == .ready, e.positionS != positionS || e.played != played else { return }
        e.positionS = positionS; e.played = e.played || played; e.unsent = true
        entries[id] = e
        save()
    }

    /// The server took this position: nothing is owed for it, unless a newer one came meanwhile.
    func markSent(_ id: String, positionS: Double) {
        guard var e = entries[id], e.unsent == true, e.positionS == positionS else { return }
        e.unsent = nil
        entries[id] = e
        save()
    }

    /// Positions the server has not taken yet (listened offline).
    func unsentProgress() -> [Entry] { snapshot().filter { $0.unsent == true } }

    /// The downloaded episodes as the player's items, newest first, each with its own resume position.
    func readyItems() -> [Item] {
        snapshot().filter { $0.state == .ready }.map { e in
            let meta = e.meta.setting("position_s", .int(Int(e.positionS))).setting("played", .bool(e.played))
            return Item(kind: .episode, id: e.id, title: e.title, artist: e.channel, album: "", durationMs: e.durationS * 1000, meta: meta)
        }
    }

    /// Stops what is running and forgets nothing on disk (a sign-out or a user switch).
    func close() {
        guard !closed else { return }
        closed = true
        for e in entries.values where e.state == .downloading { downloader.cancel(e.id) }
        if downloader.events === self { downloader.events = nil }
        save()
    }

    // MARK: EpisodeDownloadEvents

    func episodeDownloadProgress(_ id: String, written: Int64, expected: Int64) {
        guard entries[id]?.state == .downloading else { return }
        progress[id] = (written, expected)
        let t = now()
        guard t.timeIntervalSince(lastProgressNotice) >= progressInterval else { return }
        lastProgressNotice = t
        notify()
    }

    func episodeDownloadFinished(_ id: String, file: URL) {
        guard !closed, var e = entries[id], e.state == .downloading else {
            try? fm.removeItem(at: file)   // cancelled or removed meanwhile
            return
        }
        do {
            try fm.createDirectory(at: filesDir, withIntermediateDirectories: true)
            let dest = filesDir.appendingPathComponent("\(id).m4a")
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: file, to: dest)
            e.state = .ready
            e.file = "files/\(id).m4a"
            e.bytes = ((try? fm.attributesOfItem(atPath: dest.path))?[.size] as? NSNumber)?.int64Value ?? e.bytes
            entries[id] = e
            progress[id] = nil
            excludeFromBackup(dest)
            save()
            notify()
        } catch {
            Self.log.error("could not keep episode \(id, privacy: .public): \(String(describing: error), privacy: .public)")
            fail(id)
        }
    }

    func episodeDownloadFailed(_ id: String, error: Error) {
        guard entries[id]?.state == .downloading else { return }
        Self.log.error("episode \(id, privacy: .public) failed: \(String(describing: error), privacy: .public)")
        fail(id)
    }

    private func fail(_ id: String) {
        entries[id] = nil
        progress[id] = nil
        failed.insert(id)
        try? fm.removeItem(at: stagingDir.appendingPathComponent("\(id).part"))
        save()
        notify()
    }

    // MARK: Launch

    /// After a relaunch: downloads the system kept running are theirs to report; a download in the index that
    /// nobody is running and that left no file is over, and is reported as failed.
    private func resume() async {
        let running = Set(await downloader.adopt(staging: stagingDir))
        // Only what the index held at launch: a download asked for since is running, whatever `adopt` saw.
        for id in runningAtLaunch where entries[id]?.state == .downloading && !running.contains(id) {
            let part = stagingDir.appendingPathComponent("\(id).part")
            if fm.fileExists(atPath: part.path) { episodeDownloadFinished(id, file: part) } else { fail(id) }
        }
        runningAtLaunch = []
    }

    private func load() {
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        excludeFromBackup(root)
        if let data = try? Data(contentsOf: indexURL),
           let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = decoded
            runningAtLaunch = decoded.values.filter { $0.state == .downloading }.map(\.id)
        }
        // Files nobody indexes (a crash between a rename and the index write) are removed.
        let known = Set(entries.values.compactMap { $0.file.isEmpty ? nil : URL(fileURLWithPath: $0.file).lastPathComponent })
        for name in (try? fm.contentsOfDirectory(atPath: filesDir.path)) ?? [] where !known.contains(name) {
            try? fm.removeItem(at: filesDir.appendingPathComponent(name))
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? data.write(to: indexURL, options: .atomic)
    }

    private func excludeFromBackup(_ url: URL) {
        var u = url
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
    }
}
