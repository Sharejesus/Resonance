from __future__ import annotations

import json
import re

from config import get_paths
from database import session_scope
from models.db import Download
from services.storage_service import ensure_code, upsert_track


def _add_track(track_id: str = "yt:abc", **extra: object) -> None:
    with session_scope() as session:
        upsert_track(
            session,
            {"id": track_id, "title": "Title " + track_id, "artist": "Artist", "platform": "youtube", **extra},
        )


def test_health(client) -> None:
    assert client.get("/health").json()["status"] == "ok"


def test_codes_are_stable_and_unique() -> None:
    _add_track("yt:a")
    _add_track("yt:b")
    with session_scope() as session:
        a1 = ensure_code(session, "yt:a")
        a2 = ensure_code(session, "yt:a")
        b = ensure_code(session, "yt:b")
    assert a1 == a2 and a1 != b
    assert re.fullmatch(r"RSN-[0-9A-F]{5}", a1)


def test_playlist_lifecycle(client) -> None:
    _add_track("yt:a")
    _add_track("yt:b")
    assert client.post("/library/playlists", json={"name": "Road Trip", "type": "music"}).status_code == 201
    assert client.post("/library/playlists", json={"name": "Road Trip"}).status_code == 409

    client.post("/library/playlists/Road Trip/tracks", json={"track_id": "yt:a"})
    body = client.post("/library/playlists/Road Trip/tracks", json={"track_id": "yt:b"}).json()
    assert [t["id"] for t in body["tracks"]] == ["yt:a", "yt:b"]

    on_disk = json.loads((get_paths().playlists / "Road Trip.json").read_text())
    assert on_disk == {"name": "Road Trip", "type": "music", "tracks": body["codes"]}
    sources = json.loads(get_paths().sources_file.read_text())
    assert set(sources) == set(body["codes"])
    assert sources[body["codes"][0]]["title"] == "Title yt:a"

    reordered = client.put("/library/playlists/Road Trip/tracks", json={"tracks": body["codes"][::-1]}).json()
    assert [t["id"] for t in reordered["tracks"]] == ["yt:b", "yt:a"]
    bad = client.put("/library/playlists/Road Trip/tracks", json={"tracks": ["RSN-00000"]})
    assert bad.status_code == 400

    after = client.delete(f"/library/playlists/Road Trip/tracks/{body['codes'][0]}").json()
    assert [t["id"] for t in after["tracks"]] == ["yt:b"]
    assert client.get(f"/library/codes/{body['codes'][1]}").json()["id"] == "yt:b"

    assert client.patch("/library/playlists/Road Trip", json={"name": "Drive"}).status_code == 200
    assert [p["name"] for p in client.get("/library/playlists").json()] == ["Drive"]
    assert client.delete("/library/playlists/Drive").status_code == 204


def test_stream_serves_downloaded_file_with_range(client) -> None:
    _add_track("yt:local")
    path = get_paths().music / "Artist" / "song.mp3"
    path.parent.mkdir(parents=True)
    path.write_bytes(bytes(range(256)) * 4)
    with session_scope() as session:
        session.add(Download(track_id="yt:local", status="done", path=str(path), size_bytes=1024))

    resp = client.get("/playback/yt:local/stream", headers={"Range": "bytes=10-19"})
    assert resp.status_code == 206
    assert resp.content == bytes(range(10, 20))
    assert resp.headers["content-type"] == "audio/mpeg"

    track = client.get("/playback/track/yt:local").json()
    assert track["downloaded"] is True
    prepared = client.post("/playback/yt:local/prepare").json()
    assert prepared["from_local"] is True and prepared["stream_path"] == "/playback/yt:local/stream"

    assert client.delete("/downloads/yt:local").status_code == 204
    assert not path.exists()


def test_history_likes_and_home(client) -> None:
    _add_track("yt:a")
    _add_track("yt:b")
    client.post("/playback/history", json={"track_id": "yt:a", "completed": True})
    client.post("/playback/history", json={"track_id": "yt:b", "skipped": True})
    recent = client.get("/playback/history").json()
    assert [t["id"] for t in recent] == ["yt:b", "yt:a"]

    client.put("/playback/yt:a/like")
    assert [t["id"] for t in client.get("/playback/liked").json()] == ["yt:a"]
    home = client.get("/library/home").json()
    assert home["greeting"].startswith("Good")
    assert len(home["recently_played"]) == 2


def test_unknown_track_is_404(client) -> None:
    assert client.get("/playback/yt:nope/stream").status_code == 404
    assert client.post("/downloads/yt:nope").status_code == 404


def test_settings_roundtrip_and_export(client) -> None:
    assert client.get("/settings").json()["audio_quality"] == "mp3_320"
    updated = client.put("/settings", json={"audio_quality": "best", "cache_limit_mb": 100}).json()
    assert updated["audio_quality"] == "best" and updated["cache_limit_mb"] == 100
    assert client.put("/settings", json={"audio_quality": "lossless"}).status_code == 422
    export = client.get("/settings/export")
    assert export.status_code == 200 and export.headers["content-type"] == "application/zip"


def test_token_required_when_configured(client, monkeypatch) -> None:
    import main

    monkeypatch.setattr(main, "API_TOKEN", "s3cret")
    assert client.get("/settings").status_code == 401
    assert client.get("/settings", headers={"Authorization": "Bearer s3cret"}).status_code == 200
    assert client.get("/health").status_code == 200


def test_download_episode_end_to_end(client, monkeypatch) -> None:
    import time
    from pathlib import Path

    from services import cache_service, download_service

    async def fake_fetch(url: str, target: Path) -> Path:
        target.write_bytes(b"ID3fake")
        return target

    monkeypatch.setattr(download_service, "fetch_direct", fake_fetch)
    monkeypatch.setattr(cache_service, "fetch_direct", fake_fetch)
    _add_track(
        "ep:1",
        kind="episode",
        platform="rss",
        podcast_name="My Show",
        source_url="https://cdn.example/ep1.mp3",
    )
    assert client.post("/downloads/ep:1").status_code == 202
    for _ in range(50):
        rows = client.get("/downloads").json()
        if rows and rows[0]["status"] in {"done", "failed"}:
            break
        time.sleep(0.05)
    assert rows[0]["status"] == "done", rows
    expected = get_paths().podcasts / "My Show" / "Title ep_1.mp3"
    assert expected.read_bytes() == b"ID3fake"
    assert rows[0]["track"]["downloaded"] is True and rows[0]["track"]["code"]
    assert client.get("/downloads/storage/usage").json()["downloads_count"] == 1


def test_parent_watch_detects_exited_process() -> None:
    import os
    import subprocess
    import sys

    from services.parent_watch import process_alive

    assert process_alive(os.getpid())
    child = subprocess.Popen([sys.executable, "-c", "pass"])
    child.wait()
    assert not process_alive(child.pid)


def test_token_protects_api_but_not_web_app_files(client, monkeypatch) -> None:
    import main

    monkeypatch.setattr(main, "API_TOKEN", "s3cret")
    # The PWA's static files must load before the app can ask for the token.
    assert client.get("/index.html").status_code != 401
    assert client.get("/browse/search?q=x").status_code == 401
    assert client.get("/library/home").status_code == 401


def test_web_dir_is_found_from_env(tmp_path, monkeypatch) -> None:
    import main

    assert main.web_dir() is None or (main.web_dir() / "index.html").is_file()
    monkeypatch.setenv("RESONANCE_WEB_DIR", str(tmp_path))
    assert main.web_dir() is None  # no index.html yet
    (tmp_path / "index.html").write_text("<html></html>")
    assert main.web_dir() == tmp_path


def test_export_leaves_out_catbox_secrets(client) -> None:
    import io
    import zipfile

    from services import catbox_service

    catbox_service.load_key()
    client.put("/settings", json={"catbox_enabled": True, "catbox_userhash": "secret-hash"})
    archive = zipfile.ZipFile(io.BytesIO(client.get("/settings/export").content))
    assert not any("key" in name for name in archive.namelist())
    settings = archive.read("settings.json").decode()
    assert "secret-hash" not in settings and '"catbox_enabled": true' in settings


def test_network_visitors_need_network_access_turned_on() -> None:
    from fastapi.testclient import TestClient

    from config import save_settings
    from main import app

    with TestClient(app, client=("192.168.1.20", 50000)) as remote:
        assert remote.get("/library/home").status_code == 403
        save_settings({"network_access": True})
        assert remote.get("/library/home").status_code == 200
        assert remote.get("/settings/network").json()["is_local"] is False
