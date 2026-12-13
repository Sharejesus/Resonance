"""The same song from two sources (catalog + video) shows once everywhere."""

from __future__ import annotations

from typing import Any

from database import session_scope
from services import browse_service, recommend_service, search_rank
from services.storage_service import upsert_track

CATALOG = {"id": "dz:1", "kind": "song", "title": "Instant Crush (feat. Julian Casablancas)", "artist": "Daft Punk"}
VIDEO = {"id": "yt:1", "kind": "song", "title": "Instant Crush ft. Julian Casablancas", "artist": "Daft Punk"}
OTHER = {"id": "dz:2", "kind": "song", "title": "Get Lucky", "artist": "Daft Punk"}


def _add(*tracks: dict[str, Any]) -> None:
    with session_scope() as session:
        for t in tracks:
            upsert_track(session, t)


def _play(client, track_id: str, times: int = 1) -> None:
    for _ in range(times):
        body = {"track_id": track_id, "completed": True, "listened_seconds": 200}
        assert client.post("/playback/history", json=body).status_code == 204


def test_history_shows_a_song_once(client) -> None:
    _add(CATALOG, VIDEO, OTHER)
    _play(client, "dz:1")
    _play(client, "dz:2")
    _play(client, "yt:1")
    ids = [t["id"] for t in client.get("/playback/history").json()]
    assert ids == ["yt:1", "dz:2"]  # the latest copy, where it was last played
    assert [t["id"] for t in client.get("/library/home").json()["recently_played"]] == ["yt:1", "dz:2"]


def test_stats_add_up_plays_of_every_copy(client) -> None:
    _add(CATALOG, VIDEO, OTHER)
    _play(client, "dz:1", 2)
    _play(client, "yt:1", 3)
    _play(client, "dz:2", 4)
    stats = client.get("/playback/stats").json()
    top = [(t["track"]["id"], t["plays"]) for t in stats["top_tracks"]]
    assert top == [("yt:1", 5), ("dz:2", 4)]  # 2 + 3 plays; shown as the copy played most
    assert stats["distinct_tracks"] == 2


def test_likes_are_shared_by_copies(client) -> None:
    _add(CATALOG, VIDEO)
    client.put("/playback/yt:1/like")
    with session_scope() as session:
        from models.db import Track
        from services.storage_service import track_out

        assert track_out(session, session.get(Track, "dz:1")).liked  # the catalog copy shows liked too
    client.put("/playback/dz:1/like")
    assert [t["id"] for t in client.get("/playback/liked").json()] == ["dz:1"]  # once in Liked Songs
    client.delete("/playback/yt:1/like")
    assert client.get("/playback/liked").json() == []  # unliking removes every copy


def test_recommendations_offer_one_copy() -> None:
    _add(CATALOG, VIDEO, OTHER)
    with session_scope() as session:
        pool = recommend_service._candidate_pool(session, recommend_service.build_profile(session))
        assert sorted(t.id for t in pool) == ["dz:1", "dz:2"]


def test_radio_skips_copies_of_queued_songs(client, monkeypatch) -> None:
    _add(OTHER)

    async def fake_search(query, sources=None, limit=15):  # type: ignore[no-untyped-def]
        return [dict(VIDEO), {"id": "dz:3", "kind": "song", "title": "Digital Love", "artist": "Daft Punk"}], []

    monkeypatch.setattr(browse_service, "search_song_dicts", fake_search)
    _add(CATALOG)
    ids = [t["id"] for t in client.get("/recommendations/radio/dz:2", params={"exclude": "dz:1"}).json()]
    assert "yt:1" not in ids and "dz:3" in ids  # yt:1 is a copy of the queued dz:1


def test_keys() -> None:
    assert search_rank.track_key(CATALOG) == search_rank.track_key(VIDEO)
    episode = {"id": "ep:1", "kind": "episode", "title": "Instant Crush", "artist": "Daft Punk"}
    assert search_rank.track_key(episode) != search_rank.track_key(CATALOG)


def test_playlists_skip_copies_of_songs_already_in_them(client) -> None:
    _add(CATALOG, VIDEO, OTHER)
    client.post("/library/playlists", json={"name": "Mix", "type": "music"})
    assert client.post("/library/playlists/Mix/tracks", json={"track_id": "dz:1"}).status_code == 200
    again = client.post("/library/playlists/Mix/tracks", json={"track_id": "yt:1"})
    assert again.status_code == 409 and again.json()["detail"] == "This song is already in Mix"
    assert client.post("/library/playlists/Mix/tracks", json={"track_id": "dz:1"}).status_code == 409
    assert client.post("/library/playlists/Mix/tracks", json={"track_id": "dz:2"}).status_code == 200
    assert [t["id"] for t in client.get("/library/playlists/Mix").json()["tracks"]] == ["dz:1", "dz:2"]


def test_duplicates_saved_earlier_are_removed(client) -> None:
    import json

    from config import get_paths
    from services.storage_service import ensure_code

    _add(CATALOG, VIDEO, OTHER)
    with session_scope() as session:
        codes = [ensure_code(session, i) for i in ("dz:1", "dz:2", "yt:1", "dz:2")]
    path = get_paths().playlists / "Old.json"
    path.write_text(json.dumps({"name": "Old", "type": "music", "tracks": [*codes, "RSN-GONE0"]}))
    summary = next(p for p in client.get("/library/playlists").json() if p["name"] == "Old")
    assert summary["track_count"] == 3
    body = client.get("/library/playlists/Old").json()
    assert [t["id"] for t in body["tracks"]] == ["dz:1", "dz:2"] and body["missing_codes"] == ["RSN-GONE0"]
    assert json.loads(path.read_text())["tracks"] == [codes[0], codes[1], "RSN-GONE0"]


def test_tracks_carry_a_song_key_shared_by_copies(client) -> None:
    _add(CATALOG, VIDEO, OTHER)
    _play(client, "dz:1")
    _play(client, "dz:2")
    _play(client, "yt:1")
    keys = {t["id"]: t["song_key"] for t in client.get("/playback/history", params={"limit": 50}).json()}
    with session_scope() as session:
        from models.db import Track
        from services.storage_service import track_out

        assert track_out(session, session.get(Track, "dz:1")).song_key == keys["yt:1"]
    assert keys["yt:1"] != keys["dz:2"]
