"""Encrypted catbox.moe backup of played audio (opt-in).

Catbox files are readable by anyone who has the link, so audio is never uploaded as-is:
each file is encrypted on this machine with a key that never leaves it
(`.resonance/catbox.key`, AES-256-GCM). The uploaded blobs have random names and carry
no metadata; without the key they are indistinguishable from noise and can't be played
or shared. On a later play, if the local cached copy is gone (evicted, cleared, or on a
fresh install that kept the key and database), the blob is fetched, decrypted back into
the private cache, and played from there.

Blob format (v1), streamed in fixed-size records so large episodes never sit in memory:
    header  = b"RSNC" | version (1 byte) | record size (4 bytes, big-endian) | file id (16 bytes)
    record  = nonce (12 bytes) | AES-GCM(plaintext chunk) incl. 16-byte tag
The associated data of each record is file id | record index | final flag, so records
can't be reordered, swapped between files, or truncated without decryption failing.
Blobs over catbox's 200 MB limit are split into parts and uploaded separately.
"""

from __future__ import annotations

import asyncio
import logging
import os
import secrets
import struct
from collections.abc import AsyncIterator, Iterator
from pathlib import Path
from typing import BinaryIO

import httpx
from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

from config import get_paths, load_settings
from database import session_scope
from models.db import CacheEntry, CatboxUpload, utcnow
from services import tasks
from services.storage_service import cached_path, downloaded_path, ensure_code, write_sources_file

log = logging.getLogger("resonance.catbox")

API_URL = "https://catbox.moe/user/api.php"
MAGIC = b"RSNC"
VERSION = 1
RECORD_PLAIN = 1 << 20  # 1 MiB of audio per record
NONCE_LEN = 12
TAG_LEN = 16
FILE_ID_LEN = 16
HEADER_LEN = len(MAGIC) + 1 + 4 + FILE_ID_LEN
RECORD_CIPHER = NONCE_LEN + RECORD_PLAIN + TAG_LEN
# Catbox rejects uploads over 200 MB; stay clearly below it.
PART_LIMIT = 190 * 1024 * 1024
UPLOAD_TIMEOUT = httpx.Timeout(600.0, connect=20.0)
MAX_ATTEMPTS = 3


class BackupError(Exception):
    pass


# ---------------------------------------------------------------------------
# Key
# ---------------------------------------------------------------------------


def key_path() -> Path:
    return get_paths().root / "catbox.key"


def load_key(create: bool = True) -> bytes | None:
    path = key_path()
    if path.exists():
        key = path.read_bytes()
        if len(key) != 32:
            raise BackupError(f"{path} is not a valid 32-byte key")
        return key
    if not create:
        return None
    key = AESGCM.generate_key(bit_length=256)
    # O_EXCL: if two tasks race to create the key, exactly one wins and the other re-reads it.
    try:
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    except FileExistsError:
        return load_key(create=False)
    with os.fdopen(fd, "wb") as fh:
        fh.write(key)
    log.info("created catbox encryption key at %s (back it up to restore backups elsewhere)", path)
    return key


# ---------------------------------------------------------------------------
# Encryption
# ---------------------------------------------------------------------------


def _aad(file_id: bytes, index: int, final: bool) -> bytes:
    return file_id + struct.pack(">QB", index, 1 if final else 0)


def encrypt_stream(key: bytes, src: BinaryIO) -> Iterator[bytes]:
    """Yield the encrypted blob for `src` piece by piece."""
    aead = AESGCM(key)
    file_id = secrets.token_bytes(FILE_ID_LEN)
    yield MAGIC + bytes([VERSION]) + struct.pack(">I", RECORD_PLAIN) + file_id
    index = 0
    chunk = src.read(RECORD_PLAIN)
    while True:
        following = src.read(RECORD_PLAIN)
        final = not following
        nonce = secrets.token_bytes(NONCE_LEN)
        yield nonce + aead.encrypt(nonce, chunk, _aad(file_id, index, final))
        if final:
            return
        chunk = following
        index += 1


class Decryptor:
    """Incremental decryption of a blob fed in arbitrary pieces (e.g. HTTP chunks)."""

    def __init__(self, key: bytes) -> None:
        self._aead = AESGCM(key)
        self._buf = bytearray()
        self._file_id: bytes | None = None
        self._record = 0
        self._index = 0

    def feed(self, data: bytes) -> bytes:
        self._buf += data
        out = bytearray()
        if self._file_id is None:
            if len(self._buf) < HEADER_LEN:
                return b""
            if bytes(self._buf[:4]) != MAGIC or self._buf[4] != VERSION:
                raise BackupError("not a Resonance backup blob")
            (plain,) = struct.unpack(">I", self._buf[5:9])
            self._record = NONCE_LEN + plain + TAG_LEN
            self._file_id = bytes(self._buf[9:HEADER_LEN])
            del self._buf[:HEADER_LEN]
        # Keep the last full record back: only finish() knows whether it is the final one.
        while len(self._buf) > self._record:
            out += self._open(bytes(self._buf[: self._record]), final=False)
            del self._buf[: self._record]
        return bytes(out)

    def finish(self) -> bytes:
        if self._file_id is None or not self._buf:
            raise BackupError("backup blob is truncated")
        out = self._open(bytes(self._buf), final=True)
        self._buf.clear()
        return out

    def _open(self, record: bytes, final: bool) -> bytes:
        assert self._file_id is not None
        try:
            plain = self._aead.decrypt(record[:NONCE_LEN], record[NONCE_LEN:], _aad(self._file_id, self._index, final))
        except InvalidTag as exc:
            raise BackupError("backup blob failed authentication (wrong key or corrupted)") from exc
        self._index += 1
        return plain


def encrypt_to_parts(key: bytes, src_path: Path, out_dir: Path, part_limit: int = PART_LIMIT) -> list[Path]:
    """Encrypt `src_path` into one or more part files no larger than `part_limit`."""
    stem = secrets.token_hex(12)
    parts: list[Path] = []
    current: BinaryIO | None = None
    written = 0
    try:
        with src_path.open("rb") as src:
            for piece in encrypt_stream(key, src):
                view = memoryview(piece)
                while view:
                    if current is None or written >= part_limit:
                        if current is not None:
                            current.close()
                        path = out_dir / f"{stem}.{len(parts)}.bin"
                        parts.append(path)
                        current = path.open("wb")
                        written = 0
                    take = min(len(view), part_limit - written)
                    current.write(view[:take])
                    written += take
                    view = view[take:]
    except BaseException:
        if current is not None:
            current.close()
        for path in parts:
            path.unlink(missing_ok=True)
        raise
    if current is not None:
        current.close()
    return parts


# ---------------------------------------------------------------------------
# Upload / restore
# ---------------------------------------------------------------------------


async def _upload_part(client: httpx.AsyncClient, path: Path) -> str:
    form = {"reqtype": "fileupload"}
    userhash = str(load_settings().get("catbox_userhash") or "").strip()
    if userhash:
        # Uploads tied to a catbox account; catbox refuses anonymous uploads from some networks.
        form["userhash"] = userhash
    last: Exception | None = None
    for attempt in range(MAX_ATTEMPTS):
        try:
            with path.open("rb") as fh:
                # Random file name: the upload reveals nothing about the track.
                files = {"fileToUpload": (f"{secrets.token_hex(8)}.bin", fh, "application/octet-stream")}
                resp = await client.post(API_URL, data=form, files=files)
            text = resp.text.strip()
            if resp.status_code == 200 and text.startswith("https://"):
                return text
            last = BackupError(f"catbox answered {resp.status_code}: {text[:200]}")
            if 400 <= resp.status_code < 500 and resp.status_code != 429:
                # A refusal (e.g. 412 "Invalid uploader") won't change on retry.
                hint = "" if userhash else " (try setting a catbox account userhash in Settings)"
                raise BackupError(f"{last}{hint}")
        except httpx.HTTPError as exc:
            last = exc
        await asyncio.sleep(2 ** (attempt + 1))
    raise BackupError(f"upload failed after {MAX_ATTEMPTS} attempts: {last}")


def _source_file(track_id: str) -> tuple[Path, str] | None:
    with session_scope() as session:
        path = cached_path(session, track_id) or downloaded_path(session, track_id)
    if path is None:
        return None
    return path, path.suffix.lstrip(".").lower()


async def backup_track(track_id: str) -> bool:
    """Encrypt and upload the local copy of `track_id`. Returns True if a backup was made."""
    with session_scope() as session:
        if session.get(CatboxUpload, track_id) is not None:
            return False
    found = _source_file(track_id)
    if found is None:
        return False
    src, ext = found
    key = load_key()
    assert key is not None
    work = get_paths().cache
    parts = await asyncio.to_thread(encrypt_to_parts, key, src, work)
    try:
        async with httpx.AsyncClient(timeout=UPLOAD_TIMEOUT, headers={"User-Agent": "Resonance/1.0"}) as client:
            urls = [await _upload_part(client, part) for part in parts]
    except BackupError as exc:
        log.warning("catbox backup of %s failed: %s", track_id, exc)
        return False
    finally:
        for part in parts:
            part.unlink(missing_ok=True)
    with session_scope() as session:
        session.merge(
            CatboxUpload(track_id=track_id, urls=urls, ext=ext, size_bytes=src.stat().st_size, uploaded_at=utcnow())
        )
        ensure_code(session, track_id)
        session.flush()
        write_sources_file(session)
    log.info("backed up %s to catbox (%d part%s, encrypted)", track_id, len(urls), "" if len(urls) == 1 else "s")
    return True


def backup_enabled() -> bool:
    return bool(load_settings().get("catbox_enabled", False))


def schedule_backup(track_id: str) -> bool:
    """Back up a track that is playing (spec: upload while playing, never ahead of time)."""
    # Songs uploaded from this computer are the user's own files: they never leave it.
    if not backup_enabled() or track_id.startswith("local:"):
        return False
    return tasks.spawn(f"catbox:{track_id}", backup_track(track_id))


async def _blob_pieces(client: httpx.AsyncClient, urls: list[str]) -> AsyncIterator[bytes]:
    for url in urls:
        async with client.stream("GET", url) as resp:
            if resp.status_code != 200:
                raise BackupError(f"backup part is gone ({resp.status_code})")
            async for piece in resp.aiter_bytes(1 << 16):
                yield piece


async def restore_track(track_id: str) -> Path | None:
    """Fetch and decrypt a backup into the private cache. Returns the cached file, or None."""
    with session_scope() as session:
        row = session.get(CatboxUpload, track_id)
        if row is None:
            return None
        urls, ext = list(row.urls), row.ext or "bin"
    key = load_key(create=False)
    if key is None:
        log.warning("catbox backup of %s exists but the key is missing; ignoring it", track_id)
        return None

    from services.cache_service import cache_stem, enforce_limit  # cache_service imports us

    target = get_paths().cache / f"{cache_stem(track_id)}.{ext}"
    tmp = target.with_suffix(target.suffix + ".part")
    decryptor = Decryptor(key)
    try:
        async with httpx.AsyncClient(
            follow_redirects=True, timeout=httpx.Timeout(60.0, connect=15.0), headers={"User-Agent": "Resonance/1.0"}
        ) as client:
            with tmp.open("wb") as fh:
                async for piece in _blob_pieces(client, urls):
                    fh.write(decryptor.feed(piece))
                fh.write(decryptor.finish())
    except (BackupError, httpx.HTTPError, OSError) as exc:
        tmp.unlink(missing_ok=True)
        log.warning("restoring %s from catbox failed: %s", track_id, exc)
        if isinstance(exc, BackupError):
            # Gone or unreadable for good: forget it so the next play re-uploads a fresh copy.
            with session_scope() as session:
                stale = session.get(CatboxUpload, track_id)
                if stale is not None:
                    session.delete(stale)
        return None
    tmp.replace(target)

    with session_scope() as session:
        entry = session.get(CacheEntry, track_id) or CacheEntry(track_id=track_id)
        entry.path = str(target)
        entry.size_bytes = target.stat().st_size
        entry.complete = True
        entry.last_access = utcnow()
        session.add(entry)
        session.flush()
        enforce_limit(session)
        write_sources_file(session)
    log.info("restored %s from encrypted catbox backup", track_id)
    return target
