"""SQLAlchemy ORM tables."""

from __future__ import annotations

from datetime import UTC, datetime

from sqlalchemy import JSON, Boolean, DateTime, Float, ForeignKey, Integer, String, Text
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column


def utcnow() -> datetime:
    return datetime.now(UTC).replace(tzinfo=None)


class Base(DeclarativeBase):
    pass


class Track(Base):
    """A song or podcast episode. `id` is `<platform-prefix>:<platform id>`, e.g. `yt:dQw4w9WgXcQ`."""

    __tablename__ = "tracks"

    id: Mapped[str] = mapped_column(String, primary_key=True)
    kind: Mapped[str] = mapped_column(String, default="song")  # song | episode
    title: Mapped[str] = mapped_column(String)
    artist: Mapped[str] = mapped_column(String, default="")  # artist, or host for episodes
    album: Mapped[str] = mapped_column(String, default="")
    album_id: Mapped[str] = mapped_column(String, default="")
    podcast_id: Mapped[str] = mapped_column(String, default="", index=True)
    podcast_name: Mapped[str] = mapped_column(String, default="")
    duration: Mapped[float] = mapped_column(Float, default=0.0)
    artwork_url: Mapped[str] = mapped_column(String, default="")
    platform: Mapped[str] = mapped_column(String, default="youtube")  # youtube|soundcloud|rss or a metadata catalog
    source_url: Mapped[str] = mapped_column(String, default="")
    genre: Mapped[str] = mapped_column(String, default="")
    tags: Mapped[list[str]] = mapped_column(JSON, default=list)
    published_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    quality_kbps: Mapped[float] = mapped_column(Float, default=0.0)
    popularity: Mapped[float] = mapped_column(Float, default=0.0)
    liked: Mapped[bool] = mapped_column(Boolean, default=False)
    not_interested: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class ResolvedSource(Base):
    """Cached result of the source-resolution chain, so re-plays skip yt-dlp."""

    __tablename__ = "resolved_sources"

    track_id: Mapped[str] = mapped_column(ForeignKey("tracks.id", ondelete="CASCADE"), primary_key=True)
    platform: Mapped[str] = mapped_column(String)
    page_url: Mapped[str] = mapped_column(String)
    stream_url: Mapped[str] = mapped_column(Text)
    protocol: Mapped[str] = mapped_column(String, default="https")
    headers: Mapped[dict[str, str]] = mapped_column(JSON, default=dict)
    ext: Mapped[str] = mapped_column(String, default="")
    abr: Mapped[float] = mapped_column(Float, default=0.0)
    expires_at: Mapped[datetime] = mapped_column(DateTime)
    resolved_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)


class Download(Base):
    __tablename__ = "downloads"

    track_id: Mapped[str] = mapped_column(ForeignKey("tracks.id", ondelete="CASCADE"), primary_key=True)
    status: Mapped[str] = mapped_column(String, default="queued")  # queued|downloading|done|failed
    progress: Mapped[float] = mapped_column(Float, default=0.0)
    path: Mapped[str] = mapped_column(String, default="")
    size_bytes: Mapped[int] = mapped_column(Integer, default=0)
    error: Mapped[str] = mapped_column(String, default="")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class CacheEntry(Base):
    """Private play-cache file (stand-in for the spec's catbox upload; never leaves this machine)."""

    __tablename__ = "cache_entries"

    track_id: Mapped[str] = mapped_column(ForeignKey("tracks.id", ondelete="CASCADE"), primary_key=True)
    path: Mapped[str] = mapped_column(String, default="")
    size_bytes: Mapped[int] = mapped_column(Integer, default=0)
    complete: Mapped[bool] = mapped_column(Boolean, default=False)
    last_access: Mapped[datetime] = mapped_column(DateTime, default=utcnow)


class CatboxUpload(Base):
    """Encrypted catbox.moe backup of a played track (see services/catbox_service.py).

    The URLs point at ciphertext only; the key lives in `.resonance/catbox.key`."""

    __tablename__ = "catbox_uploads"

    track_id: Mapped[str] = mapped_column(ForeignKey("tracks.id", ondelete="CASCADE"), primary_key=True)
    urls: Mapped[list[str]] = mapped_column(JSON, default=list)
    ext: Mapped[str] = mapped_column(String, default="")
    size_bytes: Mapped[int] = mapped_column(Integer, default=0)
    uploaded_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)


class TrackCode(Base):
    __tablename__ = "track_codes"

    code: Mapped[str] = mapped_column(String, primary_key=True)
    track_id: Mapped[str] = mapped_column(ForeignKey("tracks.id", ondelete="CASCADE"), unique=True)
    added_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)


class PlayEvent(Base):
    __tablename__ = "play_events"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    track_id: Mapped[str] = mapped_column(ForeignKey("tracks.id", ondelete="CASCADE"), index=True)
    played_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)
    hour: Mapped[int] = mapped_column(Integer, default=0)
    completed: Mapped[bool] = mapped_column(Boolean, default=False)
    skipped: Mapped[bool] = mapped_column(Boolean, default=False)
    listened_seconds: Mapped[float] = mapped_column(Float, default=0.0)
    source_platform: Mapped[str] = mapped_column(String, default="")


class Podcast(Base):
    __tablename__ = "podcasts"

    id: Mapped[str] = mapped_column(String, primary_key=True)  # itunes:<id> | ytpl:<playlist id>
    name: Mapped[str] = mapped_column(String)
    author: Mapped[str] = mapped_column(String, default="")
    artwork_url: Mapped[str] = mapped_column(String, default="")
    feed_url: Mapped[str] = mapped_column(String, default="")
    platform: Mapped[str] = mapped_column(String, default="rss")
    genre: Mapped[str] = mapped_column(String, default="")
    episode_count: Mapped[int] = mapped_column(Integer, default=0)
    latest_episode_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    followed: Mapped[bool] = mapped_column(Boolean, default=False)
    followed_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    last_checked: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    new_episodes: Mapped[int] = mapped_column(Integer, default=0)


class Lyrics(Base):
    """Lyrics looked up once per track (found or not), so the lookup isn't repeated."""

    __tablename__ = "lyrics"

    track_id: Mapped[str] = mapped_column(ForeignKey("tracks.id", ondelete="CASCADE"), primary_key=True)
    synced: Mapped[str] = mapped_column(Text, default="")  # LRC text
    plain: Mapped[str] = mapped_column(Text, default="")
    instrumental: Mapped[bool] = mapped_column(Boolean, default=False)
    fetched_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)
