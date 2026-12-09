"""Resonance local backend (FastAPI)."""

from __future__ import annotations

import asyncio
import hmac
import logging
import os
import sys
from collections.abc import AsyncIterator, Awaitable, Callable
from contextlib import asynccontextmanager
from logging.handlers import RotatingFileHandler
from pathlib import Path

from fastapi import FastAPI, Request, Response
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles

from config import get_paths
from database import init_db
from routes import browse, cache, downloads, library, playback, recommendations, settings
from services import yt_dlp_service
from services.parent_watch import watch_parent

log = logging.getLogger("resonance")


def configure_logging() -> None:
    root = logging.getLogger("resonance")
    if root.handlers:
        return
    root.setLevel(logging.INFO)
    file_handler = RotatingFileHandler(get_paths().log_file, maxBytes=2_000_000, backupCount=3, encoding="utf-8")
    file_handler.setFormatter(logging.Formatter("%(asctime)s %(levelname)s %(name)s: %(message)s"))
    root.addHandler(file_handler)
    console = logging.StreamHandler()
    console.setFormatter(logging.Formatter("%(levelname)s %(name)s: %(message)s"))
    root.addHandler(console)


@asynccontextmanager
async def lifespan(_: FastAPI) -> AsyncIterator[None]:
    configure_logging()
    init_db()
    if not yt_dlp_service.ffmpeg_available():
        log.warning("ffmpeg not found: downloads keep their source format instead of MP3 320")
    log.info("Resonance backend ready; data in %s", get_paths().root)
    watcher = asyncio.create_task(watch_parent())
    yield
    watcher.cancel()


app = FastAPI(title="Resonance", version="1.0.0", lifespan=lifespan)

# Only local front-ends (Flutter web dev server, desktop webviews) may call the API from a
# browser; any other website must not be able to drive a localhost service.
app.add_middleware(
    CORSMiddleware,
    allow_origin_regex=r"^https?://(localhost|127\.0\.0\.1|\[::1\])(:\d+)?$",
    allow_methods=["*"],
    allow_headers=["*"],
)

API_TOKEN = os.environ.get("RESONANCE_TOKEN", "")
ROUTERS = (playback, browse, cache, downloads, recommendations, library, settings)
API_PREFIXES = tuple(module.router.prefix for module in ROUTERS)


@app.middleware("http")
async def require_token(request: Request, call_next: Callable[[Request], Awaitable[Response]]) -> Response:
    """Optional shared secret for when the backend listens on the LAN (e.g. for a phone).

    Only the API is protected; the web app's static files must load before it can ask for the token."""
    path = request.url.path
    if not API_TOKEN or request.method == "OPTIONS" or path == "/health" or not path.startswith(API_PREFIXES):
        return await call_next(request)
    supplied = request.headers.get("authorization", "").removeprefix("Bearer ").strip()
    supplied = supplied or request.query_params.get("token", "")
    if not hmac.compare_digest(supplied, API_TOKEN):
        return JSONResponse({"detail": "Unauthorized"}, status_code=401)
    return await call_next(request)


@app.exception_handler(Exception)
async def unhandled(_: Request, exc: Exception) -> JSONResponse:
    log.exception("unhandled error: %s", exc)
    return JSONResponse({"detail": "Something went wrong. Please try again."}, status_code=500)


@app.get("/health")
def health() -> dict[str, object]:
    return {"status": "ok", "ffmpeg": yt_dlp_service.ffmpeg_available()}


for module in ROUTERS:
    app.include_router(module.router)


def web_dir() -> Path | None:
    """The built Flutter web app (PWA), if present: served at / next to the API."""
    if os.environ.get("RESONANCE_WEB_DIR"):
        candidates = [Path(os.environ["RESONANCE_WEB_DIR"])]
    elif getattr(sys, "frozen", False):
        candidates = [Path(sys.executable).parent / "web"]
    else:
        candidates = [Path(__file__).resolve().parent.parent / "frontend" / "build" / "web"]
    return next((c for c in candidates if (c / "index.html").is_file()), None)


# Mounted last so every API route above takes precedence over the static files.
if (WEB_DIR := web_dir()) is not None:
    app.mount("/", StaticFiles(directory=WEB_DIR, html=True), name="web")
