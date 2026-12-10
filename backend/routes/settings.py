"""User settings and personal data export (metadata only; never audio files)."""

from __future__ import annotations

import io
import json
import zipfile
from datetime import datetime
from typing import Any

from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import StreamingResponse
from sqlalchemy import select
from sqlalchemy.orm import Session

from config import get_paths, load_settings, save_settings
from database import get_session
from models.db import PlayEvent, Podcast, Track
from models.schemas import SettingsIn
from services import auth_service

router = APIRouter(prefix="/settings", tags=["settings"])


@router.get("")
def get_settings() -> dict[str, Any]:
    return load_settings()


@router.put("")
def update_settings(body: SettingsIn) -> dict[str, Any]:
    if body.network_access and not auth_service.pin_is_set():
        raise HTTPException(409, "Set a PIN before opening Resonance to other devices.")
    return save_settings(body.model_dump(exclude_none=True))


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
