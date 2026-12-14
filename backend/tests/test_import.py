"""Importing playlists from Spotify / YouTube Music links."""

from __future__ import annotations

import json
from typing import Any

import httpx
import pytest

from services import browse_service, import_service


def test_recognises_links() -> None:
    kind = import_service.kind_of
    assert kind("https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=abc") == "spotify"
    assert kind("https://open.spotify.com/intl-de/album/4m2880jivSbbyEGAKfITCa") == "spotify"
    assert kind("https://music.youtube.com/playlist?list=RDCLAK5uy_kmPRjHDECIcuVwnKsx2Ng7fyNgFKWNJFs") == "youtube"
    assert kind("https://www.youtube.com/watch?v=abc&list=PL123") == "youtube"
    assert kind("https://soundcloud.com/someone/sets/summer") == "soundcloud"
    assert kind("https://open.spotify.com/track/abc") is None
    assert kind("https://www.youtube.com/watch?v=abc") is None
    assert kind("daft punk") is None


def _embed_page(tracks: list[dict[str, Any]], name: str = "Road Trip Hits") -> str:
    entity = {
        "name": name,
        "coverArt": {"sources": [{"url": "https://i.scdn.co/image/cover"}]},
        "trackList": tracks,
    }
    data = {"props": {"pageProps": {"state": {"data": {"entity": entity}}}}}
    return f'<html><script id="__NEXT_DATA__" type="application/json">{json.dumps(data)}</script></html>'


EMBED_TRACKS = [
    {
        "uri": "spotify:track:aaa",
        "title": "Get Lucky",
        "subtitle": "Daft Punk,\u00a0Pharrell Williams",
        "duration": 248000,
    },
    {"uri": "spotify:track:bbb", "title": "One More Time", "subtitle": "Daft Punk", "duration": 320000},
    # Spotify playlists can hold the same song twice.
    {
        "uri": "spotify:track:ccc",
        "title": "Get Lucky (feat. Pharrell Williams)",
        "subtitle": "Daft Punk",
        "duration": 1,
    },
]


@pytest.fixture
def fake_spotify(monkeypatch):  # type: ignore[no-untyped-def]
    pages: dict[str, str] = {}
    real_client = httpx.AsyncClient

    def handler(request: httpx.Request) -> httpx.Response:
        page = pages.get(request.url.path)
        return httpx.Response(200, text=page) if page is not None else httpx.Response(404)

    monkeypatch.setattr(
        import_service.httpx,
        "AsyncClient",
        lambda **kw: real_client(transport=httpx.MockTransport(handler), **kw),
    )

    async def deezer(query: str, limit: int = 10) -> list[dict[str, Any]]:
        if "one more time" in query.lower():
            return [{"title": "One More Time", "artist": "Daft Punk", "album": "Discovery", "artwork_url": "dz.jpg"}]
        return []

    monkeypatch.setattr(browse_service, "deezer_search", deezer)
    return pages


def test_imports_a_spotify_playlist_without_api_keys(client, fake_spotify) -> None:
    fake_spotify["/embed/playlist/abc123"] = _embed_page(EMBED_TRACKS)
    resp = client.post("/library/playlists/import", json={"url": "https://open.spotify.com/playlist/abc123?si=x"})
    assert resp.status_code == 201, resp.text
    body = resp.json()
    assert (body["source"], body["added"], body["duplicates"], body["truncated"]) == ("spotify", 2, 1, False)
    playlist = body["playlist"]
    assert playlist["name"] == "Road Trip Hits"
    tracks = playlist["tracks"]
    assert [t["title"] for t in tracks] == ["Get Lucky", "One More Time"]
    assert tracks[0]["artist"] == "Daft Punk, Pharrell Williams" and tracks[0]["duration"] == 248
    assert tracks[0]["artwork_url"] == "https://i.scdn.co/image/cover"  # no Deezer match: the playlist cover
    assert tracks[1]["artwork_url"] == "dz.jpg" and tracks[1]["album"] == "Discovery"  # filled in from Deezer
    assert tracks[0]["platform"] == "spotify"
    # Importing again makes a second playlist rather than mixing into the first.
    again = client.post("/library/playlists/import", json={"url": "https://open.spotify.com/playlist/abc123"})
    assert again.json()["playlist"]["name"] == "Road Trip Hits (2)"


def test_spotify_embed_shows_100_songs_at_most(client, fake_spotify) -> None:
    many = [
        {"uri": f"spotify:track:t{i}", "title": f"Song {i}", "subtitle": "Band", "duration": 1000} for i in range(100)
    ]
    fake_spotify["/embed/playlist/big"] = _embed_page(many, "Big")
    body = client.post("/library/playlists/import", json={"url": "https://open.spotify.com/playlist/big"}).json()
    assert body["added"] == 100 and body["truncated"] is True


def test_bad_links_and_missing_playlists(client, fake_spotify) -> None:
    resp = client.post("/library/playlists/import", json={"url": "https://example.com/list"})
    assert resp.status_code == 422 and "Spotify" in resp.json()["detail"]
    resp = client.post("/library/playlists/import", json={"url": "https://open.spotify.com/playlist/nope"})
    assert resp.status_code == 422 and "private" in resp.json()["detail"]
    assert client.get("/library/playlists").json() == []  # nothing half-made


def test_imports_a_youtube_music_playlist(client, fake_runner) -> None:
    entries = [
        {"id": "v1", "title": "Taylor Swift - Patient Zero (Official Music Video)", "channel": "TaylorSwiftVEVO"},
        {"id": "v2", "title": "Risk It All", "channel": "Bruno Mars", "view_count": 5},
        {"id": "v1", "title": "Taylor Swift - Patient Zero (Official Music Video)", "channel": "TaylorSwiftVEVO"},
    ]
    runner = fake_runner(lambda args: {"_type": "playlist", "title": "The Hit List", "entries": entries})
    url = "https://music.youtube.com/playlist?list=RDCLAK5uy_abc"
    body = client.post("/library/playlists/import", json={"url": url, "name": "Hits"}).json()
    assert runner.calls[0][-1] == "https://www.youtube.com/playlist?list=RDCLAK5uy_abc"
    assert body["source"] == "youtube" and body["playlist"]["name"] == "Hits"
    assert [(t["artist"], t["title"]) for t in body["playlist"]["tracks"]] == [
        ("Taylor Swift", "Patient Zero"),
        ("Bruno Mars", "Risk It All"),
    ]
    assert body["duplicates"] == 1
