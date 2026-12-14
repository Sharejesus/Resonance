"""Import a playlist (or album) from a Spotify, YouTube Music, YouTube or SoundCloud link.

Only the track list is read from the service; audio is found the usual way at play time
(see playback_service: a Spotify track is matched on YouTube, then SoundCloud).

- Spotify: with API keys (SPOTIFY_CLIENT_ID/SECRET) the whole playlist is read. Without
  them the public embed page is used, which lists the first 100 tracks; their cover art
  and album are filled in from Deezer when the same song is found there.
- YouTube Music / YouTube / SoundCloud: read with yt-dlp (up to MAX_TRACKS).
"""

from __future__ import annotations

import asyncio
import json
import logging
import re
from dataclasses import dataclass, field
from typing import Any
from urllib.parse import parse_qs, urlparse

import httpx
from sqlalchemy.orm import Session

from services import browse_service, playlist_service, search_rank
from services import yt_dlp_service as ytdlp
from services.storage_service import upsert_track

log = logging.getLogger("resonance.import")

MAX_TRACKS = 1000
EMBED_LIMIT = 100  # the Spotify embed page lists at most this many tracks
_SPOTIFY = re.compile(r"open\.spotify\.com/(?:intl-[\w-]+/)?(?:embed/)?(playlist|album)/([A-Za-z0-9]+)")
_BROWSER_UA = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36"


class ImportFailed(Exception):
    """Shown to the user as is."""


@dataclass
class Fetched:
    title: str
    source: str  # "spotify" | "youtube" | "soundcloud"
    tracks: list[dict[str, Any]] = field(default_factory=list)
    truncated: bool = False  # the service only let us see part of the list


def kind_of(url: str) -> str | None:
    """Which service a playlist/album link belongs to, or None if it isn't one."""
    url = url.strip()
    if _SPOTIFY.search(url):
        return "spotify"
    parsed = urlparse(url if "://" in url else f"https://{url}")
    host = parsed.netloc.lower().removeprefix("www.").removeprefix("m.")
    if host in {"youtube.com", "music.youtube.com", "youtu.be"} and parse_qs(parsed.query).get("list"):
        return "youtube"
    if host == "soundcloud.com" and "/sets/" in parsed.path:
        return "soundcloud"
    return None


# ---------------------------------------------------------------------------
# Spotify
# ---------------------------------------------------------------------------


def _spotify_dict(item: dict[str, Any], artwork: str = "", album: str = "") -> dict[str, Any] | None:
    track_id = item.get("id")
    if not track_id or item.get("is_local"):
        return None
    images = (item.get("album") or {}).get("images") or []
    return {
        "id": f"sp:{track_id}",
        "kind": "song",
        "title": item.get("name") or "",
        "artist": ", ".join(a.get("name", "") for a in item.get("artists") or [] if a.get("name")),
        "album": (item.get("album") or {}).get("name") or album,
        "duration": float(item.get("duration_ms") or 0) / 1000,
        "artwork_url": images[0]["url"] if images else artwork,
        "platform": "spotify",
        "source_url": f"https://open.spotify.com/track/{track_id}",
        "popularity": float(item.get("popularity") or 0),
    }


async def _spotify_api(client: httpx.AsyncClient, token: str, kind: str, item_id: str) -> Fetched:
    headers = {"Authorization": f"Bearer {token}"}
    meta = (
        (await client.get(f"https://api.spotify.com/v1/{kind}s/{item_id}", headers=headers)).raise_for_status().json()
    )
    artwork = ((meta.get("images") or [{}])[0] or {}).get("url", "")
    fetched = Fetched(title=meta.get("name") or "Imported playlist", source="spotify")
    url: str | None = f"https://api.spotify.com/v1/{kind}s/{item_id}/tracks?limit=50"
    while url and len(fetched.tracks) < MAX_TRACKS:
        page = (await client.get(url, headers=headers)).raise_for_status().json()
        for entry in page.get("items") or []:
            item = entry.get("track") if kind == "playlist" else entry
            if isinstance(item, dict) and (
                d := _spotify_dict(item, artwork, meta.get("name", "") if kind == "album" else "")
            ):
                fetched.tracks.append(d)
        url = page.get("next")
    fetched.truncated = bool(url)
    return fetched


async def _spotify_embed(client: httpx.AsyncClient, kind: str, item_id: str) -> Fetched:
    resp = await client.get(f"https://open.spotify.com/embed/{kind}/{item_id}", headers={"User-Agent": _BROWSER_UA})
    if resp.status_code == 404:
        raise ImportFailed("That Spotify playlist doesn't exist or is private.")
    resp.raise_for_status()
    found = re.search(r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>', resp.text, re.S)
    try:
        entity = json.loads(found.group(1))["props"]["pageProps"]["state"]["data"]["entity"] if found else {}
    except (ValueError, KeyError, TypeError):
        entity = {}
    if not entity:
        raise ImportFailed("Couldn't read that Spotify playlist. Is it public?")
    covers = (entity.get("coverArt") or {}).get("sources") or []
    artwork = covers[0].get("url", "") if covers else ""
    title = entity.get("name") or entity.get("title") or "Imported playlist"
    fetched = Fetched(title=title, source="spotify")
    for item in entity.get("trackList") or []:
        track_id = str(item.get("uri", "")).rsplit(":", 1)[-1]
        if not track_id or item.get("entityType", "track") != "track":
            continue
        # The embed separates artists with a comma and a no-break space.
        artist = ", ".join(a.strip() for a in str(item.get("subtitle", "")).replace("\u00a0", " ").split(","))
        fetched.tracks.append(
            {
                "id": f"sp:{track_id}",
                "kind": "song",
                "title": item.get("title") or "",
                "artist": artist.strip(", "),
                "album": title if kind == "album" else "",
                "duration": float(item.get("duration") or 0) / 1000,
                "artwork_url": artwork,
                "platform": "spotify",
                "source_url": f"https://open.spotify.com/track/{track_id}",
            }
        )
    fetched.truncated = kind == "playlist" and len(fetched.tracks) >= EMBED_LIMIT
    return fetched


async def _fill_from_deezer(tracks: list[dict[str, Any]]) -> None:
    """Per-song cover art and album from Deezer (the embed only has the playlist's cover)."""
    gate = asyncio.Semaphore(4)

    async def one(track: dict[str, Any]) -> None:
        async with gate:
            try:
                found = await browse_service.deezer_search(f"{track['artist']} {track['title']}", limit=3)
            except (httpx.HTTPError, ValueError, KeyError):
                return
        key = search_rank.track_key(track)
        match = next((d for d in found if search_rank.track_key(d) == key), None)
        if match:
            track["artwork_url"] = match.get("artwork_url") or track["artwork_url"]
            track["album"] = track.get("album") or match.get("album", "")
            track["popularity"] = match.get("popularity", 0)

    try:
        await asyncio.wait_for(asyncio.gather(*(one(t) for t in tracks)), timeout=60)
    except TimeoutError:
        log.info("Deezer artwork lookup timed out; keeping the playlist cover for the rest")


async def fetch_spotify(url: str) -> Fetched:
    match = _SPOTIFY.search(url)
    assert match
    kind, item_id = match.groups()
    async with httpx.AsyncClient(timeout=browse_service.HTTP_TIMEOUT, follow_redirects=True) as client:
        token = None
        try:
            token = await browse_service._spotify_api_token(client)
        except httpx.HTTPError as exc:
            log.warning("spotify token failed (%s); using the public embed page", exc)
        if token:
            try:
                return await _spotify_api(client, token, kind, item_id)
            except httpx.HTTPError as exc:
                # e.g. Spotify's own editorial playlists are closed to new API apps.
                log.info("spotify API refused %s %s (%s); using the public embed page", kind, item_id, exc)
        fetched = await _spotify_embed(client, kind, item_id)
    await _fill_from_deezer(fetched.tracks)
    return fetched


# ---------------------------------------------------------------------------
# YouTube Music / YouTube / SoundCloud (yt-dlp)
# ---------------------------------------------------------------------------


async def fetch_with_ytdlp(url: str, source: str) -> Fetched:
    if source == "youtube":
        # yt-dlp reads YouTube Music playlists through the same list on youtube.com.
        list_id = parse_qs(urlparse(url).query)["list"][0]
        url = f"https://www.youtube.com/playlist?list={list_id}"
    try:
        data = await ytdlp.flat_playlist(url, limit=MAX_TRACKS)
    except ytdlp.YtDlpError as exc:
        raise ImportFailed("Couldn't read that playlist. Is it public?") from exc
    convert = browse_service.soundcloud_track if source == "soundcloud" else browse_service.youtube_track
    entries = [e for e in data.get("entries") or [] if isinstance(e, dict)]
    title = browse_service.clean_title(re.sub(r"^Album\s*-\s*", "", str(data.get("title") or "Imported playlist")))
    fetched = Fetched(title=title, source=source)
    fetched.tracks = [t for i, e in enumerate(entries) if (t := convert(e, i))]
    fetched.truncated = len(entries) >= MAX_TRACKS
    return fetched


# ---------------------------------------------------------------------------
# Import
# ---------------------------------------------------------------------------


@dataclass
class Imported:
    name: str
    source: str
    added: int
    duplicates: int
    truncated: bool


def _free_name(title: str) -> str:
    base = re.sub(r"\s+", " ", title).strip()[:100] or "Imported playlist"
    name, n = base, 2
    while playlist_service.exists(name):
        name, n = f"{base} ({n})", n + 1
    return name


async def fetch(url: str) -> Fetched:
    source = kind_of(url)
    if source is None:
        raise ImportFailed("Paste a link to a Spotify, YouTube Music, YouTube or SoundCloud playlist.")
    try:
        fetched = await (fetch_spotify(url.strip()) if source == "spotify" else fetch_with_ytdlp(url.strip(), source))
    except httpx.HTTPError as exc:
        log.warning("playlist import from %s failed: %s", source, exc)
        raise ImportFailed("Couldn't reach the service. Check your connection and try again.") from exc
    if not fetched.tracks:
        raise ImportFailed("That playlist has no songs we can play.")
    return fetched


async def import_playlist(session: Session, url: str, name: str = "") -> Imported:
    # Read everything first: no database writes are held open across the network calls.
    fetched = await fetch(url)
    playlist_name = _free_name(name or fetched.title)
    playlist_service.create_playlist(playlist_name, "music")
    ids = [upsert_track(session, d).id for d in fetched.tracks]
    added, duplicates = playlist_service.add_many(session, playlist_name, ids)
    log.info("imported %s from %s: %d songs, %d duplicates skipped", playlist_name, fetched.source, added, duplicates)
    return Imported(
        name=playlist_name, source=fetched.source, added=added, duplicates=duplicates, truncated=fetched.truncated
    )
