"""Track persistence, short codes, sources.json, and on-disk file layout."""

from __future__ import annotations

import hashlib
import json
import logging
import re
import threading
from datetime import datetime
from pathlib import Path
from typing import Any

from sqlalchemy import select
from sqlalchemy.orm import Session

from config import get_paths
from models.db import CacheEntry, CatboxUpload, Download, Podcast, Track, TrackCode, utcnow
from models.schemas import PodcastOut, SourceEntry, TrackOut

log = logging.getLogger("resonance.storage")

_TRACK_FIELDS = {
    "kind",
    "title",
    "artist",
    "album",
    "album_id",
    "podcast_id",
    "podcast_name",
    "duration",
    "artwork_url",
    "platform",
    "source_url",
    "genre",
    "tags",
    "published_at",
    "quality_kbps",
    "popularity",
}
_sources_lock = threading.Lock()


def upsert_track(session: Session, data: dict[str, Any]) -> Track:
    """Insert or update a track, never overwriting known metadata with blanks."""
    track = session.get(Track, data["id"])
    if track is None:
        track = Track(id=data["id"], title=data.get("title") or "Unknown")
        session.add(track)
    for key, value in data.items():
        if key not in _TRACK_FIELDS or value in (None, "", 0, 0.0, []):
            continue
        setattr(track, key, value)
    session.flush()
    return track


def upsert_podcast(session: Session, data: dict[str, Any]) -> Podcast:
    podcast = session.get(Podcast, data["id"])
    if podcast is None:
        podcast = Podcast(id=data["id"], name=data.get("name") or "Unknown podcast")
        session.add(podcast)
    for key in ("name", "author", "artwork_url", "feed_url", "platform", "genre", "episode_count", "latest_episode_at"):
        value = data.get(key)
        if value not in (None, "", 0):
            setattr(podcast, key, value)
    session.flush()
    return podcast


def downloaded_path(session: Session, track_id: str) -> Path | None:
    row = session.get(Download, track_id)
    if row and row.status == "done" and row.path and Path(row.path).exists():
        return Path(row.path)
    return None


def cached_path(session: Session, track_id: str) -> Path | None:
    row = session.get(CacheEntry, track_id)
    if row and row.complete and row.path and Path(row.path).exists():
        return Path(row.path)
    return None


def _liked_keys(session: Session) -> set[tuple[str, str]]:
    from services.search_rank import track_key

    return {track_key(t) for t in session.scalars(select(Track).where(Track.liked.is_(True)))}


def track_out(session: Session, track: Track, liked_keys: set[tuple[str, str]] | None = None) -> TrackOut:
    """A song counts as liked when any copy of it is (see search_rank.track_key)."""
    from services.search_rank import track_key

    if liked_keys is None:
        liked_keys = _liked_keys(session)
    key = track_key(track)
    code = session.scalar(select(TrackCode.code).where(TrackCode.track_id == track.id))
    return TrackOut(
        id=track.id,
        kind=track.kind,
        title=track.title,
        artist=track.artist,
        album=track.album,
        album_id=track.album_id,
        podcast_id=track.podcast_id,
        podcast_name=track.podcast_name,
        duration=track.duration,
        artwork_url=track.artwork_url,
        platform=track.platform,
        genre=track.genre,
        published_at=track.published_at,
        quality_kbps=track.quality_kbps,
        liked=track.liked or key in liked_keys,
        downloaded=downloaded_path(session, track.id) is not None,
        cached=cached_path(session, track.id) is not None,
        code=code,
        song_key=":".join(key),
    )


def tracks_out(session: Session, tracks: list[Track]) -> list[TrackOut]:
    liked_keys = _liked_keys(session)
    return [track_out(session, t, liked_keys) for t in tracks]


def podcast_out(podcast: Podcast) -> PodcastOut:
    return PodcastOut(
        id=podcast.id,
        name=podcast.name,
        author=podcast.author,
        artwork_url=podcast.artwork_url,
        platform=podcast.platform,
        genre=podcast.genre,
        episode_count=podcast.episode_count,
        latest_episode_at=podcast.latest_episode_at,
        followed=podcast.followed,
        new_episodes=podcast.new_episodes,
    )


# ---------------------------------------------------------------------------
# Short codes (RSN-XXXXX) and sources.json
# ---------------------------------------------------------------------------


def _code_candidate(track_id: str, salt: int) -> str:
    digest = hashlib.sha1(f"{track_id}#{salt}".encode()).hexdigest().upper()
    return f"RSN-{digest[:5]}"


def ensure_code(session: Session, track_id: str) -> str:
    existing = session.scalar(select(TrackCode.code).where(TrackCode.track_id == track_id))
    if existing:
        return existing
    salt = 0
    # Deterministic per track so a rebuilt DB tends to regenerate the same codes;
    # the salt only moves on a (rare) 20-bit collision.
    while True:
        code = _code_candidate(track_id, salt)
        if session.get(TrackCode, code) is None:
            break
        salt += 1
    session.add(TrackCode(code=code, track_id=track_id))
    session.flush()
    return code


def track_for_code(session: Session, code: str) -> Track | None:
    row = session.get(TrackCode, code.upper())
    return session.get(Track, row.track_id) if row else None


def source_entries(session: Session) -> list[SourceEntry]:
    entries: list[SourceEntry] = []
    for row in session.scalars(select(TrackCode).order_by(TrackCode.added_at)):
        track = session.get(Track, row.track_id)
        if track is None:
            continue
        cache = cached_path(session, track.id)
        local = downloaded_path(session, track.id)
        entries.append(
            SourceEntry(
                code=row.code,
                track_id=track.id,
                title=track.title,
                artist_or_host=track.artist or track.podcast_name,
                type="podcast" if track.kind == "episode" else "music",
                cache_path=str(cache) if cache else None,
                catbox_urls=list(backup.urls) if (backup := session.get(CatboxUpload, track.id)) else [],
                local_path=str(local) if local else None,
                source_platform=track.platform,
                added_at=row.added_at,
            )
        )
    return entries


def write_sources_file(session: Session) -> None:
    entries = source_entries(session)
    payload = {
        e.code: {
            "track_id": e.track_id,
            "title": e.title,
            "artist_or_host": e.artist_or_host,
            "type": e.type,
            "cache_path": e.cache_path,
            # Encrypted blobs; unreadable without .resonance/catbox.key.
            "catbox_url": e.catbox_urls[0] if len(e.catbox_urls) == 1 else None,
            "catbox_urls": e.catbox_urls,
            "local_path": e.local_path,
            "source_platform": e.source_platform,
            "added_at": e.added_at.isoformat(),
        }
        for e in entries
    }
    path = get_paths().sources_file
    with _sources_lock:
        tmp = path.with_suffix(".tmp")
        tmp.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8")
        tmp.replace(path)


# ---------------------------------------------------------------------------
# File naming
# ---------------------------------------------------------------------------

_UNSAFE = re.compile(r'[<>:"/\\|?*\x00-\x1f]')


def safe_name(text: str, fallback: str = "Unknown", max_len: int = 120) -> str:
    cleaned = _UNSAFE.sub("_", text).strip().strip(".")
    cleaned = re.sub(r"\s+", " ", cleaned)
    return cleaned[:max_len].rstrip() or fallback


def download_dir_and_stem(track: Track) -> tuple[Path, str]:
    paths = get_paths()
    if track.kind == "episode":
        return paths.podcasts / safe_name(track.podcast_name or track.artist), safe_name(track.title)
    return paths.music / safe_name(track.artist), safe_name(track.title)


def dir_size(path: Path) -> tuple[int, int]:
    total = count = 0
    if path.exists():
        for file in path.rglob("*"):
            if file.is_file():
                total += file.stat().st_size
                count += 1
    return total, count


def parse_date(value: Any) -> datetime | None:
    if isinstance(value, datetime):
        return value
    if not value:
        return None
    text = str(value)
    if re.fullmatch(r"\d{8}", text):
        try:
            return datetime.strptime(text, "%Y%m%d")
        except ValueError:
            return None
    try:
        parsed = datetime.fromisoformat(text.replace("Z", "+00:00"))
        return parsed.replace(tzinfo=None)
    except ValueError:
        return None


def touch(entry: CacheEntry) -> None:
    entry.last_access = utcnow()
