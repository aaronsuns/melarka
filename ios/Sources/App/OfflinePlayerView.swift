import SwiftUI
import UIKit

/// 离线模式: the native player over the failed page, opened from 播放离线收藏. Now playing (cover, title, progress,
/// transport, shuffle and repeat; for an episode ⏪15 and 30⏩), the queue, the downloaded episodes and the cached
/// favorites; every control goes to the engine through
/// `OfflinePlayerModel`, so the lock screen and the car stay in step. 重试连接 loads the web page again; the app
/// closes this screen once it has loaded, and the music plays on.
struct OfflinePlayerView: View {
    @ObservedObject var model: OfflinePlayerModel
    let server: URL
    @Binding var stayOffline: Bool
    let onClose: () -> Void
    /// Up Next shows the next few songs until 显示全部 is tapped.
    @State private var allUpNext = false
    static let upNextShown = 10

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            List {
                Section { NowPlayingCard(model: model) }
                    .listRowBackground(cardBackground)
                // The episodes first: a long music queue would push them out of sight.
                if !model.downloaded.isEmpty {
                    Section {
                        ForEach(model.downloaded) { item in
                            EpisodeRow(model: model, item: item, isCurrent: model.showing == .episode && item.id == model.current?.id)
                        }
                    } header: {
                        Text("Downloaded Episodes")
                    }
                }
                if !model.upNext.isEmpty {
                    let shown = allUpNext ? model.upNext : Array(model.upNext.prefix(Self.upNextShown))
                    Section {
                        ForEach(shown) { entry in
                            SongRow(model: model, item: entry.item, isCurrent: false) { model.jump(to: entry.index) }
                        }
                        if shown.count < model.upNext.count {
                            Button { allUpNext = true } label: { Text("Show All (\(model.upNext.count))") }
                        }
                    } header: {
                        Text("Up Next")
                    }
                }
                Section {
                    if model.favorites.isEmpty {
                        Text("No favorites are cached on this iPhone yet.").foregroundStyle(.secondary)
                    }
                    ForEach(model.favorites) { item in
                        SongRow(model: model, item: item, isCurrent: model.showing == .track && item.id == model.current?.id) { model.play(item) }
                    }
                } header: {
                    Text("Offline Favorites")
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .onAppear { model.reload() }
    }

    /// A wash of the song's colour (the same hue as its drawn tile) fading into the card.
    private var cardBackground: some View {
        let card = Color(.secondarySystemGroupedBackground)
        guard let id = model.current?.id else { return LinearGradient(colors: [card], startPoint: .top, endPoint: .bottom) }
        return LinearGradient(colors: [Artwork.color(id, 0.5).opacity(0.35), card], startPoint: .top, endPoint: .bottom)
    }

    /// One row: the state on the left (the server, or why it isn't loading); Stay Offline, retry and close on the right.
    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Offline Mode").font(.headline).lineLimit(1)
                status.font(.caption).foregroundStyle(stayOffline ? Color.orange : Color.secondary).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            // Round buttons, grey; Stay Offline turns orange when on.
            Toggle(isOn: $stayOffline) { Label { Text("Stay Offline") } icon: { Image(systemName: "airplane") } }
                .toggleStyle(.button)
                .labelStyle(.iconOnly)
                .tint(stayOffline ? .orange : .secondary)
                .background(Circle().fill(Color(.tertiarySystemFill)).opacity(stayOffline ? 0 : 1))
            if !stayOffline {
                Button { model.retry() } label: {
                    if model.connecting { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                }
                .disabled(model.connecting)
                .accessibilityLabel(Text("Retry Connection"))
            }
            Button(action: onClose) { Image(systemName: "xmark") }
                .accessibilityLabel(Text("Close"))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .tint(.secondary)
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }

    /// Under the title: Stay Offline, the retry running or failed, or else the server.
    private var status: Text {
        if stayOffline { return Text("Stay Offline") }
        if model.connecting { return Text("Connecting…") }
        if model.stillOffline { return Text("Still can't connect to the server") }
        return Text(verbatim: server.host ?? server.absoluteString)
    }
}

/// Cover, title and artist, the progress slider, ⏮ ▶/⏸ ⏭ and the 🔀 🔁 toggles.
private struct NowPlayingCard: View {
    @ObservedObject var model: OfflinePlayerModel
    @ScaledMetric(relativeTo: .title) private var coverSize: CGFloat = 200
    /// The slider's value while a finger is on it; nil otherwise (it follows the engine).
    @State private var scrubMs: Double?
    @State private var scrubbing = false
    @State private var showLyrics = false

    var body: some View {
        if let item = model.current {
            VStack(spacing: 14) {
                Artwork(url: model.artworkURL(item), seed: item.id, title: item.title)
                    .frame(width: min(coverSize, 280), height: min(coverSize, 280))
                    .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
                VStack(spacing: 4) {
                    Text(item.title).font(.title3.bold()).multilineTextAlignment(.center).lineLimit(3)
                    if !item.artist.isEmpty {
                        Text(item.artist).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2)
                    }
                }
                .accessibilityElement(children: .combine)
                if let lyrics = model.lyrics {
                    Button { showLyrics = true } label: { LyricsPreview(lyrics: lyrics, positionMs: model.positionMs) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Lyrics"))
                }
                progress
                if model.showing == .episode { episodeTransport } else { transport }
                if let error = model.error, !model.playing {
                    Text(error).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .sheet(isPresented: $showLyrics) { LyricsSheet(model: model) }
        } else {
            VStack(spacing: 6) {
                Text("Nothing playing").font(.headline)
                Text("Tap a song to play it.").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .accessibilityElement(children: .combine)
        }
    }

    private var duration: Int { max(model.durationMs, model.current?.durationMs ?? 0) }
    private var shownMs: Int { scrubMs.map { Int($0) } ?? model.positionMs }

    private var progress: some View {
        VStack(spacing: 2) {
            // A drag seeks once, when the finger lifts; VoiceOver's adjust (no editing) seeks at once.
            Slider(value: Binding(get: { Double(min(shownMs, max(duration, 1))) },
                                  set: { v in if scrubbing { scrubMs = v } else { model.seek(to: Int(v)) } }),
                   in: 0...Double(max(duration, 1)),
                   onEditingChanged: { editing in
                       scrubbing = editing
                       if !editing, let ms = scrubMs {
                           model.seek(to: Int(ms))
                           scrubMs = nil
                       }
                   })
            .disabled(duration <= 0)
            .accessibilityLabel(Text("Playback position"))
            .accessibilityValue(Text("\(OfflinePlayerModel.time(shownMs)) of \(OfflinePlayerModel.time(duration))"))
            HStack {
                Text(OfflinePlayerModel.time(shownMs))
                Spacer()
                Text("-" + OfflinePlayerModel.time(max(0, duration - shownMs)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
    }

    private var transport: some View {
        HStack {
            Button { model.toggleShuffle() } label: {
                Image(systemName: "shuffle").font(.title3)
                    .foregroundStyle(model.shuffle ? Color.accentColor : Color.secondary)
            }
            .accessibilityLabel(Text("Shuffle"))
            .accessibilityValue(model.shuffle ? Text("On") : Text("Off"))
            .accessibilityAddTraits(model.shuffle ? .isSelected : [])
            Spacer()
            Button { model.previous() } label: { Image(systemName: "backward.fill").font(.title2) }
                .accessibilityLabel(Text("Previous"))
            Spacer()
            Button { model.togglePlay() } label: {
                Image(systemName: model.playing ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 64))
            }
            .accessibilityLabel(model.playing ? Text("Pause") : Text("Play"))
            Spacer()
            Button { model.next() } label: { Image(systemName: "forward.fill").font(.title2) }
                .accessibilityLabel(Text("Next"))
            Spacer()
            Button { model.cycleRepeat() } label: {
                Image(systemName: model.repeatMode == .one ? "repeat.1" : "repeat").font(.title3)
                    .foregroundStyle(model.repeatMode == .off ? Color.secondary : Color.accentColor)
            }
            .accessibilityLabel(repeatLabel)
            .accessibilityAddTraits(model.repeatMode == .off ? [] : .isSelected)
        }
        .buttonStyle(.borderless)                 // each button its own tap target inside the list row
        .padding(.horizontal, 4)
    }

    /// An episode: ⏪15 ▶/⏸ 30⏩, no modes.
    private var episodeTransport: some View {
        HStack {
            Spacer()
            Button { model.skip(seconds: -15) } label: { Image(systemName: "gobackward.15").font(.title2) }
                .accessibilityLabel(Text("Back 15 Seconds"))
            Spacer()
            Button { model.togglePlay() } label: {
                Image(systemName: model.playing ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 64))
            }
            .accessibilityLabel(model.playing ? Text("Pause") : Text("Play"))
            Spacer()
            Button { model.skip(seconds: 30) } label: { Image(systemName: "goforward.30").font(.title2) }
                .accessibilityLabel(Text("Forward 30 Seconds"))
            Spacer()
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 4)
    }

    private var repeatLabel: Text {
        switch model.repeatMode {
        case .off: return Text("Repeat: Off")
        case .all: return Text("Repeat All")
        case .one: return Text("Repeat One")
        }
    }
}

/// Under the title: the line being sung and the next one (timed lyrics), or a button to read plain ones.
private struct LyricsPreview: View {
    let lyrics: OfflineLyrics
    let positionMs: Int

    var body: some View {
        if lyrics.synced {
            let now = lyrics.index(atMs: positionMs)
            let current = now.flatMap { OfflineLyrics.blank(lyrics.lines[$0].text) ? nil : lyrics.lines[$0].text }
            let next = lyrics.nextWords(after: now).map { lyrics.lines[$0].text }
            VStack(spacing: 4) {
                Text(current ?? "♪").font(.body.weight(.semibold)).foregroundStyle(.primary)
                Text(next ?? " ").font(.subheadline).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10).padding(.horizontal, 12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.ultraThinMaterial))
            .animation(.easeInOut(duration: 0.25), value: now)
        } else {
            Label { Text("Lyrics") } icon: { Image(systemName: "quote.bubble") }
                .font(.subheadline.weight(.semibold))
                .padding(.vertical, 8).padding(.horizontal, 14)
                .background(Capsule().fill(.ultraThinMaterial))
        }
    }
}

/// The whole lyrics: timed lines follow the song (the current one bold, kept in the middle; a tap seeks there),
/// plain lyrics as text.
private struct LyricsSheet: View {
    @ObservedObject var model: OfflinePlayerModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let lyrics = model.lyrics {
                    if lyrics.synced { timed(lyrics) } else {
                        ScrollView {
                            Text(lyrics.text ?? "").font(.title3).frame(maxWidth: .infinity, alignment: .leading).padding(20)
                        }
                    }
                } else {
                    Text(verbatim: "♪").font(.largeTitle).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(model.current?.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
    }

    private func timed(_ lyrics: OfflineLyrics) -> some View {
        let now = lyrics.index(atMs: model.positionMs)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(lyrics.lines.indices, id: \.self) { i in
                        let line = lyrics.lines[i].text
                        Button { model.seek(to: lyrics.startMs(of: i)) } label: {
                            Text(OfflineLyrics.blank(line) ? "♪" : line)
                                .font(.title3.weight(i == now ? .bold : .regular))
                                .foregroundStyle(i == now ? Color.primary : Color.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .multilineTextAlignment(.leading)
                        }
                        .buttonStyle(.plain)
                        .id(i)
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 40)
            }
            .onAppear { if let now { proxy.scrollTo(now, anchor: .center) } }
            .onChange(of: now) { _, i in
                guard let i else { return }
                withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(i, anchor: .center) }
            }
        }
    }
}

/// A song in 播放队列 or 离线收藏; a tap plays it.
private struct SongRow: View {
    @ObservedObject var model: OfflinePlayerModel
    let item: Item
    let isCurrent: Bool
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var thumb: CGFloat = 44

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Artwork(url: model.artworkURL(item), seed: item.id, title: item.title)
                    .frame(width: thumb, height: thumb)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.body).foregroundStyle(isCurrent ? Color.accentColor : Color.primary).lineLimit(2)
                    if !item.artist.isEmpty {
                        Text(item.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if isCurrent {
                    Image(systemName: model.playing ? "speaker.wave.2.fill" : "speaker.fill").foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isCurrent ? Text("Now Playing") : Text(verbatim: ""))
        .accessibilityHint(Text("Plays this song"))
        .accessibilityAddTraits(.isButton)
    }
}

/// A downloaded episode: title, channel and time left; a tap plays it from where it was left, a swipe deletes it.
private struct EpisodeRow: View {
    @ObservedObject var model: OfflinePlayerModel
    let item: Item
    let isCurrent: Bool
    @ScaledMetric(relativeTo: .body) private var thumb: CGFloat = 44

    var body: some View {
        Button { model.playEpisode(item) } label: {
            HStack(spacing: 12) {
                Artwork(url: nil, seed: item.artist, title: item.artist)
                    .frame(width: thumb, height: thumb)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.body).foregroundStyle(isCurrent ? Color.accentColor : Color.primary).lineLimit(2)
                    Text(verbatim: item.artist.isEmpty ? OfflinePlayerModel.episodeNote(item)
                                                       : "\(item.artist) · \(OfflinePlayerModel.episodeNote(item))")
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if isCurrent {
                    Image(systemName: model.playing ? "speaker.wave.2.fill" : "speaker.fill").foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions {
            Button(role: .destructive) { model.remove(episode: item) } label: { Label { Text("Delete from iPhone") } icon: { Image(systemName: "trash") } }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(isCurrent ? Text("Now Playing") : Text(verbatim: ""))
        .accessibilityHint(Text("Plays this episode"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: Text("Delete from iPhone")) { model.remove(episode: item) }
    }
}

/// The cached cover, or a tile drawn from the song (a colour from its id, the title's first letter).
private struct Artwork: View {
    let url: URL?
    let seed: String
    let title: String

    private static let images = NSCache<NSURL, UIImage>()

    private var image: UIImage? {
        guard let url else { return nil }
        if let hit = Self.images.object(forKey: url as NSURL) { return hit }
        guard let img = UIImage(contentsOfFile: url.path) else { return nil }
        Self.images.setObject(img, forKey: url as NSURL)
        return img
    }

    var body: some View {
        GeometryReader { geo in
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ZStack {
                        LinearGradient(colors: [Self.color(seed, 0.55), Self.color(seed, 0.35)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        if let letter = title.trimmingCharacters(in: .whitespaces).first {
                            Text(String(letter).uppercased())
                                .font(.system(size: geo.size.width * 0.42, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.9))
                        } else {
                            Image(systemName: "music.note").font(.system(size: geo.size.width * 0.4)).foregroundStyle(.white.opacity(0.9))
                        }
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipShape(RoundedRectangle(cornerRadius: max(4, geo.size.width * 0.08), style: .continuous))
        }
        .accessibilityHidden(true)
    }

    /// A stable hue per song (FNV-1a of its id), never random between launches.
    static func color(_ seed: String, _ brightness: Double) -> Color {
        var h: UInt32 = 2_166_136_261
        for b in seed.utf8 { h = (h ^ UInt32(b)) &* 16_777_619 }
        return Color(hue: Double(h % 360) / 360, saturation: 0.5, brightness: brightness + 0.25)
    }
}
