# Resonance

A personal, single-user music & podcast player: a Flutter app (`frontend/`) backed by a
local FastAPI service (`backend/`) that searches sources, resolves audio with yt-dlp,
and keeps everything in a hidden `~/.resonance/` folder.

> Resonance is a personal-use player. You are responsible for ensuring you have the right
> to access the content you play.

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

## Linux package (.deb)

```bash
packaging/linux/build_deb.sh
```

This builds `dist/resonance_<version>_amd64.deb`. It contains the Flutter app plus the
backend frozen with PyInstaller, so no system Python is needed. Install it with
`sudo apt install ./dist/resonance_*.deb` and start it with `resonance` or from the app
menu. The launcher starts the backend on port 8090 when it isn't already running. Build
requirements: Flutter, Python 3.11+, `clang cmake ninja-build pkg-config libgtk-3-dev
libmpv-dev`. The package needs Ubuntu 24.04 / Debian 13 or newer (glibc 2.39) and
`libmpv2`.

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
