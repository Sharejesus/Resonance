from __future__ import annotations

import asyncio
from datetime import timedelta

from database import session_scope
from models.db import PlayEvent, Track, utcnow
from services import recommend_service
from services.storage_service import upsert_track


def _track(track_id: str, artist: str, genre: str, popularity: float = 10) -> dict[str, object]:
    return {
        "id": track_id,
        "title": f"{artist} {track_id}",
        "artist": artist,
        "genre": genre,
        "platform": "youtube",
        "popularity": popularity,
    }


def _seed() -> None:
    with session_scope() as session:
        for d in [
            _track("yt:h1", "Heard Artist", "house"),
            _track("yt:h2", "Heard Artist", "house"),
            _track("yt:h3", "Heard Artist", "house"),
            _track("yt:n1", "New Pop Star", "pop"),
            _track("yt:n2", "Metal Band", "metal"),
            _track("yt:skip", "Skipped Guy", "country"),
            _track("yt:skip2", "Skipped Guy", "country"),
            _track("yt:ni", "Heard Artist", "house"),
        ]:
            upsert_track(session, d)
        now = utcnow()
        for i in range(5):
            session.add(PlayEvent(track_id="yt:h1", played_at=now - timedelta(days=5 + i), hour=20, completed=True))
        session.add(PlayEvent(track_id="yt:skip", played_at=now - timedelta(days=4), hour=20, skipped=True))
        session.get(Track, "yt:ni").not_interested = True  # type: ignore[union-attr]


def test_classifier() -> None:
    assert recommend_service.classify(Track(id="x", title="Deep House Mix", genre="", tags=[], album="")) == (
        "electronic"
    )
    assert recommend_service.classify(Track(id="x", title="Song", genre="Hip-Hop", tags=[], album="")) == "hip hop"


def test_profile_and_generation() -> None:
    _seed()
    with session_scope() as session:
        profile = recommend_service.build_profile(session)
        assert profile.artists["heard artist"] > 0
        assert profile.artists["skipped guy"] < 0
        data = asyncio.run(recommend_service.generate(session, enrich=False, seed=1))
    assert data["similar"][0] in {"yt:h1", "yt:h2", "yt:h3"}
    assert "yt:ni" not in data["similar"] + data["exploratory"]
    assert "yt:skip2" not in data["similar"]
    # Exploratory only surfaces artists the user hasn't engaged with, adjacent genres first.
    assert data["exploratory"]
    assert data["exploratory"][0] == "yt:n1"
    assert not {"yt:h2", "yt:h3"} & set(data["exploratory"])
    assert set(data["mixed"]) == set(data["similar"]) | set(data["exploratory"])

    with session_scope() as session:
        assert recommend_service.load(session) is not None
        out = recommend_service.to_output(session, data)
        assert out.mixed


def test_cold_start_uses_popularity() -> None:
    with session_scope() as session:
        upsert_track(session, _track("yt:p1", "A", "pop", popularity=100))
        upsert_track(session, _track("yt:p2", "B", "pop", popularity=5))
        data = asyncio.run(recommend_service.generate(session, enrich=False))
    assert data["similar"][0] == "yt:p1"


def test_long_compilations_are_not_recommended() -> None:
    with session_scope() as session:
        upsert_track(session, {**_track("yt:mix", "DJ", "pop", popularity=1000), "duration": 3 * 3600})
        upsert_track(session, {**_track("yt:song", "Singer", "pop", popularity=5), "duration": 200})
        data = asyncio.run(recommend_service.generate(session, enrich=False))
    assert "yt:mix" not in data["mixed"]
    assert "yt:song" in data["mixed"]
