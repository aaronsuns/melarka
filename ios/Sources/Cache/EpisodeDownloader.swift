import Foundation
import os

/// What a downloader tells the `EpisodeCache`. All on the main actor.
@MainActor protocol EpisodeDownloadEvents: AnyObject {
    /// `bytesWritten` of `bytesExpected` (-1 when the server did not say).
    func episodeDownloadProgress(_ id: String, written: Int64, expected: Int64)
    /// The finished file, already inside the staging folder the download was started with.
    func episodeDownloadFinished(_ id: String, file: URL)
    func episodeDownloadFailed(_ id: String, error: Error)
}

/// Fetches an episode's audio into a file. Event based, not `async`, so a download that was running when the
/// app was killed can finish in the background and be picked up at the next launch (`adopt`).
/// `BackgroundEpisodeDownloader` is the real one; tests use a fake that fires the events by hand.
@MainActor protocol EpisodeDownloading: AnyObject {
    var events: EpisodeDownloadEvents? { get set }
    /// Starts (or restarts) the download of `id`; the finished file is moved into `staging`.
    func start(_ id: String, request: URLRequest, staging: URL)
    /// Stops it and keeps nothing.
    func cancel(_ id: String)
    /// Ids of downloads still running from an earlier launch (the system keeps a background session's tasks).
    /// They report through `events` like any other.
    func adopt(staging: URL) async -> [String]
}

enum EpisodeDownloadError: Error, Equatable {
    case http(status: Int)
    case noFile
}

/// A background `URLSession`: downloads go on with the app suspended, and finish even after it was killed and
/// relaunched in the background (the system reports them to the next session with the same identifier).
/// The one session per process; `AppDelegate` hands it the system's completion handler.
final class BackgroundEpisodeDownloader: NSObject, EpisodeDownloading, URLSessionDownloadDelegate, @unchecked Sendable {
    static let sessionID = "\(BuildInfo.bundleID).episodes"
    private static let log = Logger(subsystem: BuildInfo.bundleID, category: "episodes")

    @MainActor weak var events: EpisodeDownloadEvents?

    private let lock = NSLock()
    private var _staging: URL?
    private var cancelled = Set<String>()
    private var systemCompletion: (() -> Void)?
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        c.sessionSendsLaunchEvents = true
        c.isDiscretionary = false
        c.waitsForConnectivity = true
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    private var staging: URL? { lock.withLock { _staging } }

    /// The system woke the app for this session: call it when `urlSessionDidFinishEvents` says all is delivered.
    func setSystemCompletion(_ handler: @escaping () -> Void) {
        lock.withLock { systemCompletion = handler }
        _ = session   // creating the session reattaches it to the system's tasks
    }

    @MainActor func start(_ id: String, request: URLRequest, staging: URL) {
        lock.withLock { _staging = staging; cancelled.remove(id) }
        try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let t = session.downloadTask(with: request)
        t.taskDescription = id
        t.resume()
    }

    @MainActor func cancel(_ id: String) {
        lock.withLock { _ = cancelled.insert(id) }
        session.getAllTasks { tasks in
            for t in tasks where t.taskDescription == id { t.cancel() }
        }
    }

    @MainActor func adopt(staging: URL) async -> [String] {
        lock.withLock { _staging = staging }
        let tasks = await session.allTasks
        return tasks.compactMap { $0.state == .completed ? nil : $0.taskDescription }
    }

    // MARK: URLSessionDownloadDelegate (a background queue)

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten written: Int64, totalBytesExpectedToWrite expected: Int64) {
        guard let id = t.taskDescription else { return }
        Task { @MainActor [weak self] in self?.events?.episodeDownloadProgress(id, written: written, expected: expected) }
    }

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo tmp: URL) {
        // The file at `tmp` is deleted when this returns: it has to be moved here, now.
        guard let id = t.taskDescription else { return }
        let status = (t.response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            Task { @MainActor [weak self] in self?.events?.episodeDownloadFailed(id, error: EpisodeDownloadError.http(status: status)) }
            return
        }
        guard let dir = staging else {
            Task { @MainActor [weak self] in self?.events?.episodeDownloadFailed(id, error: EpisodeDownloadError.noFile) }
            return
        }
        let dest = dir.appendingPathComponent("\(id).part")
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tmp, to: dest)
        } catch {
            Task { @MainActor [weak self] in self?.events?.episodeDownloadFailed(id, error: error) }
            return
        }
        Task { @MainActor [weak self] in self?.events?.episodeDownloadFinished(id, file: dest) }
    }

    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        // A success was reported by didFinishDownloadingTo; only an error is left to say.
        guard let error, let id = t.taskDescription else { return }
        let wasCancelled = lock.withLock { cancelled.remove(id) != nil }
        if wasCancelled { return }
        Self.log.error("episode \(id, privacy: .public) download failed: \(String(describing: error), privacy: .public)")
        Task { @MainActor [weak self] in self?.events?.episodeDownloadFailed(id, error: error) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession _: URLSession) {
        let h = lock.withLock { () -> (() -> Void)? in defer { systemCompletion = nil }; return systemCompletion }
        if let h { DispatchQueue.main.async(execute: h) }
    }
}
