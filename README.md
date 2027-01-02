**Melarka** (internal code name `lark`) — a self-hosted music server with a web app, an iPhone app and an Android app.

Website: **<https://melarka.zexa.se>** (a short tour, screenshots and the one-command install).

A self-hosted alternative to Spotify, Apple Music and YouTube Music for a family: your own local
music library or songs downloaded from YouTube, native iOS and Android apps, offline play on
flights, car autoplay, synced lyrics downloaded automatically, and an AI agent skill that fixes
messy song names. If you are looking at Navidrome or Subsonic-style servers, see the
[comparison](https://melarka.zexa.se/navidrome-alternative) (Melarka is not Subsonic-compatible).

[![Melarka on AlternativeTo](https://alternativeto.net/static/badges/badge-compact-color.svg)](https://alternativeto.net/software/melarka/about/?utm_source=badge&utm_medium=referral)
[![As seen on Open Source Alternatives](https://www.opensourcealternatives.to/badge-osa.svg)](https://www.opensourcealternatives.to)
<a href="https://www.saashub.com/melarka-zexa-se?utm_source=badge&utm_campaign=badge&utm_content=melarka-zexa-se&badge_variant=color&badge_kind=approved"><img src="https://cdn-b.saashub.com/img/badges/approved-color.png?v=1" alt="Melarka on SaaSHub" width="150"></a>
[![Listed on OpenSourceProjects](https://opensourceprojects.cc/badge/listed-readme.svg)](https://opensourceprojects.cc/products/melarka)

Free, with no ads. If Melarka is useful to you, a ⭐ star on GitHub (top right) helps other families find it.

# Melarka

Melarka is a music server for a household. Point it at the music folders you already have, and
everyone at home gets their own favorites, playlists, recommendations and lyrics on their phone, streamed
from your own machine. Your files stay yours: Melarka never rewrites them or their tags. Titles,
tags, lyrics and choices live in Melarka's own database.

It runs as one Docker container. You use it from any browser, from a phone's home screen, or
from the native iPhone app.

<p align="center">
  <img src="docs/screenshots/demo.gif" width="300" alt="A 30-second tour: the car connects and favorites start, Home, synced lyrics, search the library and YouTube, offline favorites, one account per person. Demo data.">
</p>

## TL;DR: install in one command

On a Linux server with Docker, run:

```bash
curl -fsSL https://raw.githubusercontent.com/aaronsuns/melarka/main/deploy/install.sh | sh
```

That's it. Melarka runs as a Docker Compose service; the installer sets it up in `~/melarka`
(or `/srv/melarka` when run as root), starts it, and prints the address and the admin password.

Already have a music folder? Put its path at the end, and Melarka plays it from there (it only
reads it, never changes it):

```bash
curl -fsSL https://raw.githubusercontent.com/aaronsuns/melarka/main/deploy/install.sh | sh -s -- /path/to/your/music
```

Without a path, your music lives in `~/melarka/music`: copy songs there any time, or download
them from YouTube in the app (those go to `~/melarka/youtube`). Then:

1. Open `http://127.0.0.1:4600` on the server and sign in as `admin`.
2. Add your family under **Admin → Users**.
3. To use it from phones, put [HTTPS in front of it](#reverse-proxy-and-https), then add it to
   the home screen or install [the iPhone app](#the-iphone-app).

Run the same command again whenever you want to upgrade; your settings and data are kept. Run it
with a path to switch to another music folder.
Want to see each step instead? Read the [step-by-step quick start](#quick-start-step-by-step) below.
On a Synology, QNAP or Unraid NAS? See [Installing Melarka on a NAS](docs/nas.md).
Installing with an AI coding agent? Point it at [AGENTS.md](AGENTS.md): the same steps, each
followed by a command that checks it worked.

> The code, the binary, the environment variables (`LARK_*`) and the database still use the
> internal code name `lark`. Everything you see says Melarka.

## Screenshots

A one-minute tour (demo data): on [melarka.zexa.se](https://melarka.zexa.se) (English and 中文) or [YouTube](https://youtu.be/rkZQh5j8_ro).

<!-- SCREENSHOTS -->
<p align="center">
  <img src="docs/screenshots/phone-home.jpg" width="24%" alt="Home: shuffle favorites, shuffle all, continue playing, For you, top tags">
  <img src="docs/screenshots/phone-now-playing.jpg" width="24%" alt="Now Playing with synced lyrics">
  <img src="docs/screenshots/phone-now-playing-cover.jpg" width="24%" alt="Now Playing on the cover">
  <img src="docs/screenshots/phone-favorites.jpg" width="24%" alt="Favorites with one-tap shuffle">
</p>
<p align="center">
  <img src="docs/screenshots/phone-search.jpg" width="24%" alt="Search the library and YouTube, with view counts">
  <img src="docs/screenshots/phone-channels.jpg" width="24%" alt="Followed YouTube channels (频道)">
  <img src="docs/screenshots/phone-tags.jpg" width="24%" alt="Browse by tags">
  <img src="docs/screenshots/phone-settings.jpg" width="24%" alt="Settings">
</p>
<p align="center">
  <img src="docs/screenshots/desktop-home.jpg" width="49%" alt="Home in a desktop browser, with the sidebar">
  <img src="docs/screenshots/desktop-albums.jpg" width="49%" alt="Albums in a desktop browser">
</p>
<p align="center"><sub>On a phone: Home · Now Playing (lyrics, cover) · Favorites · Search · Channels · Tags · Settings.
In a desktop browser: Home and Albums. Demo data: invented songs and channels, generated test tones and covers.</sub></p>
<!-- /SCREENSHOTS -->
<p align="center">
  <img src="docs/screenshots/android-home.png" width="24%" alt="The Android app: Home">
  <img src="docs/screenshots/android-library.png" width="24%" alt="The Android app: Library, with the mini player">
  <img src="docs/screenshots/android-settings.png" width="24%" alt="The Android app's own settings: server and offline cache">
</p>
<p align="center"><sub>The Android app (Home, Library with the mini player, its own settings), on an emulator with the demo data.</sub></p>

## Features

- **Streaming** in three tiers: `lossless` (the original file whenever the player can play it),
  `high` (AAC up to 256 kbps) and `saver` (AAC up to 128 kbps), transcoded on the fly and cached.
- **A web app that installs to the home screen** of a phone and runs full screen, with
  lock-screen controls.
- **An Android app** with the same native playback engine: background play, gapless transitions, an
  offline cache of your favorites, car autoplay over Bluetooth, and launcher shortcuts; a signed APK
  on every release (docs/android.md). Android Auto is not supported today.
- **An iPhone app** with a native playback engine: background play, gapless transitions, an
  offline cache of your favorites, and Shortcuts to start playing when the car connects. CarPlay is not
  supported today.
- **Now Playing** with shuffle and repeat (all or one), a sleep timer that fades out, volume
  normalization that turns loud songs down, and a queue you edit by hand: add to it, drag to
  reorder, swipe to remove.
- **Synced lyrics** from the file itself, a `.lrc` next to it, or online lyrics services.
  Everyone can fix lyrics that run early or late (shift them, or align to the line being sung)
  and report wrong lyrics, which brings up the next best version.
- **Song names fixed without touching files**: admins edit title, artist, album and year as
  overrides, and an optional AI agent skill cleans up messy YouTube names in batches.
- **YouTube**: search, download a song or a whole playlist (up to 200 entries), or paste a link.
  A downloaded playlist becomes a Melarka playlist.
- **Bilibili (哔哩哔哩)**: the same search, download and previews from Bilibili, which works in
  mainland China without a proxy. An admin picks YouTube, Bilibili or both in Admin → System
  (or `LARK_VIDEO_SOURCES`).
- **Previews**: play any YouTube video before you keep it; **Keep** moves it into your music or
  your channels without a second download.
- **Channels (频道)**: follow YouTube channels without an account. New episodes download by
  themselves and play with resume and speed control; they expire after a while unless kept.
- **Video (视频)**: search and watch YouTube videos through your server, with your own history
  and suggestions. The phone never contacts YouTube directly.
- **For you**: every night Melarka suggests YouTube songs you don't have yet, based on what you
  play and favorite most.
- **Tags**: browse and shuffle by genre, mood, scene, era and language. Tags come from folder
  names, Last.fm, an optional AI agent skill, or by hand.
- **Quick account switch**: sign in to each family member's account once on a phone, then switch with
  one tap under 我的 (Me), no password, so a child's songs stay out of a parent's favorites and "For you".
- **Endless play** (when a queue runs out it carries on with songs picked from your favorites and listening), favorites, playlists, **My downloads**, and search that remembers your last
  20 searches.
- **Offline cache** in the web app too: favorites stay on the phone at `high` quality under a
  size limit you pick, so they keep playing in tunnels and dead zones.
- **Pending → kept**: songs added after the first scan start as *pending*. Three plays keep a
  song automatically; a deleted song waits 30 days in the trash before it is gone.
- **Admin console** for users, pending songs, downloads, trash, libraries and yt-dlp updates.
- **Languages**: English, 简体中文, 繁體中文, svenska. Music metadata is never translated.

**In mainland China** (中国大陆): YouTube is blocked. Turn on Bilibili instead
(`LARK_VIDEO_SOURCES=bilibili`, or Admin → System) to search and download without a proxy; the
YouTube-only features (channels, video, For you) still need a proxy on the server. See
[docs/install.md](docs/install.md#in-mainland-china) (中文说明在同一节).

## Quick start (step by step)

This is what [the installer](deploy/install.sh) does, if you'd rather run each step yourself.
You need a Linux host with Docker (Compose v2) and a directory of music files. Make a directory
for Melarka and save this as `docker-compose.yml` in it. It is
[`deploy/docker-compose.example.yml`](deploy/docker-compose.example.yml), so you can also download
that file:

```yaml
# Melarka: save as docker-compose.yml next to config.yaml and .env (see README "Quick start").
# Then: docker compose up -d
services:
  melarka:
    image: ghcr.io/aaronsuns/melarka:${MELARKA_VERSION:-latest}   # pin a release in .env: MELARKA_VERSION=0.2.2
    container_name: melarka
    restart: unless-stopped
    ports:
      - "${MELARKA_BIND:-127.0.0.1}:${MELARKA_PORT:-4600}:4600"   # this server only; HTTPS proxy in front (README "Reverse proxy and HTTPS")
    env_file: .env               # MUSIC_DIR, LARK_ADMIN_PASSWORD (first start only); optional LARK_LANGUAGE, LARK_LASTFM_API_KEY
    environment:
      LARK_ADMIN_USER: admin     # the first admin's username, used only while no admin exists
      # TZ: Area/City            # local time for recommendations.refresh_at; UTC if unset
    volumes:
      - ./data:/data                                   # database, caches, the updated yt-dlp copy
      - ./config.yaml:/data/config.yaml:ro
      - ${MUSIC_DIR:-./music}:/music/main               # your music: MUSIC_DIR in .env, else ./music
      - ./youtube:/music/youtube                       # YouTube downloads
      - ./channels:/data/channels                      # followed channels' episodes (can grow large)
      - ./previews:/data/previews                      # temporary previews and video thumbnails
    logging:
      driver: json-file
      options: { max-size: "10m", max-file: "3" }
```

Then, in the same directory, with your music directory as `MUSIC_DIR`:

```bash
curl -fsSL -o config.yaml https://raw.githubusercontent.com/aaronsuns/melarka/main/deploy/config.example.yaml
printf 'MUSIC_DIR=%s\nLARK_ADMIN_PASSWORD=%s\n' /path/to/your/music "$(openssl rand -base64 18)" > .env && chmod 600 .env
mkdir -p data youtube channels previews && sudo chown 1000:1000 data youtube channels previews
docker compose up -d
curl -fsS http://127.0.0.1:4600/api/v1/info    # JSON that includes "name":"Melarka"
```

Open `http://127.0.0.1:4600` on the server, or set up the
[reverse proxy](#reverse-proxy-and-https) to use Melarka from phones.

`config.yaml` works unchanged: it creates two libraries, `main` (`/music/main`, your music) and
`youtube` (`/music/youtube`, where YouTube downloads go). The container runs as uid `1000`, not
root, so the four directories you created must be owned by uid 1000; otherwise Docker creates
them root-owned and Melarka can't write its database. Your music directory must be readable by
uid 1000, and writable too if you want deleting a song to move its file into `.lark-trash/`
instead of failing.

More detail, including building the image yourself, is in [docs/install.md](docs/install.md).

## First login and admin creation

When the database has no admin, Melarka creates one from `LARK_ADMIN_USER` (`admin` above) and
`LARK_ADMIN_PASSWORD` (from `.env`). Once an admin exists, both are ignored, so changing them
later has no effect. If either is missing on that first start, Melarka refuses to start and says so
in its log.

1. Read the generated password back with `grep LARK_ADMIN_PASSWORD .env`.
2. Sign in as `admin`, then change the password in **Me → Change password**.
3. Add the people in your household under **Admin → Users**. Each gets their own favorites,
   playlists, history and language.

## Configuration

Melarka reads environment variables (`LARK_*`) and an optional `config.yaml`.
[`deploy/config.example.yaml`](deploy/config.example.yaml) lists every key at its default; a key
you leave out keeps its default. Every key and variable is described in
[docs/configuration.md](docs/configuration.md).

The ones you are most likely to change:

- `LARK_LANGUAGE` (or `language`): the default UI language, `en`, `zh-Hans`, `zh-Hant` or `sv`.
- `LARK_LASTFM_API_KEY`: turns on tags from Last.fm and Last.fm's similar tracks in **For you**. Since 1 December 2026
  Last.fm [requires a paid Pro subscription](https://support.last.fm/t/121030) from whoever owns the key; without it
  Melarka says so in Admin → System and in its log, and everything else works as before.
- `LARK_VIDEO_SOURCES`: `youtube` (default), `bilibili`, `youtube,bilibili` or `none`; an admin can
  change it later in Admin → System.
- `TZ` in `docker-compose.yml`: the local time of the nightly refresh (UTC if unset).
- `MELARKA_VERSION`, `MELARKA_BIND` and `MELARKA_PORT` in `.env`: the release to run (`latest`
  if unset), the address to listen on (`127.0.0.1`; `0.0.0.0` lets other computers at home
  reach it over plain HTTP) and the port (`4600`). Run `docker compose up -d` after a change.
- `lyrics.providers` and `artwork.providers`: which online sources to ask.
- `channels.enabled`: `false` turns off Channels, previews and Video.

## Reverse proxy and HTTPS

The quick start listens on `127.0.0.1:4600` only. To reach Melarka from phones (and from the
iPhone app, which requires HTTPS), put an HTTPS reverse proxy in front of it.

With **Caddy**, which gets the certificate by itself:

```caddy
music.example.com {
    reverse_proxy 127.0.0.1:4600 {
        flush_interval -1
    }
}
```

With **nginx**, in `/etc/nginx/conf.d/melarka.conf`:

```nginx
limit_req_zone $binary_remote_addr zone=melarka_login:10m rate=10r/m;

server {
    listen 80;
    server_name music.example.com;
    client_max_body_size 1m;

    location / {
        proxy_pass http://127.0.0.1:4600;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
    location /api/v1/tracks/ {              # audio streams: no buffering, long reads
        proxy_pass http://127.0.0.1:4600;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_buffering off;
        proxy_read_timeout 1h;
    }
    location = /api/v1/auth/login {         # slow down password guessing
        limit_req zone=melarka_login burst=5 nodelay;
        proxy_pass http://127.0.0.1:4600;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

Then get a certificate with `sudo certbot --nginx -d music.example.com`; it adds the HTTPS
listener and the redirect from HTTP. Keep `X-Forwarded-Proto`: the login cookie is marked
`Secure` only when Melarka sees `https` there (Caddy sets it for you).

## Backup, restore and upgrade

**What to back up:**

- `data/lark.db`: everything Melarka knows (users, favorites, playlists, tags, lyrics, history);
- `channels/` and `youtube/`: downloaded episodes and songs;
- `config.yaml`, `docker-compose.yml` and `.env`.

Your own music directory is never changed by Melarka. `data/cache` and `previews/` are
disposable.

**Back up the database safely.** The database runs in WAL mode, so don't copy `lark.db` alone
while Melarka is running. Either make an online backup with the `sqlite3` tool:

```bash
sqlite3 data/lark.db ".backup lark-backup-$(date +%F).db"
```

or stop the container first (`docker compose stop`), copy `data/`, and start it again.

**Restore:**

```bash
docker compose stop
cp lark-backup-YYYY-MM-DD.db data/lark.db
rm -f data/lark.db-wal data/lark.db-shm
sudo chown 1000:1000 data/lark.db
docker compose start
```

**Upgrade:** back up first, then run the [one-line installer](#tldr-install-in-one-command)
again, or in the Melarka directory:

```bash
docker compose pull && docker compose up -d
```

Both fetch the newest release (see the [releases](https://github.com/aaronsuns/melarka/releases)
and [CHANGELOG.md](CHANGELOG.md)); database migrations run automatically at start. To stay on
one release instead, add `MELARKA_VERSION=0.2.2` (or any release) to `.env`.

## The iPhone app

The iPhone app is a native shell around the web app with its own playback engine: reliable
background play, lock-screen and car controls, and an offline cache. It is not in the App Store;
you install it signed with your own Apple ID (a free one is enough), in one of two ways:

- **With a Mac** (easiest): install Xcode and sign in to your Apple ID there, connect the phone once,
  and run `ios/scripts/resign.sh install` from a clone of this repository. It builds the newest
  release, installs it, and re-signs it every week by itself.
- **With [SideStore](https://sidestore.io)** on the phone: install SideStore once (with
  **LocalDevVPN** and **iloader**), add the source
  `https://aaronsuns.github.io/melarka/source.json` and install **Melarka** from it.

Then open Melarka, enter your server URL (for example `https://music.example.com`), and sign in.
Step-by-step instructions for both, and troubleshooting, are in [docs/iphone.md](docs/iphone.md).
Without the app, you can also open your Melarka address in Safari and tap Share →
**Add to Home Screen**.

## The Android app

The Android app is the same idea as the iPhone app: the web app full screen plus a native player
with background play, lock-screen and car controls, an offline cache of your favorites and car
autoplay. It needs Android 8.0 or later and an HTTPS server. Each release has a signed
`Melarka-X.Y.Z.apk`:

1. On the phone, open <https://github.com/aaronsuns/melarka/releases/latest> and download the APK.
2. Open it and allow your browser to install apps when Android asks, then tap **Install**.
3. Open Melarka, enter your server URL (for example `https://music.example.com`), and sign in.

[Obtainium](https://obtainium.imranr.dev) installs new releases for you. The signing fingerprint,
the battery settings that keep music playing, and troubleshooting are in
[docs/android.md](docs/android.md).

## Agent skills

Three optional skills let an AI coding agent (such as Claude Code) do tedious library work
through Melarka's API: tag songs, find missing lyrics, and fix messy song names. Melarka itself
calls no paid AI service. See [docs/agent-skills.md](docs/agent-skills.md).

## Responsible use

Melarka is a tool for listening to your own music collection at home.

- **You are responsible for what you download.** The YouTube features use
  [yt-dlp](https://github.com/yt-dlp/yt-dlp). Follow YouTube's Terms of Service and the copyright
  law where you live, and download only what you are allowed to.
- **Melarka ships no content.** No music, lyrics, covers or videos are included.
- **Some lyrics and cover sources are unofficial.** NetEase, QQ Music and Kugou are unofficial
  APIs that may break or change their terms at any time; remove them from `lyrics.providers` and
  `artwork.providers` to switch them off.
- **The phone never contacts YouTube directly**: searches, thumbnails and videos all come through
  your server, which is the only machine that talks to YouTube.

## More documentation

- [docs/install.md](docs/install.md): installing, building from source, file ownership, using it in mainland China.
- [docs/nas.md](docs/nas.md): installing on a Synology, QNAP or Unraid NAS.
- [docs/configuration.md](docs/configuration.md): every environment variable and `config.yaml` key, and how each feature uses them.
- [docs/iphone.md](docs/iphone.md): the iPhone app.
- [docs/android.md](docs/android.md): the Android app.
- [docs/agent-skills.md](docs/agent-skills.md): the AI agent skills.
- [docs/architecture.md](docs/architecture.md): how the code is organised, and the HTTP API.
- [CONTRIBUTING.md](CONTRIBUTING.md), [SECURITY.md](SECURITY.md), [CHANGELOG.md](CHANGELOG.md).

## Privacy

Melarka has no tracking. The server only reaches out for what you use: YouTube (search, downloads,
channels), Bilibili if an admin turns it on (for its searches the server also asks Bilibili for a visitor id,
as a browser does on its first visit), lyrics providers, and Last.fm if you configure it. The apps talk only to your server.

**The update check (on by default).** About once a day the server also contacts `api.github.com` to ask for
Melarka's latest release, so an admin is told in Admin → System when a newer version exists. It is a plain
public request with a generic `Melarka` User-Agent: no install id, no version, no account, nothing about your
library. GitHub sees your server's IP address like for any download. Only admins see the answer. Set
`LARK_UPDATE_CHECK=off` in `.env` and nothing is ever sent.

**One exception, the anonymous install count (on by default).** About once a week (and once more a day after the first start, when your library has been scanned) the server sends this to
`melarka.zexa.se`, so the project can count how many homes run Melarka and which versions and platforms to
support:

| Field | Example | |
|---|---|---|
| `id` | `3f9c…` (32 hex characters) | random, made by your server; not tied to you, your account or your IP |
| `version` | `0.2.22` | the Melarka version |
| `os`, `arch` | `linux`, `arm64` | |
| `container` | `true` | whether it runs in Docker |
| `users` | `2-5` | a range (1, 2-5, 6-20, 21+), never the exact number |
| `tracks` | `1000-9999` | a range (0, 1-99, 100-999, 1000-9999, 10000+), never the exact number |

Nothing else: no user names, songs, playlists, listening history, searches, file paths or settings. The
apps send nothing; it is one count per server. The website does not store IP addresses; it keeps each id
for 35 days after its last ping, and anyone can see the totals at
[melarka.zexa.se/api/ping/stats](https://melarka.zexa.se/api/ping/stats).

To turn it off (this is separate from the update check above): untick **Admin → System → Send the weekly anonymous count** (this deletes the id), or set
`LARK_USAGE_PING=off` in `.env` before the first start, so nothing is ever sent. Existing installs that
upgrade to 0.2.22 have it switched on as well; the server's log says so at every start while it is on.

## Support

Melarka is free. If it saves your family a subscription and you'd like to say thanks, you can
[buy me a coffee or send Bitcoin](https://zexa.se/support?ref=gh-melarka). Stars, bug reports and ideas help just as much: tell us what is missing in
[Discussions](https://github.com/aaronsuns/melarka/discussions) or open an
[issue](https://github.com/aaronsuns/melarka/issues) (the "Feedback and ideas" link under Settings in the app goes there).

## License

Melarka is free software under the **GNU Affero General Public License v3.0 or later** (see
[`LICENSE`](LICENSE) and [`NOTICE`](NOTICE)). If you run a modified version for others over a
network, the AGPL requires you to offer them its source code.

If you want to use Melarka in a product or service without the AGPL's obligations,
**commercial licenses are available from the author**, Aaron Sun: open an issue, or contact
[@aaronsuns](https://github.com/aaronsuns) on GitHub.

Contributions are accepted under the [Contributor License Agreement](CLA.md); CLA Assistant asks
you to sign it on your first pull request. See [`CONTRIBUTING.md`](CONTRIBUTING.md).
