# The Melarka iPhone app

The iPhone app shows the same web app you use in a browser, full screen, but plays audio with a
native engine. That gives it what a web page on iOS can't do reliably:

- background playback that keeps going with the screen locked, with lock-screen, headphone and
  car controls (shuffle and repeat too, on car head units that show them);
- gapless transitions and a few tracks downloaded ahead;
- an offline cache of your favorites, synced on Wi-Fi, with a size limit you choose;
- Shortcuts actions, **Shuffle Favorites** and **Resume** (随机播放收藏 and 继续播放 on a Chinese phone), so
  music can start by itself when the phone connects to the car's Bluetooth;
- the current lyric line on the lock screen and car display;
- volume normalization and a sleep timer (with its fade) that keep working with the screen locked.

It needs iOS 17 or later and a Melarka server reachable over **HTTPS**. The app accepts plain
`http://` only for `localhost` and `*.local` addresses, for development.

The app is not in the App Store. You install it yourself, signed with your own Apple ID; a free
Apple ID is enough. There are two ways:

- **With a Mac** (the easiest, if you have one): Xcode builds Melarka, puts it on the phone over a
  cable or Wi-Fi, and keeps it signed by itself. Nothing extra on the phone.
- **With SideStore**, an app on the phone that signs other apps. It needs a computer only for its
  setup, but it also needs a VPN app on the phone and is more fragile.

## Install with a Mac

You need a Mac with a recent macOS, an iPhone with iOS 17 or later, and a free Apple ID. Once:

1. Install **Xcode** from the Mac App Store and open it once, so it installs its components.
2. In Xcode, open **Settings → Accounts**, tap **+** and sign in with your Apple ID.
3. Install [Homebrew](https://brew.sh) if you don't have it, then run `brew install xcodegen` in
   Terminal.
4. Connect the iPhone to the Mac with a cable, unlock it and tap **Trust**. Then, on the phone,
   turn on **Settings → Privacy & Security → Developer Mode**; the phone restarts. The switch only
   appears after the phone has been connected to a Mac with Xcode.
5. In Terminal:

   ```sh
   git clone https://github.com/aaronsuns/melarka.git ~/melarka
   cd ~/melarka
   xcrun devicectl list devices      # your iPhone, and its Identifier
   mkdir -p ~/.config/melarka
   echo 'MELARKA_DEVICE=<the Identifier from the list>' > ~/.config/melarka/resign.env
   ios/scripts/resign.sh install     # builds and installs Melarka now, then keeps it signed
   ```

   The first build takes a few minutes. `ios/scripts/resign.sh status` shows when the installed
   app expires.
6. On the phone, open **Settings → General → VPN & Device Management**, tap your Apple ID under
   *Developer App* and trust it. Then open Melarka and connect it to your server (below).

**After that it looks after itself.** A free Apple ID signs an app for 7 days. `resign.sh`
checks every 15 minutes; in the last 4 days it builds the newest Melarka release, signs it again
and installs it over the app, by cable or over Wi-Fi. Your server address and sign-in stay. A new
Melarka release is installed the same way, within 15 minutes of being published.

- The Mac has to be **unlocked** now and then, with the phone on the same Wi-Fi or plugged in:
  while the Mac's screen is locked, macOS keeps the Apple ID away from Xcode. Once in each 4-day
  window is enough; the phone itself may stay locked.
- When it needs you, it shows a Mac notification: Xcode signed out of the Apple ID (sign in again
  in **Xcode → Settings → Accounts**), a build failed, or the app expires within 36 hours while the
  Mac stayed locked or the phone out of reach. For a message on the phone as well, set `NOTIFY_CMD`
  in `resign.env` to a command that sends one: it gets the subject as its last argument and the
  details on standard input.
- Logs are in `~/Library/Logs/melarka-resign/`; `ios/scripts/resign.sh uninstall` stops it.
- With several devices, each kind of problem is reported once a day for all of them, not once per device.
- A second device (an iPad, say): put its identifier in `~/.config/melarka/resign-ipad.env` and run
  `MELARKA_INSTANCE=ipad ios/scripts/resign.sh install`. It gets its own job, state and logs
  (`...resign-ipad`); use the same `MELARKA_INSTANCE=ipad` with `status` and `uninstall`.
  Devices signed by the same Apple ID build one after another (they share one signing profile), and a
  profile made by the run just before is reused instead of being made again.
  Other settings are listed at the top of the script.
- A free Apple ID can have at most three self-signed apps on a phone at a time.

## Or: install with SideStore

Each release also publishes an unsigned IPA and a source file for
[SideStore](https://sidestore.io), which signs the app on your phone with your own Apple ID.

### 1. Install SideStore (once per phone)

SideStore's own guide, <https://docs.sidestore.io>, is the reference and is kept current; in
short:

1. On the iPhone, install **LocalDevVPN** from the App Store.
2. On a computer (macOS, Windows or Linux), download **iloader** from SideStore's site.
3. Connect the iPhone by USB and tap **Trust** on the phone if asked.
4. In iloader, sign in with your Apple ID, select your phone, and choose
   **Install SideStore (Stable)**.
5. On the iPhone, open **Settings → General → VPN & Device Management**, tap your Apple ID under
   *Developer App*, and trust it.
6. On iOS 16 or later, turn on **Settings → Privacy & Security → Developer Mode** (the phone
   restarts).
7. Open **LocalDevVPN** and tap **Connect**, then open **SideStore** and sign in with the same
   Apple ID.

### 2. Add the Melarka source

1. In SideStore, open the **Sources** tab and tap **+**.
2. Enter `https://aaronsuns.github.io/melarka/source.json` and add it.
3. Open the Melarka source and install **Melarka**. Keep LocalDevVPN connected while SideStore
   installs or refreshes apps.

## Connect to your server

1. Open Melarka. On first launch it asks for your server address, for example
   `https://music.example.com`.
2. Tap connect. The app checks that the address answers `GET /api/v1/info`.
3. Sign in with your Melarka username and password, exactly as in the browser.

To switch servers later, open **Me → iPhone app settings** in the app and change the server
there; it signs you out of the old one.

## Native settings

**Me → iPhone app settings** opens the app's own settings:

- **Server**: the address in use, and changing it.
- **Offline cache**: how much is used, the size limit, **sync favorites now**, and clearing it.
  Favorites are cached automatically on Wi-Fi.
- **Downloaded episodes**: how much they use, their own size limit (2 GB by default), and deleting
  the ones you have played. See [Downloaded episodes](#downloaded-episodes).
- **Stay Offline**: for a flight. The app stops trying to reach the server (even on airplane Wi-Fi
  without internet) and plays from the offline cache until you turn it off. Also in the offline
  player and on the "can't connect" screen.
- **Car autoplay**: a step-by-step guide to starting playback when the car connects, and a test
  button.
- **About**: the app version.

### Downloaded episodes

For a flight, put channel episodes on the phone: tap **Download to iPhone** (下载到手机) on an episode, or the
phone icon on its row in a channel list. It is offered once the episode's audio is on the server. The
download continues in the background, even if you close the app; a ring shows its progress, a ✓ when it is
on the phone.

A downloaded episode plays from the phone, online or not, and starts where you left off. Where you stop
listening offline is sent to the server when the network is back, so the browser and other devices
continue from there. With no network, the offline player (**Stay Offline**, or the "can't connect" screen)
lists them under **Downloaded Episodes**: tap one to play it, swipe it to delete it.

Episodes have their own space, separate from the favorites cache, so neither ever pushes out the other.
When the limit is reached, a new download is refused with a message instead of deleting anything: raise
the limit or delete played episodes in the app settings. The copy on the phone stays even after the
server deletes the episode (`keep_days`).

### CarPlay

Melarka does not support CarPlay today: it does not appear on the CarPlay screen. What works in a car is
Bluetooth: playback controls and the current lyric line on the head unit, and starting playback when
the car connects (below).

### Starting playback in the car

Most cars send a "play" command when Bluetooth connects, and iOS passes it to the app that played
last. Melarka then resumes its last queue from the cache, or shuffles your favorites when the
queue is empty. For a sure start, add an automation in the **Shortcuts** app: **Automation → + →
Bluetooth**, pick your car, **Is Connected**, **Run Immediately**, and add Melarka's **Shuffle Favorites**
or **Resume** action (**随机播放收藏** or **继续播放** on a Chinese phone).

## Language

The app's own screens (the first-launch server screen, the native settings, the car guide, the
"can't connect" screen, alerts, and the Shortcuts actions and Siri phrases) follow the phone's language:
Chinese when the phone is set to Chinese (Simplified, or Traditional, which shows the Simplified text), and
English for every other language. There is no language setting in the app; change the phone's language in
**Settings → General → Language & Region**, or for Melarka alone in **Settings → Apps → Melarka → Language**.

The music pages inside the app are the web app, which keeps its own language: the server's default
(`LARK_LANGUAGE`) or the one chosen in **Me → Settings**.

## Updates and the 7-day refresh with SideStore

Apps signed with a free Apple ID expire after 7 days. SideStore refreshes them in the background
while LocalDevVPN is connected; you can also refresh by hand in **My Apps**. If Melarka stops
opening, open SideStore with LocalDevVPN connected and refresh it.

When a new Melarka release is published, SideStore shows an update for it in **My Apps**. The app
and the server are released together, with the same version number.

A free Apple ID can have at most three sideloaded apps active at a time, SideStore included.

## From SideStore to a Mac

If SideStore's refresh stops working, a Mac can take over: follow steps 1 to 5 of
[Install with a Mac](#install-with-a-mac) with the phone that already has Melarka. `resign.sh` reads
the Apple ID's team from the Melarka that SideStore installed, so the new build replaces it in place
and your server and sign-in stay. The Mac must be signed in to the **same Apple ID** you used in
SideStore. Once the Mac keeps Melarka signed, you can delete SideStore, which frees one of the
three app slots.

## Without the app

You don't need the app to use Melarka on an iPhone. Open your Melarka address in Safari and tap
**Share → Add to Home Screen**; it then opens full screen with lock-screen controls and its own
offline cache. Background playback is less reliable than in the app, because iOS can pause web
pages in the background.

**Volume normalization** (Settings) has no audible effect in Safari on an iPhone: iOS Safari
ignores a web page's volume control (`HTMLMediaElement.volume`), so every song plays at its own
level there. It works in desktop browsers and in the iPhone app, which applies each song's level
itself (gapless changes included). Melarka
deliberately does not route playback through Web Audio to work around this: iOS suspends that when
the phone is locked, which would stop the music.

**The sleep timer** (Now Playing → ⋯) in a browser tab is a JavaScript timer, which a browser may
delay while the page is in the background, so it can pause a little late. Its 10-second fade is
not heard in Safari on an iPhone (the same volume limit as above): there it simply pauses. In the
iPhone app the app's own engine runs the timer, fade included, so it keeps time with the phone
locked; an older app that can't shows no timer.

## Troubleshooting

- **"Can't connect" on first launch**: open `https://<your server>/api/v1/info` in Safari on the
  phone. It must load without a certificate warning. Self-signed certificates don't work.
- **The app won't open after a week**: the signature expired; refresh it in SideStore (see above),
  or let a Mac keep it signed (see "Install with a Mac").
- **Install fails in SideStore**: make sure LocalDevVPN is connected, then try again. SideStore's
  documentation covers pairing-file and signing errors.
