# Channel episodes offline on iPhone: design

Status: built 2026-12-05, all four phases. What remains is trying it on a phone in flight mode.

## Why

Before a flight Aaron wants to put some **channel episodes** (podcast-like YouTube episodes, the 频道 tab)
on the iPhone and listen with no network. Today the iPhone app's offline cache only holds **favorite songs**
(`ios/Sources/Cache`); episodes always stream (`PlayerEngine`: "Episodes always stream"). Putting an episode
into the music library as a favorite would make it sync offline, but it would then appear in everyone's
shuffle, radio and recommendations, which the channel design keeps episodes out of on purpose
([configuration.md](../../configuration.md#channels)). So episodes get their own offline copy.

## Goal and non-goals

- A **下载到手机 (Download to phone)** action per episode, in the iPhone app only. The audio is saved on the
  phone and plays with no network, with the same resume position as online.
- Non-goals for this step: the web app in a browser (separate cache, service worker) and the Android app;
  automatic downloading of a channel's new episodes; video offline.

## What the server already gives

`GET /api/v1/episodes/{id}/stream?kind=audio` serves the episode's audio file (`audio/mp4`) with `Range`
support (`http.ServeContent`), so the phone can download it as it is and resume an interrupted download.
**No server change is planned.** The server deletes an episode `keep_days` after it was published
(unless kept or played in the last two days); a copy on the phone is independent of that, which is part of
the value. Position is saved with the existing episode position API.

## Design

### Native storage: `EpisodeCache` (new, beside `CacheStore`)

- Its own folder in **Application Support** (`lark-episodes/<server>/<user>`), not in Caches: iOS may purge Caches
  at any time, and these files were asked for. Excluded from iCloud backup. Its own small index file:
  per episode the id, title, channel, duration, thumbnail file, bytes, state (`downloading` | `ready`),
  downloaded-at, last position, played.
- Its own size cap, default 2 GB (about 60 MB per hour of audio), chosen in the native settings next to the
  favorites cap. The two caches never evict each other. When the cap is reached a download is refused
  with a clear message; nothing is evicted silently.
- Downloads use a background `URLSession` with resume data, so they continue with the app in the
  background and survive a relaunch.

### Bridge

Web to native (new messages in `WebMessage.swift`; the field names are binding for `nativeBridge.ts`):

- `offlineEpisode {id, on}`: download (`on: true`) or remove (`false`) an episode. Native reads the episode's
  metadata from the web's own `Episode` object, sent in the same message as `meta`, like queue items.
- `offlineEpisodes {}`: ask for the state list (also answered on `hello`).

Native to web: `offlineEpisodes {items: [{id, state, pct, bytes}], usedBytes, capBytes}`, pushed on `hello`, on
request and whenever it changes (progress at most twice a second), so the web shows a progress ring, a ✓ and
删除 without polling. `state` is `downloading`, `ready` or `failed`; `usedBytes` counts finished episodes only.
When native does not start a download it sends `offlineEpisodeRefused {id, reason}`, `reason` being `full`,
`noSpace`, `signedOut`, `badID` or `failed`.

On the web, `native/offlineEpisodes.ts` keeps the last list in one store (`useOfflineEpisodes`) and asks for it
when first used. `supported` turns true only once the app has answered, so Android and older iPhone apps,
which never send the list, show no download button.

### Playback

- `PlayerEngine` asks `EpisodeCache.localURL(episodeID:)` before it builds a stream URL for an `episode`
  item, exactly as it does for tracks (`cache.localURL(trackID:)`), and plays the file. The queue, the
  position saving, the speed (1x to 2x), the sleep timer and the lock screen keep working: they do not care
  where the bytes come from.
- Every saved position (15 s, pause, switch, the end) also goes into the index, marked owed until the server
  has taken that position (`markSent`). Owed positions are sent when the network comes back and when the
  cache opens (`AppServices.flushEpisodeProgress`); a failure leaves them owed.
- A download starts from the web's position (`position_s` in its `meta`), so it resumes where the web left it.
- Offline, the car's play resumes a downloaded episode; an episode that is not on the phone gives music, as before.

### The offline player screen

`OfflinePlayerView` ("Stay Offline", also what the app shows when the server cannot be reached) gets a
**下载的节目** section above the favorites: downloaded episodes, newest first, with the channel and the time left
(or 已播完). A tap plays the list from that episode where it was left; a swipe deletes it from the phone. The
now-playing card shows whichever kind last started playing; for an episode its buttons are ⏪15 ▶/⏸ 30⏩ (no
shuffle or repeat). With no cached favorites but downloaded episodes, the 无法连接服务器 screen offers a
**下载的节目** button that opens the offline player.

### Web UI

Only in an app that has sent its list (`useOfflineEpisodes().supported`), and only for an episode whose audio
is on the server: `components/PhoneDownloadButton.tsx`. On each episode row (`EpisodeList`) a round phone
icon that turns into a progress ring (a tap cancels), then a phone with ✓; a refusal is said in the row. On
the episode page, buttons with words: **下载到手机**, the progress with **取消**, then **已下载到手机** with
**从手机删除**. Settings shows "手机上的节目：已用 X，上限 Y" under the iPhone app settings link. All strings in
the four locales.

The cap is chosen in the native settings (**下载的节目**: space, **节目上限** 1/2/5/10 GB, **删除已听完的节目**).

## Phases

1. **Done.** `EpisodeCache` (`Sources/Cache/EpisodeCache.swift`) and its downloader
   (`EpisodeDownloader.swift`: events instead of `async`, so a download the system finished while the app was
   dead is picked up at the next launch), wired per user in `AppServices` with a background `URLSession` and
   the app delegate hook; tests in `EpisodeCacheTests` and `EpisodeWiringTests`. The cap is a setting
   (`lark.episodeCapGB`) with no screen yet.
2. **Done.** Bridge messages both ways (`WebMessage`, `NativeEvent`, handled in `AppServices`; web types in
   `native/bridge.ts`, store in `native/offlineEpisodes.ts`), tests in `WebMessageTests`, `EpisodeWiringTests`
   and `offlineEpisodes.test.tsx`.
3. **Done.** `PlayerEngine.episodeFile` (plays and preloads the file, resumes it offline), the owed positions
   (`EpisodeCache.setPosition/markSent/unsentProgress`), the offline screen's section and episode transport;
   tests in `EpisodeOfflinePlaybackTests` (engine and offline player), `EpisodeCacheTests`, `EpisodeWiringTests`.
4. **Done.** Web buttons and the settings line (`phoneDownload.test.tsx`), the native settings section
   (`EpisodeWiringTests`), translations, docs (`iphone.md`, `configuration.md`) and the changelog.

The iOS unit tests run in CI (`ios` job). What CI cannot show is the real behaviour on a phone: background
downloads, a flight-mode run and the lock screen. Aaron checks those on the device through Xcode (the test
build goes over the installed Melarka, see the iOS notes), once phase 3 is in.

## Open choices (defaults in bold)

- Download only by hand (**yes**) or also "keep the newest N episodes of this channel on the phone" later.
- Episodes listened to to the end: **stay until removed**, with a "remove listened" action in Settings.
- Episode size cap: **2 GB**, chosen in Settings from 1, 2, 5, 10 GB like the favorites cap.
