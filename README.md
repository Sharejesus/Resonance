# Resonance

A personal, single-user music & podcast player: a Flutter app (`frontend/`) backed by a
local FastAPI service (`backend/`) that searches sources, resolves audio with yt-dlp,
and keeps everything in a hidden `~/.resonance/` folder.

> Resonance is a personal-use player. You are responsible for ensuring you have the right
> to access the content you play.

## Install

Copy this into a terminal (on Windows, use **Git Bash**):

```bash
curl -fsSL https://raw.githubusercontent.com/Sharejesus/music/main/install.sh | bash
```

What it does on each system:

| System | What happens | What you need first |
|---|---|---|
| Linux (Debian/Ubuntu, x86_64) | Downloads the newest `.deb` from `releases/` and installs it with `apt` (asks for your sudo password) | `curl`, `sudo` |
| macOS | Clones this repo to `~/.resonance-src`, builds the app locally, and copies `Resonance.app` to `/Applications` | Xcode + command line tools, CocoaPods, Flutter 3.50+, Python 3.11+, git |
| Windows | Clones this repo, builds the installer locally, and installs it for the current user | Git for Windows (Git Bash), Flutter 3.50+ with the Visual Studio "Desktop development with C++" workload, Python 3.11+, Inno Setup 6 |

Run the same command again to update. Set `RESONANCE_SRC` to clone somewhere other
than `~/.resonance-src`.

<details>
<summary>Full <code>install.sh</code> (to read or copy by hand)</summary>

```bash
#!/usr/bin/env bash
# Resonance installer.
#   Linux (Debian/Ubuntu, x86-64): downloads the prebuilt .deb from releases/ and installs it.
#   macOS / Windows (Git Bash):     clones the repo, builds the app locally, and installs it.
#
#   curl -fsSL https://raw.githubusercontent.com/Sharejesus/music/main/install.sh | bash
set -euo pipefail

REPO="Sharejesus/music"
BRANCH="main"
RAW="https://raw.githubusercontent.com/$REPO/$BRANCH"
SRC_DIR="${RESONANCE_SRC:-$HOME/.resonance-src}"

say()  { printf '\033[1;35m==>\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31mError:\033[0m %s\n' "$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "$1 is required. $2"; }
TMP_DIR=""

fetch_source() {
    need git "Install Git first."
    if [ -d "$SRC_DIR/.git" ]; then
        say "Updating source in $SRC_DIR"
        git -C "$SRC_DIR" fetch --depth 1 origin "$BRANCH"
        git -C "$SRC_DIR" reset --hard FETCH_HEAD
    else
        say "Downloading source to $SRC_DIR"
        git clone --depth 1 --branch "$BRANCH" "https://github.com/$REPO.git" "$SRC_DIR"
    fi
}

check_build_tools() {
    need flutter "Install Flutter: https://docs.flutter.dev/get-started/install"
    # Windows may have a "python3" Store stub that only opens the Store, so test each candidate.
    PY=""
    for candidate in python3 python; do
        if "$candidate" -c 'import sys; sys.exit(sys.version_info < (3, 11))' >/dev/null 2>&1; then
            PY="$candidate"
            break
        fi
    done
    [ -n "$PY" ] || die "Python 3.11 or newer is required: https://www.python.org/downloads/"
    export PYTHON="$PY"
}

install_linux() {
    [ "$(uname -m)" = "x86_64" ] || die "The prebuilt package is x86-64 only. Build from source: packaging/linux/build_deb.sh"
    need apt-get "This installer supports Debian/Ubuntu. On other distros, build from source with packaging/linux/build_deb.sh."
    need curl "Install curl: sudo apt-get install curl"
    local deb
    TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "$TMP_DIR"' EXIT
    deb="$(curl -fsSL "https://api.github.com/repos/$REPO/contents/releases?ref=$BRANCH" \
        | grep -o '"name": *"resonance_[^"]*_amd64\.deb"' | sed 's/.*"\(resonance_[^"]*\)"/\1/' | sort -V | tail -1)"
    [ -n "$deb" ] || die "Couldn't find a .deb in releases/."
    say "Downloading $deb"
    curl -fL --progress-bar -o "$TMP_DIR/$deb" "$RAW/releases/$deb"
    say "Installing (needs sudo)"
    sudo apt-get install -y "$TMP_DIR/$deb"
    say "Done. Start Resonance from your app menu or run: resonance"
}

install_macos() {
    xcode-select -p >/dev/null 2>&1 || die "Xcode is required. Install it from the App Store, then run: sudo xcode-select --switch /Applications/Xcode.app"
    need pod "Install CocoaPods: brew install cocoapods"
    check_build_tools
    fetch_source
    say "Building Resonance (this takes several minutes)"
    (cd "$SRC_DIR/frontend" && flutter pub get)
    "$SRC_DIR/packaging/macos/build_dmg.sh"
    local app="$SRC_DIR/build/macos-pkg/dmg/Resonance.app"
    [ -d "$app" ] || die "Build finished but Resonance.app was not found."
    say "Installing to /Applications"
    rm -rf /Applications/Resonance.app
    cp -R "$app" /Applications/
    # Built locally, so there's no quarantine flag; clear it anyway in case of a copied tree.
    xattr -dr com.apple.quarantine /Applications/Resonance.app 2>/dev/null || true
    say "Done. Open Resonance from Applications or Launchpad."
}

install_windows() {
    need powershell.exe "PowerShell is required."
    check_build_tools
    local iscc="/c/Program Files (x86)/Inno Setup 6/ISCC.exe"
    command -v iscc >/dev/null 2>&1 || [ -f "$iscc" ] || \
        die "Inno Setup 6 is required: https://jrsoftware.org/isdl.php (or: winget install JRSoftware.InnoSetup)"
    flutter doctor 2>/dev/null | grep -q '\[✓\] Visual Studio' || \
        die "Visual Studio with the 'Desktop development with C++' workload is required (run 'flutter doctor')."
    fetch_source
    say "Building Resonance (this takes several minutes)"
    (cd "$SRC_DIR/frontend" && flutter pub get)
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$SRC_DIR/packaging/windows/build_installer.ps1")"
    local setup
    setup="$(ls -t "$SRC_DIR"/dist/Resonance-*-windows-x64-setup.exe 2>/dev/null | head -1)"
    [ -n "$setup" ] || die "Build finished but the installer was not found."
    say "Installing"
    "$setup" //SILENT //CURRENTUSER //SUPPRESSMSGBOXES
    say "Done. Start Resonance from the Start menu."
}

case "$(uname -s)" in
    Linux*)                  install_linux ;;
    Darwin*)                 install_macos ;;
    MINGW*|MSYS*|CYGWIN*)    install_windows ;;
    *) die "Unsupported system: $(uname -s)" ;;
esac
```

</details>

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
emulator). To use a phone, run the backend on your computer with
`RESONANCE_TOKEN=<secret> uvicorn main:app --host 0.0.0.0 --port 8090`, then set the
address and token in the app under Home › Settings › Backend address.

Optional environment variables for the backend:

| Variable | Purpose |
|---|---|
| `RESONANCE_HOME` | Data folder (default `~/.resonance`, or `%APPDATA%\.resonance` on Windows) |
| `RESONANCE_TOKEN` | Require this bearer token on every request (use when listening on the LAN) |
| `RESONANCE_YTDLP` | Command to run yt-dlp (default: the installed Python module) |
| `SPOTIFY_CLIENT_ID` / `SPOTIFY_CLIENT_SECRET` | Enable Spotify catalog search. Without them, pasted Spotify links still work |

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
on GitHub's machines and commits them to `releases/`.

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

- **Source resolution**: Spotify (metadata only) → YouTube → SoundCloud. Each step that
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
- **Play cache** (replaces the spec's catbox.moe upload, see below): while a track plays,
  it is saved to `.resonance/cache/` under an opaque name. Replays stream from disk.
  The cache is size-capped (LRU, default 2 GB) and never leaves the machine.
- **Downloads**: `.resonance/downloads/music/{artist}/{title}.mp3` and
  `.resonance/downloads/podcasts/{show}/{episode}.mp3`.
- **Codes & playlists**: cached, downloaded, or playlisted tracks get an `RSN-XXXXX`
  code recorded in `.resonance/sources.json`. Playlists are
  `.resonance/playlists/{name}.json` lists of codes.
- **For You**: built locally from listening history: artist and genre affinity with a
  14-day half-life, skips and "not interested" weigh things down, plus time-of-day and
  energy matching. The mix is 70% similar and 30% exploratory. It refreshes daily or on demand.

## Deviations from the spec

- **No catbox.moe uploads.** Catbox files are publicly downloadable by anyone with the
  link, so uploading played tracks would publicly distribute copyrighted audio. That
  conflicts with the spec's own "no sharing or public distribution" rule. The private
  local play cache gives the same "don't re-download on replay" benefit. Accordingly,
  `routes/catbox.py` and `services/catbox_service.py` are `routes/cache.py` and
  `services/cache_service.py`, and `sources.json` has `cache_path` instead of `catbox_url`.
- **Neutral source labels.** To follow the no-logos/no-trademarks rule, the UI labels
  sources generically: Catalog (Spotify), Video (YouTube), Cloud (SoundCloud), and Feed (RSS).
- Spotify search needs API credentials. Spotify audio is DRM-protected, so Spotify only
  ever supplies metadata.
- REST on localhost is used for Flutter ↔ backend. Packaging (Tauri/PWA) is not set up;
  `flutter build web` produces a PWA-capable build.
