"""Explicit downloads and storage management."""

from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Response
from sqlalchemy import select
from sqlalchemy.orm import Session

from config import get_paths, load_settings
from database import get_session
from models.db import CacheEntry, Download, Track
from models.schemas import DownloadOut, StorageOut
from services import upload_service
from services.download_service import delete_download, start_download
from services.storage_service import dir_size, track_out

router = APIRouter(prefix="/downloads", tags=["downloads"])


def _out(session: Session, row: Download) -> DownloadOut | None:
    track = session.get(Track, row.track_id)
    if track is None:
        return None
    return DownloadOut(
        track=track_out(session, track),
        status=row.status,
        progress=row.progress,
        size_bytes=row.size_bytes,
        error=row.error,
    )


@router.get("", response_model=list[DownloadOut])
def list_downloads(session: Session = Depends(get_session)) -> list[DownloadOut]:
    rows = session.scalars(select(Download).order_by(Download.created_at.desc()))
    return [o for r in rows if (o := _out(session, r))]


@router.post("/{track_id}", response_model=DownloadOut, status_code=202)
async def download(track_id: str, session: Session = Depends(get_session)) -> DownloadOut:
    if session.get(Track, track_id) is None:
        raise HTTPException(404, "Unknown track")
    row = start_download(session, track_id)
    out = _out(session, row)
    assert out is not None
    return out


@router.delete("/{track_id}", status_code=204)
def remove(track_id: str, session: Session = Depends(get_session)) -> Response:
    # For a song uploaded from this computer, the stored copy is the song: delete it properly.
    removed = (
        upload_service.delete_upload(session, track_id)
        if upload_service.is_upload(track_id)
        else delete_download(session, track_id)
    )
    if not removed:
        raise HTTPException(404, "Not downloaded")
    return Response(status_code=204)


@router.get("/storage/usage", response_model=StorageOut)
def storage(session: Session = Depends(get_session)) -> StorageOut:
    paths = get_paths()
    downloads_bytes, downloads_count = dir_size(paths.downloads)
    cache_rows = list(session.scalars(select(CacheEntry).where(CacheEntry.complete.is_(True))))
    return StorageOut(
        downloads_bytes=downloads_bytes,
        downloads_count=downloads_count,
        cache_bytes=sum(r.size_bytes for r in cache_rows),
        cache_count=len(cache_rows),
        cache_limit_bytes=int(load_settings().get("cache_limit_mb", 0)) * 1024 * 1024,
        root=str(paths.root),
    )
