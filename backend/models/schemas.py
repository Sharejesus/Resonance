"""Pydantic request/response models."""

from __future__ import annotations

from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field


class TrackOut(BaseModel):
    id: str
    kind: str
    title: str
    artist: str = ""
    album: str = ""
    album_id: str = ""
    podcast_id: str = ""
    podcast_name: str = ""
    duration: float = 0.0
    artwork_url: str = ""
    platform: str = ""
    genre: str = ""
    published_at: datetime | None = None
    quality_kbps: float = 0.0
    liked: bool = False
    downloaded: bool = False
    cached: bool = False
    code: str | None = None
    # Same value for every copy of one song (catalog, video...): the app's queue skips copies.
    song_key: str = ""


class PodcastOut(BaseModel):
    id: str
    name: str
    author: str = ""
    artwork_url: str = ""
    platform: str = ""
    genre: str = ""
    episode_count: int = 0
    latest_episode_at: datetime | None = None
    followed: bool = False
    new_episodes: int = 0


class ArtistOut(BaseModel):
    id: str
    name: str
    artwork_url: str = ""
    platform: str = ""


class AlbumOut(BaseModel):
    id: str
    title: str
    artist: str = ""
    artwork_url: str = ""
    platform: str = ""
    year: int | None = None


class SearchResults(BaseModel):
    query: str
    songs: list[TrackOut] = Field(default_factory=list)
    podcasts: list[PodcastOut] = Field(default_factory=list)
    artists: list[ArtistOut] = Field(default_factory=list)
    albums: list[AlbumOut] = Field(default_factory=list)
    failed_sources: list[str] = Field(default_factory=list)


class Suggestion(BaseModel):
    text: str
    kind: Literal["track", "artist", "podcast", "query"]
    track_id: str | None = None


class ArtistPage(BaseModel):
    artist: ArtistOut
    top_tracks: list[TrackOut]
    discography: list[TrackOut]
    albums: list[AlbumOut]


class AlbumPage(BaseModel):
    album: AlbumOut
    tracks: list[TrackOut]


class PodcastPage(BaseModel):
    podcast: PodcastOut
    episodes: list[TrackOut]


class PlaybackInfo(BaseModel):
    track: TrackOut
    stream_path: str
    source_platform: str
    from_local: bool


class PlayEventIn(BaseModel):
    track_id: str
    completed: bool = False
    skipped: bool = False
    listened_seconds: float = 0.0


class DownloadOut(BaseModel):
    track: TrackOut
    status: str
    progress: float
    size_bytes: int
    error: str = ""


class StorageOut(BaseModel):
    downloads_bytes: int
    downloads_count: int
    cache_bytes: int
    cache_count: int
    cache_limit_bytes: int
    root: str


class PlaylistIn(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    type: Literal["music", "podcast", "mixed"] = "mixed"


class PlaylistTracksIn(BaseModel):
    tracks: list[str]


class PlaylistAddIn(BaseModel):
    track_id: str


class PlaylistImportIn(BaseModel):
    url: str = Field(min_length=8, max_length=500)
    name: str = Field(default="", max_length=120)


class UploadIn(BaseModel):
    """Audio files on this computer to add (the app and backend run on the same machine)."""

    paths: list[str] = Field(min_length=1, max_length=500)
    playlist: str = Field(default="", max_length=120)


class UploadFailure(BaseModel):
    file: str
    reason: str


class PlaylistSummary(BaseModel):
    name: str
    type: str
    track_count: int
    artwork_urls: list[str] = Field(default_factory=list)


class PlaylistOut(BaseModel):
    name: str
    type: str
    tracks: list[TrackOut]
    codes: list[str]
    missing_codes: list[str] = Field(default_factory=list)


class PlaylistImportOut(BaseModel):
    playlist: PlaylistOut
    source: str
    added: int
    duplicates: int
    # The service only showed part of a long playlist (Spotify without API keys: 100 songs).
    truncated: bool = False


class SourceEntry(BaseModel):
    code: str
    track_id: str
    title: str
    artist_or_host: str
    type: str
    cache_path: str | None
    catbox_urls: list[str] = Field(default_factory=list)
    local_path: str | None
    source_platform: str
    added_at: datetime


class RecommendationsOut(BaseModel):
    generated_at: datetime
    similar: list[TrackOut]
    exploratory: list[TrackOut]
    mixed: list[TrackOut]
    new_episodes: list[TrackOut]
    podcasts: list[PodcastOut]


class SettingsIn(BaseModel):
    audio_quality: Literal["mp3_320", "best"] | None = None
    cache_enabled: bool | None = None
    cache_limit_mb: int | None = Field(default=None, ge=0, le=1_000_000)
    catbox_enabled: bool | None = None
    catbox_userhash: str | None = Field(default=None, max_length=64)
    check_new_episodes_on_open: bool | None = None
    cookies_file: str | None = None
    cookies_from_browser: str | None = None


class LyricLine(BaseModel):
    time: float  # seconds
    text: str


class LyricsOut(BaseModel):
    track_id: str
    found: bool = False
    instrumental: bool = False
    synced: list[LyricLine] = []
    plain: str = ""
    source: str = ""


class CountedTrack(BaseModel):
    track: TrackOut
    plays: int
    minutes: float


class CountedName(BaseModel):
    name: str
    plays: int
    minutes: float
    artwork_url: str = ""


class StatsOut(BaseModel):
    days: int  # 0 = all time
    plays: int = 0
    minutes: float = 0.0
    distinct_tracks: int = 0
    distinct_artists: int = 0
    streak_days: int = 0
    top_tracks: list[CountedTrack] = []
    top_artists: list[CountedName] = []
    top_genres: list[CountedName] = []
    by_hour: list[int] = []  # 24 play counts, local time


class UploadOut(BaseModel):
    tracks: list[TrackOut]
    added: int = 0  # added to the playlist
    duplicates: int = 0  # already in the playlist
    already_uploaded: int = 0
    failed: list[UploadFailure] = Field(default_factory=list)
