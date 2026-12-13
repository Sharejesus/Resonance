from __future__ import annotations

from datetime import timedelta

from database import session_scope
from models.db import PlayEvent, utcnow
from services import browse_service, lyrics_service
from services.storage_service import upsert_track


def _track(track_id: str, title: str, artist: str = "Daft Punk", **extra: object) -> None:
    with session_scope() as session:
        upsert_track(session, {"id": track_id, "title": title, "artist": artist, "platform": "youtube", **extra})


def _play(track_id: str, *, ago: timedelta = timedelta(0), seconds: float = 180, hour: int = 20) -> None:
    with session_scope() as session:
        session.add(PlayEvent(track_id=track_id, played_at=utcnow() - ago, hour=hour, listened_seconds=seconds))


def test_parse_lrc_handles_several_stamps_and_sorts() -> None:
    lines = lyrics_service.parse_lrc("[ar:x]\n[00:12.50]Second\n[00:01.00][01:00.25]Chorus\nno stamp")
    assert [(round(line.time, 2), line.text) for line in lines] == [
        (1.0, "Chorus"),
        (12.5, "Second"),
        (60.25, "Chorus"),
    ]


def test_lyrics_are_looked_up_once_and_cached(client, monkeypatch) -> None:
    _track("yt:1", "One More Time (Official Video)", duration=320)
    calls: list[str] = []

    async def fake_fetch(track):  # type: ignore[no-untyped-def]
        calls.append(track.id)
        assert lyrics_service._query(track) == ("One More Time", "Daft Punk")
        return {"syncedLyrics": "[00:05.00]One more time", "plainLyrics": "One more time"}

    monkeypatch.setattr(lyrics_service, "fetch", fake_fetch)
    first = client.get("/playback/yt:1/lyrics").json()
    assert first["found"] and first["synced"] == [{"time": 5.0, "text": "One more time"}]
    assert client.get("/playback/yt:1/lyrics").json() == first
    assert calls == ["yt:1"]


def test_missing_lyrics_are_remembered_but_failures_are_not(client, monkeypatch) -> None:
    import httpx

    _track("yt:2", "Unknown Song")

    async def offline(track):  # type: ignore[no-untyped-def]
        raise httpx.ConnectError("offline")

    monkeypatch.setattr(lyrics_service, "fetch", offline)
    assert client.get("/playback/yt:2/lyrics").json()["found"] is False

    async def missing(track):  # type: ignore[no-untyped-def]
        return None

    monkeypatch.setattr(lyrics_service, "fetch", missing)
    assert client.get("/playback/yt:2/lyrics").json()["found"] is False

    async def boom(track):  # type: ignore[no-untyped-def]
        raise AssertionError("a remembered miss must not be looked up again")

    monkeypatch.setattr(lyrics_service, "fetch", boom)
    assert client.get("/playback/yt:2/lyrics").json()["found"] is False


def test_stats_count_top_tracks_artists_and_streak(client) -> None:
    _track("yt:a", "Around the World", genre="electronic")
    _track("yt:b", "Get Lucky", artist="Daft Punk, Pharrell Williams")
    _track("yt:c", "Old Song", artist="Someone")
    _play("yt:a")
    _play("yt:a", ago=timedelta(days=1))
    _play("yt:b", ago=timedelta(days=2), hour=8)
    _play("yt:c", ago=timedelta(days=60))

    recent = client.get("/playback/stats", params={"days": 28}).json()
    assert recent["plays"] == 3 and recent["minutes"] == 9.0
    assert recent["top_tracks"][0]["track"]["id"] == "yt:a" and recent["top_tracks"][0]["plays"] == 2
    assert [a["name"] for a in recent["top_artists"]] == ["Daft Punk", "Pharrell Williams"]
    assert recent["top_genres"][0]["name"] == "Electronic"
    assert recent["streak_days"] == 3
    assert recent["by_hour"][20] == 2 and recent["by_hour"][8] == 1

    assert client.get("/playback/stats", params={"days": 0}).json()["plays"] == 4


def test_radio_mixes_the_artist_with_similar_library_songs(client, monkeypatch) -> None:
    _track("yt:seed", "One More Time", genre="house")
    _track("yt:lib", "Library House Tune", artist="Other DJ", genre="house")
    _track("yt:folk", "Quiet Folk", artist="Folk Singer", genre="folk")

    async def fake_search(query, sources=None, limit=15):  # type: ignore[no-untyped-def]
        songs = [
            {"id": "yt:seed2", "title": "One More Time (Official Video)", "artist": "Daft Punk", "platform": "youtube"},
            *[
                {"id": f"yt:dp{i}", "title": f"Daft Song {i}", "artist": "Daft Punk", "platform": "youtube"}
                for i in range(5)
            ],
        ]
        return songs, []

    monkeypatch.setattr(browse_service, "search_song_dicts", fake_search)
    ids = [t["id"] for t in client.get("/recommendations/radio/yt:seed").json()]
    assert "yt:seed" not in ids and "yt:seed2" not in ids  # not the seed again, even re-uploaded
    assert "yt:lib" in ids and "yt:folk" not in ids
    assert sum(i.startswith("yt:dp") for i in ids) == 3  # at most three per artist
    assert client.get("/recommendations/radio/yt:nope").status_code == 404
