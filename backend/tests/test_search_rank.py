"""Search ranking: relevant first, then popular, then the listener's own taste."""

from __future__ import annotations

from datetime import timedelta
from typing import Any

from database import session_scope
from models.db import PlayEvent, Track, utcnow
from services import browse_service, search_rank


def song(i: str, title: str, artist: str, popularity: float = 0, **extra: Any) -> dict[str, Any]:
    return {"id": i, "kind": "song", "title": title, "artist": artist, "popularity": popularity, **extra}


CATALOG = [
    song("dz:1", "Instant Crush", "Daft Punk", 600_000),
    song("dz:2", "Get Lucky", "Daft Punk", 950_000),
    song("dz:3", "Veridis Quo", "Daft Punk", 300_000),
    song("dz:4", "One More Time", "Daft Punk", 900_000),
]
VIDEOS = [
    song("yt:a", "Get Lucky (Official Audio)", "Daft Punk", 900_000_000),
    song("yt:b", "Get Lucky (Live)", "Daft Punk", 950_000_000),
    song("yt:c", "One More Time", "Daft Punk", 500_000_000),
    song("yt:d", "Random Vlog", "Someone", 999_000_000),
]


def ranked(query: str, you: search_rank.Taste | None = None, groups=(CATALOG, VIDEOS)) -> list[str]:
    merged = search_rank.merge_sources([list(g) for g in groups])
    return [t["title"] for t in search_rank.rank(query, merged, len(groups), you)]


def test_most_popular_songs_lead_and_sources_are_merged() -> None:
    titles = ranked("daft punk")
    assert titles[:2] == ["Get Lucky", "One More Time"]  # popular everywhere, found by both sources
    assert titles.count("Get Lucky") == 1  # the video duplicate is merged into the catalog entry
    assert titles.index("Instant Crush") < titles.index("Veridis Quo")
    assert titles[-1] == "Random Vlog"  # popular but unrelated: always last
    # The live video has the most views, but versions rank below the studio songs.
    assert titles.index("Get Lucky (Live)") > titles.index("Veridis Quo")


def test_relevance_beats_popularity_and_versions_sink() -> None:
    assert ranked("instant crush")[0] == "Instant Crush"
    titles = ranked("get lucky")
    assert titles[:2] == ["Get Lucky", "Get Lucky (Live)"]  # a matching version still beats unrelated songs
    assert ranked("get lucky live")[0] == "Get Lucky (Live)"


def test_no_private_keys_leak() -> None:
    merged = search_rank.merge_sources([CATALOG])
    assert all(not k.startswith("_") for t in search_rank.rank("x", merged, 1) for k in t)


def _play(session, track_id: str, title: str, artist: str, times: int, days_ago: int = 1, **flags: Any) -> None:
    session.add(Track(id=track_id, title=title, artist=artist, kind="song", **flags))
    session.flush()
    for n in range(times):
        session.add(
            PlayEvent(track_id=track_id, played_at=utcnow() - timedelta(days=days_ago, minutes=n), completed=True)
        )


def test_the_listeners_most_played_songs_move_up() -> None:
    with session_scope() as session:
        _play(session, "dz:3", "Veridis Quo", "Daft Punk", 12)
        you = search_rank.taste(session)
    assert ranked("daft punk", you)[0] == "Veridis Quo"
    assert ranked("daft punk")[0] == "Get Lucky"  # without history: worldwide popularity


def test_recent_plays_count_more_than_old_ones() -> None:
    with session_scope() as session:
        _play(session, "dz:3", "Veridis Quo", "Daft Punk", 5, days_ago=300)
        _play(session, "dz:1", "Instant Crush", "Daft Punk", 5, days_ago=2)
        you = search_rank.taste(session)
    assert you.songs[search_rank.song_key("Daft Punk", "Instant Crush")] == 1.0
    titles = ranked("daft punk", you)
    assert titles.index("Instant Crush") < titles.index("Veridis Quo")


def test_liked_artists_and_unwanted_songs() -> None:
    other = [song("dz:9", "Blinding Lights", "The Weeknd", 990_000), song("dz:8", "Starboy", "The Weeknd", 700_000)]
    groups = (CATALOG + other,)
    with session_scope() as session:
        _play(session, "x:1", "Some Album Cut", "The Weeknd", 8)
        session.add(Track(id="dz:2", title="Get Lucky", artist="Daft Punk", kind="song", not_interested=True))
        you = search_rank.taste(session)
    titles = ranked("hits", you, groups)  # weak query: taste decides
    assert titles.index("Starboy") < titles.index("One More Time")
    assert titles[-1] == "Get Lucky"


def test_search_endpoint_uses_history(client, monkeypatch) -> None:
    async def fake_source(query: str, source: str, limit: int) -> list[dict[str, Any]]:
        return {"catalog": CATALOG, "youtube": VIDEOS}.get(source, [])

    monkeypatch.setattr(browse_service, "_source_songs", fake_source)
    first = client.get("/browse/search", params={"q": "daft punk"}).json()
    assert first["songs"][0]["title"] == "Get Lucky"
    assert first["artists"][0]["name"] == "Daft Punk"
    with session_scope() as session:
        for n in range(10):
            session.add(PlayEvent(track_id="dz:3", played_at=utcnow() - timedelta(hours=n), completed=True))
    again = client.get("/browse/search", params={"q": "daft punk"}).json()
    assert again["songs"][0]["title"] == "Veridis Quo"


def test_copies_of_a_song_match_across_sources() -> None:
    key = search_rank.title_key
    assert key("Get Lucky (feat. Pharrell Williams)") == key("Get Lucky [Original Version]") == "getlucky"
    assert key("Bohemian Rhapsody (Official Video Remastered)") == key("Bohemian Rhapsody") == "bohemianrhapsody"
    assert key("Instant Crush ft. Julian Casablancas") == "instantcrush"
    assert key("Get Lucky (Live)") != "getlucky" and key("One More Time (Remix)") != "onemoretime"
