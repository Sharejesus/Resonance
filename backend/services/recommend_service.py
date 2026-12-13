"""Local "For You" recommendations built only from this machine's listening history."""

from __future__ import annotations

import asyncio
import json
import logging
import math
import random
import re
from collections import Counter, defaultdict
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from typing import Any

import httpx
from sqlalchemy import select
from sqlalchemy.orm import Session

from config import get_paths
from models.db import PlayEvent, Podcast, Track, utcnow
from models.schemas import RecommendationsOut
from services import browse_service, search_rank
from services import yt_dlp_service as ytdlp
from services.storage_service import podcast_out, tracks_out, upsert_podcast, upsert_track

log = logging.getLogger("resonance.recommend")

# Small keyword classifier: genre -> (keywords, typical energy 0..1).
GENRES: dict[str, tuple[tuple[str, ...], float]] = {
    "metal": (("metal", "metalcore", "deathcore", "thrash"), 0.92),
    "electronic": (
        (
            "edm",
            "house",
            "techno",
            "trance",
            "dubstep",
            "electro",
            "electronic",
            "dance",
            "drum and bass",
            "dnb",
            "synthwave",
            "disco",
        ),
        0.8,
    ),
    "latin": (("reggaeton", "latin", "salsa", "bachata", "cumbia", "corrido"), 0.78),
    "hip hop": (("rap", "hip hop", "hip-hop", "trap", "drill", "grime"), 0.72),
    "rock": (("rock", "punk", "grunge", "alternative", "emo"), 0.75),
    "pop": (("pop", "k-pop", "kpop", "j-pop", "top 40"), 0.65),
    "reggae": (("reggae", "dancehall", "ska"), 0.6),
    "country": (("country", "bluegrass", "americana"), 0.55),
    "indie": (("indie", "bedroom pop", "shoegaze"), 0.5),
    "r&b": (("r&b", "rnb", "soul", "neo soul", "funk"), 0.5),
    "jazz": (("jazz", "swing", "bebop", "bossa"), 0.4),
    "folk": (("folk", "acoustic", "singer-songwriter"), 0.35),
    "lofi": (("lofi", "lo-fi", "chillhop", "study beats"), 0.3),
    "classical": (("classical", "orchestra", "symphony", "sonata", "baroque", "concerto"), 0.25),
    "ambient": (("ambient", "chillout", "meditation", "sleep", "new age"), 0.15),
}

ADJACENT: dict[str, list[str]] = {
    "metal": ["rock"],
    "electronic": ["pop", "hip hop", "ambient", "latin"],
    "latin": ["pop", "reggae", "electronic"],
    "hip hop": ["r&b", "pop", "electronic"],
    "rock": ["indie", "metal", "folk"],
    "pop": ["r&b", "electronic", "indie", "latin"],
    "reggae": ["latin", "hip hop"],
    "country": ["folk", "rock"],
    "indie": ["rock", "folk", "pop"],
    "r&b": ["hip hop", "pop", "jazz"],
    "jazz": ["r&b", "classical", "lofi"],
    "folk": ["indie", "country"],
    "lofi": ["jazz", "ambient", "hip hop"],
    "classical": ["ambient", "jazz"],
    "ambient": ["lofi", "classical", "electronic"],
}

HALF_LIFE_DAYS = 14
HISTORY_WINDOW = timedelta(days=120)
TOTAL = 30
SIMILAR_SHARE = 0.7
MAX_SONG_SECONDS = 15 * 60


def classify(track: Track) -> str:
    text = " ".join([track.genre, " ".join(track.tags or []), track.title, track.album]).lower()
    best, best_hits = "", 0
    for genre, (keywords, _) in GENRES.items():
        hits = sum(1 for k in keywords if re.search(rf"(?<!\w){re.escape(k)}(?!\w)", text))
        # The explicit genre field outranks words that happen to appear in a title.
        if track.genre and any(k in track.genre.lower() for k in keywords):
            hits += 3
        if hits > best_hits:
            best, best_hits = genre, hits
    return best


def energy(genre: str) -> float:
    return GENRES.get(genre, ((), 0.5))[1]


def hour_bucket(hour: int) -> str:
    if 5 <= hour < 12:
        return "morning"
    if 12 <= hour < 17:
        return "afternoon"
    if 17 <= hour < 22:
        return "evening"
    return "night"


def split_artists(artist: str) -> list[str]:
    parts = re.split(r",\s*|\s+(?:feat\.?|ft\.?|&|x)\s+", artist, flags=re.I)
    return [p.strip().lower() for p in parts if p.strip()]


@dataclass
class Profile:
    artists: Counter[str] = field(default_factory=Counter)
    genres: Counter[str] = field(default_factory=Counter)
    hour_genres: dict[str, Counter[str]] = field(default_factory=lambda: defaultdict(Counter))
    podcast_genres: Counter[str] = field(default_factory=Counter)
    energy_sum: float = 0.0
    energy_weight: float = 0.0
    played_ids: set[str] = field(default_factory=set)
    recent_ids: set[str] = field(default_factory=set)
    recent_keys: set[tuple[str, str]] = field(default_factory=set)

    @property
    def target_energy(self) -> float:
        return self.energy_sum / self.energy_weight if self.energy_weight > 0 else 0.55

    @property
    def empty(self) -> bool:
        return not self.artists and not self.genres


def build_profile(session: Session, now: datetime | None = None) -> Profile:
    now = now or utcnow()
    profile = Profile()
    events = session.execute(
        select(PlayEvent, Track)
        .join(Track, Track.id == PlayEvent.track_id)
        .where(PlayEvent.played_at >= now - HISTORY_WINDOW)
    ).all()
    for event, track in events:
        profile.played_ids.add(track.id)
        if now - event.played_at < timedelta(days=2):
            profile.recent_ids.add(track.id)
            profile.recent_keys.add(search_rank.track_key(track))
        age_days = max((now - event.played_at).total_seconds() / 86400, 0)
        decay = 0.5 ** (age_days / HALF_LIFE_DAYS)
        outcome = 1.0 if event.completed else -0.6 if event.skipped else 0.3
        weight = decay * outcome
        genre = classify(track)
        if track.kind == "episode":
            if track.genre:
                profile.podcast_genres[track.genre] += weight
            continue
        for artist in split_artists(track.artist):
            profile.artists[artist] += weight
        if genre:
            profile.genres[genre] += weight
            profile.hour_genres[hour_bucket(event.hour)][genre] += weight
            if weight > 0:
                profile.energy_sum += energy(genre) * weight
                profile.energy_weight += weight
    for track in session.scalars(select(Track).where(Track.liked.is_(True), Track.kind == "song")):
        for artist in split_artists(track.artist):
            profile.artists[artist] += 1.5
        if genre := classify(track):
            profile.genres[genre] += 1.0
    for track in session.scalars(select(Track).where(Track.not_interested.is_(True))):
        for artist in split_artists(track.artist):
            profile.artists[artist] -= 1.5
        if genre := classify(track):
            profile.genres[genre] -= 0.5
    for podcast in session.scalars(select(Podcast).where(Podcast.followed.is_(True))):
        if podcast.genre:
            profile.podcast_genres[podcast.genre] += 2.0
    return profile


def similar_score(track: Track, profile: Profile, bucket: str) -> float:
    genre = classify(track)
    artist_score = sum(profile.artists.get(a, 0.0) for a in split_artists(track.artist))
    score = artist_score * 2.0 + profile.genres.get(genre, 0.0)
    score += profile.hour_genres.get(bucket, Counter()).get(genre, 0.0) * 0.5
    score -= abs(energy(genre) - profile.target_energy) * 2.0 if genre else 0.5
    if track.liked:
        score += 1.0
    return score


def exploratory_score(track: Track, profile: Profile) -> float:
    genre = classify(track)
    if any(profile.artists.get(a, 0.0) != 0 for a in split_artists(track.artist)):
        return -math.inf  # exploratory means artists the user hasn't engaged with yet
    top = [g for g, w in profile.genres.most_common(3) if w > 0]
    adjacent = {a for g in top for a in ADJACENT.get(g, [])}
    score = 0.0
    if genre in top:
        score += 1.5
    elif genre in adjacent:
        score += 2.0
    elif genre:
        score -= 1.0
    score -= abs(energy(genre) - profile.target_energy) * 1.5
    score += min(math.log10(track.popularity + 1), 7) * 0.1
    return score


async def _enrich_pool(session: Session, profile: Profile) -> None:
    """Pull fresh candidates from the app's own sources for the profile's artists and genres."""
    queries: list[str] = [a for a, w in profile.artists.most_common(3) if w > 0]
    top_genres = [g for g, w in profile.genres.most_common(2) if w > 0]
    for genre in top_genres:
        queries.append(f"best {genre} songs")
        for adjacent in ADJACENT.get(genre, [])[:1]:
            queries.append(f"{adjacent} new artists")
    if not queries:
        queries = [f"popular songs {datetime.now().year}"]
    results = await asyncio.gather(
        *(browse_service.search_song_dicts(q, ["youtube", "soundcloud"], limit=10) for q in queries[:6]),
        return_exceptions=True,
    )
    for query, result in zip(queries, results, strict=False):
        if isinstance(result, BaseException):
            log.info("enrichment query '%s' failed: %s", query, result)
            continue
        for d in result[0]:
            # Remember which query surfaced the track; it is a weak genre signal for classify().
            d.setdefault("tags", [query])
            upsert_track(session, d)


def _candidate_pool(session: Session, profile: Profile) -> list[Track]:
    rows = session.scalars(select(Track).where(Track.kind == "song", Track.not_interested.is_(False)).limit(3000))
    # Hour-long "top hits" compilations rank high in searches but aren't songs.
    # One copy per song, and none of a song played in the last two days, whichever copy it was.
    return search_rank.unique(
        t for t in rows if search_rank.track_key(t) not in profile.recent_keys and not t.duration > MAX_SONG_SECONDS
    )


async def generate(session: Session, *, enrich: bool = True, seed: int | None = None) -> dict[str, Any]:
    profile = build_profile(session)
    if enrich:
        try:
            await _enrich_pool(session, profile)
        except (ytdlp.YtDlpError, httpx.HTTPError) as exc:
            log.warning("candidate enrichment failed: %s", exc)
    pool = _candidate_pool(session, profile)
    bucket = hour_bucket(datetime.now().hour)
    rng = random.Random(seed)

    n_similar = round(TOTAL * SIMILAR_SHARE)
    if profile.empty:
        ranked = sorted(pool, key=lambda t: -t.popularity)
        similar, exploratory = ranked[:n_similar], ranked[n_similar:TOTAL]
    else:
        # A little jitter keeps the daily refresh from serving an identical list.
        scored = sorted(pool, key=lambda t: -(similar_score(t, profile, bucket) + rng.random() * 0.3))
        similar = [t for t in scored if similar_score(t, profile, bucket) > 0][:n_similar]
        chosen = {t.id for t in similar}
        explore_ranked = sorted(
            (t for t in pool if t.id not in chosen),
            key=lambda t: -(exploratory_score(t, profile) + rng.random() * 0.3),
        )
        exploratory = [t for t in explore_ranked if exploratory_score(t, profile) > -math.inf][: TOTAL - len(similar)]
    similar = _limit_per_artist(similar, 3)
    exploratory = _limit_per_artist(exploratory, 2)

    mixed: list[Track] = []
    si, ei = iter(similar), iter(exploratory)
    for i in range(len(similar) + len(exploratory)):
        # Every 10 slots: 7 similar, 3 exploratory, exploratory spread through the list.
        source = ei if i % 10 in (2, 5, 8) else si
        item = next(source, None) or next(si, None) or next(ei, None)
        if item is None:
            break
        mixed.append(item)

    episodes = _new_episodes(session)
    podcasts = await _similar_podcasts(session, profile)
    data = {
        "generated_at": utcnow().isoformat(),
        "similar": [t.id for t in similar],
        "exploratory": [t.id for t in exploratory],
        "mixed": [t.id for t in mixed],
        "new_episodes": [t.id for t in episodes],
        "podcasts": [p.id for p in podcasts],
    }
    get_paths().recommendations_file.write_text(json.dumps(data, indent=2), encoding="utf-8")
    return data


def _limit_per_artist(tracks: list[Track], limit: int) -> list[Track]:
    counts: Counter[str] = Counter()
    result = []
    for track in tracks:
        key = track.artist.lower()
        if counts[key] < limit:
            counts[key] += 1
            result.append(track)
    return result


def _new_episodes(session: Session) -> list[Track]:
    followed = [p.id for p in session.scalars(select(Podcast).where(Podcast.followed.is_(True)))]
    if not followed:
        return []
    played = set(session.scalars(select(PlayEvent.track_id).where(PlayEvent.completed.is_(True))))
    episodes = session.scalars(
        select(Track)
        .where(Track.podcast_id.in_(followed), Track.not_interested.is_(False))
        .order_by(Track.published_at.desc())
        .limit(60)
    )
    result, per_show = [], Counter[str]()
    for ep in episodes:
        if ep.id in played or per_show[ep.podcast_id] >= 3:
            continue
        per_show[ep.podcast_id] += 1
        result.append(ep)
    return result[:12]


async def _similar_podcasts(session: Session, profile: Profile) -> list[Podcast]:
    genres = [g for g, w in profile.podcast_genres.most_common(2) if w > 0]
    if not genres:
        return []
    followed = set(session.scalars(select(Podcast.id).where(Podcast.followed.is_(True))))
    found: list[Podcast] = []
    for genre in genres:
        try:
            dicts = await browse_service.itunes_podcast_search(genre, limit=10)
        except httpx.HTTPError as exc:
            log.info("similar podcast lookup failed: %s", exc)
            continue
        for d in dicts:
            if d["id"] not in followed and all(p.id != d["id"] for p in found):
                found.append(upsert_podcast(session, d))
    return found[:8]


def _is_stale(data: dict[str, Any]) -> bool:
    try:
        generated = datetime.fromisoformat(data["generated_at"])
    except (KeyError, ValueError):
        return True
    return utcnow() - generated > timedelta(hours=24)


def load(session: Session) -> dict[str, Any] | None:
    path = get_paths().recommendations_file
    if not path.exists():
        return None
    try:
        data: dict[str, Any] = json.loads(path.read_text(encoding="utf-8"))
    except ValueError:
        return None
    return None if _is_stale(data) else data


def to_output(session: Session, data: dict[str, Any]) -> RecommendationsOut:
    def tracks(key: str) -> list[Track]:
        rows = [session.get(Track, i) for i in data.get(key, [])]
        return search_rank.unique(t for t in rows if t is not None and not t.not_interested)

    podcasts = [p for p in (session.get(Podcast, i) for i in data.get("podcasts", [])) if p is not None]
    return RecommendationsOut(
        generated_at=datetime.fromisoformat(data["generated_at"]),
        similar=tracks_out(session, tracks("similar")),
        exploratory=tracks_out(session, tracks("exploratory")),
        mixed=tracks_out(session, tracks("mixed")),
        new_episodes=tracks_out(session, tracks("new_episodes")),
        podcasts=[podcast_out(p) for p in podcasts],
    )


async def recommendations(session: Session, refresh: bool = False) -> RecommendationsOut:
    data = None if refresh else load(session)
    if data is None:
        data = await generate(session)
    return to_output(session, data)
