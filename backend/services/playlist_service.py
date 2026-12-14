"""Playlists stored as `.resonance/playlists/{name}.json` lists of RSN codes."""

from __future__ import annotations

import json
import logging
import threading
from pathlib import Path
from typing import Any

from sqlalchemy.orm import Session

from config import get_paths
from models.schemas import PlaylistOut, PlaylistSummary
from services.search_rank import track_key
from services.storage_service import ensure_code, safe_name, track_for_code, track_out, write_sources_file

log = logging.getLogger("resonance.playlists")
_lock = threading.Lock()


class PlaylistError(Exception):
    pass


class AlreadyInPlaylist(PlaylistError):
    pass


def _without_duplicates(session: Session, codes: list[str]) -> list[str]:
    """Keeps the first entry of each song: another copy of it (the catalog's, a video...)
    or the same code twice is dropped. Codes of unknown tracks are kept as they are."""
    seen: set[tuple[str, str]] = set()
    kept: list[str] = []
    for code in codes:
        track = track_for_code(session, code)
        key = track_key(track) if track is not None else ("code", code)
        if key not in seen:
            seen.add(key)
            kept.append(code)
    return kept


def _tidy(session: Session, name: str) -> dict[str, Any]:
    """Reads a playlist, removing duplicates saved before playlists skipped them."""
    with _lock:
        data = _read(name)
        kept = _without_duplicates(session, data["tracks"])
        if kept != data["tracks"]:
            log.info("removed %d duplicate(s) from playlist %s", len(data["tracks"]) - len(kept), name)
            data["tracks"] = kept
            _write(data)
        return data


def _path(name: str) -> Path:
    return get_paths().playlists / f"{safe_name(name, max_len=100)}.json"


def _read(name: str) -> dict[str, Any]:
    path = _path(name)
    if not path.exists():
        raise PlaylistError(f"Playlist '{name}' not found")
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except ValueError as exc:
        raise PlaylistError(f"Playlist '{name}' is corrupted") from exc
    data.setdefault("name", name)
    data.setdefault("type", "mixed")
    data["tracks"] = [str(c) for c in data.get("tracks") or []]
    return data


def _write(data: dict[str, Any]) -> None:
    path = _path(data["name"])
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=2, ensure_ascii=False), encoding="utf-8")
    tmp.replace(path)


def list_playlists(session: Session) -> list[PlaylistSummary]:
    summaries = []
    for path in sorted(get_paths().playlists.glob("*.json")):
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except ValueError:
            log.warning("skipping unreadable playlist %s", path.name)
            continue
        try:
            data = _tidy(session, data.get("name", path.stem))
        except PlaylistError:
            pass
        codes = data.get("tracks") or []
        art: list[str] = []
        for code in codes:
            track = track_for_code(session, code)
            if track and track.artwork_url and track.artwork_url not in art:
                art.append(track.artwork_url)
            if len(art) == 4:
                break
        summaries.append(
            PlaylistSummary(
                name=data.get("name", path.stem),
                type=data.get("type", "mixed"),
                track_count=len(codes),
                artwork_urls=art,
            )
        )
    return summaries


def create_playlist(name: str, kind: str) -> dict[str, Any]:
    with _lock:
        if _path(name).exists():
            raise PlaylistError(f"Playlist '{name}' already exists")
        data = {"name": name.strip(), "type": kind, "tracks": []}
        _write(data)
        return data


def get_playlist(session: Session, name: str) -> PlaylistOut:
    data = _tidy(session, name)
    tracks, missing = [], []
    for code in data["tracks"]:
        track = track_for_code(session, code)
        if track is None:
            missing.append(code)
        else:
            tracks.append(track_out(session, track))
    return PlaylistOut(name=data["name"], type=data["type"], tracks=tracks, codes=data["tracks"], missing_codes=missing)


def add_track(session: Session, name: str, track_id: str) -> str:
    """Raises AlreadyInPlaylist if the song (or another copy of it) is already there."""
    code = ensure_code(session, track_id)
    with _lock:
        data = _read(name)
        if _without_duplicates(session, [*data["tracks"], code]) == data["tracks"]:
            raise AlreadyInPlaylist(f"This song is already in {data['name']}")
        data["tracks"].append(code)
        _write(data)
    session.flush()
    write_sources_file(session)
    return code


def add_many(session: Session, name: str, track_ids: list[str]) -> tuple[int, int]:
    """Appends tracks in order, skipping songs already there. Returns (added, skipped)."""
    codes = [ensure_code(session, i) for i in track_ids]
    session.flush()
    with _lock:
        data = _read(name)
        before = len(data["tracks"])
        data["tracks"] = _without_duplicates(session, [*data["tracks"], *codes])
        _write(data)
    write_sources_file(session)
    added = len(data["tracks"]) - before
    return added, len(codes) - added


def exists(name: str) -> bool:
    return _path(name).exists()


def remove_track(name: str, code: str) -> None:
    with _lock:
        data = _read(name)
        data["tracks"] = [c for c in data["tracks"] if c != code]
        _write(data)


def set_tracks(name: str, codes: list[str]) -> None:
    with _lock:
        data = _read(name)
        if sorted(codes) != sorted(data["tracks"]):
            raise PlaylistError("Reorder must contain exactly the playlist's current tracks")
        data["tracks"] = codes
        _write(data)


def rename_playlist(old: str, new: str) -> None:
    with _lock:
        data = _read(old)
        if _path(new).exists():
            raise PlaylistError(f"Playlist '{new}' already exists")
        data["name"] = new.strip()
        _write(data)
        _path(old).unlink(missing_ok=True)


def delete_playlist(name: str) -> None:
    with _lock:
        path = _path(name)
        if not path.exists():
            raise PlaylistError(f"Playlist '{name}' not found")
        path.unlink()
