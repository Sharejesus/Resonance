from __future__ import annotations

import asyncio
from typing import Any

import pytest

from database import session_scope
from models.db import ResolvedSource
from services import yt_dlp_service as ytdlp
from services.browse_service import parse_rss, soundcloud_track, split_artist_title, youtube_track
from services.playback_service import ResolutionFailed, resolve
from services.storage_service import upsert_track


@pytest.mark.parametrize(
    ("stderr", "kind"),
    [
        ("ERROR: [youtube] x: Video unavailable", "not_found"),
        ("ERROR: The uploader has not made this video available in your country", "geo"),
        ("ERROR: Sign in to confirm you're not a bot", "bot_check"),
        ("ERROR: HTTP Error 429: Too Many Requests", "rate_limit"),
        ("ERROR: Requested format is not available", "format"),
        ("ERROR: something odd", "unknown"),
    ],
)
def test_classify_error(stderr: str, kind: str) -> None:
    assert ytdlp.classify_error(stderr) == kind


def test_retry_only_transient(monkeypatch) -> None:
    monkeypatch.setattr(asyncio, "sleep", _no_sleep)
    calls = {"n": 0}

    async def flaky() -> str:
        calls["n"] += 1
        if calls["n"] < 3:
            raise ytdlp.YtDlpError("rate_limit", "429")
        return "ok"

    assert asyncio.run(ytdlp.with_retry(flaky)) == "ok"
    assert calls["n"] == 3

    calls["n"] = 0

    async def gone() -> str:
        calls["n"] += 1
        raise ytdlp.YtDlpError("not_found", "removed")

    with pytest.raises(ytdlp.YtDlpError):
        asyncio.run(ytdlp.with_retry(gone))
    assert calls["n"] == 1


async def _no_sleep(_: float) -> None:
    return None


def test_title_normalisation() -> None:
    assert split_artist_title("Daft Punk - One More Time (Official Video)", "Daft Punk") == (
        "Daft Punk",
        "One More Time",
    )
    assert split_artist_title("Blinding Lights", "The Weeknd - Topic") == ("The Weeknd", "Blinding Lights")
    track = youtube_track({"id": "abc", "title": "Song [Official Audio]", "channel": "ArtistVEVO", "duration": 200})
    assert track is not None
    assert track["id"] == "yt:abc" and track["artist"] == "Artist" and track["title"] == "Song"
    sc = soundcloud_track(
        {"id": 5, "title": "Get Lucky - Daft Punk", "artists": ["Daft Punk"], "webpage_url": "https://sc/x"}
    )
    assert sc is not None and sc["title"] == "Get Lucky" and sc["artist"] == "Daft Punk"


def _song(**overrides: Any) -> dict[str, Any]:
    data = {
        "id": "yt:dead",
        "kind": "song",
        "title": "One More Time",
        "artist": "Daft Punk",
        "duration": 320.0,
        "platform": "youtube",
        "source_url": "https://www.youtube.com/watch?v=dead",
    }
    data.update(overrides)
    return data


def test_resolution_falls_through_to_soundcloud(fake_runner, monkeypatch) -> None:
    monkeypatch.setattr(asyncio, "sleep", _no_sleep)

    def handler(args: list[str]) -> dict[str, Any]:
        target = args[-1]
        if target == "https://www.youtube.com/watch?v=dead":
            raise ytdlp.YtDlpError("not_found", "Video unavailable")
        if target.startswith("ytsearch"):
            raise ytdlp.YtDlpError("geo", "not available in your country")
        if target.startswith("scsearch"):
            return {
                "entries": [
                    {
                        "id": 9,
                        "title": "One More Time (Live Cover)",
                        "uploader": "someone",
                        "duration": 400,
                        "webpage_url": "https://soundcloud.com/x/cover",
                    },
                    {
                        "id": 1,
                        "title": "One More Time",
                        "artists": ["Daft Punk"],
                        "duration": 321,
                        "webpage_url": "https://soundcloud.com/daft/omt",
                    },
                ]
            }
        if target == "https://soundcloud.com/daft/omt":
            return {"url": "https://cdn.sc/omt.mp3", "protocol": "https", "ext": "mp3", "abr": 128}
        raise AssertionError(f"unexpected call {args}")

    fake_runner(handler)
    with session_scope() as session:
        track = upsert_track(session, _song())
        row = asyncio.run(resolve(session, track))
        assert row.platform == "soundcloud"
        assert row.page_url == "https://soundcloud.com/daft/omt"
        assert track.quality_kbps == 128

    # Re-plays use the cached resolution without touching yt-dlp.
    fake_runner(lambda args: pytest.fail("should not re-resolve"))
    with session_scope() as session:
        track = upsert_track(session, _song())
        assert asyncio.run(resolve(session, track)).stream_url == "https://cdn.sc/omt.mp3"


def test_resolution_all_sources_fail(fake_runner, monkeypatch) -> None:
    monkeypatch.setattr(asyncio, "sleep", _no_sleep)

    def handler(args: list[str]) -> dict[str, Any]:
        raise ytdlp.YtDlpError("not_found", "nothing")

    fake_runner(handler)
    with session_scope() as session:
        track = upsert_track(session, _song())
        with pytest.raises(ResolutionFailed):
            asyncio.run(resolve(session, track))
        assert session.get(ResolvedSource, "yt:dead") is None


def test_bot_check_uses_alternate_clients(fake_runner, monkeypatch) -> None:
    monkeypatch.setattr(asyncio, "sleep", _no_sleep)

    def handler(args: list[str]) -> dict[str, Any]:
        if "--extractor-args" not in args:
            raise ytdlp.YtDlpError("bot_check", "Sign in to confirm you're not a bot")
        return {"url": "https://rr.googlevideo.com/a?expire=4102444800", "ext": "m4a", "abr": 129, "protocol": "https"}

    runner = fake_runner(handler)
    info = asyncio.run(ytdlp.extract_stream("https://www.youtube.com/watch?v=x"))
    assert info.abr == 129
    assert any("--extractor-args" in call for call in runner.calls)
    assert info.expires_at.year == 2099


RSS = """<?xml version="1.0"?>
<rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" version="2.0"><channel>
<title>Show</title><itunes:image href="https://img/show.jpg"/>
<item><title>Ep 1</title><guid>g1</guid><pubDate>Mon, 01 Jan 2024 10:00:00 +0000</pubDate>
<enclosure url="https://cdn/ep1.mp3" type="audio/mpeg"/><itunes:duration>01:02:03</itunes:duration></item>
<item><title>Ep 2</title><guid>g2</guid><pubDate>Mon, 08 Jan 2024 10:00:00 +0000</pubDate>
<enclosure url="https://cdn/ep2.mp3" type="audio/mpeg"/><itunes:duration>600</itunes:duration></item>
<item><title>No audio</title><guid>g3</guid></item>
</channel></rss>"""


def test_parse_rss_newest_first() -> None:
    from models.db import Podcast

    podcast = Podcast(id="itunes:1", name="Show", author="Host", artwork_url="")
    episodes = parse_rss(RSS, podcast)
    assert [e["title"] for e in episodes] == ["Ep 2", "Ep 1"]
    assert episodes[1]["duration"] == 3723
    assert episodes[0]["artwork_url"] == "https://img/show.jpg"
    assert all(e["kind"] == "episode" and e["platform"] == "rss" for e in episodes)


def test_stream_falls_through_when_media_is_rejected(client, fake_runner, monkeypatch, no_cache) -> None:
    from fastapi.responses import Response

    import routes.playback as playback_routes

    monkeypatch.setattr(asyncio, "sleep", _no_sleep)

    def handler(args: list[str]) -> dict[str, Any]:
        target = args[-1]
        if target == "https://www.youtube.com/watch?v=dead":
            return {"url": "https://blocked.example/a", "ext": "m4a", "protocol": "https"}
        if target.startswith("ytsearch"):
            return {"entries": []}
        if target.startswith("scsearch"):
            return {
                "entries": [
                    {
                        "id": 1,
                        "title": "One More Time",
                        "artists": ["Daft Punk"],
                        "duration": 320,
                        "webpage_url": "https://soundcloud.com/daft/omt",
                    }
                ]
            }
        if target == "https://soundcloud.com/daft/omt":
            return {"url": "https://ok.example/omt.mp3", "ext": "mp3", "protocol": "https"}
        raise AssertionError(args)

    async def fake_proxy(request: Any, url: str, headers: dict[str, str]) -> Response | None:
        return Response(b"audio", media_type="audio/mpeg") if url.startswith("https://ok.") else None

    fake_runner(handler)
    monkeypatch.setattr(playback_routes, "_proxy", fake_proxy)
    with session_scope() as session:
        upsert_track(session, _song())
    resp = client.get("/playback/yt:dead/stream")
    assert resp.status_code == 200 and resp.content == b"audio"
    with session_scope() as session:
        assert session.get(ResolvedSource, "yt:dead").platform == "soundcloud"  # type: ignore[union-attr]
