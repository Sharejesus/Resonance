"""'For You' recommendations."""

from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session

from database import get_session
from models.db import Track
from models.schemas import RecommendationsOut, TrackOut
from services import radio_service, recommend_service
from services.storage_service import track_out

router = APIRouter(prefix="/recommendations", tags=["recommendations"])


@router.get("", response_model=RecommendationsOut)
async def get_recommendations(refresh: bool = False, session: Session = Depends(get_session)) -> RecommendationsOut:
    return await recommend_service.recommendations(session, refresh=refresh)


def _set_not_interested(session: Session, track_id: str, value: bool) -> TrackOut:
    track = session.get(Track, track_id)
    if track is None:
        raise HTTPException(404, "Unknown track")
    track.not_interested = value
    if value:
        track.liked = False
    return track_out(session, track)


@router.put("/not-interested/{track_id}", response_model=TrackOut)
def not_interested(track_id: str, session: Session = Depends(get_session)) -> TrackOut:
    return _set_not_interested(session, track_id, True)


@router.delete("/not-interested/{track_id}", response_model=TrackOut)
def undo_not_interested(track_id: str, session: Session = Depends(get_session)) -> TrackOut:
    return _set_not_interested(session, track_id, False)


@router.get("/radio/{track_id}", response_model=list[TrackOut])
async def song_radio(
    track_id: str, limit: int = 30, exclude: str = "", session: Session = Depends(get_session)
) -> list[TrackOut]:
    """Songs like this one, for song radio and Autoplay. `exclude`: comma-separated ids
    already in the queue (copies of those songs are left out too)."""
    seed = session.get(Track, track_id)
    if seed is None:
        raise HTTPException(404, "Unknown track")
    skip = [i for i in exclude.split(",") if i][:300]
    return await radio_service.radio(session, seed, limit=min(max(limit, 1), 100), exclude=skip)
