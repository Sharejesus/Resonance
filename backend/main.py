"""Resonance local backend (FastAPI)."""

from __future__ import annotations

import asyncio
import hmac
import logging
import os
from collections.abc import AsyncIterator, Awaitable, Callable
from contextlib import asynccontextmanager
from logging.handlers import RotatingFileHandler

from fastapi import FastAPI, Request, Response
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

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


app = FastAPI(title="Resonance", version="1.1.4", lifespan=lifespan)

# No website may drive this localhost service from a browser (only local origins pass CORS).
app.add_middleware(
    CORSMiddleware,
    allow_origin_regex=r"^https?://(localhost|127\.0\.0\.1|\[::1\])(:\d+)?$",
    allow_methods=["*"],
    allow_headers=["*"],
)

API_TOKEN = os.environ.get("RESONANCE_TOKEN", "")
ROUTERS = (playback, browse, cache, downloads, recommendations, library, settings)
API_PREFIXES = tuple(module.router.prefix for module in ROUTERS)


def request_token(request: Request) -> str:
    supplied = request.headers.get("authorization", "").removeprefix("Bearer ").strip()
    return supplied or request.query_params.get("token", "")


@app.middleware("http")
async def gate(request: Request, call_next: Callable[[Request], Awaitable[Response]]) -> Response:
    """Who may use this backend: only this computer, unless RESONANCE_TOKEN is configured,
    in which case every API call (from anywhere) needs that token."""
    path = request.url.path
    if not settings.is_local(request) and not API_TOKEN:
        return JSONResponse(
            {"detail": "This Resonance only accepts connections from its own computer."}, status_code=403
        )
    if API_TOKEN and request.method != "OPTIONS" and path.startswith(API_PREFIXES):
        if not hmac.compare_digest(request_token(request), API_TOKEN):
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
