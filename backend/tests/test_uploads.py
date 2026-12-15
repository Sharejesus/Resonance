"""Songs uploaded from this computer."""

from __future__ import annotations

import wave
from pathlib import Path

from mutagen.id3 import APIC, TALB, TIT2, TPE1
from mutagen.wave import WAVE

from services import catbox_service, upload_service

PNG = b"\x89PNG\r\n\x1a\n" + b"\0" * 32


def _wav(path: Path, seconds: float = 1.0, tags: dict[str, str] | None = None, cover: bool = False) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(8000)
        out.writeframes(b"\0\0" * int(8000 * seconds))
    if tags or cover:
        audio = WAVE(path)
        audio.add_tags()
        assert audio.tags is not None
        if tags:
            audio.tags.add(TIT2(encoding=3, text=tags["title"]))
            audio.tags.add(TPE1(encoding=3, text=tags["artist"]))
            audio.tags.add(TALB(encoding=3, text=tags.get("album", "")))
        if cover:
            audio.tags.add(APIC(encoding=3, mime="image/png", type=3, desc="cover", data=PNG))
        audio.save()
    return path


def test_upload_into_a_playlist_plays_from_the_copy(client, tmp_path) -> None:
    song = _wav(
        tmp_path / "music" / "track01.wav",
        seconds=2,
        tags={"title": "Digital Love", "artist": "Daft Punk", "album": "Discovery"},
        cover=True,
    )
    assert client.post("/library/playlists", json={"name": "Mine", "type": "music"}).status_code in (200, 201)

    resp = client.post("/library/uploads", json={"paths": [str(song)], "playlist": "Mine"})
    assert resp.status_code == 200, resp.text
    body = resp.json()
    assert body["added"] == 1 and body["failed"] == []
    track = body["tracks"][0]
    assert track["id"].startswith("local:")
    assert (track["title"], track["artist"], track["album"]) == ("Digital Love", "Daft Punk", "Discovery")
    assert track["platform"] == "local" and track["downloaded"] is True
    assert 1.9 < track["duration"] < 2.1
    assert track["artwork_url"].startswith("file://")
    cover = Path(track["artwork_url"].removeprefix("file://"))
    assert cover.read_bytes() == PNG

    playlist = client.get("/library/playlists/Mine").json()
    assert [t["id"] for t in playlist["tracks"]] == [track["id"]]

    # It plays from the copy, which outlives the original.
    song.unlink()
    assert client.post(f"/playback/{track['id']}/prepare").json()["from_local"] is True
    stream = client.get(f"/playback/{track['id']}/stream")
    assert stream.status_code == 200 and stream.content[:4] == b"RIFF"
    assert [d["track"]["id"] for d in client.get("/downloads").json()] == [track["id"]]


def test_uploading_again_reuses_the_copy(client, tmp_path) -> None:
    song = _wav(tmp_path / "a.wav", tags={"title": "One More Time", "artist": "Daft Punk"})
    client.post("/library/playlists", json={"name": "Mine", "type": "music"})
    first = client.post("/library/uploads", json={"paths": [str(song)], "playlist": "Mine"}).json()
    second = client.post("/library/uploads", json={"paths": [str(song)], "playlist": "Mine"}).json()
    assert second["already_uploaded"] == 1
    assert (second["added"], second["duplicates"]) == (0, 1)
    assert second["tracks"][0]["id"] == first["tracks"][0]["id"]
    assert len(list(upload_service.uploads_dir().rglob("*.wav"))) == 1


def test_untagged_files_use_their_name_and_bad_files_are_reported(client, tmp_path) -> None:
    good = _wav(tmp_path / "02 - Daft Punk - Veridis Quo.wav")
    text = tmp_path / "notes.txt"
    text.write_text("hi")
    resp = client.post("/library/uploads", json={"paths": [str(good), str(text), str(tmp_path / "gone.mp3")]})
    assert resp.status_code == 200
    body = resp.json()
    assert (body["tracks"][0]["artist"], body["tracks"][0]["title"]) == ("Daft Punk", "Veridis Quo")
    assert {f["file"] for f in body["failed"]} == {"notes.txt", "gone.mp3"}

    only_bad = client.post("/library/uploads", json={"paths": [str(text)]})
    assert only_bad.status_code == 422
    assert "notes.txt" in only_bad.json()["detail"]


def test_podcast_playlists_and_missing_playlists_are_refused(client, tmp_path) -> None:
    song = _wav(tmp_path / "a.wav")
    client.post("/library/playlists", json={"name": "Shows", "type": "podcast"})
    assert client.post("/library/uploads", json={"paths": [str(song)], "playlist": "Shows"}).status_code == 400
    assert client.post("/library/uploads", json={"paths": [str(song)], "playlist": "Nope"}).status_code == 404


def test_deleting_an_upload_keeps_the_original_and_is_never_backed_up(client, tmp_path, monkeypatch) -> None:
    song = _wav(tmp_path / "keep.wav", tags={"title": "Keep", "artist": "Me"}, cover=True)
    track_id = client.post("/library/uploads", json={"paths": [str(song)]}).json()["tracks"][0]["id"]
    monkeypatch.setattr(catbox_service, "backup_enabled", lambda: True)
    assert catbox_service.schedule_backup(track_id) is False

    assert client.delete(f"/downloads/{track_id}").status_code == 204
    assert song.exists()
    assert not any(upload_service.uploads_dir().rglob("*.wav"))
    assert not any((upload_service.uploads_dir() / ".covers").iterdir())
    assert client.get(f"/playback/track/{track_id}").json()["downloaded"] is False
