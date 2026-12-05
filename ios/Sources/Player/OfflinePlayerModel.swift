import Foundation

/// What the offline player drives: the engine, through the same messages the web sends (`WebMessage`), so the
/// engine's rules (shuffle after the chosen song, never-stop, the cache first) apply exactly as they do for the web.
@MainActor protocol OfflinePlayerControl: AnyObject {
    func handle(_ m: WebMessage)
    /// Re-sends both queues and states (the model is seeded from them).
    func emitAll()
}

extension PlayerEngine: OfflinePlayerControl {}

/// The native offline player (the 无法连接服务器 overlay's 播放离线收藏): the cached favorites and the downloaded
/// 频道 episodes as lists, the music queue, and transport (and, for music, modes) for what the engine is playing. Everything comes from the cache index and the
/// engine's own events (`receive`), the same `state` and `queue` events the web mirrors; nothing touches the
/// network except `retry`, which asks the app to load the web page again.
@MainActor final class OfflinePlayerModel: ObservableObject {
    /// One entry of the queue still to come, with its place in the whole queue (a tap jumps there).
    struct Upcoming: Identifiable, Equatable {
        let index: Int
        let item: Item
        var id: Int { index }
    }

    /// The cached favorites, in title order.
    @Published private(set) var favorites: [Item] = []
    /// The downloaded episodes, newest download first, each with its resume position in `meta`.
    @Published private(set) var downloaded: [Item] = []
    /// What the now-playing card shows: the kind that last started playing (music until an episode does).
    @Published private(set) var showing: Item.Kind = .track
    /// The music queue and its current index, as the engine last said.
    @Published private(set) var queue: [Item] = []
    @Published private(set) var index = 0
    /// The rest is the shown kind's (`showing`): playing, position, duration and its error.
    @Published private(set) var playing = false
    @Published private(set) var buffering = false
    @Published private(set) var positionMs = 0
    @Published private(set) var durationMs = 0
    @Published private(set) var shuffle = false
    @Published private(set) var repeatMode: RepeatMode = .off
    /// The engine's reason the music (or episode) stopped (offline with nothing cached, …), if any.
    @Published private(set) var error: String?
    /// 重试连接 is waiting for the page.
    @Published private(set) var connecting = false
    /// The last retry failed: the server still can't be reached.
    @Published private(set) var stillOffline = false

    private let player: OfflinePlayerControl
    private let cachedFavorites: () -> [(Track, JSONValue)]
    private let retryAction: () -> Void
    private let artwork: (Int) -> URL?
    private let lyricsFor: (Int) -> LyricsDoc?
    private let downloadedEpisodes: () -> [Item]
    private let removeEpisode: (String) -> Void
    /// Each kind's last state; the published fields are the shown kind's.
    private var states: [Item.Kind: StateEvent] = [:]
    private var episodeQueue: [Item] = []
    private var episodeIndex = 0
    /// The current song's lyrics, read once per song (state events come several times a second).
    private var lyricsRead: (id: Int, lyrics: OfflineLyrics?)?
    private var currentID: String?
    private var source = QueueSource.list

    /// `artwork`: a cached track's cover file (`CacheStore.artworkURL`), nil for none; `lyrics`: its cached lyrics;
    /// `episodes`: the downloaded episodes (`EpisodeCache`), `removeEpisode` deletes one from the phone.
    init(player: OfflinePlayerControl, favorites: @escaping () -> [(Track, JSONValue)], retry: @escaping () -> Void,
         artwork: @escaping (Int) -> URL? = { _ in nil }, lyrics: @escaping (Int) -> LyricsDoc? = { _ in nil },
         episodes: @escaping () -> [Item] = { [] }, removeEpisode: @escaping (String) -> Void = { _ in }) {
        self.player = player
        cachedFavorites = favorites
        retryAction = retry
        self.artwork = artwork
        lyricsFor = lyrics
        downloadedEpisodes = episodes
        self.removeEpisode = removeEpisode
        reload()
    }

    /// The current song's lyrics on the phone; nil when none are cached (or it is instrumental).
    var lyrics: OfflineLyrics? {
        guard let id = current?.trackID else { return nil }
        if let r = lyricsRead, r.id == id { return r.lyrics }
        let l = lyricsFor(id).flatMap(OfflineLyrics.init)
        lyricsRead = (id, l)
        return l
    }

    /// The item's cover on the phone, nil when there is none (the view draws a tile instead).
    func artworkURL(_ item: Item) -> URL? { item.trackID.flatMap(artwork) }

    /// What the card shows: the song the engine is on (paused or playing), or the episode when one was started;
    /// nil with nothing there.
    var current: Item? {
        if showing == .episode {
            guard let id = states[.episode]?.itemId, episodeQueue.indices.contains(episodeIndex),
                  episodeQueue[episodeIndex].id == id else { return nil }
            return episodeQueue[episodeIndex]
        }
        guard let currentID, queue.indices.contains(index), queue[index].id == currentID else { return nil }
        return queue[index]
    }

    /// What follows the current song, in the engine's order (none while an episode is shown).
    var upNext: [Upcoming] {
        guard showing == .track, index + 1 < queue.count else { return [] }
        return (index + 1..<queue.count).map { Upcoming(index: $0, item: queue[$0]) }
    }

    /// Reads the cache index again (cheap: no network, no waiting).
    func reload() {
        favorites = cachedFavorites().map { Item(track: $0.0, json: $0.1) }.sorted { a, b in
            switch a.title.localizedStandardCompare(b.title) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return a.id < b.id
            }
        }
        downloaded = downloadedEpisodes()
    }

    // MARK: Engine events

    /// The engine's events (forwarded by `AppServices.send`), and the downloaded episodes' list changing.
    func receive(_ event: NativeEvent) {
        switch event {
        case .state(let s):
            states[s.kind] = s
            if s.kind == .track {
                currentID = s.itemId
                index = s.index
                shuffle = s.shuffle
                repeatMode = s.repeatMode
            } else {
                episodeIndex = s.index
            }
            // The kind that starts playing takes the card (the lock screen or the car may switch it).
            if s.playing && s.itemId != nil { showing = s.kind }
            if s.kind == showing { publish(s) }
        case .queue(let kind, let items, let index, let source) where kind == .track:
            queue = items
            self.index = index
            self.source = source
            if items.indices.contains(index) { currentID = items[index].id } else { currentID = nil }
        case .queue(_, let items, let index, _):
            episodeQueue = items
            episodeIndex = index
        case .offlineEpisodes:
            downloaded = downloadedEpisodes()
        default:
            break
        }
    }

    private func publish(_ s: StateEvent?) {
        playing = s?.playing ?? false
        buffering = s?.buffering ?? false
        positionMs = max(0, s?.positionMs ?? 0)
        durationMs = max(0, s?.durationMs ?? 0)
        error = s?.error
    }

    private func show(_ k: Item.Kind) {
        guard showing != k else { return }
        showing = k
        publish(states[k])
    }

    // MARK: Actions

    /// A tap in the favorites list: the list becomes the queue, from that song (the web's `playList`).
    func play(_ item: Item) {
        guard let i = favorites.firstIndex(where: { $0.id == item.id }) else { return }
        show(.track)
        player.handle(.setQueue(SetQueue(kind: .track, items: favorites, index: i, positionMs: 0, play: true, source: .favorites)))
    }

    /// A tap in 节目: the downloaded episodes become the episode queue, from that one, where it was left.
    /// The one already loaded plays on from where it is.
    func playEpisode(_ item: Item) {
        guard let i = downloaded.firstIndex(where: { $0.id == item.id }) else { return }
        show(.episode)
        if current?.id == item.id {
            if !playing { player.handle(.play(.episode)) }
            return
        }
        player.handle(.setQueue(SetQueue(kind: .episode, items: downloaded, index: i, positionMs: PlayerEngine.resumeAt(item),
                                         play: true, source: .list)))
    }

    /// Deletes a downloaded episode from the phone.
    func remove(episode item: Item) {
        removeEpisode(item.id)
        downloaded.removeAll { $0.id == item.id }
    }

    /// A tap in 播放队列: that entry of the same queue plays (the web's `jump`).
    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        show(.track)
        player.handle(.setQueue(SetQueue(kind: .track, items: queue, index: i, positionMs: 0, play: true, source: source)))
    }

    func togglePlay() { player.handle(playing ? .pause(showing) : .play(showing)) }
    func next() { player.handle(.next(showing)) }
    func previous() { player.handle(.prev(showing)) }
    func seek(to ms: Int) { player.handle(.seek(showing, ms: max(0, ms))) }
    /// An episode's ⏪15 / 30⏩ (the lock screen's intervals).
    func skip(seconds: Int) { player.handle(.skip(.episode, ms: seconds * 1000)) }

    /// "剩余 12:30" or "已播完" under a downloaded episode.
    nonisolated static func episodeNote(_ item: Item) -> String {
        if item.meta["played"] == .bool(true) { return String(localized: "Played") }
        let left = item.durationMs - Int(item.meta["position_s"]?.number ?? 0) * 1000
        return String(localized: "\(time(left)) left")
    }

    func toggleShuffle() { player.handle(.setModes(shuffle: !shuffle, repeatMode: repeatMode)) }

    /// off → all → one → off, as the web's button.
    func cycleRepeat() {
        let next: RepeatMode
        switch repeatMode {
        case .off: next = .all
        case .all: next = .one
        case .one: next = .off
        }
        player.handle(.setModes(shuffle: shuffle, repeatMode: next))
    }

    // MARK: 重试连接

    /// Asks the app to load the web page again; the app closes this player once the page has loaded.
    func retry() {
        retryStarted()
        retryAction()
    }

    /// A load of the page began (this player's button, or the app's own retry when the network came back).
    func retryStarted() {
        connecting = true
        stillOffline = false
    }

    /// The page failed again.
    func retryFailed() {
        connecting = false
        stillOffline = true
    }

    // MARK: Formatting

    /// "1:05", "1:02:05".
    nonisolated static func time(_ ms: Int) -> String {
        let s = max(0, ms) / 1000
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}

/// Lyrics as the offline player shows them: timed lines that follow the song, or plain text.
struct OfflineLyrics: Equatable {
    /// Timed lines; empty for plain lyrics.
    let lines: [LyricsDoc.Line]
    let offsetMs: Int
    /// Plain lyrics (no timestamps); nil for timed ones.
    let text: String?

    /// nil when there is nothing to show: not found, instrumental, or empty.
    init?(_ doc: LyricsDoc) {
        guard doc.found, doc.instrumental != true else { return nil }
        offsetMs = doc.offset_ms ?? 0
        if doc.synced, let lines = doc.lines, !lines.isEmpty {
            self.lines = lines
            text = nil
        } else if let t = doc.text ?? doc.lines?.map(\.text).joined(separator: "\n"),
                  !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines = []
            text = t
        } else {
            return nil
        }
    }

    var synced: Bool { !lines.isEmpty }

    /// The line playing at `positionMs` (its time has come), nil before the first.
    func index(atMs positionMs: Int) -> Int? {
        let ms = positionMs - offsetMs
        var lo = 0, hi = lines.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if lines[mid].t_ms <= ms { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 ? lo - 1 : nil
    }

    /// Where the song is when line `i` starts (a tap on a line seeks there).
    func startMs(of i: Int) -> Int { max(0, lines[i].t_ms + offsetMs) }

    /// The first line after `i` (or from the start) with words in it.
    func nextWords(after i: Int?) -> Int? {
        let from = (i ?? -1) + 1
        return lines.indices.dropFirst(from).first { !Self.blank(lines[$0].text) }
    }

    static func blank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
