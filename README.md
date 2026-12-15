<h1 align="center"><img src="branding/logo-wordmark.png" alt="Resonance" width="600"></h1>

A personal, single-user music & podcast player: a Flutter app (`frontend/`) backed by a
local FastAPI service (`backend/`) that searches sources, resolves audio with yt-dlp,
and keeps everything in a hidden `~/.resonance/` folder.

> Resonance is a personal-use player. You are responsible for ensuring you have the right
> to access the content you play.

## Install

**Linux (Debian/Ubuntu, x86_64)** — copy this into a terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/Sharejesus/Resonance/main/install.sh | bash
```

It downloads the newest `.deb` from `releases/` and installs it with `apt` (asks for your
sudo password). It needs `curl` and `sudo`. Run the same command again to update. The
script is [`install.sh`](install.sh).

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
flutter run -d linux
```

The app talks to `http://127.0.0.1:8090` by default; add
`--dart-define=RESONANCE_API=http://127.0.0.1:<port>` to use another port.

Optional environment variables for the backend:

| Variable | Purpose |
|---|---|
| `RESONANCE_HOME` | Data folder (default `~/.resonance`) |
| `RESONANCE_TOKEN` | Optional shared secret: when set, every API call must send it as a bearer token |
| `RESONANCE_HOST` | Listening address (default `127.0.0.1`; other computers are refused unless `RESONANCE_TOKEN` is set) |
| `RESONANCE_YTDLP` | Command to run yt-dlp (default: the installed Python module) |
| `SPOTIFY_CLIENT_ID` / `SPOTIFY_CLIENT_SECRET` | Optional: use Spotify for catalog search. Without them, search uses Deezer's and Apple's public catalogs |

## Features

- **Spotify-style layout:** a sidebar with Your Library, a now-playing bar, and an optional
  queue or lyrics panel on wide windows; a floating mini player and tab bar when the window
  is narrow.
  Home has quick picks, "Made for you" mixes (Daily Mix, On Repeat, More Like This,
  Discover, New Episodes) and recently played.
- **Search:** browse-all category tiles, recent searches, and results split into songs,
  podcasts, artists and albums with a top result. Songs are ranked like a streaming
  service: matches first, then the most popular (the same song found on several sources is
  merged and counts as more popular), then adapted to you. Songs and artists you play a
  lot, especially recently, and songs you liked move up; songs you skip or marked "not
  interested" move down. Covers, live and sped-up versions sink unless you search for them
  (see `backend/services/search_rank.py`).
- **No duplicates:** the same song from different sources (the catalog's copy, a video, a
  SoundCloud upload) counts as one song everywhere: search, history, Recently played, stats
  (plays of every copy add up), mixes and For You, song radio and Autoplay (which also skip
  songs already in the queue), artist pages and Liked Songs (liking or unliking one copy
  applies to all). Live versions, remixes and covers stay separate songs. The queue does too: "Add to
  queue" skips a song already queued, "Play next" moves it up instead of adding it twice,
  and playing a list leaves out extra copies. Playlists skip a song
  that's already in them (any copy) and say so; duplicates saved by older versions are
  removed when the playlist is opened.
- **Add songs from inside a playlist:** like Spotify, the bottom of every playlist has
  "Let's find something for your playlist" (a song search) and Recommended songs based on
  the playlist's songs, each with an Add button; the "+" in the playlist's header jumps to
  the search. Refresh shows other suggestions, and songs already in the playlist (any copy)
  are never suggested.
- **Upload songs from this computer:** like YouTube Music's uploads, the upload button in a
  playlist (or "Upload songs" under the "+" next to Your Library) adds MP3, M4A, FLAC, OGG,
  Opus, WAV and other audio files. Each file is copied to
  `~/.resonance/downloads/uploads/<artist>/`, so it keeps playing even if the original is
  moved or deleted. Uploads play offline and show in Downloads. Title, artist, album and
  cover art come from the file's tags; without tags, an "Artist - Title" file name is used.
  Uploading the same file again reuses the copy. "Delete upload" removes only Resonance's
  copy, never the original. Uploads are never backed up to catbox (see
  `backend/services/upload_service.py`).
- **Import playlists:** the "+" next to Your Library (or pasting a playlist link into
  search) copies a public playlist or album from Spotify, YouTube Music, YouTube or
  SoundCloud into a new playlist. Spotify playlists need no account or API key; without
  `SPOTIFY_CLIENT_ID`/`SPOTIFY_CLIENT_SECRET` Spotify only shares the first 100 songs, with
  them the whole playlist is imported. Other services import up to 1000 songs. Duplicate
  songs are skipped, and the songs play from YouTube/SoundCloud like any other search
  result (see `backend/services/import_service.py`).
- **Lyrics:** synced, auto-scrolling lyrics (tap a line to jump there) from the free
  LRCLIB service, cached locally. Plain lyrics when no synced version exists.
- **Song and artist radio, and autoplay:** start a radio from any song or artist; when the
  queue ends, similar songs keep playing (Settings › Playback, or the queue).
- **Listening stats:** top songs, artists and styles, minutes listened, streak and the
  hours you listen most, over 4 weeks, 6 months, a year or all time. Plus your full play history.
- **Sound:** crossfade-style fade in/out, volume normalization, and a 6-band equalizer
  with presets.
- **Player extras:** sleep timer (minutes or end of track), playback speed (separate for
  podcasts), podcast resume where you left off, ±15/30 s skips for episodes, and the app
  reopens your last queue and position.
- **Add to playlist and download from the player:** buttons next to the heart in the
  player bar, the mini player and the full-screen player.
- **Private session:** listen without adding to your history or recommendations.
- **Library:** playlists, liked songs, downloads and followed podcasts, sorted and filtered,
  as a list or a grid. Playlists can be reordered by dragging.
- **Keyboard shortcuts** (press `?`): space play/pause, Ctrl+←/→ previous/next,
  Shift+←/→ seek, Ctrl+↑/↓ volume, Ctrl+S shuffle, Ctrl+R repeat, Ctrl+L like.

## Desktop package

The installer lives in `releases/`. It bundles the app with the backend frozen by
PyInstaller, so no Python is needed. The app starts that backend on port 8090 when nothing
is answering there, and the backend exits when the app does.

- **Build:** `packaging/linux/build_deb.sh` makes `dist/resonance_<v>_amd64.deb`
  (Ubuntu 24.04+/Debian 13+). Build dependencies are
  `clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev`.
- **Install:** `sudo apt install ./resonance_*.deb`. It needs `libmpv2`.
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
  `.resonance/downloads/podcasts/{show}/{episode}.mp3`. Settings › Open downloads folder opens it.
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
- **Source names.** The spec asked for generic source labels; the app names the actual
  service instead (YouTube, SoundCloud, Deezer, iTunes, Spotify, RSS), as plain text with
  no logos.
- **Native desktop apps instead of Tauri.** Tauri wraps web front-ends; Flutter builds
  native desktop apps directly, so the desktop packages are Flutter's own (see Desktop
  package). Only the Linux `.deb` is built; Flutter ↔ backend uses REST on localhost,
  one of the spec's two options.
