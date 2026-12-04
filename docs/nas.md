# Installing Melarka on a NAS

Melarka runs as one Docker container, so any NAS that runs Docker can host it. This guide covers
**Synology** (DSM 7.2 with Container Manager), **QNAP** (Container Station) and **Unraid**, and
anything else with SSH and Docker Compose v2.

> The steps for each NAS follow the maker's documented Docker workflow. The author runs Melarka
> on plain Linux and has not tried every model, so if a step is off for your NAS, please
> [open an issue](https://github.com/aaronsuns/melarka/issues) with what you saw.

## Check before you start

1. **A 64-bit CPU**: Intel/AMD (`amd64`) or ARM (`arm64`). Older 32-bit ARM NAS models can't run
   the image.
2. **Docker Compose v2**: over SSH, `docker compose version` prints `Docker Compose version v2…`
   or later. Synology's Container Manager and recent Unraid with the Compose Manager plugin
   have it; if the command is missing, use the NAS's own container app (the sections below).
3. **A volume for Melarka's files.** Melarka keeps its database, caches and YouTube downloads
   next to its install folder, and those can grow to tens of gigabytes. Put the install folder
   on your **data volume** (`/volume1/…`, `/share/…`, `/mnt/user/…`), never on the NAS's small
   system partition.

## Three things that differ from a Linux server

- **The container runs as user id 1000.** The folders Melarka writes to (`data`, `youtube`,
  `channels`, `previews`) must be owned by uid 1000, or it can't create its database. Your NAS
  accounts usually have other ids, so run `chown` once over SSH (shown below). Your music folder
  only needs to be **readable**.
- **Melarka listens on this NAS only by default** (`127.0.0.1`). You will open it from a
  computer or a phone, so add `MELARKA_BIND=0.0.0.0` to `.env` to let your home network reach
  it on port `4600`. Don't forward that port from your router: for use outside the house, put
  HTTPS in front of it (below).
- **Phones need HTTPS** to install the web app to the home screen and for the iPhone app.
  Over your home network `http://<nas-address>:4600` works in a browser.

## The quickest way: SSH and the installer (all NAS brands)

1. Turn on SSH in the NAS's settings and connect: `ssh <your-admin-user>@<nas-address>`.
2. Become root (`sudo -i`) and run the installer with a folder **on your data volume**, and your
   existing music folder as its argument (Melarka only reads it):

   ```bash
   export MELARKA_DIR=/volume1/docker/melarka        # Synology; QNAP /share/Container/melarka; Unraid /mnt/user/appdata/melarka
   curl -fsSL https://raw.githubusercontent.com/aaronsuns/melarka/main/deploy/install.sh | sh -s -- /volume1/music
   ```

   It creates the writable folders for uid 1000, writes `.env` with a new admin password,
   starts Melarka and prints how to sign in.
3. Let your network reach it: add the line below to `$MELARKA_DIR/.env`, then
   `cd $MELARKA_DIR && docker compose up -d`.

   ```
   MELARKA_BIND=0.0.0.0
   ```
4. Open `http://<nas-address>:4600`, sign in as `admin` with the password from `.env`
   (`grep LARK_ADMIN_PASSWORD $MELARKA_DIR/.env`), change it under **Me → Change password**, and
   add your family under **Admin → Users**.

To upgrade later, run the same `curl … | sh` line again (your settings and data are kept).

If the installer says `docker` or `docker compose` isn't found, use the section for your NAS.

## Synology (DSM 7.2 and later)

1. In **Package Center**, install **Container Manager**. In **Control Panel → Terminal & SNMP**,
   turn on SSH.
2. Make the install folder in **File Station**, for example `docker/melarka` (the path is
   `/volume1/docker/melarka`).
3. Over SSH (as above), run the installer from "The quickest way", with
   `MELARKA_DIR=/volume1/docker/melarka`. Docker needs root on DSM, so use `sudo -i` first.
4. To manage it from the DSM interface: **Container Manager → Project → Create**, choose the
   existing `/volume1/docker/melarka` folder, and pick "use existing docker-compose.yml". The
   installer already wrote that file and `.env`.
5. For HTTPS and a name like `music.example.com`: **Control Panel → Login Portal → Advanced →
   Reverse Proxy**, source HTTPS port 443 to destination `localhost` port `4600`. Then follow
   [Reverse proxy and HTTPS](../README.md#reverse-proxy-and-https) for the audio-streaming
   settings.

If Melarka can't write its database on a shared folder that uses Synology permissions (the log
shows a permission error), `chown -R 1000:1000` the four writable folders again over SSH, and
check **File Station → Properties → Permission** on the folder.

## QNAP (QTS or QuTS hero, Container Station)

1. In **App Center**, install **Container Station**. Turn on SSH in **Control Panel →
   Network & File Services → Telnet / SSH**.
2. Over SSH as `admin`, run the installer from "The quickest way" with
   `MELARKA_DIR=/share/Container/melarka` (Container Station's own share) and your music share,
   for example `/share/Multimedia`. If `docker compose` is not found, Container Station's
   **Applications → Create** accepts the contents of
   [docker-compose.example.yml](../deploy/docker-compose.example.yml): download it with
   `config.yaml` and write `.env` as in [Step by step](install.md#step-by-step) first, and
   use absolute paths.
3. Add `MELARKA_BIND=0.0.0.0` to `.env` and recreate the container.

## Unraid

1. Open the **Terminal** (top right of the Unraid web UI). Unraid is already root there.
2. If `docker compose version` prints a version, run the installer from "The quickest way" with
   `MELARKA_DIR=/mnt/user/appdata/melarka` and your music share, for example
   `/mnt/user/Music`. If not, install the **Compose Manager** plugin from Community Apps,
   create the files with the steps in [install.md](install.md#step-by-step) inside
   `/mnt/user/appdata/melarka`, and add that folder as a stack.
3. Unraid shares belong to user `nobody` (99:100) by default, so the `chown 1000:1000` the
   installer does on the writable folders is needed and is done for you. Your music share only
   has to be readable by everyone, which is Unraid's default.
4. Add `MELARKA_BIND=0.0.0.0` to `.env` and recreate the container.

## Storing music on the NAS, using it from your phone

- **Your music stays yours**: Melarka mounts the folder read-only for scanning and never
  rewrites files or tags (a deleted song moves to `.lark-trash/`, which needs write access; read
  [File ownership and permissions](install.md#file-ownership-and-permissions)).
- **YouTube features** (downloads, channels, For you) need the NAS to reach YouTube; in mainland
  China use Bilibili or set a proxy, see [In mainland China](install.md#in-mainland-china).
- Phones on your home Wi-Fi can use the address above right away; away from home, use the
  HTTPS name from the reverse proxy.

Back up `<install folder>/data/lark.db` (it holds accounts, favorites and playlists):
`sqlite3 data/lark.db ".backup lark-backup.db"`, or use the NAS's own folder backup on the
whole install folder.
