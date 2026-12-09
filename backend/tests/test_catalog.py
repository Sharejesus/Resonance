from __future__ import annotations

import asyncio
from typing import Any

import httpx
import pytest

from database import session_scope
from models.db import Track
from services import browse_service, playback_service

DEEZER = {
    "data": [
        {
            "id": 66609426,
            "type": "track",
            "title": "Get Lucky",
            "duration": 248,
            "rank": 954234,
            "link": "https://www.deezer.com/track/66609426",
            "preview": "https://cdnt-preview.dzcdn.net/clip.mp3",
            "artist": {"name": "Daft Punk"},
            "album": {"title": "Random Access Memories", "cover_xl": "https://img/xl.jpg"},
        }
    ]
}
ITUNES = {
    "results": [
        {
            "kind": "song",
            "trackId": 617154366,
            "trackName": "Get Lucky",
            "artistName": "Daft Punk",
            "collectionName": "Random Access Memories",
            "trackTimeMillis": 369000,
            "artworkUrl100": "https://img/100x100bb.jpg",
            "primaryGenreName": "Dance",
            "previewUrl": "https://audio-ssl.itunes.apple.com/clip.m4a",
        }
    ]
}


def test_catalog_works_without_spotify_credentials(monkeypatch) -> None:
    monkeypatch.delenv("SPOTIFY_CLIENT_ID", raising=False)

    async def fake_get_json(url: str, params: dict[str, Any], attempts: int = 3) -> Any:
        assert "spotify" not in url
        return DEEZER

    monkeypatch.setattr(browse_service, "get_json", fake_get_json)
    [track] = asyncio.run(browse_service.catalog_search("get lucky"))
    assert track["id"] == "dz:66609426" and track["platform"] == "deezer"
    assert track["artist"] == "Daft Punk" and track["album"] == "Random Access Memories"
    assert "preview" not in str(track) and "clip.mp3" not in str(track)  # discovery only, no audio


def test_catalog_falls_back_to_itunes(monkeypatch) -> None:
    async def fake_get_json(url: str, params: dict[str, Any], attempts: int = 3) -> Any:
        if "deezer" in url:
            raise httpx.HTTPError("down")
        return ITUNES

    monkeypatch.setattr(browse_service, "get_json", fake_get_json)
    [track] = asyncio.run(browse_service.catalog_search("get lucky"))
    assert track["platform"] == "itunes" and track["duration"] == 369
    assert track["artwork_url"].endswith("600x600bb.jpg")
    assert "clip.m4a" not in str(track)


def test_deezer_error_object_counts_as_failure(monkeypatch) -> None:
    async def fake_get_json(url: str, params: dict[str, Any], attempts: int = 3) -> Any:
        return {"error": {"type": "Exception", "message": "Quota limit exceeded"}} if "deezer" in url else ITUNES

    monkeypatch.setattr(browse_service, "get_json", fake_get_json)
    [track] = asyncio.run(browse_service.catalog_search("x"))
    assert track["platform"] == "itunes"


@pytest.mark.parametrize("platform", ["deezer", "itunes", "spotify"])
def test_catalog_tracks_never_play_from_the_catalog(platform: str) -> None:
    with session_scope() as session:
        track = Track(id=f"{platform}:1", title="Get Lucky", artist="Daft Punk", platform=platform)
        track.source_url = f"https://{platform}.example/track/1"
        steps = [name for name, _ in playback_service.candidates(track)]
        session.rollback()
    assert steps == ["youtube", "soundcloud"]


def test_search_includes_catalog_by_default(client, monkeypatch) -> None:
    monkeypatch.setattr(browse_service, "get_json", lambda *a, **k: _done(DEEZER))
    monkeypatch.setattr(browse_service.ytdlp, "search", lambda *a, **k: _done([]))
    body = client.get("/browse/search", params={"q": "get lucky", "type": "songs"}).json()
    assert [t["platform"] for t in body["songs"]] == ["deezer"]


async def _done(value: Any) -> Any:
    return value
