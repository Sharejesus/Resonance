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

from config import get_paths, load_settings
from database import init_db, session_scope
from routes import auth, browse, cache, downloads, library, playback, recommendations, settings
from services import auth_service, yt_dlp_service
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
    auth_service.ensure_app_key()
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
async def gate(request: Request, call_next: Callable[[Request], Awaitable[Response]]) -> Response:
    """Who may use this backend.

    - Other devices on the network only get in when the user turned on network access
      and a PIN is set (or the legacy RESONANCE_TOKEN is configured).
    - With a PIN set, every API call from the website needs an unlocked session. The
      desktop app on this computer is let through by its app key instead. The web app's own
      files and the /auth endpoints stay open: it has to load before it can ask for the PIN.
    """
    path = request.url.path
    pin_set = auth_service.pin_is_set()
    if not auth.is_local(request):
        network_ok = pin_set and bool(load_settings().get("network_access"))
        if not (network_ok or API_TOKEN):
            return JSONResponse(
                {"detail": "This Resonance only accepts connections from its own computer."}, status_code=403
            )
    if request.method == "OPTIONS" or path == "/health" or not path.startswith(API_PREFIXES):
        return await call_next(request)
    token = auth.request_token(request)
    if API_TOKEN and hmac.compare_digest(token, API_TOKEN):
        return await call_next(request)
    if auth.is_local(request) and auth_service.is_app_key(token):
        # The desktop app on this computer: the PIN lock is for the website only.
        return await call_next(request)
    if pin_set:
        with session_scope() as session:
            unlocked = auth_service.session_valid(session, token)
        if not unlocked:
            return JSONResponse({"detail": "Resonance is locked.", "locked": True}, status_code=401)
    elif API_TOKEN:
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
app.include_router(auth.router)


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
