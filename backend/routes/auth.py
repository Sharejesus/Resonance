"""Website PIN lock: set up, unlock, lock, and change the PIN (see services/auth_service.py)."""

from __future__ import annotations

import asyncio
import socket

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from config import load_settings, save_settings
from database import get_session
from services import auth_service as auth

router = APIRouter(prefix="/auth", tags=["auth"])

LOOPBACK = {"127.0.0.1", "::1", "localhost", "testclient"}


class PinIn(BaseModel):
    pin: str = Field(min_length=1, max_length=64)


class PinChangeIn(BaseModel):
    current: str = Field(min_length=1, max_length=64)
    new: str = Field(min_length=1, max_length=64)


def is_local(request: Request) -> bool:
    return (request.client.host if request.client else "") in LOOPBACK


def request_token(request: Request) -> str:
    supplied = request.headers.get("authorization", "").removeprefix("Bearer ").strip()
    return supplied or request.cookies.get(auth.COOKIE, "") or request.query_params.get("token", "")


def _open_session(request: Request, response: Response, session: Session) -> dict[str, object]:
    token = auth.create_session(session, label=request.headers.get("user-agent", ""))
    # No Max-Age: a browser forgets the session when it closes, so the website asks again.
    response.set_cookie(
        auth.COOKIE,
        token,
        httponly=True,
        samesite="strict",
        secure=request.url.scheme == "https",
        path="/",
    )
    return {"token": token, "idle_timeout_seconds": int(auth.SESSION_IDLE.total_seconds())}


def _locked(exc: auth.LockedOut) -> HTTPException:
    minutes = max(1, round(exc.retry_after / 60))
    return HTTPException(
        429,
        f"Too many wrong PINs. Try again in {minutes} minute{'s' if minutes != 1 else ''}.",
        headers={"Retry-After": str(exc.retry_after)},
    )


def lan_addresses() -> list[str]:
    """Best-effort LAN address of this computer, for showing the website's address."""
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
            # No packet is sent; connecting a UDP socket just picks the outgoing interface.
            probe.connect(("192.0.2.1", 80))
            return [probe.getsockname()[0]]
    except OSError:
        return []


@router.get("/status")
def status(request: Request, session: Session = Depends(get_session)) -> dict[str, object]:
    state = auth.status()
    token = request_token(request)
    desktop_app = is_local(request) and auth.is_app_key(token)
    unlocked = not state.pin_set or desktop_app or auth.session_valid(session, token)
    out: dict[str, object] = {
        "pin_set": state.pin_set,
        "unlocked": unlocked,
        "retry_after": state.retry_after,
        "can_set_up": not state.pin_set and is_local(request),
        "is_local": is_local(request),
        "desktop_app": desktop_app,
    }
    if unlocked:
        settings = load_settings()
        out["network_access"] = bool(settings.get("network_access")) and state.pin_set
        out["lan_addresses"] = lan_addresses()
    return out


@router.post("/setup")
async def setup(body: PinIn, request: Request, response: Response, session: Session = Depends(get_session)):  # type: ignore[no-untyped-def]
    # Only someone at this computer may create the first PIN; a network visitor never can.
    if not is_local(request):
        raise HTTPException(403, "The PIN can only be set up on the computer running Resonance.")
    if auth.pin_is_set():
        raise HTTPException(409, "A PIN is already set.")
    try:
        await asyncio.to_thread(auth.set_pin, body.pin)
    except ValueError as exc:
        raise HTTPException(422, str(exc)) from exc
    return _open_session(request, response, session)


@router.post("/unlock")
async def unlock(body: PinIn, request: Request, response: Response, session: Session = Depends(get_session)):  # type: ignore[no-untyped-def]
    if not auth.pin_is_set():
        raise HTTPException(409, "No PIN is set.")
    try:
        ok = await asyncio.to_thread(auth.check_pin, body.pin)
    except auth.LockedOut as exc:
        raise _locked(exc) from exc
    if not ok:
        wait = auth.status().retry_after
        detail = "Wrong PIN." + (f" Try again in {max(1, round(wait / 60))} min." if wait else "")
        raise HTTPException(401, detail, headers={"Retry-After": str(wait)} if wait else None)
    return _open_session(request, response, session)


@router.post("/lock", status_code=204)
def lock(request: Request, response: Response, session: Session = Depends(get_session)) -> Response:
    token = request_token(request)
    if token:
        auth.end_session(session, token)
    out = Response(status_code=204)
    out.delete_cookie(auth.COOKIE, path="/")
    return out


@router.post("/pin")
async def change_pin(body: PinChangeIn, request: Request, response: Response, session: Session = Depends(get_session)):  # type: ignore[no-untyped-def]
    if not auth.pin_is_set():
        raise HTTPException(409, "No PIN is set.")
    try:
        ok = await asyncio.to_thread(auth.check_pin, body.current)
    except auth.LockedOut as exc:
        raise _locked(exc) from exc
    if not ok:
        raise HTTPException(401, "The current PIN is wrong.")
    try:
        await asyncio.to_thread(auth.set_pin, body.new)
    except ValueError as exc:
        raise HTTPException(422, str(exc)) from exc
    # Every existing session belonged to the old PIN; this device stays unlocked.
    auth.end_all_sessions(session)
    return _open_session(request, response, session)


@router.post("/pin/remove", status_code=204)
async def remove_pin(body: PinIn, request: Request, session: Session = Depends(get_session)) -> Response:
    if not is_local(request):
        raise HTTPException(403, "The PIN can only be turned off on the computer running Resonance.")
    try:
        ok = await asyncio.to_thread(auth.check_pin, body.pin)
    except auth.LockedOut as exc:
        raise _locked(exc) from exc
    if not ok:
        raise HTTPException(401, "Wrong PIN.")
    auth.clear_pin()
    auth.end_all_sessions(session)
    # Without a PIN the website must not be reachable from the network.
    save_settings({"network_access": False})
    out = Response(status_code=204)
    out.delete_cookie(auth.COOKIE, path="/")
    return out
