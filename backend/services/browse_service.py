"""Search, browse, autocomplete and podcast episode listing across sources."""

from __future__ import annotations

import asyncio
import base64
import email.utils
import hashlib
import json
import logging
import os
import re
import time
import xml.etree.ElementTree as ET
from collections import Counter
from collections.abc import Awaitable, Callable
from datetime import UTC, datetime, timedelta
from typing import Any, TypeVar
from urllib.parse import parse_qs, quote_plus, urlparse

import httpx
from sqlalchemy import or_, select
from sqlalchemy.orm import Session

from models.db import Podcast, Track, utcnow
from models.schemas import (
    AlbumOut,
    AlbumPage,
    ArtistOut,
    ArtistPage,
    PodcastOut,
    PodcastPage,
    SearchResults,
    Suggestion,
    TrackOut,
)
from services import search_rank
from services import yt_dlp_service as ytdlp
from services.storage_service import (
    parse_date,
    podcast_out,
    track_out,
    tracks_out,
    upsert_podcast,
    upsert_track,
)

log = logging.getLogger("resonance.browse")

T = TypeVar("T")
HTTP_TIMEOUT = httpx.Timeout(15.0, connect=10.0)
USER_AGENT = "Resonance/1.0 (personal audio player)"
PODCAST_CHECK_INTERVAL = timedelta(seconds=30)


# ---------------------------------------------------------------------------
# Small TTL cache so repeated searches don't re-run yt-dlp
# ---------------------------------------------------------------------------


class TTLCache:
    def __init__(self, ttl: float, max_items: int = 256) -> None:
        self.ttl = ttl
        self.max_items = max_items
        self._data: dict[str, tuple[float, Any]] = {}

    def get(self, key: str) -> Any | None:
        item = self._data.get(key)
        if item is None or time.monotonic() - item[0] > self.ttl:
            self._data.pop(key, None)
            return None
        return item[1]

    def set(self, key: str, value: Any) -> None:
        if len(self._data) >= self.max_items:
            oldest = min(self._data, key=lambda k: self._data[k][0])
            self._data.pop(oldest, None)
        self._data[key] = (time.monotonic(), value)

    def clear(self) -> None:
        self._data.clear()


_search_cache = TTLCache(ttl=600)
_trending_cache = TTLCache(ttl=6 * 3600, max_items=4)


async def cached(cache: TTLCache, key: str, fn: Callable[[], Awaitable[T]]) -> T:
    hit = cache.get(key)
    if hit is not None:
        return hit  # type: ignore[no-any-return]
    value = await fn()
    cache.set(key, value)
    return value


# ---------------------------------------------------------------------------
# Normalisation of yt-dlp entries into track dicts
# ---------------------------------------------------------------------------

_NOISE = re.compile(
    r"\s*[\(\[](official\s*)?(music\s*)?(video|audio|lyrics?|lyric video|visuali[sz]er|hd|hq|4k|"
    r"official|explicit|clean|remastered\s*\d*|audio only|mv|visual|official visual)[\)\]]",
    re.I,
)
_TOPIC = re.compile(r"\s*-\s*Topic$|VEVO$", re.I)


def clean_title(title: str) -> str:
    return re.sub(r"\s{2,}", " ", _NOISE.sub("", title)).strip()


def split_artist_title(raw_title: str, channel: str) -> tuple[str, str]:
    title = clean_title(raw_title)
    artist = _TOPIC.sub("", channel or "").strip()
    for sep in (" - ", " \u2013 ", " \u2014 "):
        if sep in title:
            left, right = title.split(sep, 1)
            # "Artist - Title" is the dominant YouTube convention; trust it over the channel
            # name, which is often a label or fan channel.
            return left.strip(), right.strip()
    return artist, title


def best_thumbnail(entry: dict[str, Any]) -> str:
    if entry.get("thumbnail"):
        return str(entry["thumbnail"])
    thumbs = [t for t in entry.get("thumbnails") or [] if isinstance(t, dict) and t.get("url")]
    if thumbs:
        thumbs.sort(key=lambda t: (t.get("width") or 0) * (t.get("height") or 0))
        return str(thumbs[-1]["url"])
    return ""


def youtube_track(entry: dict[str, Any], rank: int = 0) -> dict[str, Any] | None:
    video_id = entry.get("id")
    if not video_id or entry.get("_type") == "playlist" or entry.get("ie_key") in {"YoutubeTab"}:
        return None
    raw_title = str(entry.get("title") or "")
    if not raw_title:
        return None
    if entry.get("artist") or entry.get("artists"):
        artists = entry.get("artists") or [entry.get("artist")]
        artist = ", ".join(str(a) for a in artists if a)
        title = clean_title(str(entry.get("track") or raw_title))
    else:
        artist, title = split_artist_title(raw_title, str(entry.get("channel") or entry.get("uploader") or ""))
    thumbnail = best_thumbnail(entry) or f"https://i.ytimg.com/vi/{video_id}/hqdefault.jpg"
    return {
        "id": f"yt:{video_id}",
        "kind": "song",
        "title": title or raw_title,
        "artist": artist,
        "album": str(entry.get("album") or ""),
        "duration": float(entry.get("duration") or 0),
        "artwork_url": thumbnail,
        "platform": "youtube",
        "source_url": f"https://www.youtube.com/watch?v={video_id}",
        "popularity": float(entry.get("view_count") or 0) or max(0.0, 100.0 - rank),
    }


def soundcloud_track(entry: dict[str, Any], rank: int = 0) -> dict[str, Any] | None:
    track_id = entry.get("id")
    url = entry.get("webpage_url") or entry.get("url")
    if not track_id or not url:
        return None
    raw_title = str(entry.get("title") or "")
    artists = [a for a in entry.get("artists") or [] if a]
    uploader = str(entry.get("uploader") or "")
    if artists:
        artist = ", ".join(str(a) for a in artists)
        title = clean_title(raw_title)
        for sep in (" - ", " \u2013 "):
            # SoundCloud uploads are often "Title - Artist" or "Artist - Title"; drop the artist half.
            if sep in title:
                left, right = (p.strip() for p in title.split(sep, 1))
                title = right if left.lower() == artist.lower() else left if right.lower() == artist.lower() else title
    else:
        artist, title = split_artist_title(raw_title, uploader)
    genres = [str(g) for g in entry.get("genres") or [] if g]
    return {
        "id": f"sc:{track_id}",
        "kind": "song",
        "title": title or raw_title,
        "artist": artist,
        "duration": float(entry.get("duration") or 0),
        "artwork_url": best_thumbnail(entry),
        "platform": "soundcloud",
        "source_url": str(url),
        "genre": genres[0] if genres else "",
        "tags": [str(t) for t in entry.get("tags") or []][:20],
        "published_at": _from_timestamp(entry.get("timestamp")),
        "popularity": float(entry.get("view_count") or 0) or max(0.0, 100.0 - rank),
    }


def _from_timestamp(value: Any) -> datetime | None:
    try:
        return datetime.fromtimestamp(float(value), UTC).replace(tzinfo=None) if value else None
    except (TypeError, ValueError, OverflowError):
        return None


def _norm(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "", text.lower())


def dedupe_tracks(tracks: list[dict[str, Any]]) -> list[dict[str, Any]]:
    seen: set[tuple[str, str]] = set()
    result: list[dict[str, Any]] = []
    for track in tracks:
        key = (_norm(track.get("artist", "")), _norm(track.get("title", "")))
        if key in seen:
            continue
        seen.add(key)
        result.append(track)
    return result


def _interleave(groups: list[list[T]]) -> list[T]:
    merged: list[T] = []
    for i in range(max((len(g) for g in groups), default=0)):
        for group in groups:
            if i < len(group):
                merged.append(group[i])
    return merged


# ---------------------------------------------------------------------------
# Spotify (metadata only; audio always comes from the next sources in the chain)
# ---------------------------------------------------------------------------

_SPOTIFY_URL = re.compile(r"open\.spotify\.com/(?:intl-\w+/)?(track|episode)/([A-Za-z0-9]+)")
_spotify_token: tuple[float, str] | None = None


def spotify_credentials() -> tuple[str, str] | None:
    cid, secret = os.environ.get("SPOTIFY_CLIENT_ID"), os.environ.get("SPOTIFY_CLIENT_SECRET")
    return (cid, secret) if cid and secret else None


async def _spotify_api_token(client: httpx.AsyncClient) -> str | None:
    global _spotify_token
    creds = spotify_credentials()
    if creds is None:
        return None
    if _spotify_token and _spotify_token[0] > time.monotonic():
        return _spotify_token[1]
    basic = base64.b64encode(f"{creds[0]}:{creds[1]}".encode()).decode()
    resp = await client.post(
        "https://accounts.spotify.com/api/token",
        data={"grant_type": "client_credentials"},
        headers={"Authorization": f"Basic {basic}"},
    )
    resp.raise_for_status()
    body = resp.json()
    _spotify_token = (time.monotonic() + int(body.get("expires_in", 3600)) - 60, body["access_token"])
    return _spotify_token[1]


def _spotify_track_dict(item: dict[str, Any]) -> dict[str, Any]:
    images = (item.get("album") or {}).get("images") or item.get("images") or []
    return {
        "id": f"sp:{item['id']}",
        "kind": "song",
        "title": item.get("name") or "",
        "artist": ", ".join(a.get("name", "") for a in item.get("artists") or []),
        "album": (item.get("album") or {}).get("name", ""),
        "duration": float(item.get("duration_ms") or 0) / 1000,
        "artwork_url": images[0]["url"] if images else "",
        "platform": "spotify",
        "source_url": f"https://open.spotify.com/track/{item['id']}",
        "popularity": float(item.get("popularity") or 0),
    }


async def spotify_search(query: str, limit: int = 10) -> list[dict[str, Any]]:
    """Needs SPOTIFY_CLIENT_ID/SECRET; without them Spotify only works via pasted links."""
    if spotify_credentials() is None:
        return []
    async with httpx.AsyncClient(timeout=HTTP_TIMEOUT) as client:
        token = await _spotify_api_token(client)
        resp = await client.get(
            "https://api.spotify.com/v1/search",
            params={"q": query, "type": "track", "limit": limit},
            headers={"Authorization": f"Bearer {token}"},
        )
        resp.raise_for_status()
        items = (resp.json().get("tracks") or {}).get("items") or []
    return [_spotify_track_dict(i) for i in items if i.get("id")]


async def spotify_lookup(url: str) -> dict[str, Any] | None:
    match = _SPOTIFY_URL.search(url)
    if not match:
        return None
    kind, item_id = match.groups()
    async with httpx.AsyncClient(timeout=HTTP_TIMEOUT, headers={"User-Agent": USER_AGENT}) as client:
        token = None
        try:
            token = await _spotify_api_token(client)
        except httpx.HTTPError as exc:
            log.warning("spotify token failed (%s); using public embed page", exc)
        if token and kind == "track":
            resp = await client.get(
                f"https://api.spotify.com/v1/tracks/{item_id}", headers={"Authorization": f"Bearer {token}"}
            )
            if resp.status_code == 200:
                return _spotify_track_dict(resp.json())
        # Workaround without API credentials: the public embed page carries the same metadata
        # in its __NEXT_DATA__ JSON blob.
        resp = await client.get(f"https://open.spotify.com/embed/{kind}/{item_id}")
        entity: dict[str, Any] = {}
        found = re.search(r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>', resp.text, re.S)
        if found:
            try:
                data = json.loads(found.group(1))
                entity = data["props"]["pageProps"]["state"]["data"]["entity"]
            except (ValueError, KeyError, TypeError):
                entity = {}
        if not entity:
            oembed = await client.get("https://open.spotify.com/oembed", params={"url": url})
            if oembed.status_code != 200:
                return None
            body = oembed.json()
            return {
                "id": f"sp:{item_id}",
                "kind": "episode" if kind == "episode" else "song",
                "title": body.get("title", ""),
                "artwork_url": body.get("thumbnail_url", ""),
                "platform": "spotify",
                "source_url": url,
            }
        images = (entity.get("visualIdentity") or {}).get("image") or entity.get("coverArt", {}).get("sources") or []
        artists = entity.get("artists") or []
        subtitle = entity.get("subtitle") or ""
        return {
            "id": f"sp:{item_id}",
            "kind": "episode" if kind == "episode" else "song",
            "title": entity.get("name") or entity.get("title") or "",
            "artist": ", ".join(a.get("name", "") for a in artists) or subtitle,
            "podcast_name": subtitle if kind == "episode" else "",
            "duration": float(entity.get("duration") or 0) / 1000,
            "artwork_url": images[-1].get("url", "") if images else "",
            "platform": "spotify",
            "source_url": url,
        }


# ---------------------------------------------------------------------------
# Credential-free catalog (discovery only)
#
# Without Spotify API credentials, catalog search uses public music directories that
# need no account. They contribute metadata only; their 30-second preview clips are
# ignored and audio always comes from the playback chain (YouTube -> SoundCloud).
# ---------------------------------------------------------------------------

CATALOG_PLATFORMS = ("spotify", "deezer", "itunes")


def _deezer_track(item: dict[str, Any]) -> dict[str, Any]:
    album = item.get("album") or {}
    return {
        "id": f"dz:{item['id']}",
        "kind": "song",
        "title": item.get("title") or "",
        "artist": (item.get("artist") or {}).get("name", ""),
        "album": album.get("title", ""),
        "duration": float(item.get("duration") or 0),
        "artwork_url": album.get("cover_xl") or album.get("cover_big") or album.get("cover_medium") or "",
        "platform": "deezer",
        "source_url": str(item.get("link") or ""),
        # Deezer's rank is a play-count-like score, on the same scale as video view counts.
        "popularity": float(item.get("rank") or 0),
    }


async def deezer_search(query: str, limit: int = 10) -> list[dict[str, Any]]:
    body = await get_json("https://api.deezer.com/search", {"q": query, "limit": limit})
    if isinstance(body, dict) and body.get("error"):
        # Deezer reports quota and query errors with HTTP 200 and an "error" object.
        raise httpx.HTTPError(f"deezer: {body['error']}")
    items = (body or {}).get("data") or []
    return [_deezer_track(i) for i in items if i.get("id") and i.get("type", "track") == "track"]


def _itunes_track(item: dict[str, Any], rank: int) -> dict[str, Any]:
    artwork = str(item.get("artworkUrl100") or "")
    return {
        "id": f"it:{item['trackId']}",
        "kind": "song",
        "title": item.get("trackName") or "",
        "artist": item.get("artistName") or "",
        "album": item.get("collectionName") or "",
        "duration": float(item.get("trackTimeMillis") or 0) / 1000,
        "artwork_url": artwork.replace("100x100bb", "600x600bb"),
        "platform": "itunes",
        "source_url": str(item.get("trackViewUrl") or ""),
        "genre": item.get("primaryGenreName") or "",
        "popularity": max(0.0, 100.0 - rank),
    }


async def itunes_song_search(query: str, limit: int = 10) -> list[dict[str, Any]]:
    body = await get_json(
        "https://itunes.apple.com/search", {"term": query, "media": "music", "entity": "song", "limit": limit}
    )
    items = [i for i in (body or {}).get("results") or [] if i.get("trackId") and i.get("kind") == "song"]
    return [_itunes_track(i, n) for n, i in enumerate(items)]


async def catalog_search(query: str, limit: int = 10) -> list[dict[str, Any]]:
    """Song discovery from a music catalog: Spotify with credentials, else Deezer, else iTunes."""
    providers: list[tuple[str, Callable[[str, int], Awaitable[list[dict[str, Any]]]]]] = []
    if spotify_credentials():
        providers.append(("spotify", spotify_search))
    providers += [("deezer", deezer_search), ("itunes", itunes_song_search)]
    last: Exception | None = None
    for name, provider in providers:
        try:
            return await provider(query, limit)
        except (httpx.HTTPError, ValueError, KeyError) as exc:
            log.warning("catalog search via %s failed (%s); trying the next catalog", name, exc)
            last = exc
    raise last or RuntimeError("no catalog available")


# ---------------------------------------------------------------------------
# Song / artist / album search
# ---------------------------------------------------------------------------


async def _source_songs(query: str, source: str, limit: int) -> list[dict[str, Any]]:
    async def run() -> list[dict[str, Any]]:
        if source == "catalog":
            return await catalog_search(query, limit)
        entries = await ytdlp.search(query, source, limit)
        convert = soundcloud_track if source == "soundcloud" else youtube_track
        return [t for i, e in enumerate(entries) if (t := convert(e, i))]

    return await cached(_search_cache, f"songs:{source}:{limit}:{query.lower()}", run)


async def search_song_dicts(
    query: str, sources: list[str] | None = None, limit: int = 15, you: search_rank.Taste | None = None
) -> tuple[list[dict[str, Any]], list[str]]:
    """Songs from every source, merged and ranked (see search_rank): relevant, then popular,
    then adapted to `you` (the listener's history) when given."""
    sources = sources or ["catalog", "youtube", "soundcloud"]
    jobs: dict[str, Awaitable[list[dict[str, Any]]]] = {}
    if "catalog" in sources or "spotify" in sources:
        jobs["catalog"] = _source_songs(query, "catalog", limit)
    if "youtube" in sources:
        jobs["ytmusic"] = _source_songs(query, "ytmusic", limit)
        jobs["youtube"] = _source_songs(query, "youtube", limit)
    if "soundcloud" in sources:
        jobs["soundcloud"] = _source_songs(query, "soundcloud", limit)
    results = await asyncio.gather(*jobs.values(), return_exceptions=True)
    groups: list[list[dict[str, Any]]] = []
    failed: list[str] = []
    for name, result in zip(jobs, results, strict=True):
        if isinstance(result, BaseException):
            log.warning("search source %s failed: %s", name, result)
            failed.append(name)
            continue
        groups.append(result)
    if "ytmusic" in failed and "youtube" not in failed:
        # YouTube Music's search page is frequently empty or blocked for scripted clients;
        # the plain YouTube search already covers the same catalogue, so don't report it.
        failed.remove("ytmusic")
    return search_rank.rank(query, search_rank.merge_sources(groups), len(groups), you), failed


def _artist_id(name: str) -> str:
    return "artist:" + name.strip()


def artists_from_tracks(tracks: list[dict[str, Any]], limit: int = 10) -> list[ArtistOut]:
    counts: Counter[str] = Counter()
    art: dict[str, str] = {}
    for track in tracks:
        for name in re.split(r",\s*|\s+(?:feat\.?|ft\.?|&|x)\s+", track.get("artist", ""), flags=re.I):
            name = name.strip()
            if name:
                counts[name] += 1
                art.setdefault(name, track.get("artwork_url", ""))
    return [
        ArtistOut(id=_artist_id(n), name=n, artwork_url=art[n], platform="mixed") for n, _ in counts.most_common(limit)
    ]


def _album_from_entry(entry: dict[str, Any]) -> AlbumOut | None:
    url = str(entry.get("url") or "")
    list_id = parse_qs(urlparse(url).query).get("list", [None])[0] or (
        entry.get("id") if str(entry.get("id", "")).startswith(("PL", "OLAK", "RD")) else None
    )
    if not list_id:
        return None
    title = str(entry.get("title") or "")
    artist = str(entry.get("channel") or entry.get("uploader") or "")
    year_match = re.search(r"\b(19|20)\d{2}\b", title)
    return AlbumOut(
        id=f"ytpl:{list_id}",
        title=clean_title(title),
        artist=_TOPIC.sub("", artist).strip(),
        artwork_url=best_thumbnail(entry),
        platform="youtube",
        year=int(year_match.group(0)) if year_match else None,
    )


async def search_albums(query: str, limit: int = 12) -> list[AlbumOut]:
    async def run() -> list[AlbumOut]:
        albums: list[AlbumOut] = []
        try:
            entries = await ytdlp.search(query, "ytmusic", limit, section="albums")
            albums = [a for e in entries if (a := _album_from_entry(e))]
        except ytdlp.YtDlpError as exc:
            log.info("ytmusic album search failed (%s); using YouTube playlist search", exc.kind)
        if not albums:
            # Workaround: YouTube's playlist-filtered search (sp=EgIQAw) surfaces official
            # "Album - ..." playlists when the YouTube Music endpoint returns nothing.
            url = f"https://www.youtube.com/results?search_query={quote_plus(query + ' album')}&sp=EgIQAw%3D%3D"
            data = await ytdlp.flat_playlist(url, limit)
            albums = [a for e in data.get("entries") or [] if (a := _album_from_entry(e))]
        return albums[:limit]

    return await cached(_search_cache, f"albums:{query.lower()}", run)


async def search_artists(
    query: str, song_dicts: list[dict[str, Any]] | None = None, you: search_rank.Taste | None = None
) -> list[ArtistOut]:
    if song_dicts is None:
        song_dicts, _ = await search_song_dicts(query, you=you)
    artists = artists_from_tracks(song_dicts)
    order = search_rank.artist_order(query, (a.name for a in artists), you)
    artists.sort(key=lambda a: order[a.name], reverse=True)
    return artists


# ---------------------------------------------------------------------------
# Podcasts (iTunes directory + RSS feeds, YouTube playlists as fallback)
# ---------------------------------------------------------------------------


def _itunes_podcast(item: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": f"itunes:{item['collectionId']}",
        "name": item.get("collectionName") or item.get("trackName") or "",
        "author": item.get("artistName") or "",
        "artwork_url": item.get("artworkUrl600") or item.get("artworkUrl100") or "",
        "feed_url": item.get("feedUrl") or "",
        "platform": "rss",
        "genre": item.get("primaryGenreName") or "",
        "episode_count": int(item.get("trackCount") or 0),
        "latest_episode_at": parse_date(item.get("releaseDate")),
    }


async def get_json(url: str, params: dict[str, Any], attempts: int = 3) -> Any:
    """GET with exponential backoff; the iTunes directory answers bursts with 403/429."""
    async with httpx.AsyncClient(timeout=HTTP_TIMEOUT, headers={"User-Agent": USER_AGENT}) as client:
        for attempt in range(attempts):
            resp = await client.get(url, params=params)
            if resp.status_code in (403, 429) or resp.status_code >= 500:
                if attempt < attempts - 1:
                    await asyncio.sleep(1.0 * 2**attempt)
                    continue
            resp.raise_for_status()
            return resp.json()
    raise httpx.HTTPError("unreachable")


async def itunes_podcast_search(term: str, limit: int = 15) -> list[dict[str, Any]]:
    body = await get_json(
        "https://itunes.apple.com/search",
        {"term": term, "media": "podcast", "entity": "podcast", "limit": limit},
    )
    results = body.get("results") or []
    return [_itunes_podcast(r) for r in results if r.get("collectionId")]


async def youtube_podcast_search(term: str, limit: int = 10) -> list[dict[str, Any]]:
    url = f"https://www.youtube.com/results?search_query={quote_plus(term + ' podcast')}&sp=EgIQAw%3D%3D"
    data = await ytdlp.flat_playlist(url, limit)
    podcasts = []
    for entry in data.get("entries") or []:
        album = _album_from_entry(entry)
        if album is None:
            continue
        podcasts.append(
            {
                "id": album.id,
                "name": album.title,
                "author": album.artist,
                "artwork_url": album.artwork_url,
                "platform": "youtube",
                "episode_count": int(entry.get("playlist_count") or 0),
            }
        )
    return podcasts


async def search_podcasts(session: Session, query: str) -> list[PodcastOut]:
    async def run() -> list[dict[str, Any]]:
        try:
            found = await itunes_podcast_search(query)
            if found:
                return found
        except httpx.HTTPError as exc:
            log.warning("podcast directory search failed (%s); falling back to YouTube playlists", exc)
        return await youtube_podcast_search(query)

    dicts = await cached(_search_cache, f"podcasts:{query.lower()}", run)
    return [podcast_out(upsert_podcast(session, d)) for d in dicts]


def _episode_id(guid: str) -> str:
    return "ep:" + hashlib.sha1(guid.encode()).hexdigest()[:16]


def _parse_duration(text: str | None) -> float:
    if not text:
        return 0.0
    text = text.strip()
    try:
        if ":" in text:
            total = 0.0
            for part in text.split(":"):
                total = total * 60 + float(part)
            return total
        return float(text)
    except ValueError:
        return 0.0


_NS = {"itunes": "http://www.itunes.com/dtds/podcast-1.0.dtd", "media": "http://search.yahoo.com/mrss/"}


def parse_rss(xml_text: str, podcast: Podcast) -> list[dict[str, Any]]:
    root = ET.fromstring(xml_text)
    channel = root.find("channel")
    if channel is None:
        return []
    channel_art = ""
    image = channel.find("itunes:image", _NS)
    if image is not None:
        channel_art = image.get("href", "")
    episodes: list[dict[str, Any]] = []
    for item in channel.findall("item"):
        enclosure = item.find("enclosure")
        audio_url = enclosure.get("url", "") if enclosure is not None else ""
        if not audio_url:
            media = item.find("media:content", _NS)
            audio_url = media.get("url", "") if media is not None else ""
        if not audio_url:
            continue
        guid = (item.findtext("guid") or audio_url).strip()
        pub = item.findtext("pubDate")
        published = None
        if pub:
            try:
                published = email.utils.parsedate_to_datetime(pub).replace(tzinfo=None)
            except (TypeError, ValueError):
                published = None
        item_image = item.find("itunes:image", _NS)
        episodes.append(
            {
                "id": _episode_id(guid),
                "kind": "episode",
                "title": (item.findtext("title") or "Untitled episode").strip(),
                "artist": podcast.author or podcast.name,
                "podcast_id": podcast.id,
                "podcast_name": podcast.name,
                "duration": _parse_duration(item.findtext("itunes:duration", namespaces=_NS)),
                "artwork_url": (item_image.get("href", "") if item_image is not None else "")
                or channel_art
                or podcast.artwork_url,
                "platform": "rss",
                "source_url": audio_url,
                "genre": podcast.genre,
                "published_at": published,
            }
        )
    episodes.sort(key=lambda e: e["published_at"] or datetime.min, reverse=True)
    return episodes


async def _feed_url(podcast: Podcast) -> str:
    if podcast.feed_url:
        return podcast.feed_url
    collection_id = podcast.id.split(":", 1)[1]
    body = await get_json("https://itunes.apple.com/lookup", {"id": collection_id})
    results = body.get("results") or []
    return str(results[0].get("feedUrl") or "") if results else ""


async def fetch_episode_dicts(podcast: Podcast) -> list[dict[str, Any]]:
    if podcast.id.startswith("itunes:"):
        feed = await _feed_url(podcast)
        if feed:
            podcast.feed_url = feed
            async with httpx.AsyncClient(
                timeout=httpx.Timeout(30.0), headers={"User-Agent": USER_AGENT}, follow_redirects=True
            ) as client:
                resp = await client.get(feed)
                resp.raise_for_status()
            return parse_rss(resp.text, podcast)
        log.warning("podcast %s has no feed; searching YouTube instead", podcast.name)
        alternatives = await youtube_podcast_search(podcast.name, limit=1)
        if not alternatives:
            return []
        list_id = alternatives[0]["id"].split(":", 1)[1]
    else:
        list_id = podcast.id.split(":", 1)[1]
    data = await ytdlp.flat_playlist(f"https://www.youtube.com/playlist?list={list_id}")
    episodes = []
    for i, entry in enumerate(data.get("entries") or []):
        track = youtube_track(entry, i)
        if track:
            track.update(
                {
                    "kind": "episode",
                    "title": clean_title(str(entry.get("title") or track["title"])),
                    "artist": podcast.author or podcast.name,
                    "podcast_id": podcast.id,
                    "podcast_name": podcast.name,
                    "genre": podcast.genre,
                }
            )
            episodes.append(track)
    # YouTube playlists are usually oldest-first; the spec wants newest first.
    return list(reversed(episodes))


async def podcast_page(session: Session, podcast_id: str) -> PodcastPage | None:
    podcast = session.get(Podcast, podcast_id)
    if podcast is None:
        return None
    dicts = await fetch_episode_dicts(podcast)
    tracks = [upsert_track(session, d) for d in dicts]
    if tracks:
        podcast.episode_count = len(tracks)
        latest = max((t.published_at for t in tracks if t.published_at), default=None)
        if latest:
            podcast.latest_episode_at = latest
    podcast.last_checked = utcnow()
    podcast.new_episodes = 0
    return PodcastPage(podcast=podcast_out(podcast), episodes=tracks_out(session, tracks))


async def check_new_episodes(session: Session) -> list[PodcastOut]:
    """Rate-limited to one feed request per podcast per 30 s."""
    updated: list[PodcastOut] = []
    now = utcnow()
    for podcast in session.scalars(select(Podcast).where(Podcast.followed.is_(True))):
        if podcast.last_checked and now - podcast.last_checked < PODCAST_CHECK_INTERVAL:
            continue
        podcast.last_checked = now
        try:
            dicts = await fetch_episode_dicts(podcast)
        except (httpx.HTTPError, ytdlp.YtDlpError, ET.ParseError) as exc:
            log.warning("new-episode check for %s failed: %s", podcast.name, exc)
            continue
        known = set(session.scalars(select(Track.id).where(Track.podcast_id == podcast.id)))
        fresh = [d for d in dicts if d["id"] not in known]
        for d in dicts:
            upsert_track(session, d)
        if fresh and known:
            podcast.new_episodes += len(fresh)
        if dicts:
            podcast.episode_count = len(dicts)
            podcast.latest_episode_at = max(
                (d["published_at"] for d in dicts if d.get("published_at")), default=podcast.latest_episode_at
            )
        updated.append(podcast_out(podcast))
    return updated


# ---------------------------------------------------------------------------
# Top-level browse operations
# ---------------------------------------------------------------------------


_URL = re.compile(r"^https?://", re.I)


async def lookup_url(session: Session, url: str) -> list[TrackOut]:
    """Pasted links: Spotify (metadata only), YouTube, SoundCloud."""
    if "spotify.com" in url:
        meta = await spotify_lookup(url)
        return [track_out(session, upsert_track(session, meta))] if meta else []
    info = await ytdlp.get_runner().run_json(["--flat-playlist", "--playlist-end", "100", url], timeout=60)
    entries = info.get("entries") if info.get("_type") == "playlist" else [info]
    convert = soundcloud_track if "soundcloud.com" in url else youtube_track
    dicts = [t for i, e in enumerate(entries or []) if isinstance(e, dict) and (t := convert(e, i))]
    return tracks_out(session, [upsert_track(session, d) for d in dicts])


async def search_all(
    session: Session, query: str, kind: str = "all", sources: list[str] | None = None
) -> SearchResults:
    query = query.strip()
    results = SearchResults(query=query)
    if not query:
        return results
    if _URL.match(query):
        try:
            results.songs = await lookup_url(session, query)
        except (ytdlp.YtDlpError, httpx.HTTPError) as exc:
            log.warning("link lookup failed: %s", exc)
            results.failed_sources.append("link")
        return results

    async def songs_and_artists() -> None:
        you = search_rank.taste(session)
        dicts, failed = await search_song_dicts(query, sources, you=you)
        results.failed_sources += failed
        results.songs = tracks_out(session, [upsert_track(session, d) for d in dicts])
        if kind in {"all", "artists"}:
            results.artists = await search_artists(query, dicts, you)

    async def podcasts() -> None:
        results.podcasts = await search_podcasts(session, query)

    async def albums() -> None:
        results.albums = await search_albums(query)

    jobs: list[tuple[str, Callable[[], Awaitable[None]]]] = []
    if kind in {"all", "songs", "artists"}:
        jobs.append(("songs", songs_and_artists))
    if kind in {"all", "podcasts"}:
        jobs.append(("podcasts", podcasts))
    if kind in {"all", "albums"}:
        jobs.append(("albums", albums))
    outcomes = await asyncio.gather(*(fn() for _, fn in jobs), return_exceptions=True)
    for (name, _), outcome in zip(jobs, outcomes, strict=True):
        if isinstance(outcome, BaseException):
            log.warning("%s search failed: %s", name, outcome)
            results.failed_sources.append(name)
    return results


async def suggest(session: Session, query: str, remote: bool = True) -> list[Suggestion]:
    query = query.strip()
    if len(query) < 2:
        return []
    like = f"%{query}%"
    suggestions: list[Suggestion] = []
    seen: set[str] = set()

    def add(text: str, kind: str, track_id: str | None = None) -> None:
        key = text.lower()
        if text and key not in seen:
            seen.add(key)
            suggestions.append(Suggestion(text=text, kind=kind, track_id=track_id))  # type: ignore[arg-type]

    local = session.scalars(
        select(Track)
        .where(or_(Track.title.ilike(like), Track.artist.ilike(like)))
        .order_by(Track.liked.desc(), Track.popularity.desc())
        .limit(8)
    )
    for track in local:
        if query.lower() in track.artist.lower():
            add(track.artist, "artist")
        add(f"{track.artist} - {track.title}" if track.artist else track.title, "track", track.id)
    for podcast in session.scalars(select(Podcast).where(Podcast.name.ilike(like)).limit(4)):
        add(podcast.name, "podcast")

    if remote and len(suggestions) < 8:
        try:
            dicts = await _source_songs(query, "youtube", 6)
            for d in dicts:
                add(f"{d['artist']} - {d['title']}" if d["artist"] else d["title"], "query")
        except ytdlp.YtDlpError as exc:
            log.info("remote suggestions unavailable (%s); local only", exc.kind)
    return suggestions[:10]


TRENDING_QUERIES = ["top hits this week", "trending music", "new music releases"]


async def trending(session: Session) -> list[TrackOut]:
    async def run() -> list[dict[str, Any]]:
        queries = [f"{q} {datetime.now().year}" for q in TRENDING_QUERIES]
        jobs = [_source_songs(q, "youtube", 15) for q in queries]
        jobs.append(_source_songs(f"trending {datetime.now().year}", "soundcloud", 15))
        groups = [g for g in await asyncio.gather(*jobs, return_exceptions=True) if isinstance(g, list)]
        merged = dedupe_tracks(_interleave(groups))
        # Rank by how often a track appears across result sets, then by source ranking.
        frequency = Counter((_norm(t["artist"]), _norm(t["title"])) for g in groups for t in g)
        merged.sort(key=lambda t: (-frequency[(_norm(t["artist"]), _norm(t["title"]))], -t.get("popularity", 0)))
        # Long mixes/compilations dominate "top hits" queries; keep single tracks.
        return [t for t in merged if not t.get("duration") or t["duration"] < 15 * 60][:40]

    dicts = await cached(_trending_cache, "trending", run)
    return tracks_out(session, [upsert_track(session, d) for d in dicts])


async def artist_page(session: Session, name: str) -> ArtistPage:
    dicts, _ = await search_song_dicts(name, limit=25)
    target = _norm(name)
    matching = [d for d in dicts if target and target in _norm(d.get("artist", ""))]
    for d in matching:
        upsert_track(session, d)
    known = list(
        session.scalars(
            select(Track).where(Track.kind == "song", Track.artist.ilike(f"%{name}%")).order_by(Track.popularity.desc())
        )
    )
    top = sorted(matching, key=lambda d: -d.get("popularity", 0))[:10]
    top_tracks = [session.get(Track, d["id"]) for d in top]
    try:
        albums = [
            a
            for a in await search_albums(name)
            if not a.artist or target in _norm(a.artist) or target in _norm(a.title)
        ]
    except ytdlp.YtDlpError as exc:
        log.warning("album lookup for %s failed: %s", name, exc.kind)
        albums = []
    artwork = top[0]["artwork_url"] if top else (known[0].artwork_url if known else "")
    return ArtistPage(
        artist=ArtistOut(id=_artist_id(name), name=name, artwork_url=artwork, platform="mixed"),
        top_tracks=tracks_out(session, [t for t in top_tracks if t]),
        discography=tracks_out(session, known),
        albums=albums,
    )


async def album_page(session: Session, album_id: str) -> AlbumPage:
    prefix, _, list_id = album_id.partition(":")
    if prefix != "ytpl" or not list_id:
        raise ValueError(f"unsupported album id {album_id}")
    data = await ytdlp.flat_playlist(f"https://www.youtube.com/playlist?list={list_id}")
    title = clean_title(re.sub(r"^Album\s*-\s*", "", str(data.get("title") or "Album")))
    album_artist = _TOPIC.sub("", str(data.get("channel") or data.get("uploader") or "")).strip()
    tracks = []
    for i, entry in enumerate(data.get("entries") or []):
        d = youtube_track(entry, i)
        if d is None:
            continue
        if album_artist and (not d["artist"] or _norm(d["artist"]) == _norm(str(entry.get("channel", "")))):
            d["artist"] = album_artist
        d.update({"album": title, "album_id": album_id})
        tracks.append(upsert_track(session, d))
    artwork = best_thumbnail(data) or (tracks[0].artwork_url if tracks else "")
    return AlbumPage(
        album=AlbumOut(id=album_id, title=title, artist=album_artist, artwork_url=artwork, platform="youtube"),
        tracks=tracks_out(session, tracks),
    )
