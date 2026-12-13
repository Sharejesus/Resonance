"""Filesystem layout and user settings for the local `.resonance/` folder."""

from __future__ import annotations

import json
import os
import sys
import threading
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path
from typing import Any


def _default_home() -> Path:
    override = os.environ.get("RESONANCE_HOME")
    if override:
        return Path(override).expanduser()
    if sys.platform == "win32" and os.environ.get("APPDATA"):
        return Path(os.environ["APPDATA"]) / ".resonance"
    return Path.home() / ".resonance"


@dataclass(frozen=True)
class Paths:
    root: Path

    @property
    def downloads(self) -> Path:
        return self.root / "downloads"

    @property
    def music(self) -> Path:
        return self.downloads / "music"

    @property
    def podcasts(self) -> Path:
        return self.downloads / "podcasts"

    @property
    def playlists(self) -> Path:
        return self.root / "playlists"

    @property
    def cache(self) -> Path:
        return self.root / "cache"

    @property
    def sources_file(self) -> Path:
        return self.root / "sources.json"

    @property
    def settings_file(self) -> Path:
        return self.root / "settings.json"

    @property
    def recommendations_file(self) -> Path:
        return self.root / "recommendations.json"

    @property
    def db_file(self) -> Path:
        return self.root / "db.sqlite"

    @property
    def log_file(self) -> Path:
        return self.root / "resonance.log"

    def ensure(self) -> None:
        for directory in (self.root, self.music, self.podcasts, self.playlists, self.cache):
            directory.mkdir(parents=True, exist_ok=True)
        if sys.platform == "win32":
            _hide_on_windows(self.root)


def _hide_on_windows(path: Path) -> None:
    # A leading dot does not hide folders on Windows; the attribute does.
    try:
        import ctypes

        ctypes.windll.kernel32.SetFileAttributesW(str(path), 0x02)  # type: ignore[attr-defined]
    except Exception:  # noqa: BLE001 - cosmetic only
        pass


@lru_cache(maxsize=1)
def get_paths() -> Paths:
    paths = Paths(_default_home())
    paths.ensure()
    return paths


DEFAULT_SETTINGS: dict[str, Any] = {
    # "mp3_320": transcode downloads to 320 kbps MP3; "best": keep the source's best audio as-is.
    "audio_quality": "mp3_320",
    "cache_enabled": True,
    "cache_limit_mb": 2048,
    # Opt-in: back up played audio to catbox.moe, encrypted with a key that stays on this machine.
    "catbox_enabled": False,
    # Optional catbox.moe account hash; uploads are anonymous without it.
    "catbox_userhash": "",
    "check_new_episodes_on_open": True,
    # Let other devices on the home network open the website (no password: anyone on the
    # network can use it). Takes effect from the next start (the address is chosen at startup).
    "network_access": False,
    # Optional yt-dlp authentication for when YouTube asks to "confirm you're not a bot".
    "cookies_file": "",
    "cookies_from_browser": "",
}

_settings_lock = threading.Lock()


def load_settings() -> dict[str, Any]:
    path = get_paths().settings_file
    settings = dict(DEFAULT_SETTINGS)
    if path.exists():
        try:
            stored = json.loads(path.read_text(encoding="utf-8"))
            settings.update({k: v for k, v in stored.items() if k in DEFAULT_SETTINGS})
        except (OSError, ValueError):
            pass
    return settings


def save_settings(changes: dict[str, Any]) -> dict[str, Any]:
    with _settings_lock:
        settings = load_settings()
        settings.update({k: v for k, v in changes.items() if k in DEFAULT_SETTINGS})
        path = get_paths().settings_file
        tmp = path.with_suffix(".tmp")
        tmp.write_text(json.dumps(settings, indent=2), encoding="utf-8")
        tmp.replace(path)
        return settings
