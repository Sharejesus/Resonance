"""Private play cache: tracks are fetched once while playing and replayed from disk.

Cached files can additionally be backed up to catbox.moe, encrypted with a local key
(see services/catbox_service.py), so an evicted or cleared file can be restored later.
"""

from __future__ import annotations

import hashlib
import logging
from pathlib import Path

import httpx
from sqlalchemy import func, select

from config import get_paths, load_settings
from database import session_scope
from models.db import CacheEntry, Download, ResolvedSource, Track, utcnow
from services import tasks
from services import yt_dlp_service as ytdlp
from services.storage_service import ensure_code, write_sources_file

log = logging.getLogger("resonance.cache")


def cache_stem(track_id: str) -> str:
    # Hashed names keep the cache folder opaque; it is an implementation detail, not a library.
    return hashlib.sha256(track_id.encode()).hexdigest()[:24]


async def fetch_direct(url: str, target: Path) -> Path:
    tmp = target.with_suffix(target.suffix + ".part")
    async with httpx.AsyncClient(follow_redirects=True, timeout=httpx.Timeout(60.0, connect=15.0)) as client:
        async with client.stream("GET", url) as resp:
            resp.raise_for_status()
            with tmp.open("wb") as fh:
                async for chunk in resp.aiter_bytes(1 << 16):
                    fh.write(chunk)
    tmp.replace(target)
    return target


async def cache_track(track_id: str) -> None:
    with session_scope() as session:
        track = session.get(Track, track_id)
        resolved = session.get(ResolvedSource, track_id)
        existing = session.get(CacheEntry, track_id)
        download = session.get(Download, track_id)
        if track is None or resolved is None:
            return
        if (existing and existing.complete) or (download and download.status == "done"):
            return
        platform, page_url, stream_url, ext = resolved.platform, resolved.page_url, resolved.stream_url, resolved.ext
        entry = existing or CacheEntry(track_id=track_id)
        entry.complete = False
        session.add(entry)

    cache_dir = get_paths().cache
    stem = cache_stem(track_id)
    try:
        if platform == "rss":
            path = await fetch_direct(stream_url, cache_dir / f"{stem}.{ext or 'mp3'}")
        else:
            path = await ytdlp.download_audio(page_url, cache_dir, stem, to_mp3=False)
    except (ytdlp.YtDlpError, httpx.HTTPError, OSError) as exc:
        log.warning("caching %s failed: %s", track_id, exc)
        with session_scope() as session:
            row = session.get(CacheEntry, track_id)
            if row is not None and not row.complete:
                session.delete(row)
        return

    with session_scope() as session:
        row = session.get(CacheEntry, track_id) or CacheEntry(track_id=track_id)
        row.path = str(path)
        row.size_bytes = path.stat().st_size
        row.complete = True
        row.last_access = utcnow()
        session.add(row)
        ensure_code(session, track_id)
        session.flush()
        enforce_limit(session)
        write_sources_file(session)
    log.info("cached %s (%d bytes)", track_id, path.stat().st_size if path.exists() else 0)
    # Still playing: this is the "upload while playing" moment for the encrypted backup.
    from services.catbox_service import schedule_backup  # catbox_service imports this module

    schedule_backup(track_id)


def schedule_cache(track_id: str) -> bool:
    if not load_settings().get("cache_enabled", True):
        return False
    return tasks.spawn(f"cache:{track_id}", cache_track(track_id))


def enforce_limit(session) -> None:  # type: ignore[no-untyped-def]
    limit = int(load_settings().get("cache_limit_mb", 2048)) * 1024 * 1024
    total = session.scalar(select(func.coalesce(func.sum(CacheEntry.size_bytes), 0))) or 0
    if total <= limit:
        return
    for entry in session.scalars(
        select(CacheEntry).where(CacheEntry.complete.is_(True)).order_by(CacheEntry.last_access)
    ):
        if total <= limit:
            break
        _remove_file(entry.path)
        total -= entry.size_bytes
        session.delete(entry)
    log.info("cache trimmed to %d bytes", total)


def clear_cache(session) -> int:  # type: ignore[no-untyped-def]
    removed = 0
    for entry in session.scalars(select(CacheEntry)):
        _remove_file(entry.path)
        session.delete(entry)
        removed += 1
    for stray in get_paths().cache.glob("*"):
        if stray.is_file():
            stray.unlink(missing_ok=True)
    write_sources_file(session)
    return removed


def _remove_file(path: str) -> None:
    if path:
        Path(path).unlink(missing_ok=True)
