# Project: Resonance — Personal Music & Podcast Streaming App

## Overview
Resonance is a cross-platform personal audio player that streams music and podcasts on demand.
It is a **personal-use tool only** — not for redistribution, public sharing, or
commercial distribution of copyrighted content. The user is responsible for
ensuring they have the right to access the content they play.

## Architecture

- **Frontend**: Flutter (Dart) — single codebase for iOS, Android, Windows, macOS, Linux, Web
- **Backend**: Python (FastAPI) — runs locally, handles yt-dlp orchestration, catbox uploads, and metadata
- **Database**: SQLite (local) — tracks songs, podcasts, playlists, upload history, listening history
- **Audio Playback**: Flutter `media_kit` with background playback and lock-screen controls
- **State Management**: Riverpod
- **Local Files**: Hidden `.resonance/` folder alongside app install (e.g., `~/.resonance/` or `%APPDATA%/.resonance/`)

## Core Features

### 1. Playback
- Play, pause, skip, shuffle, repeat (one/all)
- Queue management (next up, clear, reorder)
- Background playback, lock-screen controls, media notifications
- Audio quality: 320 kbps MP3 (or best available)
- Preload next track in queue for seamless transitions
- Podcast episodes: no shuffle, no repeat; sequential by default

### 2. Source Resolution (yt-dlp backend)
When a user plays a track or episode, the backend resolves audio in this priority order:
1. **Spotify** (via Spotify track/podcast URL/ID → metadata → yt-dlp search)
2. **YouTube Music / YouTube** (search by "artist + title" or "podcast name + episode")
3. **SoundCloud** (search by "artist + title")

- If source 1 fails (not found, geo-blocked, error), fall through to source 2, then 3.
- Log which source was used per track/episode.
- Cache resolved URLs locally so re-plays skip re-resolution when possible.

### 3. Browsing & Search
- **Global Search bar** (top of every screen) — queries all three sources simultaneously.
- **Browse tabs**:
  - **Songs** — search by title, artist, album. Results show cover art, duration, source badge.
  - **Podcasts** — search by podcast name, episode title, or host. Results show podcast cover, episode count, latest episode date.
  - **Artists** — artist pages with discography (all songs across sources) and top tracks.
  - **Albums** — album pages with track listing in original order.
  - **Trending / Popular** — aggregated from source search results (no external API; uses yt-dlp's search ranking).
- **Podcast behavior**:
  - Browsing a podcast shows its full episode list (most recent first).
  - "Follow" a podcast to pin it to the Library tab.
  - New-episode check: on app open, check followed podcasts for new episodes (yt-dlp search, rate-limited to 1 request per 30 s per podcast).
- **Autocomplete**: as the user types, show live suggestions from local DB + a debounced (400 ms) source search.
- **Filter chips**: on results, filter by source (Spotify / YouTube / SoundCloud), format (Song / Podcast / Album), and audio quality.

### 4. Catbox.moe Upload (Passive, Opt-in)
- While a track is **playing** (not before), upload the downloaded file to catbox.moe in the background.
- If file size > 200 MB, split into chunks and upload each part separately.
- Store the resulting catbox URL(s) in the local database keyed by track/episode ID.
- On subsequent plays, check the DB first: if a valid catbox URL exists and the file is still available (HEAD request), skip re-download and stream from catbox.
- **Never** make catbox URLs publicly shareable. Use private/obfuscated paths where possible.
- Podcast episodes: same logic, but episodes are typically larger — chunk threshold applies.

### 5. Local Download (Explicit User Action)
- A "Download" button on each track and episode.
- Saves the audio file to `.resonance/downloads/` (hidden folder).
- Organized as:
  - Songs: `.resonance/downloads/music/{artist}/{title}.{ext}`
  - Podcasts: `.resonance/downloads/podcasts/{podcast_name}/{episode_title}.{ext}`
- Downloaded items show a persistent "Downloaded" indicator.
- User can delete local copies from a "Manage Storage" screen.

### 6. Sources List & Playlist Codes
- Every track/episode that has been uploaded to catbox and/or downloaded locally receives a **unique short code** (e.g., `RSN-7F3A2`).
- A **Sources file** (`.resonance/sources.json`) maps each code → `{ title, artist_or_host, type, catbox_url, local_path, source_platform, added_at }`.
- **Playlists**: Each playlist stores an ordered list of track codes.
  - File: `.resonance/playlists/{playlist_name}.json`
  - Format: `{ "name": "...", "type": "music" | "podcast" | "mixed", "tracks": ["RSN-7F3A2", "RSN-1B9C4", ...] }`
- The app renders playlists by resolving codes → track metadata → audio source.

### 7. Recommendation Algorithm ("For You")
- Maintain a **listening history** (every track/episode played, timestamp, completed vs. skipped).
- Build a lightweight user profile from:
  - Genre / mood tags (from metadata or a small local classifier)
  - Artist frequency
  - Tempo / energy (from audio features if available, else inferred from genre)
  - Time-of-day patterns
  - Podcast category preferences (separate from music profile)
- "For You" tab surfaces:
  - 70% similar to recent listening (same genre/artist cluster)
  - 30% exploratory (adjacent genres, new artists in same mood)
  - Podcast section: recommended episodes from followed podcasts + similar-category podcasts
- Refresh daily. No external API calls for recommendations — all local.
- User can "not interested" a track to weight it down.

### 8. UI/UX (Spotify-inspired layout)
- Bottom nav: **Home, Browse, Library, For You**
- **Home**: Greeting, recently played, quick-pick playlists, "Made for You"
- **Browse**: Search bar + tabs (Songs, Podcasts, Artists, Albums, Trending). Full-screen results grid.
- **Library**: User's playlists, liked songs, followed podcasts, downloads
- **Player**: Full-screen with artwork, progress bar, queue view, "Add to playlist", "Download"
- **Settings**: Audio quality, storage management, data export, about

## Tech Stack Summary

| Layer | Tech |
|-------|------|
| UI | Flutter 3.x, Material 3 |
| State | Riverpod |
| Audio | media_kit (cross-platform, background) |
| Backend | Python 3.11+, FastAPI |
| Downloader | yt-dlp (subprocess) |
| Upload | catbox.moe API (multipart POST) |
| DB | SQLite via SQLAlchemy |
| Packaging | Tauri (desktop) / Flutter native (mobile) / PWA (web) |
| Local IPC | gRPC or REST on localhost (Flutter ↔ Python backend) |

## Workaround Policy

When a feature, API, or source does not work as expected, **do not stop or leave a stub**. Instead:

1. **Diagnose** — log the exact error, identify the root cause (rate limit, format change, geo-block, missing dependency, etc.).
2. **Find a workaround** — before escalating, try at least one of the following:
   - Switch to an alternative yt-dlp extractor or format code (e.g., `--format bestaudio/best` → `bestaudio[ext=m4a]/bestaudio[ext=mp3]/bestaudio`).
   - Use a different search strategy (e.g., if Spotify metadata lookup fails, search YouTube directly by title + artist).
   - Fall back to a lower-quality format that is available rather than failing.
   - Retry with exponential backoff (max 3 attempts) before declaring a source dead.
   - If a third-party API has changed, check for an updated endpoint or use yt-dlp's built-in metadata extraction as a substitute.
   - If a platform is geo-blocked, note it in the log and skip to the next source in the priority chain.
3. **Log & continue** — record the failure and the workaround used in the local log. The app must never crash or show a blank screen due to a single source failure.
4. **Escalate only if all workarounds fail** — show the user a clear, non-technical message ("Couldn't find this track. Try again later or search for an alternative.") and log the full error for debugging.
5. **Document workarounds** — if a workaround is non-obvious (e.g., a specific yt-dlp flag is needed for a particular source), add a comment in the code explaining *why* it's there.

## Ethical Guardrails

- **Personal use only.** The app is a private, single-user player. No sharing, no public distribution, no streaming to others.
- **No DRM circumvention.** Uses yt-dlp's standard public-access download only.
- **No public sharing of cached files.** Catbox URLs are internal cache keys, never exposed for copying.
- **First-launch disclaimer** (one-time, dismissable):
  > "Resonance is a personal-use player. You are responsible for ensuring you have the right to access the content you play."

## Hard Rules

- Never add features that enable sharing or public distribution of downloaded content.
- Do not use Spotify/YouTube/SoundCloud logos or trademarks in the UI.
- If a request conflicts with the guardrails above, refuse and explain why.

## Code Style

- Dart: follow `flutter_lints`, prefer named parameters, no `dynamic` types
- Python: `ruff` for linting, type hints on all public functions, 4-space indent
- Comments: only for non-obvious logic. No "what" comments, only "why" comments.
- Error handling: fail gracefully. If a source fails, log it and fall through — never crash the player.
- Testing: pytest for backend, widget tests for critical Flutter flows.

## Build & Run

```bash
# Backend
cd backend
pip install -r requirements.txt
uvicorn main:app --reload --port 8090

# Frontend
flutter pub get
flutter run -d <device>   
```

## Implementation Notes

- The catbox.moe upload (feature 4) is implemented as a **private local play cache**
  (`backend/services/cache_service.py`, `routes/cache.py`). Catbox links are public, so
  uploading played tracks would conflict with the Hard Rules above. Do not re-add public uploads.
- UI source labels are generic (Catalog / Video / Cloud / Feed) per the no-trademarks rule.
- Flutter 3.50 ships Material as the `material_ui` package: import `package:material_ui/material_ui.dart`.
- See `README.md` for run/test commands and environment variables.
