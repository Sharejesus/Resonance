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
emulator). For `flutter run -d chrome`, add `--dart-define=RESONANCE_API=http://127.0.0.1:8090`. To use a phone, run the backend on your computer with
`RESONANCE_TOKEN=<secret> uvicorn main:app --host 0.0.0.0 --port 8090`, then set the
address and token in the app under Home › Settings › Backend address.

Optional environment variables for the backend:

| Variable | Purpose |
|---|---|
| `RESONANCE_HOME` | Data folder (default `~/.resonance`, or `%APPDATA%\.resonance` on Windows) |
| `RESONANCE_TOKEN` | Require this bearer token on every request (use when listening on the LAN) |
| `RESONANCE_YTDLP` | Command to run yt-dlp (default: the installed Python module) |
| `SPOTIFY_CLIENT_ID` / `SPOTIFY_CLIENT_SECRET` | Optional: use Spotify for catalog search. Without them, search uses Deezer's and Apple's public catalogs |
| `RESONANCE_WEB_DIR` | Serve the web app from this folder (default: `frontend/build/web`, or the copy bundled in the packages) |

## Web app (PWA)

The backend also serves the app itself at `http://127.0.0.1:8090/`, as an installable
web app: open it in Chrome or Edge and choose **Install** in the address bar (Safari:
File › Add to Dock). It uses the same backend, library and settings as the desktop app.

- **Desktop packages:** the web app is bundled. It's available whenever the desktop app is
  open, or run the backend alone (Linux: `/opt/resonance/backend/resonance-backend`).
- **From source:** `cd frontend && flutter build web`, then start the backend as above.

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
