"""Songs uploaded from this computer, like YouTube Music's uploads.

Each file is copied into `~/.resonance/downloads/uploads/<artist>/`. The song then keeps
playing if the original is moved or deleted. Its title, artist, album and cover art come from
the file's tags; without tags, an "Artist - Title" file name is used. An uploaded song is
stored as a finished download, so it plays offline and shows in Downloads. It is never
backed up to catbox (see catbox_service.schedule_backup).
"""

from __future__ import annotations

import hashlib
import logging
import re
import shutil
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from sqlalchemy.orm import Session

from config import get_paths
from models.db import Download, Track
from services.storage_service import safe_name, write_sources_file

log = logging.getLogger("resonance.uploads")

PREFIX = "local:"
AUDIO_EXTENSIONS = frozenset(
    {".mp3", ".m4a", ".aac", ".flac", ".ogg", ".oga", ".opus", ".wav", ".wma", ".aiff", ".aif", ".alac", ".webm"}
)
MAX_BYTES = 2 * 1024**3
MAX_FILES = 500


@dataclass
class Uploaded:
    tracks: list[Track] = field(default_factory=list)
    already: int = 0  # uploaded before: reused, not copied again
    failed: list[tuple[str, str]] = field(default_factory=list)  # (file name, reason)


def is_upload(track_id: str) -> bool:
    return track_id.startswith(PREFIX)


def uploads_dir() -> Path:
    return get_paths().downloads / "uploads"


def _digest(path: Path) -> str:
    sha = hashlib.sha1()
    with path.open("rb") as handle:
        while chunk := handle.read(1 << 20):
            sha.update(chunk)
    return sha.hexdigest()[:16]


def _first(tags: Any, *keys: str) -> str:
    if not tags:
        return ""
    for key in keys:
        try:
            value = tags.get(key)
        except (KeyError, ValueError, TypeError):
            continue
        if isinstance(value, list):
            value = value[0] if value else ""
        text = str(value or "").strip()
        if text:
            return text
    return ""


def _cover(path: Path) -> tuple[bytes, str] | None:
    """Embedded cover art as (bytes, extension), from ID3, MP4 or FLAC/Ogg pictures."""
    try:
        import mutagen

        audio = mutagen.File(path)
    except Exception:  # noqa: BLE001 - a broken tag must not stop the upload
        return None
    if audio is None:
        return None
    pictures: list[Any] = list(getattr(audio, "pictures", []) or [])
    tags = audio.tags
    if tags is not None:
        try:
            pictures += [tags[k] for k in tags.keys() if str(k).startswith("APIC")]
        except Exception:  # noqa: BLE001
            pass
        try:
            covr = tags.get("covr")
        except Exception:  # noqa: BLE001
            covr = None
        if covr:
            data = bytes(covr[0])
            return data, ".png" if data[:4] == b"\x89PNG" else ".jpg"
        try:
            blocks = tags.get("metadata_block_picture") or []
        except Exception:  # noqa: BLE001
            blocks = []
        for block in blocks:
            try:
                import base64

                from mutagen.flac import Picture

                pictures.append(Picture(base64.b64decode(block)))
            except Exception:  # noqa: BLE001
                continue
    for picture in pictures:
        data = getattr(picture, "data", b"")
        if data:
            return data, ".png" if data[:4] == b"\x89PNG" else ".jpg"
    return None


def read_tags(path: Path) -> dict[str, Any]:
    """Title, artist, album, genre and duration from the file, falling back to its name."""
    info: dict[str, Any] = {"title": "", "artist": "", "album": "", "genre": "", "duration": 0.0}
    try:
        import mutagen

        audio = mutagen.File(path, easy=True)
    except Exception as exc:  # noqa: BLE001
        log.info("couldn't read tags of %s: %s", path.name, exc)
        audio = None
    if audio is not None:
        tags = audio.tags
        info["title"] = _first(tags, "title")
        info["artist"] = _first(tags, "artist", "albumartist", "performer")
        info["album"] = _first(tags, "album")
        info["genre"] = _first(tags, "genre")
        length = getattr(getattr(audio, "info", None), "length", 0) or 0
        info["duration"] = float(length)
        if not info["title"]:
            # Formats without an "easy" tag view (ID3 in WAV/AIFF, raw MP4 atoms).
            try:
                raw = mutagen.File(path)
            except Exception:  # noqa: BLE001
                raw = None
            tags = getattr(raw, "tags", None)
            info["title"] = _first(tags, "TIT2", "\xa9nam")
            info["artist"] = info["artist"] or _first(tags, "TPE1", "TPE2", "\xa9ART", "aART")
            info["album"] = info["album"] or _first(tags, "TALB", "\xa9alb")
            info["genre"] = info["genre"] or _first(tags, "TCON", "\xa9gen")
    if not info["title"]:
        stem = re.sub(r"[_]+", " ", path.stem).strip()
        stem = re.sub(r"^\d{1,3}[\s.\-]+", "", stem) or stem  # "01 - Song" track numbers
        if not info["artist"] and " - " in stem:
            artist, title = stem.split(" - ", 1)
            info["artist"], info["title"] = artist.strip(), title.strip()
        else:
            info["title"] = stem
    return info


def _store(session: Session, source: Path) -> tuple[Track, bool]:
    """Copies one file in and records it. Returns (track, was_already_uploaded)."""
    track_id = PREFIX + _digest(source)
    existing = session.get(Track, track_id)
    download = session.get(Download, track_id)
    if existing is not None and download and download.path and Path(download.path).exists():
        return existing, True

    tags = read_tags(source)
    folder = uploads_dir() / safe_name(tags["artist"] or "Unknown artist")
    folder.mkdir(parents=True, exist_ok=True)
    dest = folder / f"{safe_name(tags['title'])} [{track_id[len(PREFIX) : len(PREFIX) + 8]}]{source.suffix.lower()}"
    shutil.copy2(source, dest)

    artwork = ""
    cover = _cover(source)
    if cover is not None:
        covers = uploads_dir() / ".covers"
        covers.mkdir(parents=True, exist_ok=True)
        cover_path = covers / f"{track_id[len(PREFIX) :]}{cover[1]}"
        cover_path.write_bytes(cover[0])
        artwork = cover_path.as_uri()

    track = existing or Track(id=track_id)
    track.kind = "song"
    track.title = tags["title"][:300]
    track.artist = tags["artist"][:300]
    track.album = tags["album"][:300]
    track.genre = tags["genre"][:100]
    track.duration = tags["duration"]
    track.artwork_url = artwork
    track.platform = "local"
    track.source_url = dest.as_uri()
    if existing is None:
        session.add(track)
    session.flush()
    if download is None:
        download = Download(track_id=track_id)
        session.add(download)
    download.status, download.progress, download.error = "done", 1.0, ""
    download.path, download.size_bytes = str(dest), dest.stat().st_size
    session.flush()
    return track, False


def add_files(session: Session, paths: list[str]) -> Uploaded:
    result = Uploaded()
    for raw in paths[:MAX_FILES]:
        path = Path(raw).expanduser()
        name = path.name or raw
        if not path.is_file():
            result.failed.append((name, "file not found"))
            continue
        if path.suffix.lower() not in AUDIO_EXTENSIONS:
            result.failed.append((name, "not an audio file Resonance can play"))
            continue
        if path.stat().st_size > MAX_BYTES:
            result.failed.append((name, "larger than 2 GB"))
            continue
        try:
            track, already = _store(session, path)
        except OSError as exc:
            log.warning("upload of %s failed: %s", path, exc)
            result.failed.append((name, exc.strerror or "couldn't copy the file"))
            continue
        result.tracks.append(track)
        result.already += already
    if len(paths) > MAX_FILES:
        result.failed.append((f"{len(paths) - MAX_FILES} more files", f"at most {MAX_FILES} at a time"))
    write_sources_file(session)
    return result


def delete_upload(session: Session, track_id: str) -> bool:
    """Deletes the stored copy and its cover; the original file is never touched."""
    download = session.get(Download, track_id)
    if download is None:
        return False
    if download.path:
        path = Path(download.path)
        root = uploads_dir()
        if root in path.parents:
            path.unlink(missing_ok=True)
            try:
                path.parent.rmdir()
            except OSError:
                pass
    for cover in (uploads_dir() / ".covers").glob(f"{track_id[len(PREFIX) :]}.*"):
        cover.unlink(missing_ok=True)
    session.delete(download)
    session.flush()
    write_sources_file(session)
    return True
