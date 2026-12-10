"""PIN lock for the website.

The lock is for the web version only. The desktop app on this computer proves it is not a
web page by sending the app key from `.resonance/app.key`, a file browsers can't read;
requests carrying it from this computer skip the PIN (see `is_app_key`).

The PIN itself is never stored: `.resonance/auth.json` holds a salted scrypt hash. A
correct PIN opens a session (random token; only its SHA-256 is kept in the database),
which the web app carries in an HttpOnly cookie and native apps as a bearer token.

Brute-force protection is global rather than per address, because a single-user app has
no legitimate reason to see many failures and an attacker could rotate addresses: after
`FREE_ATTEMPTS` consecutive failures each further attempt must wait twice as long as the
last, up to an hour. The counter lives in auth.json, so restarting doesn't reset it.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import re
import secrets
import threading
from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Any

from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from config import get_paths
from models.db import AuthSession, utcnow

PIN_PATTERN = re.compile(r"^\d{6,12}$")
PIN_RULE = "The PIN must be 6 to 12 digits."
SESSION_IDLE = timedelta(hours=12)
FREE_ATTEMPTS = 5
BASE_DELAY = 30  # seconds after the first failure past the free attempts
MAX_DELAY = 3600
SCRYPT = {"n": 2**15, "r": 8, "p": 1}
COOKIE = "rsn_session"

_lock = threading.Lock()


class LockedOut(Exception):
    def __init__(self, retry_after: int) -> None:
        super().__init__(f"locked for {retry_after}s")
        self.retry_after = retry_after


@dataclass(frozen=True)
class Status:
    pin_set: bool
    retry_after: int


def _path():  # type: ignore[no-untyped-def]
    return get_paths().root / "auth.json"


_cache: tuple[str, int, dict[str, Any]] | None = None


def _load() -> dict[str, Any]:
    # Every request checks the lock, so re-read the file only when it changes.
    global _cache
    path = _path()
    try:
        mtime = path.stat().st_mtime_ns
    except OSError:
        return {}
    if _cache is None or _cache[:2] != (str(path), mtime):
        try:
            _cache = (str(path), mtime, json.loads(path.read_text(encoding="utf-8")))
        except (OSError, ValueError):
            return {}
    return dict(_cache[2])


def _save(data: dict[str, Any]) -> None:
    path = _path()
    tmp = path.with_suffix(".tmp")
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(data, fh, indent=2)
    tmp.replace(path)
    global _cache
    _cache = None


def _hash(pin: str, salt: bytes, params: dict[str, int]) -> bytes:
    return hashlib.scrypt(pin.encode(), salt=salt, n=params["n"], r=params["r"], p=params["p"], maxmem=2**26, dklen=32)


def pin_is_set() -> bool:
    return "hash" in _load()


def pin_version() -> str:
    """Changes whenever the PIN changes, which invalidates every older session."""
    data = _load()
    return hashlib.sha256(str(data.get("hash", "")).encode()).hexdigest()[:16]


def set_pin(pin: str) -> None:
    if not PIN_PATTERN.match(pin):
        raise ValueError(PIN_RULE)
    salt = secrets.token_bytes(16)
    with _lock:
        data = _load()
        data.update(
            {
                "scheme": "scrypt",
                "params": SCRYPT,
                "salt": base64.b64encode(salt).decode(),
                "hash": base64.b64encode(_hash(pin, salt, SCRYPT)).decode(),
                "set_at": utcnow().isoformat(),
                "failures": 0,
                "last_failure": None,
            }
        )
        _save(data)


def clear_pin() -> None:
    with _lock:
        data = _load()
        for key in ("scheme", "params", "salt", "hash", "set_at"):
            data.pop(key, None)
        data["failures"] = 0
        _save(data)


def _retry_after(data: dict[str, Any], now: datetime) -> int:
    failures = int(data.get("failures") or 0)
    if failures < FREE_ATTEMPTS or not data.get("last_failure"):
        return 0
    delay = min(MAX_DELAY, BASE_DELAY * 2 ** (failures - FREE_ATTEMPTS))
    until = datetime.fromisoformat(data["last_failure"]) + timedelta(seconds=delay)
    return max(0, int((until - now).total_seconds() + 0.999))


def status() -> Status:
    data = _load()
    return Status(pin_set="hash" in data, retry_after=_retry_after(data, utcnow()))


def check_pin(pin: str) -> bool:
    """Verify a PIN attempt, applying the brute-force delay. Raises LockedOut while waiting."""
    with _lock:
        data = _load()
        if "hash" not in data:
            return False
        now = utcnow()
        wait = _retry_after(data, now)
        if wait:
            raise LockedOut(wait)
        salt = base64.b64decode(data["salt"])
        expected = base64.b64decode(data["hash"])
        ok = hmac.compare_digest(_hash(pin, salt, data.get("params") or SCRYPT), expected)
        if ok:
            data["failures"] = 0
            data["last_failure"] = None
        else:
            data["failures"] = int(data.get("failures") or 0) + 1
            data["last_failure"] = now.isoformat()
        _save(data)
        return ok


# ---------------------------------------------------------------------------
# Desktop app key
# ---------------------------------------------------------------------------


def app_key_path():  # type: ignore[no-untyped-def]
    return get_paths().root / "app.key"


def ensure_app_key() -> str:
    """Create the key the desktop app reads to skip the website's PIN (owner-only file)."""
    path = app_key_path()
    try:
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    except FileExistsError:
        return path.read_text(encoding="utf-8").strip()
    key = secrets.token_urlsafe(32)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        fh.write(key)
    return key


def is_app_key(token: str) -> bool:
    if not token:
        return False
    try:
        key = app_key_path().read_text(encoding="utf-8").strip()
    except OSError:
        return False
    return bool(key) and hmac.compare_digest(token, key)


# ---------------------------------------------------------------------------
# Sessions
# ---------------------------------------------------------------------------


def _digest(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def create_session(session: Session, label: str = "") -> str:
    token = secrets.token_urlsafe(32)
    now = utcnow()
    session.add(
        AuthSession(id=_digest(token), pin_version=pin_version(), label=label[:80], created_at=now, last_seen=now)
    )
    session.execute(delete(AuthSession).where(AuthSession.last_seen < now - SESSION_IDLE))
    session.flush()
    return token


def session_valid(session: Session, token: str) -> bool:
    if not token:
        return False
    row = session.get(AuthSession, _digest(token))
    now = utcnow()
    if row is None or row.pin_version != pin_version() or row.last_seen < now - SESSION_IDLE:
        return False
    # Sliding idle timeout; writing at most once a minute keeps streaming requests cheap.
    if now - row.last_seen > timedelta(minutes=1):
        row.last_seen = now
    return True


def end_session(session: Session, token: str) -> None:
    session.execute(delete(AuthSession).where(AuthSession.id == _digest(token)))


def end_all_sessions(session: Session, keep: str = "") -> None:
    query = delete(AuthSession)
    if keep:
        query = query.where(AuthSession.id != _digest(keep))
    session.execute(query)


def active_sessions(session: Session) -> int:
    since = utcnow() - SESSION_IDLE
    return len(session.scalars(select(AuthSession.id).where(AuthSession.last_seen >= since)).all())
