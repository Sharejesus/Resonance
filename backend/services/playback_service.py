"""Source resolution chain (catalog metadata -> YouTube -> SoundCloud) and resolved-URL caching."""

from __future__ import annotations

import logging
import re
from collections.abc import Awaitable, Callable
from datetime import timedelta
from typing import Any

from sqlalchemy.orm import Session

from models.db import ResolvedSource, Track, utcnow
from services import yt_dlp_service as ytdlp
from services.browse_service import CATALOG_PLATFORMS, _norm, soundcloud_track, youtube_track

log = logging.getLogger("resonance.playback")


class ResolutionFailed(Exception):
    user_message = "Couldn't find this track. Try again later or search for an alternative."


_VERSION_WORDS = ("live", "cover", "remix", "karaoke", "instrumental", "sped up", "slowed", "nightcore", "8d")


def match_score(track: Track, candidate: dict[str, Any]) -> float:
    """How likely a search hit is the same recording as `track` (higher is better)."""
    want = set(re.findall(r"\w+", f"{track.artist} {track.title}".lower()))
    have = set(re.findall(r"\w+", f"{candidate.get('artist', '')} {candidate.get('title', '')}".lower()))
    score = len(want & have) / max(len(want), 1) * 10
    if _norm(track.title) and _norm(track.title) in _norm(candidate.get("title", "")):
        score += 5
    original = f"{track.title} {track.album}".lower()
    candidate_title = str(candidate.get("title", "")).lower()
    for word in _VERSION_WORDS:
        if word in candidate_title and word not in original:
            score -= 6
    if track.duration and candidate.get("duration"):
        delta = abs(track.duration - float(candidate["duration"]))
        score += 4 if delta <= 5 else 2 if delta <= 15 else -4 if delta > 60 else 0
    return score


async def _search_candidate(track: Track, source: str, exclude: str = "") -> str | None:
    if track.kind == "episode":
        query = f"{track.podcast_name or track.artist} {track.title}"
    else:
        query = f"{track.artist} {track.title}".strip()
        if source == "youtube":
            # "audio" biases results toward static-image uploads/Topic tracks without the
            # intros and outros that music videos add.
            query += " audio"
    entries = await ytdlp.search(query, source, limit=6)
    convert = soundcloud_track if source == "soundcloud" else youtube_track
    hits = [h for i, e in enumerate(entries) if (h := convert(e, i)) and h["source_url"] != exclude]
    if not hits:
        return None
    best = max(hits, key=lambda h: match_score(track, h))
    if match_score(track, best) < 3:
        log.info("best %s match for %s scored too low; skipping", source, track.id)
        return None
    return str(best["source_url"])


Step = tuple[str, Callable[[], Awaitable[str | None]]]


def candidates(track: Track) -> list[Step]:
    """(platform, lazy page-url lookup) in priority order; search steps only run if reached."""

    def fixed(url: str) -> Callable[[], Awaitable[str | None]]:
        async def get() -> str | None:
            return url or None

        return get

    def search(source: str, exclude: str = "") -> Callable[[], Awaitable[str | None]]:
        return lambda: _search_candidate(track, source, exclude)

    if track.platform == "rss" and track.source_url:
        return [("rss", fixed(track.source_url)), ("youtube", search("youtube"))]
    if track.platform in CATALOG_PLATFORMS:
        # Catalogs (Spotify, Deezer, iTunes) are for discovery only: they contribute
        # metadata, never audio, so the chain starts at the first source with public audio.
        return [("youtube", search("youtube")), ("soundcloud", search("soundcloud"))]
    if track.platform == "youtube":
        steps: list[Step] = [("youtube", fixed(track.source_url))]
        if track.kind == "song":
            steps.append(("youtube", search("youtube", exclude=track.source_url)))
        steps.append(("soundcloud", search("soundcloud")))
        return steps
    if track.platform == "soundcloud":
        return [("soundcloud", fixed(track.source_url)), ("youtube", search("youtube"))]
    return [("youtube", search("youtube")), ("soundcloud", search("soundcloud"))]


def _direct_stream(url: str) -> ytdlp.StreamInfo:
    # Podcast enclosures are plain public files; no extraction needed and they don't expire.
    return ytdlp.StreamInfo(
        page_url=url,
        url=url,
        protocol="https",
        ext=url.rsplit(".", 1)[-1].split("?")[0][:4] or "mp3",
        abr=0.0,
        headers={},
        expires_at=utcnow() + timedelta(days=7),
    )


def cached_resolution(session: Session, track_id: str) -> ResolvedSource | None:
    row = session.get(ResolvedSource, track_id)
    if row and row.expires_at > utcnow():
        return row
    return None


def invalidate(session: Session, track_id: str) -> None:
    row = session.get(ResolvedSource, track_id)
    if row is not None:
        session.delete(row)
        session.flush()


async def resolve(
    session: Session, track: Track, *, force: bool = False, skip_pages: set[str] | None = None
) -> ResolvedSource:
    """Walk the source chain. `skip_pages` holds page URLs whose media was already rejected."""
    skip_pages = skip_pages or set()
    if not force and not skip_pages:
        hit = cached_resolution(session, track.id)
        if hit is not None:
            return hit
    errors: list[str] = []
    for platform, lookup in candidates(track):
        try:
            page_url = await lookup()
        except ytdlp.YtDlpError as exc:
            # A failing search step must not abort the chain; record it and move on.
            log.warning("candidate search on %s failed (%s); continuing", platform, exc.kind)
            errors.append(f"{platform} search: {exc.kind}")
            continue
        if not page_url:
            errors.append(f"{platform}: no match")
            continue
        if page_url in skip_pages:
            errors.append(f"{platform}: media rejected earlier")
            continue
        try:
            info = _direct_stream(page_url) if platform == "rss" else await ytdlp.extract_stream(page_url)
        except ytdlp.YtDlpError as exc:
            log.warning("source %s failed for %s (%s): %s", platform, track.id, exc.kind, str(exc)[:200])
            errors.append(f"{platform}: {exc.kind}")
            continue
        row = session.get(ResolvedSource, track.id) or ResolvedSource(track_id=track.id)
        row.platform = platform
        row.page_url = page_url
        row.stream_url = info.url
        row.protocol = info.protocol
        row.headers = info.headers
        row.ext = info.ext
        row.abr = info.abr
        row.expires_at = info.expires_at
        row.resolved_at = utcnow()
        session.add(row)
        if info.abr:
            track.quality_kbps = info.abr
        _enrich(track, info.info)
        session.flush()
        if errors:
            log.info("resolved %s via %s after fallbacks: %s", track.id, platform, "; ".join(errors))
        else:
            log.info("resolved %s via %s", track.id, platform)
        return row
    log.error("all sources failed for %s (%s - %s): %s", track.id, track.artist, track.title, "; ".join(errors))
    raise ResolutionFailed("; ".join(errors))


def _enrich(track: Track, info: dict[str, Any]) -> None:
    """Full extraction carries genre/tags that flat search results lack; keep them for recommendations."""
    if not info:
        return
    genre = info.get("genre") or (info.get("genres") or [None])[0]
    if genre and not track.genre:
        track.genre = str(genre)
    tags = [str(t) for t in (info.get("tags") or []) + (info.get("categories") or []) if t]
    if tags and not track.tags:
        track.tags = tags[:25]
    if info.get("album") and not track.album:
        track.album = str(info["album"])
    if info.get("duration") and not track.duration:
        track.duration = float(info["duration"])
