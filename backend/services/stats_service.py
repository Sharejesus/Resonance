"""Listening stats ("your top songs and artists") from the local play history."""

from __future__ import annotations

from collections import Counter, defaultdict
from datetime import date, datetime, timedelta

from sqlalchemy import select
from sqlalchemy.orm import Session

from models.db import PlayEvent, Track, utcnow
from models.schemas import CountedName, CountedTrack, StatsOut
from services import search_rank
from services.recommend_service import classify, split_artists
from services.storage_service import track_out

TOP = 10


def _streak(days_played: set[date], today: date) -> int:
    """Consecutive days with plays, ending today (or yesterday, if nothing yet today)."""
    day = today if today in days_played else today - timedelta(days=1)
    streak = 0
    while day in days_played:
        streak += 1
        day -= timedelta(days=1)
    return streak


def stats(session: Session, days: int = 28, now: datetime | None = None) -> StatsOut:
    now = now or utcnow()
    query = select(PlayEvent, Track).join(Track, Track.id == PlayEvent.track_id)
    if days > 0:
        query = query.where(PlayEvent.played_at >= now - timedelta(days=days))
    rows = session.execute(query).all()

    # Local hour of day: play events store UTC; the hour column holds local time.
    by_hour = [0] * 24
    track_plays: Counter[tuple[str, str]] = Counter()
    track_secs: defaultdict[tuple[str, str], float] = defaultdict(float)
    artist_plays: Counter[str] = Counter()
    artist_secs: defaultdict[str, float] = defaultdict(float)
    artist_display: dict[str, str] = {}
    artist_art: dict[str, str] = {}
    genre_plays: Counter[str] = Counter()
    genre_secs: defaultdict[str, float] = defaultdict(float)
    # Keyed by song, not by id: plays of every copy of a song add up (search_rank.track_key).
    tracks: dict[tuple[str, str], Track] = {}
    copy_plays: Counter[str] = Counter()
    total_secs = 0.0
    days_played: set[date] = set()

    for event, track in rows:
        listened = max(event.listened_seconds, 0.0)
        total_secs += listened
        by_hour[event.hour % 24] += 1
        days_played.add(event.played_at.date())
        key = search_rank.track_key(track)
        copy_plays[track.id] += 1
        # Show the copy played most often.
        if key not in tracks or copy_plays[track.id] > copy_plays[tracks[key].id]:
            tracks[key] = track
        track_plays[key] += 1
        track_secs[key] += listened
        if track.kind != "song":
            continue
        names = split_artists(track.artist)
        display = [p.strip() for p in track.artist.split(",") if p.strip()]
        for i, name in enumerate(names):
            artist_plays[name] += 1
            artist_secs[name] += listened
            artist_display.setdefault(name, display[i] if i < len(display) else name.title())
            if track.artwork_url:
                artist_art.setdefault(name, track.artwork_url)
        genre = classify(track)
        if genre:
            genre_plays[genre] += 1
            genre_secs[genre] += listened

    def minutes(secs: float) -> float:
        return round(secs / 60, 1)

    return StatsOut(
        days=days,
        plays=len(rows),
        minutes=minutes(total_secs),
        distinct_tracks=len(track_plays),
        distinct_artists=len(artist_plays),
        streak_days=_streak(days_played, now.date()),
        top_tracks=[
            CountedTrack(track=track_out(session, tracks[i]), plays=n, minutes=minutes(track_secs[i]))
            for i, n in track_plays.most_common(TOP)
        ],
        top_artists=[
            CountedName(
                name=artist_display[a], plays=n, minutes=minutes(artist_secs[a]), artwork_url=artist_art.get(a, "")
            )
            for a, n in artist_plays.most_common(TOP)
        ],
        top_genres=[
            CountedName(name=g.title() if g != "r&b" else "R&B", plays=n, minutes=minutes(genre_secs[g]))
            for g, n in genre_plays.most_common(5)
        ],
        by_hour=by_hour,
    )
