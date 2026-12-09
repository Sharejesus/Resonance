"""Explicit user downloads into .resonance/downloads/."""

from __future__ import annotations

import logging
import shutil
import time
from collections.abc import Callable
from pathlib import Path

import httpx
from sqlalchemy.orm import Session

from config import load_settings
from database import session_scope
from models.db import CacheEntry, Download, ResolvedSource, Track
from services import tasks
from services import yt_dlp_service as ytdlp
from services.cache_service import fetch_direct
from services.playback_service import ResolutionFailed, invalidate, resolve
from services.storage_service import download_dir_and_stem, ensure_code, write_sources_file

log = logging.getLogger("resonance.downloads")


def _update(track_id: str, **fields: object) -> None:
    with session_scope() as session:
        row = session.get(Download, track_id)
        if row is None:
            return
        for key, value in fields.items():
            setattr(row, key, value)


async def _fetch(
    platform: str,
    page_url: str,
    stream_url: str,
    ext: str,
    out_dir: Path,
    stem: str,
    to_mp3: bool,
    progress: Callable[[float], None],
) -> Path:
    if platform == "rss":
        return await fetch_direct(stream_url, out_dir / f"{stem}.{ext or 'mp3'}")
    return await ytdlp.download_audio(page_url, out_dir, stem, to_mp3=to_mp3, on_progress=progress)


async def run_download(track_id: str) -> None:
    to_mp3 = load_settings().get("audio_quality", "mp3_320") == "mp3_320"
    last_report = 0.0

    def progress(fraction: float) -> None:
        nonlocal last_report
        # yt-dlp prints progress many times a second; throttle DB writes.
        if time.monotonic() - last_report > 0.5 or fraction >= 1:
            last_report = time.monotonic()
            _update(track_id, progress=fraction)

    with session_scope() as session:
        track = session.get(Track, track_id)
        if track is None:
            return
        _update_inline(session, track_id, status="downloading", progress=0.0, error="")
        session.commit()  # don't hold SQLite's write lock across network calls
        out_dir, stem = download_dir_and_stem(track)
        cache = session.get(CacheEntry, track_id)
        cached_file = Path(cache.path) if cache and cache.complete and cache.path else None
        out_dir.mkdir(parents=True, exist_ok=True)

        path: Path | None = None
        if cached_file and cached_file.exists() and not to_mp3:
            path = out_dir / f"{stem}{cached_file.suffix}"
            shutil.copy2(cached_file, path)

        rejected: set[str] = set()
        while path is None:
            try:
                resolved = await resolve(session, track, force=bool(rejected), skip_pages=rejected)
            except ResolutionFailed as exc:
                _update_inline(session, track_id, status="failed", error=ResolutionFailed.user_message)
                log.error("download %s: no source left (%s)", track_id, exc)
                return
            source = (resolved.platform, resolved.page_url, resolved.stream_url, resolved.ext)
            session.commit()
            try:
                path = await _fetch(*source, out_dir, stem, to_mp3, progress)
            except (ytdlp.YtDlpError, httpx.HTTPError, OSError) as exc:
                # The source resolved but its media wouldn't download: try the next source.
                log.warning("download of %s from %s failed (%s); trying next source", track_id, source[0], exc)
                rejected.add(source[1])
                invalidate(session, track_id)

        _update_inline(session, track_id, status="done", progress=1.0, path=str(path), size_bytes=path.stat().st_size)
        ensure_code(session, track_id)
        session.flush()
        write_sources_file(session)
    log.info("downloaded %s -> %s", track_id, path)


def _update_inline(session: Session, track_id: str, **fields: object) -> None:
    row = session.get(Download, track_id)
    if row is not None:
        for key, value in fields.items():
            setattr(row, key, value)
        session.flush()


def start_download(session: Session, track_id: str) -> Download:
    row = session.get(Download, track_id)
    if row is None:
        row = Download(track_id=track_id, status="queued")
        session.add(row)
    elif row.status in {"failed", "done"} and not (row.path and Path(row.path).exists()):
        row.status, row.progress, row.error = "queued", 0.0, ""
    session.flush()
    if row.status == "queued":
        session.commit()
        tasks.spawn(f"download:{track_id}", run_download(track_id))
    return row


def delete_download(session: Session, track_id: str) -> bool:
    row = session.get(Download, track_id)
    if row is None:
        return False
    if row.path:
        path = Path(row.path)
        path.unlink(missing_ok=True)
        # Remove the now-empty artist/podcast folder too.
        try:
            path.parent.rmdir()
        except OSError:
            pass
    session.delete(row)
    session.flush()
    write_sources_file(session)
    return True


def resolved_platform(session: Session, track_id: str) -> str:
    row = session.get(ResolvedSource, track_id)
    return row.platform if row else ""
