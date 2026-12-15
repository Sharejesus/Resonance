"""Playlists, sources list (RSN codes) and the Home screen feed."""

from __future__ import annotations

from datetime import datetime

from fastapi import APIRouter, Depends, HTTPException, Response
from pydantic import BaseModel
from sqlalchemy.orm import Session

from database import get_session
from models.db import Track
from models.schemas import (
    PlaylistAddIn,
    PlaylistImportIn,
    PlaylistImportOut,
    PlaylistIn,
    PlaylistOut,
    PlaylistSummary,
    PlaylistTracksIn,
    SourceEntry,
    TrackOut,
    UploadFailure,
    UploadIn,
    UploadOut,
)
from routes.playback import recent
from services import import_service, playlist_service, recommend_service, upload_service
from services.playlist_service import PlaylistError
from services.storage_service import source_entries, track_for_code, track_out

router = APIRouter(prefix="/library", tags=["library"])


def _err(exc: PlaylistError) -> HTTPException:
    status = 404 if "not found" in str(exc) else 409 if "exists" in str(exc) else 400
    return HTTPException(status, str(exc))


@router.get("/playlists", response_model=list[PlaylistSummary])
def playlists(session: Session = Depends(get_session)) -> list[PlaylistSummary]:
    return playlist_service.list_playlists(session)


@router.post("/playlists", response_model=PlaylistOut, status_code=201)
def create(body: PlaylistIn, session: Session = Depends(get_session)) -> PlaylistOut:
    try:
        playlist_service.create_playlist(body.name, body.type)
        return playlist_service.get_playlist(session, body.name)
    except PlaylistError as exc:
        raise _err(exc) from exc


@router.get("/playlists/{name}", response_model=PlaylistOut)
def get(name: str, session: Session = Depends(get_session)) -> PlaylistOut:
    try:
        return playlist_service.get_playlist(session, name)
    except PlaylistError as exc:
        raise _err(exc) from exc


class RenameIn(BaseModel):
    name: str


@router.patch("/playlists/{name}", response_model=PlaylistOut)
def rename(name: str, body: RenameIn, session: Session = Depends(get_session)) -> PlaylistOut:
    try:
        playlist_service.rename_playlist(name, body.name)
        return playlist_service.get_playlist(session, body.name)
    except PlaylistError as exc:
        raise _err(exc) from exc


@router.delete("/playlists/{name}", status_code=204)
def delete(name: str) -> Response:
    try:
        playlist_service.delete_playlist(name)
    except PlaylistError as exc:
        raise _err(exc) from exc
    return Response(status_code=204)


@router.post("/playlists/import", response_model=PlaylistImportOut, status_code=201)
async def import_playlist(body: PlaylistImportIn, session: Session = Depends(get_session)) -> PlaylistImportOut:
    """Copy a Spotify, YouTube Music, YouTube or SoundCloud playlist (or album) into a new playlist."""
    try:
        result = await import_service.import_playlist(session, body.url, body.name.strip())
        session.commit()
    except import_service.ImportFailed as exc:
        raise HTTPException(422, str(exc)) from exc
    except PlaylistError as exc:
        raise _err(exc) from exc
    return PlaylistImportOut(
        playlist=playlist_service.get_playlist(session, result.name),
        source=result.source,
        added=result.added,
        duplicates=result.duplicates,
        truncated=result.truncated,
    )


@router.post("/playlists/{name}/tracks", response_model=PlaylistOut)
def add(name: str, body: PlaylistAddIn, session: Session = Depends(get_session)) -> PlaylistOut:
    if session.get(Track, body.track_id) is None:
        raise HTTPException(404, "Unknown track")
    try:
        playlist_service.add_track(session, name, body.track_id)
        return playlist_service.get_playlist(session, name)
    except playlist_service.AlreadyInPlaylist as exc:
        raise HTTPException(409, str(exc)) from exc
    except PlaylistError as exc:
        raise _err(exc) from exc


@router.put("/playlists/{name}/tracks", response_model=PlaylistOut)
def reorder(name: str, body: PlaylistTracksIn, session: Session = Depends(get_session)) -> PlaylistOut:
    try:
        playlist_service.set_tracks(name, body.tracks)
        return playlist_service.get_playlist(session, name)
    except PlaylistError as exc:
        raise _err(exc) from exc


@router.delete("/playlists/{name}/tracks/{code}", response_model=PlaylistOut)
def remove(name: str, code: str, session: Session = Depends(get_session)) -> PlaylistOut:
    try:
        playlist_service.remove_track(name, code)
        return playlist_service.get_playlist(session, name)
    except PlaylistError as exc:
        raise _err(exc) from exc


@router.post("/uploads", response_model=UploadOut)
def upload(body: UploadIn, session: Session = Depends(get_session)) -> UploadOut:
    """Adds audio files from this computer (copied in), optionally into a playlist."""
    name = body.playlist.strip()
    if name:
        try:
            playlist = playlist_service.get_playlist(session, name)
        except PlaylistError as exc:
            raise _err(exc) from exc
        if playlist.type == "podcast":
            raise HTTPException(400, "Songs can't be added to a podcast playlist")
    result = upload_service.add_files(session, body.paths)
    added = duplicates = 0
    if name and result.tracks:
        added, duplicates = playlist_service.add_many(session, name, [t.id for t in result.tracks])
    session.commit()
    if not result.tracks and result.failed:
        file, reason = result.failed[0]
        raise HTTPException(
            422,
            f"{file}: {reason}" if len(result.failed) == 1 else f"None of the files could be added ({file}: {reason})",
        )
    return UploadOut(
        tracks=[track_out(session, t) for t in result.tracks],
        added=added,
        duplicates=duplicates,
        already_uploaded=result.already,
        failed=[UploadFailure(file=f, reason=r) for f, r in result.failed],
    )


@router.delete("/uploads/{track_id}", status_code=204)
def delete_upload(track_id: str, session: Session = Depends(get_session)) -> Response:
    if not upload_service.is_upload(track_id) or not upload_service.delete_upload(session, track_id):
        raise HTTPException(404, "Not an uploaded song")
    session.commit()
    return Response(status_code=204)


@router.get("/sources", response_model=list[SourceEntry])
def sources(session: Session = Depends(get_session)) -> list[SourceEntry]:
    return source_entries(session)


@router.get("/codes/{code}", response_model=TrackOut)
def by_code(code: str, session: Session = Depends(get_session)) -> TrackOut:
    track = track_for_code(session, code)
    if track is None:
        raise HTTPException(404, "Unknown code")
    return track_out(session, track)


class HomeOut(BaseModel):
    greeting: str
    recently_played: list[TrackOut]
    quick_picks: list[PlaylistSummary]
    made_for_you: list[TrackOut]


def greeting(hour: int) -> str:
    if 5 <= hour < 12:
        return "Good morning"
    if 12 <= hour < 18:
        return "Good afternoon"
    return "Good evening"


@router.get("/home", response_model=HomeOut)
def home(session: Session = Depends(get_session)) -> HomeOut:
    recs = recommend_service.load(session)
    made_for_you = recommend_service.to_output(session, recs).mixed[:12] if recs else []
    return HomeOut(
        greeting=greeting(datetime.now().hour),
        recently_played=recent(limit=12, kind=None, session=session),
        quick_picks=playlist_service.list_playlists(session)[:6],
        made_for_you=made_for_you,
    )
