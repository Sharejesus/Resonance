"""yt-dlp orchestration (subprocess), with retries and per-error-kind workarounds."""

from __future__ import annotations

import asyncio
import json
import logging
import os
import re
import shlex
import shutil
import subprocess
import sys
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any, TypeVar
from urllib.parse import parse_qs, quote_plus, urlparse

from config import load_settings
from models.db import utcnow

log = logging.getLogger("resonance.ytdlp")

# Prefer progressive HTTP audio: the backend can proxy it with Range support so the
# player can seek. HLS (SoundCloud often only offers that) is the last resort.
AUDIO_FORMATS = (
    "bestaudio[protocol^=http][ext=m4a]/bestaudio[protocol^=http][ext=mp3]"
    "/bestaudio[protocol^=http]/bestaudio[ext=m4a]/bestaudio/best"
)
# Used when the preferred chain hits "Requested format is not available": let yt-dlp pick.
FALLBACK_FORMATS = "ba/b"

# YouTube's "confirm you're not a bot" wall is per-client; alternate player clients often
# still return formats. Unknown client names only produce a warning, so this list is safe
# to keep even as YouTube renames clients.
YOUTUBE_ALT_CLIENTS = "youtube:player_client=tv_simply,web_safari,mweb,default"

T = TypeVar("T")


class YtDlpError(Exception):
    """kind: not_found | geo | rate_limit | bot_check | format | network | timeout | unknown"""

    def __init__(self, kind: str, message: str) -> None:
        super().__init__(message)
        self.kind = kind

    @property
    def transient(self) -> bool:
        return self.kind in {"rate_limit", "network", "timeout", "unknown"}


_ERROR_PATTERNS: list[tuple[str, re.Pattern[str]]] = [
    ("geo", re.compile(r"available in your country|geo.?restrict|blocked it in your country", re.I)),
    ("bot_check", re.compile(r"confirm you.?re not a bot|sign in to confirm|use --cookies", re.I)),
    ("rate_limit", re.compile(r"HTTP Error 429|too many requests|rate.?limit", re.I)),
    ("format", re.compile(r"requested format is not available|no video formats found", re.I)),
    (
        "not_found",
        re.compile(
            r"video unavailable|private video|does not exist|HTTP Error 404|"
            r"unable to extract|no entries|has been removed|unsupported url",
            re.I,
        ),
    ),
    (
        "network",
        re.compile(
            r"timed out|connection (reset|refused|aborted)|name resolution|"
            r"network is unreachable|HTTP Error 5\d\d|ssl",
            re.I,
        ),
    ),
]


def classify_error(stderr: str) -> str:
    for kind, pattern in _ERROR_PATTERNS:
        if pattern.search(stderr):
            return kind
    return "unknown"


def _base_command() -> list[str]:
    override = os.environ.get("RESONANCE_YTDLP")
    if override:
        return shlex.split(override)
    if getattr(sys, "frozen", False):
        return [sys.executable, "--run-yt-dlp"]  # packaged build: see run_server.py
    # Running the installed module keeps yt-dlp's version pinned to requirements.txt.
    return [sys.executable, "-m", "yt_dlp"]


# On Windows the packaged backend has no console, so each console child would pop up a window.
_NO_WINDOW: dict[str, Any] = {"creationflags": subprocess.CREATE_NO_WINDOW} if sys.platform == "win32" else {}


def auth_args() -> list[str]:
    settings = load_settings()
    args: list[str] = []
    if settings.get("cookies_file"):
        args += ["--cookies", str(settings["cookies_file"])]
    elif settings.get("cookies_from_browser"):
        args += ["--cookies-from-browser", str(settings["cookies_from_browser"])]
    return args


class YtDlpRunner:
    async def run(
        self,
        args: list[str],
        timeout: float = 90.0,
        on_line: Callable[[str], None] | None = None,
    ) -> tuple[int, str, str]:
        cmd = [*_base_command(), "--ignore-config", "--no-warnings", *auth_args(), *args]
        log.debug("yt-dlp %s", " ".join(shlex.quote(a) for a in args))
        proc = await asyncio.create_subprocess_exec(
            *cmd,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            # `-J` prints the whole info dict on one line, often far past asyncio's 64 KiB default.
            limit=64 * 1024 * 1024,
            **_NO_WINDOW,
        )
        stdout_lines: list[str] = []

        async def read_stdout() -> None:
            assert proc.stdout is not None
            async for raw in proc.stdout:
                line = raw.decode("utf-8", "replace")
                stdout_lines.append(line)
                if on_line is not None:
                    on_line(line.rstrip())

        async def read_stderr() -> str:
            assert proc.stderr is not None
            return (await proc.stderr.read()).decode("utf-8", "replace")

        try:
            _, stderr = await asyncio.wait_for(asyncio.gather(read_stdout(), read_stderr()), timeout=timeout)
            await proc.wait()
        except TimeoutError as exc:
            proc.kill()
            raise YtDlpError("timeout", f"yt-dlp timed out after {timeout:.0f}s") from exc
        return proc.returncode or 0, "".join(stdout_lines), stderr

    async def run_json(self, args: list[str], timeout: float = 90.0) -> dict[str, Any]:
        code, stdout, stderr = await self.run(["-J", *args], timeout=timeout)
        if code != 0 or not stdout.strip():
            raise YtDlpError(classify_error(stderr), stderr.strip()[-600:] or f"exit {code}")
        try:
            data = json.loads(stdout)
        except ValueError as exc:
            raise YtDlpError("unknown", "yt-dlp returned invalid JSON") from exc
        if not isinstance(data, dict):
            raise YtDlpError("unknown", "unexpected yt-dlp output")
        return data


_runner: YtDlpRunner = YtDlpRunner()


def get_runner() -> YtDlpRunner:
    return _runner


def set_runner(runner: YtDlpRunner) -> None:
    global _runner
    _runner = runner


async def with_retry(
    fn: Callable[[], Awaitable[T]], *, attempts: int = 3, base_delay: float = 1.0, label: str = ""
) -> T:
    """Exponential backoff for transient failures only; permanent ones fail fast."""
    last: YtDlpError | None = None
    for attempt in range(attempts):
        try:
            return await fn()
        except YtDlpError as exc:
            last = exc
            if not exc.transient or attempt == attempts - 1:
                break
            delay = base_delay * (2**attempt)
            log.warning("%s failed (%s), retrying in %.1fs", label or "yt-dlp", exc.kind, delay)
            await asyncio.sleep(delay)
    assert last is not None
    raise last


# ---------------------------------------------------------------------------
# Search & metadata
# ---------------------------------------------------------------------------

SEARCH_SOURCES = ("ytmusic", "youtube", "soundcloud")


def search_target(query: str, source: str, limit: int, section: str = "songs") -> str:
    if source == "ytmusic":
        return f"https://music.youtube.com/search?q={quote_plus(query)}#{section}"
    if source == "soundcloud":
        return f"scsearch{limit}:{query}"
    return f"ytsearch{limit}:{query}"


async def search(query: str, source: str, limit: int = 15, section: str = "songs") -> list[dict[str, Any]]:
    target = search_target(query, source, limit, section)

    async def attempt() -> dict[str, Any]:
        return await get_runner().run_json(["--flat-playlist", "--playlist-end", str(limit), target], timeout=45)

    data = await with_retry(attempt, label=f"search:{source}")
    entries = [e for e in data.get("entries") or [] if isinstance(e, dict)]
    return entries[:limit]


async def flat_playlist(url: str, limit: int | None = None) -> dict[str, Any]:
    args = ["--flat-playlist"]
    if limit:
        args += ["--playlist-end", str(limit)]

    async def attempt() -> dict[str, Any]:
        return await get_runner().run_json([*args, url], timeout=90)

    return await with_retry(attempt, label="playlist")


@dataclass
class StreamInfo:
    page_url: str
    url: str
    protocol: str
    ext: str
    abr: float
    headers: dict[str, str]
    expires_at: datetime
    info: dict[str, Any] = field(default_factory=dict)

    @property
    def is_hls(self) -> bool:
        return "m3u8" in self.protocol


def _expiry_from_url(url: str) -> datetime:
    # Signed media URLs (YouTube's `expire=`) stop working at that timestamp; keep a margin.
    query = parse_qs(urlparse(url).query)
    for key in ("expire", "Expires", "expires"):
        if key in query:
            try:
                return datetime.fromtimestamp(int(query[key][0]), UTC).replace(tzinfo=None) - timedelta(minutes=10)
            except (ValueError, OverflowError):
                pass
    return utcnow() + timedelta(hours=2)


def _is_youtube(url: str) -> bool:
    host = urlparse(url).netloc
    return "youtube.com" in host or "youtu.be" in host


async def extract_stream(page_url: str) -> StreamInfo:
    async def attempt(fmt: str, extra: list[str]) -> dict[str, Any]:
        return await get_runner().run_json(["-f", fmt, "--no-playlist", *extra, page_url], timeout=60)

    strategies: list[tuple[str, list[str], str]] = [(AUDIO_FORMATS, [], "default")]
    if _is_youtube(page_url):
        strategies.append((AUDIO_FORMATS, ["--extractor-args", YOUTUBE_ALT_CLIENTS], "alt-clients"))
    strategies.append((FALLBACK_FORMATS, [], "any-format"))
    if _is_youtube(page_url):
        strategies.append((FALLBACK_FORMATS, ["--extractor-args", YOUTUBE_ALT_CLIENTS], "any-format-alt-clients"))

    info: dict[str, Any] | None = None
    last_error: YtDlpError | None = None
    for fmt, extra, name in strategies:
        try:
            info = await with_retry(lambda f=fmt, e=extra: attempt(f, e), label=f"extract:{name}")
            if name != "default":
                log.info("extract %s succeeded via workaround '%s'", page_url, name)
            break
        except YtDlpError as exc:
            last_error = exc
            if exc.kind in {"not_found", "geo"}:
                break  # no workaround changes availability; let the caller fall through
            log.warning("extract %s strategy '%s' failed: %s", page_url, name, exc.kind)
    if info is None:
        assert last_error is not None
        raise last_error

    chosen: dict[str, Any] = info
    if not info.get("url") and info.get("requested_formats"):
        chosen = info["requested_formats"][0]
    url = chosen.get("url")
    if not url:
        raise YtDlpError("format", "no playable audio URL in yt-dlp output")
    return StreamInfo(
        page_url=page_url,
        url=url,
        protocol=str(chosen.get("protocol") or "https"),
        ext=str(chosen.get("ext") or info.get("ext") or "m4a"),
        abr=float(chosen.get("abr") or chosen.get("tbr") or 0),
        headers={k: str(v) for k, v in (chosen.get("http_headers") or info.get("http_headers") or {}).items()},
        expires_at=_expiry_from_url(url),
        info=info,
    )


_PROGRESS = re.compile(r"\[download\]\s+(\d+(?:\.\d+)?)%")


def ffmpeg_available() -> bool:
    return shutil.which("ffmpeg") is not None


async def download_audio(
    page_url: str,
    out_dir: Path,
    stem: str,
    *,
    to_mp3: bool,
    on_progress: Callable[[float], None] | None = None,
) -> Path:
    out_dir.mkdir(parents=True, exist_ok=True)
    template = str(out_dir / f"{stem}.%(ext)s")

    def on_line(line: str) -> None:
        match = _PROGRESS.search(line)
        if match and on_progress is not None:
            on_progress(float(match.group(1)) / 100)

    async def attempt(fmt: str, extra: list[str]) -> Path:
        args = ["-f", fmt, "--no-playlist", "--newline", "-o", template, *extra]
        if to_mp3 and ffmpeg_available():
            args += ["-x", "--audio-format", "mp3", "--audio-quality", "320K"]
        args += ["--print", "after_move:filepath", page_url]
        code, stdout, stderr = await get_runner().run(args, timeout=60 * 30, on_line=on_line)
        if code != 0:
            raise YtDlpError(classify_error(stderr), stderr.strip()[-600:] or f"exit {code}")
        candidates = [line.strip() for line in stdout.splitlines() if line.strip() and not line.startswith("[")]
        path = Path(candidates[-1]) if candidates else None
        if path is None or not path.exists():
            matches = sorted(out_dir.glob(f"{glob_escape(stem)}.*"))
            if not matches:
                raise YtDlpError("unknown", "download finished but file not found")
            path = matches[0]
        return path

    if to_mp3 and not ffmpeg_available():
        log.warning("ffmpeg not found; keeping original audio format instead of MP3 320")

    strategies: list[tuple[str, list[str]]] = [(AUDIO_FORMATS, [])]
    if _is_youtube(page_url):
        strategies.append((AUDIO_FORMATS, ["--extractor-args", YOUTUBE_ALT_CLIENTS]))
    strategies.append((FALLBACK_FORMATS, []))
    if _is_youtube(page_url):
        strategies.append((FALLBACK_FORMATS, ["--extractor-args", YOUTUBE_ALT_CLIENTS]))
    last_error: YtDlpError | None = None
    for fmt, extra in strategies:
        try:
            return await with_retry(lambda f=fmt, e=extra: attempt(f, e), label="download")
        except YtDlpError as exc:
            last_error = exc
            if exc.kind in {"not_found", "geo"}:
                break
    assert last_error is not None
    raise last_error


def glob_escape(text: str) -> str:
    return re.sub(r"([\[\]*?])", r"[\1]", text)
