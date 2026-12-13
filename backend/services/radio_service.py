"""Song radio: an endless-feeling list of songs like a seed track, used for "Go to song
radio" and for Autoplay when the queue runs out. Built from more by the same artist, songs
of the same style already in the local library, and artists you play alongside it."""

from __future__ import annotations

import logging
import random
from collections import Counter
from datetime import timedelta

from sqlalchemy import select
from sqlalchemy.orm import Session

from models.db import PlayEvent, Track
from models.schemas import TrackOut
from services import browse_service, search_rank
from services.recommend_service import MAX_SONG_SECONDS, classify, split_artists
from services.storage_service import tracks_out, upsert_track

log = logging.getLogger("resonance.radio")

PER_ARTIST = 3
_HOUR = timedelta(hours=1)


def _co_listened_artists(session: Session, seed: Track, limit: int = 3) -> list[str]:
    """Artists played within an hour of the seed track, most often first."""
    seed_artists = set(split_artists(seed.artist))
    times = list(session.scalars(select(PlayEvent.played_at).where(PlayEvent.track_id == seed.id).limit(50)))
    counts: Counter[str] = Counter()
    for t in times:
        window = session.execute(
            select(Track.artist)
            .join(PlayEvent, PlayEvent.track_id == Track.id)
            .where(PlayEvent.played_at.between(t - _HOUR, t + _HOUR), Track.kind == "song")
        ).scalars()
        for artist in window:
            for name in split_artists(artist):
                if name not in seed_artists:
                    counts[name] += 1
    return [name for name, _ in counts.most_common(limit)]


def _same_style(session: Session, seed: Track, genre: str, limit: int = 40) -> list[Track]:
    if not genre:
        return []
    pool = session.scalars(
        select(Track).where(Track.kind == "song", Track.not_interested.is_(False), Track.id != seed.id).limit(2000)
    )
    return [t for t in pool if classify(t) == genre][:limit]


async def radio(
    session: Session,
    seed: Track,
    limit: int = 30,
    *,
    seed_value: int | None = None,
    exclude: list[str] | None = None,
) -> list[TrackOut]:
    """`exclude`: ids already queued; neither they nor other copies of them come back."""
    rng = random.Random(seed_value)
    artist = (split_artists(seed.artist) or [""])[0]
    genre = classify(seed)

    queries = [q for q in [artist, *_co_listened_artists(session, seed)] if q]
    # Search first and write afterwards: holding a database write across slow network
    # calls would block every other request.
    dicts: list[dict] = []
    for query in queries[:4]:
        try:
            results, _ = await browse_service.search_song_dicts(query, limit=10)
        except Exception as error:  # noqa: BLE001 - one failing search must not sink the radio
            log.info("radio search %r failed: %s", query, error)
            continue
        dicts.extend(d for d in results if not (d.get("duration", 0) and d["duration"] > MAX_SONG_SECONDS))
    found = [upsert_track(session, {**d, "kind": "song"}) for d in dicts]

    local = _same_style(session, seed, genre)
    rng.shuffle(local)
    rng.shuffle(found)

    picked: list[Track] = []
    per_artist: Counter[str] = Counter()
    # The seed and every queued song, by song (so a re-upload of the same song is skipped too).
    seen = {search_rank.track_key(seed)}
    seen |= {search_rank.track_key(t) for t in (session.get(Track, i) for i in exclude or []) if t is not None}
    # Alternate fresh finds with library songs of the same style.
    for pair in zip(found + [None] * len(local), local + [None] * len(found), strict=False):
        for track in pair:
            if track is None or track.id == seed.id or track.not_interested or track in picked:
                continue
            song = search_rank.track_key(track)
            key = (split_artists(track.artist) or [""])[0]
            if song in seen or per_artist[key] >= PER_ARTIST:
                continue
            seen.add(song)
            per_artist[key] += 1
            picked.append(track)
        if len(picked) >= limit:
            break
    return tracks_out(session, picked[:limit])
