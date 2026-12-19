# Configuration

Melarka reads environment variables and an optional YAML file, `config.yaml`. Environment
variables are for the few things that differ per machine (paths, the first admin, keys);
`config.yaml` holds everything else.

[`deploy/config.example.yaml`](../deploy/config.example.yaml) lists every key at its default, so
using it unchanged is the same as having no file except for the two libraries it creates. Delete
any line you don't change: a key you leave out keeps its default.

After changing either, restart: `docker compose up -d` picks up a changed `docker-compose.yml`
or `.env`, and `docker compose restart melarka` a changed `config.yaml`.

## Environment variables

| Variable | Default | Purpose |
|---|---|---|
| `LARK_DATA_DIR` | `/data` | database (`lark.db`), transcode and yt-dlp caches, the updated yt-dlp, and by default channels and previews |
| `LARK_LISTEN` | `:4600` | HTTP listen address |
| `LARK_CONFIG` | `<data dir>/config.yaml` | path of the config file (the file is optional) |
| `LARK_ADMIN_USER` | none (`admin` in the compose example) | the first admin's username, used only while no admin exists |
| `LARK_ADMIN_PASSWORD` | none | the first admin's password, used only while no admin exists |
| `LARK_LANGUAGE` | none | overrides `language` from `config.yaml` |
| `LARK_LASTFM_API_KEY` | none | turns on Last.fm tagging and Last.fm's similar tracks (see [Tags](#tags)) |
| `LARK_OFFLINE_CACHE` | none | `on` or `off`; overrides `offline_cache` from `config.yaml` (see [Offline cache](#offline-cache)) |
| `LARK_UPDATE_CHECK` | `on` | `off` stops the daily request to `api.github.com` for Melarka's latest release, which lets Admin → System say when a newer version exists. Nothing about the install is sent (see the README, "Privacy") |
| `LARK_USAGE_PING` | `on` | `off` turns the anonymous weekly install count off for good: nothing is sent, the install id is deleted and Admin → System cannot turn it on (see the README, "Privacy") |
| `LARK_VIDEO_SOURCES` | `youtube` | the video sources searched and downloaded from: `youtube`, `bilibili`, both (`youtube,bilibili`) or `none`. YouTube is blocked in mainland China; a server there sets `bilibili`. This is only the default: once an admin saves a choice in Admin → System, that choice wins |
| `LARK_WEB_DIR` | none | serve the web app from this directory instead of the embedded copy (development) |
| `LARK_YOUTUBE_FEED_URL` | `https://www.youtube.com/feeds/videos.xml` | where channel feeds are read (tests point it at a local server) |
| `LARK_YOUTUBE_THUMB_URL` | `https://i.ytimg.com/vi` | where the video thumbnail proxy reads YouTube thumbnails, as `<url>/<video id>/mqdefault.jpg` (tests point it at a local server) |
| `LARK_YOUTUBE_COVER_URL` | `https://i.ytimg.com/vi` | the base of the video cover links given to pages, as `<url>/<video id>/hqdefault.jpg` (tests point it at a local server) |
| `TZ` | UTC | the container's time zone, in `Area/City` form, such as `America/New_York`; used for `recommendations.refresh_at` |

With Docker, put `LARK_ADMIN_PASSWORD` (and any key) in `.env`, which the compose file loads with
`env_file`. The image already sets `LARK_DATA_DIR=/data` and `LARK_LISTEN=:4600`.

## `config.yaml` keys

| Key | Default | Meaning |
|---|---|---|
| `language` | `en` | UI language for users who haven't picked one: `en`, `zh-Hans`, `zh-Hant` or `sv` |
| `music_root` | `/music` | libraries added in the admin console must live under this directory |
| `offline_cache` | `true` | lets the web app keep songs on phones for offline play; `false` removes it from every phone (see [Offline cache](#offline-cache)) |
| `libraries` | none | libraries created on the very first start, when the database has none |
| `libraries[].name` | | display name |
| `libraries[].path` | | directory inside the container (`music_root` isn't enforced here) |
| `libraries[].download_target` | `false` | YouTube downloads are saved here; mark exactly one library |
| `ffmpeg_path` | `ffmpeg` | ffmpeg binary, looked up on `PATH` unless absolute |
| `ffprobe_path` | `ffprobe` | ffprobe binary (tags, durations, embedded lyrics) |
| `ytdlp_path` | `yt-dlp` | yt-dlp binary; an updated copy in `<data dir>/bin/yt-dlp` takes precedence |
| `ytdlp_cookies` | `<data dir>/youtube-cookies.txt` | a `cookies.txt` (Netscape format) of a signed-in YouTube session; used when the file exists. See "YouTube says to sign in" below |
| `ytdlp_update_interval` | `24h` | how often Melarka updates yt-dlp by itself, after the update at start (at least `1h`; `0s` = only at start and by the button in Admin → System). Admin → System shows the last result. With it on, three out-of-date-looking YouTube failures in a row also start an update at once (at most one an hour) |
| `transcode` | | transcoding settings |
| `transcode.cache_max_bytes` | `21474836480` (20 GiB) | cap on the transcode cache |
| `transcode.max_concurrent` | `2` | ffmpeg processes at once |
| `transcode.nice` | `true` | run ffmpeg at low CPU priority |
| `lyrics` | | lyrics settings |
| `lyrics.providers` | `[embedded, lrclib, netease, qq, kugou]` | lyrics sources in ranking order; remove one to switch it off |
| `lyrics.prefetch_interval` | `3s` | background lookup pace, one song per interval; `0s` turns it off |
| `artwork` | | cover settings |
| `artwork.providers` | `[embedded, folder, itunes, netease, qq]` | cover sources in order; remove one to switch it off |
| `artwork.prefetch_interval` | `3s` | background cover lookups, one song per interval; `0s` turns it off |
| `loudness` | | background loudness measurement (see [Loudness](#loudness)) |
| `loudness.enabled` | `true` | measure each song's loudness and true peak in the background |
| `loudness.gap` | `2s` | pause between songs; `0s` measures back to back |
| `loudness.retry_failed_after` | `720h` | a song that failed to decode is tried again after this (at least `1h`) |
| `tagging` | | tagging settings |
| `tagging.folder_rules` | 18 rules (see the example) | folder-name rules; writing this key replaces the whole list |
| `tagging.folder_rules[].match` | | texts matched case-insensitively against a song's folder path |
| `tagging.folder_rules[].tags` | | vocabulary tags given to matching songs |
| `tagging.lastfm_min_count` | `10` | minimum Last.fm tag count for a tag to be kept |
| `downloads` | | YouTube downloads (see [YouTube downloads](#youtube-downloads)) |
| `downloads.min_free_gb` | `10` | free disk (GB) the download-target library must keep; below it new downloads are refused and queued ones fail; `0` = no check |
| `recommendations` | | "For you" settings (see [For you](#for-you)) |
| `recommendations.enabled` | `true` | `false` switches the nightly refresh and the Home section off |
| `recommendations.refresh_at` | `"02:30"` | time of day (`HH:MM`) the nightly refresh starts, in the container's local time: UTC unless `TZ` is set |
| `channels` | | following YouTube channels, previews and Video (see [Channels](#channels)) |
| `channels.enabled` | `true` | `false` switches Channels, previews and Video off, with their workers |
| `channels.root` | `""` (`<data dir>/channels`) | where episode files are stored (`<channel id>/<video id>.m4a`, `.v.mp4`, `.jpg`) |
| `channels.poll_interval` | `2h` | how often each followed channel's public feed is read (at least `15m`) |
| `channels.keep_days` | `10` | days an episode is kept after it was published (`1`–`3650`); each user can set their own per channel, the longest wins |
| `channels.initial_backfill` | `3` | newest episodes fetched when someone follows a channel (`0`–`15`) |
| `channels.max_gb` | `200` | cap on all episode files; over it the oldest episodes nobody kept are deleted first |
| `channels.preview_root` | `""` (`<data dir>/previews`) | where temporary previews and video thumbnails are stored |
| `channels.preview_ttl` | `24h` | a preview is deleted this long after it was last played (at least `1h`) |
| `channels.preview_max_gb` | `10` | cap on all previews; the least recently played are deleted first |

Durations need a unit: write `0s`, not `0`. Melarka refuses to start on an unknown language, an
unknown lyrics or cover provider, an unknown folder-rule tag, or an out-of-range value, and says
which key is wrong in its log (`docker compose logs melarka`).

The compose example mounts `./channels` and `./previews` at the default locations,
`/data/channels` and `/data/previews`. To keep episodes on a bigger disk, change the host side of
that mount; you don't need to change `channels.root`.

## Languages

The server default is `language` in `config.yaml`, or `LARK_LANGUAGE` if set. Each user can pick
their own in **Me → Language**, or "Server default" to follow the server. The choice is stored on
the server, so it follows the user to every device.

## YouTube downloads

Search in Melarka and, below your library's results, **Search YouTube** lists videos and
playlists. You can also paste a YouTube link (a song or a playlist) into Search. A link to a song
inside a playlist asks whether you want the song or the whole list. **Me → Download queue** shows
your download jobs.

- Downloads are saved as m4a into the library marked `libraries[].download_target`
  (`/music/youtube` in the example).
- Each downloaded song is added to the favorites of whoever asked for it.
- Downloads stop when the disk is nearly full: with less than `downloads.min_free_gb` (10 GB)
  free on the download target, a new download is refused and a queued one fails with "not enough
  disk space". Retry it once there is room.
- Downloading a whole playlist (up to 200 entries) creates a Melarka playlist in YouTube's order.
  Downloading it again adds what is new, keeps songs you added by hand, and fetches nothing twice.
- YouTube often breaks old yt-dlp versions, so Melarka updates its own copy of yt-dlp in the
  background at every start. An admin can also update it from **Admin → System**.

### YouTube says to sign in

Sometimes YouTube answers a server with "Sign in to confirm you're not a bot" (a search or a
download fails, and downloads pause for a while: 5, 10, 20 minutes). Updating yt-dlp does not help;
a signed-in session does. Export your YouTube cookies from a browser that is signed in (a
`cookies.txt` in Netscape format, for example with yt-dlp's `--cookies-from-browser chrome
--cookies youtube-cookies.txt`), put the file at `<data dir>/youtube-cookies.txt` (or point
`ytdlp_cookies` at it) and keep it private (`chmod 600`). Melarka picks it up on the next call, no
restart. Use an account you can afford to lose: Google may flag a server using a session.
Each yt-dlp run gets its own copy of the file, since yt-dlp rewrites the one it is given.

While YouTube is pushing back, Melarka stops asking: the first bot check opens one server-wide
pause (5 minutes, then 10, then 20 while it goes on), during which every YouTube call (search,
download, preview, recommendations, channel polling) fails at once with "YouTube is refusing this
server right now" (`youtube_blocked`) without running yt-dlp. Queued YouTube downloads wait instead
of failing, Bilibili and everything else carry on, and after the pause one run is let through to
test the water. Background work also keeps a few seconds between its YouTube runs.

## For you

Home shows **For you** (为你推荐): about 30 YouTube songs picked for each user from up to ten
seeds, the songs they like most. A favorite counts, and so does listening over the last 90 days:
songs played to the end again and again count most, recent plays more than old ones, and songs
skipped in the first 30 seconds count against. The five best-liked songs are always seeds; the
other five are drawn from the rest by how much they are liked, a new draw each day, so the whole
collection takes its turn. At most two seeds share an artist. For each seed Melarka reads its
YouTube Mix and, when `LARK_LASTFM_API_KEY` is set, Last.fm's similar tracks. A song suggested by
more seeds, and by better-liked ones, ranks higher.

- Never suggested: songs already downloaded or in the library, songs you marked **Not
  interested**, anything under 1 or over 10 minutes, live streams, and compilations.
- **Your answers shape the list.** A channel whose picks you dismiss again and again (within the last 180
  days) is suggested less; a channel you have downloaded from is suggested more. The list holds at most
  three picks from one channel (unless you download from it), and no single seed song takes more than its
  share. Dismissals made before this was added don't remember their channel and have no effect on it.
- **别再根据这首歌推荐** (under a pick's reason) stops that song from seeding your recommendations for
  good, even after it leaves your favorites, and removes the picks it caused. The song stays in your
  library and shuffle, unlike 不喜欢. There is no list of muted songs to undo it yet.
- The list refreshes nightly at `recommendations.refresh_at`, one user at a time, and on demand
  with **Refresh**. A list older than 12 hours is also rebuilt in the background when its owner opens
  Melarka (once per page load); the old list stays on screen meanwhile, and a running refresh swaps in
  a partial list after the first two songs it has read, so new picks show up within a minute or so.
- The work is gentle: yt-dlp runs niced, yields to people's searches, and searches at most 20
  seed songs per user per day. Failures wait and are not retried in a loop.

## Channels

The **Channels** tab follows YouTube channels without a YouTube account. Find one by searching, by
pasting a channel, handle or video link, or with **Follow channel** on any YouTube video row.
Episodes are kept apart from the music library: they are never in shuffle, radio, tags, lyrics or
recommendations.

- Every `channels.poll_interval` Melarka reads each followed channel's public feed. Episodes
  published after you followed are downloaded; when you follow, the newest
  `channels.initial_backfill` are fetched right away. A failing feed is retried later and later
  (up to once a day) without stopping the others.
- Per channel you choose: audio only (default) or audio and video (up to 720p), how many days to
  keep episodes, pause, and whether Shorts and finished live streams count. Members-only, private
  and age-restricted videos are skipped.
- An episode is deleted `keep_days` after it was published (the longest of its followers), unless
  someone tapped **Keep** or played it in the last two days. Over `channels.max_gb`, the oldest
  unkept episodes go first. Episodes of a channel nobody follows any more go at the next hourly
  sweep, except kept ones.
- Episodes play in their own queue and resume where you left off on any device, at 1× to 2×.
- In the [iPhone app](iphone.md#downloaded-episodes), **Download to iPhone** keeps an episode's audio on the
  phone for listening with no network. Nothing to configure on the server.
- **For you** on the Channels tab (推荐) lists channels that the YouTube Mixes of your channels' newest episodes
  lead to most often. It refreshes nightly and on **Refresh** (at most 50 Mix reads per day for
  manual refreshes).

### Previews

**Preview** (▶ 试听) plays any YouTube video in For you, Suggestions or a channel page before you
keep it. Melarka downloads it to `channels.preview_root` and starts playing while it downloads.
**Keep in my music** moves the file into the music library (as a download that becomes your
favorite), and **Keep in Channels** into Channels, with no second download.

- When YouTube pushes back (a bot check, a timeout), nothing is marked failed and Melarka asks you
  to try again.
- Previews start only with at least 2 GiB free on the preview disk; at most 20 per user and 2
  downloading at once.
- Previews are deleted `channels.preview_ttl` after they were last played, and the least recently
  played go first over `channels.preview_max_gb`.

### Video (视频)

**Video** watches YouTube through Melarka, for every signed-in user, while Channels are on. The
phone never contacts YouTube directly: search, related videos, thumbnails and the video itself all
come from your server.

- **Search** lists videos; **related** is the video's YouTube Mix (up to 25), cached for a day.
- **Thumbnails are proxied** from `LARK_YOUTUBE_THUMB_URL` and kept in
  `<channels.preview_root>/thumbs` for 7 days.
- **Playing** is a preview: 360p starts at once while it downloads, and **HD** fetches the up to
  720p version and switches over when it is complete.
- **History** is your own: the videos you opened and the searches you made, for 90 days. Clearing
  it also clears your video suggestions.

## Lyrics

When a song has no stored lyrics, Melarka asks the `lyrics.providers` in order and keeps the best
answer (synced lyrics beat plain text, then the version whose duration is closest to the song's,
then provider order):

- `embedded`: lyrics inside the file, or a `.lrc` file with the same name next to it. A `.lrc`
  next to the file always wins.
- `lrclib`: [LRCLIB](https://lrclib.net), an open lyrics API.
- `netease`, `qq`, `kugou`: NetEase Cloud Music, QQ Music and Kugou, which cover Chinese songs
  best. These are **unofficial APIs**: they may break, or change their terms, at any time. Remove
  them from `lyrics.providers` to switch them off.

A lookup takes at most 6 seconds. When no provider has a song, Melarka asks again after 7 days.
Songs tagged `instrumental` are skipped. In the background Melarka looks up one song every
`lyrics.prefetch_interval`, kept and favorite songs first.

**Fixing lyrics.** Everyone can fix lyrics that run early or late, for everyone: in the lyrics
view, **−0.5s / +0.5s** shift them, or long-press a line (right-click on a computer) while it is
being sung (**Hold to align to this line**). **Wrong lyrics** drops the shown lyrics and shows the
next best version (with **Undo** for 10 seconds). Admins can pick a different match, search with
their own title and artist, use a looser **Broad search**, restore rejected lyrics, or mark a
song as having no lyrics.

Titles of YouTube downloads are cleaned before searching (wrappers such as 《…》插曲, words such
as MV or 歌词, a trailing translation). For songs Melarka still cannot find, the
[lyrics agent skill](agent-skills.md) can help.

## Covers

Melarka shows the picture embedded in the file (YouTube downloads embed their thumbnail), else
`cover.*`, `folder.*` or `front.*` (jpg or png) in the song's folder. Then come the online
sources: `itunes` (Apple's iTunes Search API), `netease` and `qq` (unofficial, like their lyrics
APIs). Covers are cached as 300 px and 1000 px JPEGs in `<data dir>/cache/artwork`; deleting that
directory only costs a re-extract. Music files and folders are never written.

## Loudness

Melarka measures each song's integrated loudness (EBU R128, in LUFS) and true peak with ffmpeg's
`ebur128` filter, one song at a time in the background: new songs first, newest first, so a fresh
scan or download is measured within minutes. The ffmpeg process runs at low priority when
`transcode.nice` is on, and the worker does not start a song while songs are being prepared for
playback (a measurement already running finishes at low priority). It decodes every file once, so
a library of N tracks takes roughly N × (decode time + `loudness.gap`) to finish; after that only
new and changed files are measured. A changed file is measured again. A song that fails to decode
is tried again after `loudness.retry_failed_after`. A file that cannot be read (an unmounted disk),
a missing ffmpeg or a measurement that takes too long (twice the song's length, at least a minute,
at most 30 minutes) records nothing: that song is passed over for an hour, and after a few such
failures in a row the worker pauses for 10 minutes. A song that times out three times is treated
as failing to decode. `loudness.gap` and
`loudness.retry_failed_after` are only checked when `loudness.enabled` is on. Music files are only
read, never written.

## Tags

Tags come from a fixed vocabulary of about 60 genres, moods, scenes, eras and languages. Browse
them in **Library → Tags** or on Home, and shuffle a tag. Four sources fill them in:

- **Folder rules** (`tagging.folder_rules`): for example a folder called `Piano` or `钢琴` tags its
  songs `piano`, and only a folder called `Instrumental` or `纯音乐` tags them `instrumental`
  (which skips lyrics lookups; Last.fm's `instrumental` does not, since it often describes the
  singer rather than the song). Rules apply at every scan, and to existing songs at startup.
- **Last.fm**: set `LARK_LASTFM_API_KEY` to a free key from
  <https://www.last.fm/api/account/create>. Melarka then reads each song's Last.fm tags (at most 4
  requests a second) and keeps those that map into the vocabulary with a count of at least
  `tagging.lastfm_min_count`.
- **The [tagging agent skill](agent-skills.md)**, on your own AI subscription. Melarka itself
  calls no paid AI service and never analyses audio. For a song downloaded from YouTube the agent
  also sees the video as uploaded: its title, channel, the uploader's tags, YouTube's categories and
  the start of its description. Melarka keeps those when the song downloads, and reads them in the
  background (one every 15 seconds, at low priority) for songs downloaded before; a song whose
  details arrive later goes back to the agent for another look.
- **Search keywords**: besides tags, the agent can give a song free-form keywords (the film or
  drama it is from, the original singer, another name). Search finds songs by them; the Tags tab
  never shows them.
- **By hand**: admins edit a song's tags from its ⋯ menu or from Now Playing. Manual edits win
  over every other source.

## Offline cache

**Me → Offline cache** in the web app keeps your favorites (and songs you finish) on the phone at
`high` quality under a size limit you pick. A web page can't tell Wi-Fi from mobile data, so
automatic caching runs only after you tap **Cache favorites now** or with **Allow mobile data**
on. On an iPhone, use the home-screen app: iOS clears an ordinary website's storage after a while
without use. (The [iPhone app](iphone.md) has its own native cache.)

**The kill switch.** The offline cache runs in a service worker on each phone, and a service
worker stays installed even when the server stops shipping it. To turn the feature off
everywhere, set `offline_cache: false` (or `LARK_OFFLINE_CACHE=off`) and restart Melarka. On each
phone's next visit, the worker removes itself and deletes the cached songs without interrupting
playback, and the app hides the setting. Set it back to `true` to turn the feature on again.
