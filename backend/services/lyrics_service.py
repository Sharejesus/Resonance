"""Song lyrics from LRCLIB (lrclib.net), a free lyrics database that needs no account.

Only the title, artist and duration are sent. Results, including "not found", are kept in
the local database, so each track is looked up at most once (misses are retried weekly).
"""

from __future__ import annotations

import logging
import re
from datetime import timedelta
from typing import Any

import httpx
from sqlalchemy.orm import Session

from models.db import Lyrics, Track, utcnow
from models.schemas import LyricLine, LyricsOut
from services import browse_service

log = logging.getLogger("resonance.lyrics")

API = "https://lrclib.net/api"
RETRY_MISSES_AFTER = timedelta(days=7)
_STAMP = re.compile(r"\[(\d+):(\d+(?:[.:]\d+)?)\]")
_FEAT = re.compile(r"\s*[\(\[]?(feat\.?|ft\.?|featuring)\s.*$", re.I)


def parse_lrc(text: str) -> list[LyricLine]:
    """Parses LRC lines like `[01:02.50]words`; a line may carry several timestamps."""
    lines: list[LyricLine] = []
    for raw in text.splitlines():
        stamps = list(_STAMP.finditer(raw))
        if not stamps:
            continue
        words = raw[stamps[-1].end() :].strip()
        for m in stamps:
            seconds = float(m.group(2).replace(":", "."))
            lines.append(LyricLine(time=int(m.group(1)) * 60 + seconds, text=words))
    lines.sort(key=lambda line: line.time)
    return lines


def _query(track: Track) -> tuple[str, str]:
    title = _FEAT.sub("", browse_service.clean_title(track.title)).strip()
    artist = re.split(r",\s*|\s+(?:feat\.?|ft\.?|&|x)\s+", track.artist, flags=re.I)[0].strip()
    return title, artist


def _pick(results: list[dict[str, Any]], duration: float) -> dict[str, Any] | None:
    usable = [r for r in results if r.get("syncedLyrics") or r.get("plainLyrics") or r.get("instrumental")]
    if not usable:
        return None
    if duration <= 0:
        return usable[0]
    # Prefer synced lyrics, then the closest length (a different edit has different timings).
    return min(usable, key=lambda r: (not r.get("syncedLyrics"), abs(float(r.get("duration") or 0) - duration)))


async def fetch(track: Track) -> dict[str, Any] | None:
    title, artist = _query(track)
    if not title:
        return None
    headers = {"User-Agent": browse_service.USER_AGENT}
    async with httpx.AsyncClient(timeout=15, headers=headers) as client:
        params: dict[str, Any] = {"track_name": title, "artist_name": artist}
        if track.duration > 0:
            exact = await client.get(f"{API}/get", params={**params, "duration": round(track.duration)})
            if exact.status_code == 200:
                found = _pick([exact.json()], track.duration)
                if found:
                    return found
        resp = await client.get(f"{API}/search", params=params if artist else {"q": title})
        resp.raise_for_status()
        results = resp.json()
        return _pick(results if isinstance(results, list) else [], track.duration)


def _out(row: Lyrics) -> LyricsOut:
    synced = parse_lrc(row.synced) if row.synced else []
    found = bool(synced or row.plain or row.instrumental)
    return LyricsOut(
        track_id=row.track_id,
        found=found,
        instrumental=row.instrumental,
        synced=synced,
        plain=row.plain,
        source="LRCLIB" if found else "",
    )


async def lyrics(session: Session, track: Track) -> LyricsOut:
    row = session.get(Lyrics, track.id)
    fresh_miss = row is not None and not (row.synced or row.plain or row.instrumental)
    if row is not None and not (fresh_miss and utcnow() - row.fetched_at > RETRY_MISSES_AFTER):
        return _out(row)
    if track.kind != "song":
        return LyricsOut(track_id=track.id)
    try:
        found = await fetch(track)
    except (httpx.HTTPError, ValueError) as error:
        # Offline or the service is down: say "not found" without remembering it.
        log.info("lyrics lookup failed for %s: %s", track.id, error)
        return LyricsOut(track_id=track.id)
    if row is None:
        row = Lyrics(track_id=track.id)
        session.add(row)
    row.synced = (found or {}).get("syncedLyrics") or ""
    row.plain = (found or {}).get("plainLyrics") or ""
    row.instrumental = bool((found or {}).get("instrumental"))
    row.fetched_at = utcnow()
    session.flush()
    return _out(row)
