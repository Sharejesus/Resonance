"""Search & browse endpoints (songs, podcasts, artists, albums, trending)."""

from __future__ import annotations

import logging

import httpx
from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import select
from sqlalchemy.orm import Session

from database import get_session
from models.db import Podcast, utcnow
from models.schemas import AlbumPage, ArtistPage, PodcastOut, PodcastPage, SearchResults, Suggestion, TrackOut
from services import browse_service
from services import yt_dlp_service as ytdlp
from services.storage_service import podcast_out

log = logging.getLogger("resonance.routes.browse")
router = APIRouter(prefix="/browse", tags=["browse"])

UNAVAILABLE = "This source is unavailable right now. Try again later."


@router.get("/search", response_model=SearchResults)
async def search(
    q: str = Query(..., min_length=1, max_length=300),
    type: str = Query("all", pattern="^(all|songs|podcasts|artists|albums)$"),
    sources: str | None = Query(None, description="Comma-separated: catalog,youtube,soundcloud (spotify = catalog)"),
    session: Session = Depends(get_session),
) -> SearchResults:
    source_list = [s.strip() for s in sources.split(",") if s.strip()] if sources else None
    return await browse_service.search_all(session, q, type, source_list)


@router.get("/suggest", response_model=list[Suggestion])
async def suggest(q: str, remote: bool = True, session: Session = Depends(get_session)) -> list[Suggestion]:
    return await browse_service.suggest(session, q, remote)


@router.get("/trending", response_model=list[TrackOut])
async def trending(session: Session = Depends(get_session)) -> list[TrackOut]:
    return await browse_service.trending(session)


@router.get("/artist", response_model=ArtistPage)
async def artist(name: str = Query(..., min_length=1), session: Session = Depends(get_session)) -> ArtistPage:
    try:
        return await browse_service.artist_page(session, name)
    except ytdlp.YtDlpError as exc:
        raise HTTPException(503, UNAVAILABLE) from exc


@router.get("/album/{album_id}", response_model=AlbumPage)
async def album(album_id: str, session: Session = Depends(get_session)) -> AlbumPage:
    try:
        return await browse_service.album_page(session, album_id)
    except ValueError as exc:
        raise HTTPException(404, "Unknown album") from exc
    except ytdlp.YtDlpError as exc:
        raise HTTPException(503, UNAVAILABLE) from exc


@router.get("/podcast/{podcast_id}", response_model=PodcastPage)
async def podcast(podcast_id: str, session: Session = Depends(get_session)) -> PodcastPage:
    try:
        page = await browse_service.podcast_page(session, podcast_id)
    except (httpx.HTTPError, ytdlp.YtDlpError) as exc:
        log.warning("podcast %s episode listing failed: %s", podcast_id, exc)
        raise HTTPException(503, "Couldn't load episodes right now. Try again later.") from exc
    if page is None:
        raise HTTPException(404, "Unknown podcast")
    return page


def _set_follow(session: Session, podcast_id: str, followed: bool) -> PodcastOut:
    podcast = session.get(Podcast, podcast_id)
    if podcast is None:
        raise HTTPException(404, "Unknown podcast")
    podcast.followed = followed
    podcast.followed_at = utcnow() if followed else None
    return podcast_out(podcast)


@router.put("/podcast/{podcast_id}/follow", response_model=PodcastOut)
def follow(podcast_id: str, session: Session = Depends(get_session)) -> PodcastOut:
    return _set_follow(session, podcast_id, True)


@router.delete("/podcast/{podcast_id}/follow", response_model=PodcastOut)
def unfollow(podcast_id: str, session: Session = Depends(get_session)) -> PodcastOut:
    return _set_follow(session, podcast_id, False)


@router.get("/podcasts/followed", response_model=list[PodcastOut])
def followed(session: Session = Depends(get_session)) -> list[PodcastOut]:
    rows = session.scalars(select(Podcast).where(Podcast.followed.is_(True)).order_by(Podcast.name))
    return [podcast_out(p) for p in rows]


@router.post("/podcasts/check-new", response_model=list[PodcastOut])
async def check_new(session: Session = Depends(get_session)) -> list[PodcastOut]:
    return await browse_service.check_new_episodes(session)
