from __future__ import annotations

import asyncio
import io
import json
import os
import re
import secrets
from pathlib import Path

import httpx
import pytest

import config
from database import session_scope
from models.db import CacheEntry, CatboxUpload, Track
from services import catbox_service as cb


def _roundtrip(key: bytes, data: bytes, piece: int = 7777) -> bytes:
    blob = b"".join(cb.encrypt_stream(key, io.BytesIO(data)))
    dec = cb.Decryptor(key)
    out = bytearray()
    for i in range(0, len(blob), piece):
        out += dec.feed(blob[i : i + piece])
    return bytes(out + dec.finish())


@pytest.mark.parametrize("size", [0, 1, cb.RECORD_PLAIN - 1, cb.RECORD_PLAIN, cb.RECORD_PLAIN * 2 + 5])
def test_encryption_roundtrip(size: int) -> None:
    key = os.urandom(32)
    data = os.urandom(size)
    assert _roundtrip(key, data) == data


def test_ciphertext_hides_plaintext_and_is_randomised() -> None:
    key = os.urandom(32)
    data = b"ID3" + b"some recognisable audio bytes " * 2000
    one = b"".join(cb.encrypt_stream(key, io.BytesIO(data)))
    two = b"".join(cb.encrypt_stream(key, io.BytesIO(data)))
    assert b"recognisable" not in one and b"ID3" not in one
    assert one != two  # fresh file id and nonces every time


def test_wrong_key_tamper_and_truncation_are_rejected() -> None:
    key = os.urandom(32)
    data = os.urandom(cb.RECORD_PLAIN * 2 + 100)
    blob = b"".join(cb.encrypt_stream(key, io.BytesIO(data)))

    def decrypt(k: bytes, b: bytes) -> bytes:
        dec = cb.Decryptor(k)
        return dec.feed(b) + dec.finish()

    with pytest.raises(cb.BackupError):
        decrypt(os.urandom(32), blob)
    tampered = bytearray(blob)
    tampered[cb.HEADER_LEN + 40] ^= 1
    with pytest.raises(cb.BackupError):
        decrypt(key, bytes(tampered))
    # Dropping the final record must not decrypt as a shorter, valid file.
    with pytest.raises(cb.BackupError):
        decrypt(key, blob[: cb.HEADER_LEN + cb.RECORD_CIPHER * 2])
    with pytest.raises(cb.BackupError):
        decrypt(key, b"not a blob at all" * 3)


def test_parts_split_and_rejoin(tmp_path: Path) -> None:
    key = os.urandom(32)
    src = tmp_path / "a.m4a"
    data = os.urandom(cb.RECORD_PLAIN * 3)
    src.write_bytes(data)
    parts = cb.encrypt_to_parts(key, src, tmp_path, part_limit=1_000_000)
    assert len(parts) > 3 and all(p.stat().st_size <= 1_000_000 for p in parts)
    dec = cb.Decryptor(key)
    out = b"".join(dec.feed(p.read_bytes()) for p in parts) + dec.finish()
    assert out == data


def test_key_is_created_once_and_private() -> None:
    key = cb.load_key()
    assert key is not None and len(key) == 32
    assert cb.load_key() == key
    if os.name == "posix":
        assert cb.key_path().stat().st_mode & 0o777 == 0o600


class FakeCatbox:
    """In-memory stand-in for catbox.moe: upload returns a URL, GET serves the bytes."""

    def __init__(self) -> None:
        self.files: dict[str, bytes] = {}
        self.uploaded_names: list[str] = []

    def handler(self, request: httpx.Request) -> httpx.Response:
        if request.method == "POST":
            body = request.read()
            name = re.search(rb'filename="([^"]+)"', body).group(1).decode()  # type: ignore[union-attr]
            self.uploaded_names.append(name)
            start = body.index(b"\r\n\r\n", body.index(b"fileToUpload")) + 4
            end = body.rindex(b"\r\n--")
            url = f"https://files.catbox.moe/{secrets.token_hex(3)}.bin"
            self.files[url] = body[start:end]
            return httpx.Response(200, text=url)
        data = self.files.get(str(request.url))
        return httpx.Response(200, content=data) if data is not None else httpx.Response(404)


@pytest.fixture
def fake_catbox(monkeypatch) -> FakeCatbox:
    fake = FakeCatbox()
    real = httpx.AsyncClient

    def client(*args, **kwargs):  # type: ignore[no-untyped-def]
        kwargs["transport"] = httpx.MockTransport(fake.handler)
        return real(*args, **kwargs)

    monkeypatch.setattr(cb.httpx, "AsyncClient", client)
    return fake


def _cached_track(audio: bytes) -> Path:
    path = config.get_paths().cache / "abc.m4a"
    path.write_bytes(audio)
    with session_scope() as session:
        session.add(Track(id="yt:abc", title="Song", artist="Artist", platform="youtube"))
        session.flush()
        session.add(CacheEntry(track_id="yt:abc", path=str(path), size_bytes=len(audio), complete=True))
    return path


def test_backup_then_restore_after_cache_loss(fake_catbox: FakeCatbox) -> None:
    audio = os.urandom(300_000)
    path = _cached_track(audio)

    assert asyncio.run(cb.backup_track("yt:abc")) is True
    assert len(fake_catbox.files) == 1
    stored = next(iter(fake_catbox.files.values()))
    assert audio[:1000] not in stored  # only ciphertext leaves the machine
    assert "Song" not in fake_catbox.uploaded_names[0] and fake_catbox.uploaded_names[0].endswith(".bin")
    sources = json.loads(config.get_paths().sources_file.read_text())
    entry = next(iter(sources.values()))
    assert entry["catbox_url"] in fake_catbox.files
    assert not list(config.get_paths().cache.glob("*.bin"))  # encrypted parts are cleaned up

    # A second backup of the same track is a no-op.
    assert asyncio.run(cb.backup_track("yt:abc")) is False

    # The cache loses the file; replay restores it from the encrypted backup.
    path.unlink()
    with session_scope() as session:
        session.delete(session.get(CacheEntry, "yt:abc"))
    restored = asyncio.run(cb.restore_track("yt:abc"))
    assert restored is not None and restored.read_bytes() == audio
    with session_scope() as session:
        assert session.get(CacheEntry, "yt:abc").complete


def test_restore_forgets_a_backup_that_is_gone(fake_catbox: FakeCatbox) -> None:
    _cached_track(b"x" * 1000)
    asyncio.run(cb.backup_track("yt:abc"))
    fake_catbox.files.clear()
    assert asyncio.run(cb.restore_track("yt:abc")) is None
    with session_scope() as session:
        assert session.get(CatboxUpload, "yt:abc") is None


def test_stream_restores_from_backup(client, fake_catbox: FakeCatbox) -> None:
    audio = os.urandom(50_000)
    path = _cached_track(audio)
    asyncio.run(cb.backup_track("yt:abc"))
    path.unlink()
    with session_scope() as session:
        session.delete(session.get(CacheEntry, "yt:abc"))

    resp = client.get("/playback/yt:abc/stream")
    assert resp.status_code == 200 and resp.content == audio


def test_backup_is_opt_in(client) -> None:
    assert client.get("/settings").json()["catbox_enabled"] is False
    assert cb.schedule_backup("yt:abc") is False
    assert client.put("/settings", json={"catbox_enabled": True}).json()["catbox_enabled"] is True


def test_refused_upload_fails_fast_and_sends_userhash(monkeypatch) -> None:
    seen: list[bytes] = []

    def refuse(request: httpx.Request) -> httpx.Response:
        seen.append(request.read())
        return httpx.Response(412, text="Invalid uploader")

    real = httpx.AsyncClient
    monkeypatch.setattr(
        cb.httpx, "AsyncClient", lambda *a, **k: real(*a, **{**k, "transport": httpx.MockTransport(refuse)})
    )
    _cached_track(b"y" * 500)
    config.save_settings({"catbox_userhash": "abc123"})
    assert asyncio.run(cb.backup_track("yt:abc")) is False
    assert len(seen) == 1  # no pointless retries on a refusal
    assert b'name="userhash"' in seen[0] and b"abc123" in seen[0]
    assert not list(config.get_paths().cache.glob("*.bin"))
