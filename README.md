<h1 align="center"><img src="branding/logo-wordmark.png" alt="Resonance" width="600"></h1>

A personal, single-user music & podcast player: a Flutter app (`frontend/`) backed by a
local FastAPI service (`backend/`) that searches sources, resolves audio with yt-dlp,
and keeps everything in a hidden `~/.resonance/` folder.

> Resonance is a personal-use player. You are responsible for ensuring you have the right
> to access the content you play.

## Install

**macOS, Linux, or Git Bash on Windows** — copy this into a terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/Sharejesus/Resonance/main/install.sh | bash
```

**Windows PowerShell** — copy this into PowerShell:

```powershell
irm https://raw.githubusercontent.com/Sharejesus/Resonance/main/install.ps1 | iex
```

What it does on each system:

| System | What happens | What you need first |
|---|---|---|
| Linux (Debian/Ubuntu, x86_64) | Downloads the newest `.deb` from `releases/` and installs it with `apt` (asks for your sudo password) | `curl`, `sudo` |
| macOS | Clones this repo to `~/.resonance-src`, builds the app locally, and copies `Resonance.app` to `/Applications` | Xcode + command line tools, CocoaPods, Flutter 3.50+, Python 3.11+, git |
| Windows (PowerShell or Git Bash) | Clones this repo, builds the installer locally, and installs it for the current user | Git for Windows (includes Git Bash, which the build uses), Flutter 3.50+ with the Visual Studio "Desktop development with C++" workload, Python 3.11+, Inno Setup 6 |

Run the same command again to update. Set `RESONANCE_SRC` to clone somewhere other
than `~/.resonance-src`. The scripts are [`install.sh`](install.sh) and [`install.ps1`](install.ps1)
(in PowerShell on macOS/Linux, `install.ps1` just runs `install.sh`).

## Run it

Requirements: Python 3.11+, Flutter 3.50+, and `ffmpeg` on the PATH (for MP3 320 downloads;
without it downloads keep their original format). YouTube extraction works best with a
JavaScript runtime such as [Deno](https://deno.land) installed (yt-dlp uses it).

```bash
cd backend
pip install -r requirements.txt
uvicorn main:app --reload --port 8090
```

```bash
cd frontend
flutter pub get
flutter run -d <device>
```

The app talks to `http://127.0.0.1:8090` by default (`10.0.2.2:8090` on the Android
emulator). For `flutter run -d chrome`, add `--dart-define=RESONANCE_API=http://127.0.0.1:8090`. To use a
phone, set up the PIN lock and turn on home-network access (see below).

Optional environment variables for the backend:

| Variable | Purpose |
|---|---|
| `RESONANCE_HOME` | Data folder (default `~/.resonance`, or `%APPDATA%\.resonance` on Windows) |
| `RESONANCE_TOKEN` | Legacy shared secret: also accepted as a bearer token, and lets network devices in without a PIN |
| `RESONANCE_HOST` | Listening address. Default: `127.0.0.1`, or all interfaces when home-network access is on |
| `RESONANCE_YTDLP` | Command to run yt-dlp (default: the installed Python module) |
| `SPOTIFY_CLIENT_ID` / `SPOTIFY_CLIENT_SECRET` | Optional: use Spotify for catalog search. Without them, search uses Deezer's and Apple's public catalogs |
| `RESONANCE_WEB_DIR` | Serve the web app from this folder (default: `frontend/build/web`, or the copy bundled in the packages) |

## Website and PIN lock

Everything runs on your own computer: the backend (with yt-dlp) does all searching and
audio processing locally, and also serves the app as a website at
`http://127.0.0.1:8090/`. Open it in any browser; in Chrome or Edge you can choose
**Install** in the address bar to use it as an app (Safari: File › Add to Dock). It shares
the desktop app's library and settings. yt-dlp itself can't run inside a browser, because
browsers may not fetch media from other sites, so the website always talks to your
computer's backend.

- **Where it runs:** the desktop packages bundle the website, so it's available whenever the
  desktop app is open. On Linux you can also run the backend alone:
  `/opt/resonance/backend/resonance-backend`. From source: `cd frontend && flutter build
  web`, then start the backend as above.
- **Website PIN lock:** Settings › Security › Set up website PIN lock (6–12 digits). From
  then on the website, in any browser, asks for the PIN, and the API refuses requests
  without an unlocked session.
  - The desktop app on the same computer never asks. It sends the key in
    `.resonance/app.key`, an owner-only file that web pages can't read. The backend
    accepts that key only from this computer, never from the network.
  - A PIN can only be set up, or turned off, on the computer running Resonance.
  - The PIN is stored only as a salted scrypt hash in `.resonance/auth.json`.
  - Browsers forget the unlock when they close. An unlocked website also locks itself
    after 12 hours unused, and Settings › Security › Lock now locks it at once.
  - After 5 wrong PINs in a row, each further try must wait twice as long as the last,
    up to an hour. This counts all devices together and survives restarts.
  - Changing the PIN signs out every other device.
- **Home network (optional):** with a PIN set, Settings › Security › Open on my home
  network lets your phone or other computers on your Wi-Fi open the website at
  `http://<this computer's address>:8090` and unlock it with the PIN. Everything is still
  processed on your computer. Takes effect the next time Resonance starts.
  - Without a PIN, or with the switch off, any other device is refused.
  - The connection is plain HTTP, so only use it on a network you trust.
- **Forgot the PIN?** On the computer running Resonance, quit Resonance and delete
  `auth.json` from the data folder (`~/.resonance`, or `%APPDATA%\.resonance` on Windows).
  That turns the lock off; set up a new PIN in Settings. On Linux and macOS you can instead
  run the backend with `--set-pin` (choose a new PIN) or `--remove-pin`, e.g.
  `/opt/resonance/backend/resonance-backend --set-pin`, or on macOS
  `/Applications/Resonance.app/Contents/Resources/backend/resonance-backend --set-pin`.

## Desktop packages

Installers live in `releases/`. Each one bundles the app with the backend frozen by
PyInstaller, so no Python is needed. The app starts that backend on port 8090 when nothing
is answering there, and the backend exits when the app does.

| Platform | Build | Output |
|---|---|---|
| Linux (Ubuntu 24.04+/Debian 13+) | `packaging/linux/build_deb.sh` | `resonance_<v>_amd64.deb` |
| macOS (Apple Silicon) | `packaging/macos/build_dmg.sh` | `Resonance-<v>-macos-arm64.dmg` |
| Windows (x64) | `packaging/windows/build_installer.ps1` | `Resonance-<v>-windows-x64-setup.exe` |

Each must be built on its own OS. The **Desktop release** GitHub Actions workflow
(Actions tab → Desktop release → Run workflow) builds the macOS and Windows installers
on GitHub's machines and commits them to `releases/`. Every package includes the web app.

- **Linux:** install with `sudo apt install ./resonance_*.deb`. It needs `libmpv2`; build
  dependencies are `clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev`.
- **macOS:** the app is ad-hoc signed, not notarised. On first launch, right-click
  Resonance.app → Open, or allow it in System Settings → Privacy & Security.
- **Windows:** the installer isn't code-signed, so SmartScreen may warn; choose
  "More info" → "Run anyway".
- **ffmpeg** is only bundled where the OS provides it. Without it, downloads keep their
  original format instead of MP3 320.

## Tests

```bash
cd backend && python -m pytest && ruff check .
```

```bash
cd frontend && flutter analyze && flutter test
```

## How it works

- **Discovery vs. playback**: search finds songs in a music catalog: Spotify if you
  added API credentials, otherwise Deezer, falling back to Apple's iTunes directory.
  None of them needs an account. Catalogs only supply metadata (title, artist, album,
  artwork). Nothing ever plays from them, and their preview clips are never used.
- **Source resolution**: catalog metadata → YouTube → SoundCloud. Each step that
  fails (not found, geo-block, bot check, format) is logged, and the chain falls through
  to the next source. Transient errors retry with exponential backoff (3 attempts), and
  YouTube gets alternate player clients and a looser format selector before it is skipped.
  Resolved URLs are cached in SQLite until they expire.
- **Streaming**: the player always opens `/playback/{id}/stream`. The backend serves a
  downloaded or cached file if there is one. Otherwise it relays the source with HTTP
  Range support so seeking works. If a source rejects the stream, it re-resolves, then
  falls through to the next source.
- **Podcasts**: found in the public podcast directory and read from their RSS feeds, with
  YouTube playlists as the fallback. Followed shows are checked for new episodes on app
  open, at most once per 30 s per show.
- **Play cache**: while a track plays, it is saved to `.resonance/cache/` under an opaque
  name. Replays stream from disk. The cache is size-capped (LRU, default 2 GB).
- **Encrypted catbox.moe backup** (opt-in: Settings › Encrypted cloud backup): while a
  track plays, its cached file is encrypted and uploaded to catbox.moe. Files over 200 MB
  are split into parts. If the cached copy is later evicted or cleared, the next play
  downloads the backup, decrypts it back into the cache, and plays it from there.
  - Encryption is AES-256-GCM with a key generated on first use at `.resonance/catbox.key`.
    The key never leaves your machine and is not in the data export.
  - Uploads have random names and no metadata, so only ciphertext is public. Without the
    key nobody can play, identify, or share the files.
  - Back up `catbox.key` if you want backups to survive a reinstall. Without it, existing
    backups can't be read and are simply re-made.
  - Anonymous catbox uploads can't be deleted later. If catbox refuses anonymous uploads
    from your network, add your catbox account's userhash in Settings.
- **Downloads**: `.resonance/downloads/music/{artist}/{title}.mp3` and
  `.resonance/downloads/podcasts/{show}/{episode}.mp3`.
- **Codes & playlists**: cached, downloaded, or playlisted tracks get an `RSN-XXXXX`
  code recorded in `.resonance/sources.json`. Playlists are
  `.resonance/playlists/{name}.json` lists of codes.
- **For You**: built locally from listening history: artist and genre affinity with a
  14-day half-life, skips and "not interested" weigh things down, plus time-of-day and
  energy matching. The mix is 70% similar and 30% exploratory. It refreshes daily or on demand.

## Deviations from the spec

- **catbox.moe uploads are encrypted.** The spec uploads played files as-is,
  but catbox links are public, so that would publicly distribute copyrighted audio. Files
  are encrypted with a local key first (see above), so nobody else can download or play
  them. `sources.json` records each track's encrypted `catbox_url` (or `catbox_urls` when
  split) next to its `cache_path`.
- **Neutral source labels.** To follow the no-logos/no-trademarks rule, the UI labels
  sources generically: Catalog (Spotify, Deezer or iTunes), Video (YouTube), Cloud
  (SoundCloud), and Feed (RSS).
- **Native desktop apps instead of Tauri.** Tauri wraps web front-ends; Flutter builds
  native desktop apps directly, so the desktop packages are Flutter's own (see Desktop
  packages). The web build is served as a PWA, and Flutter ↔ backend uses REST on
  localhost, one of the spec's two options.
