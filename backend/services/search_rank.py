"""Orders song search results the way a streaming service does.

1. Relevance: songs whose title/artist match the query come first.
2. Popularity: among matches, the most played songs worldwide lead. Each source reports
   popularity on its own scale (Deezer rank, video views, list position), so it is
   normalised per source; a song found by several sources counts as more popular.
3. You: songs and artists you play often (recently weighs more), and songs you liked, move
   up; songs you keep skipping or marked "not interested" move down.

Covers, live versions, karaoke, sped-up edits and the like sink unless the query asks for them.
"""

from __future__ import annotations

import math
import re
from collections import defaultdict
from collections.abc import Iterable
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from typing import Any, TypeVar

from sqlalchemy import or_, select
from sqlalchemy.orm import Session

from models.db import PlayEvent, Track, utcnow

T = TypeVar("T")

HALF_LIFE_DAYS = 60
HISTORY_DAYS = 365
LONG_SECONDS = 15 * 60

_VERSION = re.compile(
    r"\b(live|cover|karaoke|instrumental|remix|sped\s*up|slowed|nightcore|8d|reverb|acoustic|tribute|"
    r"mashup|1\s*hour|loop|reaction|tutorial|piano\s*version|bass\s*boosted)\b",
    re.I,
)
_ARTIST_SPLIT = re.compile(r",\s*|\s+(?:feat\.?|ft\.?|&|x|and|with)\s+", re.I)
_WORD = re.compile(r"[a-z0-9]+")
_PRIVATE = ("_pop", "_hits")


def norm(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "", (text or "").lower())


def words(text: str) -> list[str]:
    return _WORD.findall((text or "").lower())


def artist_names(artist: str) -> list[str]:
    return [n for n in (norm(a) for a in _ARTIST_SPLIT.split(artist or "")) if n]


_BRACKETS = re.compile(r"\s*[\(\[【《]([^\)\]】》]*)[\)\]】》]")
_FEAT_TAIL = re.compile(r"\s+(?:feat\.?|ft\.?|featuring)\s+.*$", re.I)


def title_key(title: str) -> str:
    """The song's name without labels such as "(feat. X)", "[Official Video]" or
    "(Remastered)", so copies from different sources match. Real versions ("(Live)",
    "(Remix)") keep their label and stay separate songs."""
    bare = _BRACKETS.sub(lambda m: m.group(0) if _VERSION.search(m.group(1)) else "", title or "")
    return norm(_FEAT_TAIL.sub("", bare)) or norm(title)


def song_key(artist: str, title: str) -> tuple[str, str]:
    names = artist_names(artist)
    return (names[0] if names else "", title_key(title))


# ---------------------------------------------------------------------------
# Merging the sources
# ---------------------------------------------------------------------------


def merge_sources(groups: list[list[dict[str, Any]]]) -> list[dict[str, Any]]:
    """One entry per song, preferring the first group's metadata (the catalog's is cleanest).

    Each entry gets `_pop` (0-1, its best popularity within any source) and `_hits` (how
    many sources returned it)."""
    merged: dict[tuple[str, str], dict[str, Any]] = {}
    for group in groups:
        if not group:
            continue
        top = max((float(t.get("popularity") or 0) for t in group), default=0.0)
        for position, track in enumerate(group):
            # The source's own order already blends relevance and popularity.
            by_position = 1 - position / len(group)
            raw = float(track.get("popularity") or 0)
            by_count = math.log1p(raw) / math.log1p(top) if top > 0 else by_position
            pop = 0.6 * by_count + 0.4 * by_position
            key = song_key(track.get("artist", ""), track.get("title", ""))
            if not key[1]:
                continue
            if key in merged:
                entry = merged[key]
                entry["_hits"] += 1
                entry["_pop"] = max(entry["_pop"], pop)
            else:
                merged[key] = {**track, "_pop": pop, "_hits": 1}
    return list(merged.values())


# ---------------------------------------------------------------------------
# The listener
# ---------------------------------------------------------------------------


@dataclass
class Taste:
    songs: dict[tuple[str, str], float] = field(default_factory=dict)  # 0-1
    artists: dict[str, float] = field(default_factory=dict)  # 0-1
    liked: set[tuple[str, str]] = field(default_factory=set)
    unwanted: set[tuple[str, str]] = field(default_factory=set)


def taste(session: Session, now: datetime | None = None) -> Taste:
    """What this user plays, from their history (recent plays count more)."""
    now = now or utcnow()
    since = now - timedelta(days=HISTORY_DAYS)
    song_weight: dict[tuple[str, str], float] = defaultdict(float)
    artist_weight: dict[str, float] = defaultdict(float)
    rows = session.execute(
        select(Track.artist, Track.title, PlayEvent.played_at, PlayEvent.completed, PlayEvent.skipped)
        .join(PlayEvent, PlayEvent.track_id == Track.id)
        .where(PlayEvent.played_at >= since, Track.kind == "song")
    )
    for artist, title, played_at, completed, skipped in rows:
        decay = 0.5 ** (max(0.0, (now - played_at).total_seconds()) / 86400 / HALF_LIFE_DAYS)
        value = (-0.5 if skipped else 1.0 if completed else 0.5) * decay
        song_weight[song_key(artist, title)] += value
        for name in artist_names(artist):
            artist_weight[name] += value
    result = Taste()
    result.songs = _scaled(song_weight)
    result.artists = _scaled(artist_weight)
    for artist, title, liked in session.execute(
        select(Track.artist, Track.title, Track.liked).where(
            Track.kind == "song", or_(Track.liked.is_(True), Track.not_interested.is_(True))
        )
    ):
        (result.liked if liked else result.unwanted).add(song_key(artist, title))
    return result


def _scaled(weights: dict[Any, float]) -> dict[Any, float]:
    top = max((w for w in weights.values() if w > 0), default=0.0)
    if top <= 0:
        return {k: min(0.0, w) for k, w in weights.items() if w < 0}
    return {k: math.log1p(max(w, 0)) / math.log1p(top) if w > 0 else max(-1.0, w) for k, w in weights.items()}


# ---------------------------------------------------------------------------
# Scoring
# ---------------------------------------------------------------------------


def relevance(query: str, track: dict[str, Any]) -> float:
    """0-1: how much of the query the song's title, artist and album cover."""
    q_words = words(query)
    if not q_words:
        return 0.0
    title, artist = track.get("title", ""), track.get("artist", "")
    have = set(words(f"{title} {artist} {track.get('album', '')}"))
    found = sum(1 for w in q_words if w in have)
    # The last word may still be being typed.
    if q_words[-1] not in have and any(h.startswith(q_words[-1]) for h in have):
        found += 0.7
    score = found / len(q_words)
    q = norm(query)
    t, a = norm(title), norm(artist)
    if q and (q in (t, a, a + t, t + a) or q in artist_names(artist)):
        score += 0.25  # exact song, artist, or "artist title"
    elif q and t.startswith(q):
        score += 0.1
    return min(score, 1.25) / 1.25


def score(query: str, track: dict[str, Any], groups: int, you: Taste | None) -> float:
    rel = relevance(query, track)
    value = 3.0 * rel
    value += 1.2 * float(track.get("_pop", 0))
    if groups > 1:
        value += 0.5 * (int(track.get("_hits", 1)) - 1) / (groups - 1)
    if rel < 0.5:
        value -= 1.0  # barely related: never above a real match
    title = track.get("title", "")
    if _VERSION.search(title) and not _VERSION.search(query):
        value -= 1.0
    duration = float(track.get("duration") or 0)
    if duration > LONG_SECONDS and not re.search(r"\b(mix|album|hour|set)\b", query, re.I):
        value -= 1.0
    if you is not None:
        key = song_key(track.get("artist", ""), title)
        value += 1.5 * you.songs.get(key, 0.0)
        value += 0.8 * max((you.artists.get(n, 0.0) for n in artist_names(track.get("artist", ""))), default=0.0)
        if key in you.liked:
            value += 0.6
        if key in you.unwanted:
            value -= 2.0
    return value


def rank(query: str, tracks: list[dict[str, Any]], groups: int, you: Taste | None = None) -> list[dict[str, Any]]:
    ordered = sorted(tracks, key=lambda t: score(query, t, groups, you), reverse=True)
    return [strip(t) for t in ordered]


def strip(track: dict[str, Any]) -> dict[str, Any]:
    return {k: v for k, v in track.items() if k not in _PRIVATE}


def artist_order(query: str, names: Iterable[str], you: Taste | None) -> dict[str, float]:
    """Sort key for artists: name match first, then how much you play them."""
    q = norm(query)
    out: dict[str, float] = {}
    for name in names:
        n = norm(name)
        value = 3.0 if n == q else 2.0 if q and (q in n or n in q) else 0.0
        if you is not None:
            value += you.artists.get(n, 0.0)
        out[name] = value
    return out


# ---------------------------------------------------------------------------
# One entry per song everywhere (history, stats, mixes, radio, likes...)
# ---------------------------------------------------------------------------


def track_key(track: Any) -> tuple[str, str]:
    """Identifies a song across its copies (the catalog's, a video, a SoundCloud upload).
    Works on Track rows and on result dicts; podcast episodes are only ever themselves."""
    get = track.get if isinstance(track, dict) else lambda name, default="": getattr(track, name, default)
    if get("kind", "song") == "episode":
        return ("episode", str(get("id", "")))
    key = song_key(get("artist", "") or "", get("title", "") or "")
    return key if key[1] else ("id", str(get("id", "")))


def unique(tracks: Iterable[T]) -> list[T]:
    """Keeps the first copy of each song, in order."""
    seen: set[tuple[str, str]] = set()
    out: list[T] = []
    for track in tracks:
        key = track_key(track)
        if key not in seen:
            seen.add(key)
            out.append(track)
    return out
