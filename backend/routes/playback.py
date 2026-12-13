"""Playback: prepare/resolve, streaming (local file or proxied source), history, likes."""

from __future__ import annotations

import logging
from datetime import datetime
from pathlib import Path

import httpx
from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import FileResponse, RedirectResponse, Response, StreamingResponse
from sqlalchemy import select
from sqlalchemy.orm import Session
from starlette.background import BackgroundTask

from database import get_session
from models.db import CacheEntry, PlayEvent, ResolvedSource, Track, utcnow
from models.schemas import LyricsOut, PlaybackInfo, PlayEventIn, StatsOut, TrackOut
from services import lyrics_service, search_rank, stats_service
from services.cache_service import schedule_cache
from services.catbox_service import restore_track, schedule_backup
from services.playback_service import ResolutionFailed, invalidate, resolve
from services.storage_service import cached_path, downloaded_path, touch, track_out, tracks_out

log = logging.getLogger("resonance.routes.playback")
router = APIRouter(prefix="/playback", tags=["playback"])

AUDIO_TYPES = {
    ".mp3": "audio/mpeg",
    ".m4a": "audio/mp4",
    ".mp4": "audio/mp4",
    ".aac": "audio/aac",
    ".webm": "audio/webm",
    ".opus": "audio/ogg",
    ".ogg": "audio/ogg",
    ".flac": "audio/flac",
    ".wav": "audio/wav",
}
_PASS_HEADERS = ("content-type", "content-length", "content-range", "accept-ranges", "last-modified", "etag")


def _get_track(session: Session, track_id: str) -> Track:
    track = session.get(Track, track_id)
    if track is None:
        raise HTTPException(404, "Unknown track")
    return track


def _local_file(session: Session, track_id: str) -> Path | None:
    path = downloaded_path(session, track_id)
    if path:
        return path
    path = cached_path(session, track_id)
    if path:
        entry = session.get(CacheEntry, track_id)
        if entry is not None:
            touch(entry)
    return path


async def _local_or_restored(session: Session, track_id: str) -> Path | None:
    """A local copy, restoring it from the encrypted catbox backup if the cache lost it."""
    local = _local_file(session, track_id)
    if local is None:
        # End this session's read snapshot so it can see the cache row the restore commits.
        session.commit()
        if await restore_track(track_id) is not None:
            local = _local_file(session, track_id)
    return local


@router.get("/track/{track_id}", response_model=TrackOut)
def get_track(track_id: str, session: Session = Depends(get_session)) -> TrackOut:
    return track_out(session, _get_track(session, track_id))


@router.post("/{track_id}/prepare", response_model=PlaybackInfo)
async def prepare(track_id: str, session: Session = Depends(get_session)) -> PlaybackInfo:
    """Resolve ahead of playback (used for the current track and to preload the next one)."""
    track = _get_track(session, track_id)
    local = await _local_or_restored(session, track_id)
    platform = ""
    if local is None:
        try:
            resolved = await resolve(session, track)
            platform = resolved.platform
        except ResolutionFailed as exc:
            raise HTTPException(404, ResolutionFailed.user_message) from exc
    return PlaybackInfo(
        track=track_out(session, track),
        stream_path=f"/playback/{track_id}/stream",
        source_platform=platform or "local",
        from_local=local is not None,
    )


async def _proxy(request: Request, url: str, headers: dict[str, str]) -> Response | None:
    """Relay a remote stream with Range support. Returns None if the URL has expired."""
    upstream_headers = dict(headers)
    if "range" in request.headers:
        upstream_headers["Range"] = request.headers["range"]
    client = httpx.AsyncClient(follow_redirects=True, timeout=httpx.Timeout(30.0, read=60.0))
    try:
        upstream = await client.send(client.build_request("GET", url, headers=upstream_headers), stream=True)
    except httpx.HTTPError as exc:
        await client.aclose()
        log.warning("upstream connect failed: %s", exc)
        return None
    if upstream.status_code in (401, 403, 404, 410):
        await upstream.aclose()
        await client.aclose()
        return None

    async def close() -> None:
        await upstream.aclose()
        await client.aclose()

    out_headers = {k: v for k, v in upstream.headers.items() if k.lower() in _PASS_HEADERS}
    out_headers.setdefault("accept-ranges", "bytes")
    return StreamingResponse(
        upstream.aiter_raw(), status_code=upstream.status_code, headers=out_headers, background=BackgroundTask(close)
    )


@router.get("/{track_id}/stream")
async def stream(track_id: str, request: Request, session: Session = Depends(get_session)) -> Response:
    track = _get_track(session, track_id)
    local = await _local_or_restored(session, track_id)
    if local is not None:
        session.commit()
        schedule_backup(track_id)
        return FileResponse(local, media_type=AUDIO_TYPES.get(local.suffix.lower(), "application/octet-stream"))

    rejected: set[str] = set()
    for attempt in range(3):
        try:
            # 1st: cached resolution; 2nd: fresh URL for the same source (it may simply have
            # expired); 3rd: skip that source entirely and fall through to the next one.
            resolved: ResolvedSource = await resolve(session, track, force=attempt > 0, skip_pages=rejected)
        except ResolutionFailed as exc:
            raise HTTPException(404, ResolutionFailed.user_message) from exc
        url, headers, protocol = resolved.stream_url, dict(resolved.headers or {}), resolved.protocol
        session.commit()
        # Caching starts once playback has actually begun, never ahead of time.
        schedule_cache(track_id)
        if "m3u8" in protocol:
            # HLS can't be relayed as a single seekable byte stream; the player handles
            # the playlist itself. The cached file makes later plays seekable.
            return RedirectResponse(url, status_code=307)
        response = await _proxy(request, url, headers)
        if response is not None:
            return response
        log.info("stream URL for %s (%s) was rejected; re-resolving", track_id, resolved.platform)
        if attempt > 0:
            rejected.add(resolved.page_url)
        invalidate(session, track_id)
        # Release the write lock before the next (slow) yt-dlp lookup, so other requests
        # aren't left waiting on the database meanwhile.
        session.commit()
    raise HTTPException(502, "Couldn't stream this track right now. Try again in a moment.")


@router.post("/history", status_code=204)
def record_play(event: PlayEventIn, session: Session = Depends(get_session)) -> Response:
    _get_track(session, event.track_id)
    resolved = session.get(ResolvedSource, event.track_id)
    local = downloaded_path(session, event.track_id) or cached_path(session, event.track_id)
    now = utcnow()
    session.add(
        PlayEvent(
            track_id=event.track_id,
            played_at=now,
            hour=datetime.now().hour,
            completed=event.completed,
            skipped=event.skipped,
            listened_seconds=event.listened_seconds,
            source_platform="local" if local else (resolved.platform if resolved else ""),
        )
    )
    return Response(status_code=204)


@router.get("/history", response_model=list[TrackOut])
def recent(limit: int = 20, kind: str | None = None, session: Session = Depends(get_session)) -> list[TrackOut]:
    rows = session.execute(select(PlayEvent.track_id).order_by(PlayEvent.played_at.desc()).limit(limit * 6)).scalars()
    seen: list[str] = []
    for track_id in rows:
        if track_id not in seen:
            seen.append(track_id)
    tracks = [t for t in (session.get(Track, i) for i in seen) if t and (kind is None or t.kind == kind)]
    # Two copies of one song (e.g. the catalog's and a video) show once, where last played.
    return tracks_out(session, search_rank.unique(tracks)[:limit])


@router.put("/{track_id}/like", response_model=TrackOut)
def like(track_id: str, session: Session = Depends(get_session)) -> TrackOut:
    track = _get_track(session, track_id)
    track.liked = True
    track.not_interested = False
    return track_out(session, track)


@router.delete("/{track_id}/like", response_model=TrackOut)
def unlike(track_id: str, session: Session = Depends(get_session)) -> TrackOut:
    track = _get_track(session, track_id)
    # Unliking a song unlikes every copy of it, or it would stay in Liked Songs.
    key = search_rank.track_key(track)
    for copy in session.scalars(select(Track).where(Track.liked.is_(True))):
        if copy.id == track.id or search_rank.track_key(copy) == key:
            copy.liked = False
    track.liked = False
    return track_out(session, track)


@router.get("/liked", response_model=list[TrackOut])
def liked(session: Session = Depends(get_session)) -> list[TrackOut]:
    tracks = list(session.scalars(select(Track).where(Track.liked.is_(True)).order_by(Track.updated_at.desc())))
    return tracks_out(session, search_rank.unique(tracks))


@router.get("/stats", response_model=StatsOut)
def listening_stats(days: int = 28, session: Session = Depends(get_session)) -> StatsOut:
    """Top songs, artists and styles for the last `days` days (0 = all time)."""
    return stats_service.stats(session, days=max(days, 0))


@router.get("/{track_id}/lyrics", response_model=LyricsOut)
async def lyrics(track_id: str, session: Session = Depends(get_session)) -> LyricsOut:
    return await lyrics_service.lyrics(session, _get_track(session, track_id))
