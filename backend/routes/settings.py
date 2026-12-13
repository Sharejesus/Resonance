"""User settings and personal data export (metadata only; never audio files)."""

from __future__ import annotations

import io
import json
import socket
import zipfile
from datetime import datetime
from typing import Any

from fastapi import APIRouter, Depends, Request
from fastapi.responses import StreamingResponse
from sqlalchemy import select
from sqlalchemy.orm import Session

from config import get_paths, load_settings, save_settings
from database import get_session
from models.db import PlayEvent, Podcast, Track
from models.schemas import SettingsIn

router = APIRouter(prefix="/settings", tags=["settings"])

LOOPBACK = {"127.0.0.1", "::1", "localhost", "testclient"}


def is_local(request: Request) -> bool:
    return (request.client.host if request.client else "") in LOOPBACK


@router.get("")
def get_settings() -> dict[str, Any]:
    return load_settings()


@router.put("")
def update_settings(body: SettingsIn) -> dict[str, Any]:
    return save_settings(body.model_dump(exclude_none=True))


@router.get("/network")
def network(request: Request) -> dict[str, Any]:
    """Home-network access: whether it is on, and this computer's address for other devices."""
    return {
        "network_access": bool(load_settings().get("network_access")),
        "lan_addresses": lan_addresses(),
        "is_local": is_local(request),
    }


def lan_addresses() -> list[str]:
    """Best-effort LAN address of this computer, for showing the website's address."""
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
            # No packet is sent; connecting a UDP socket just picks the outgoing interface.
            probe.connect(("192.0.2.1", 80))
            return [probe.getsockname()[0]]
    except OSError:
        return []


@router.get("/export")
def export(session: Session = Depends(get_session)) -> StreamingResponse:
    paths = get_paths()
    history = [
        {
            "track_id": e.track_id,
            "played_at": e.played_at.isoformat(),
            "completed": e.completed,
            "skipped": e.skipped,
            "listened_seconds": e.listened_seconds,
            "source": e.source_platform,
        }
        for e in session.scalars(select(PlayEvent).order_by(PlayEvent.played_at))
    ]
    liked = [
        {"id": t.id, "title": t.title, "artist": t.artist, "platform": t.platform}
        for t in session.scalars(select(Track).where(Track.liked.is_(True)))
    ]
    podcasts = [
        {"id": p.id, "name": p.name, "author": p.author, "feed_url": p.feed_url}
        for p in session.scalars(select(Podcast).where(Podcast.followed.is_(True)))
    ]
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED) as archive:
        # The catbox account hash works like a password; keep it out of exports.
        exported = {k: v for k, v in load_settings().items() if k != "catbox_userhash"}
        archive.writestr("settings.json", json.dumps(exported, indent=2))
        archive.writestr("history.json", json.dumps(history, indent=2))
        archive.writestr("liked.json", json.dumps(liked, indent=2, ensure_ascii=False))
        archive.writestr("followed_podcasts.json", json.dumps(podcasts, indent=2, ensure_ascii=False))
        if paths.sources_file.exists():
            archive.write(paths.sources_file, "sources.json")
        for playlist in paths.playlists.glob("*.json"):
            archive.write(playlist, f"playlists/{playlist.name}")
    buffer.seek(0)
    name = f"resonance-export-{datetime.now():%Y%m%d}.zip"
    return StreamingResponse(
        buffer, media_type="application/zip", headers={"Content-Disposition": f'attachment; filename="{name}"'}
    )
