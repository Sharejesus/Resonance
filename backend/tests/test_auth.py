from __future__ import annotations

from datetime import timedelta

import pytest
from fastapi.testclient import TestClient

import config
from database import session_scope
from models.db import AuthSession, utcnow
from services import auth_service as auth

PIN = "482916"


def _setup(client: TestClient, pin: str = PIN) -> str:
    resp = client.post("/auth/setup", json={"pin": pin})
    assert resp.status_code == 200, resp.text
    return resp.json()["token"]


def test_no_pin_means_open_locally(client) -> None:
    status = client.get("/auth/status").json()
    assert status == {**status, "pin_set": False, "unlocked": True, "can_set_up": True}
    assert client.get("/library/home").status_code == 200


def test_setup_locks_the_api_and_cookie_unlocks_it(client) -> None:
    _setup(client)
    assert auth.pin_is_set()
    # The browser got an HttpOnly session cookie: still unlocked in this client.
    cookie = client.cookies.get(auth.COOKIE)
    assert cookie
    assert client.get("/library/home").status_code == 200

    stranger = TestClient(client.app)
    resp = stranger.get("/library/home")
    assert resp.status_code == 401 and resp.json()["locked"] is True
    assert stranger.get("/auth/status").json()["unlocked"] is False
    assert stranger.get("/health").status_code == 200
    # Streaming is part of the API too.
    assert stranger.get("/playback/yt:x/stream").status_code == 401


def test_pin_is_never_stored_in_clear() -> None:
    auth.set_pin(PIN)
    stored = (config.get_paths().root / "auth.json").read_text()
    assert PIN not in stored and "scrypt" in stored


@pytest.mark.parametrize("bad", ["1234", "12345", "abcdef", "1234567890123", "12 34 56"])
def test_pin_rules(client, bad: str) -> None:
    assert client.post("/auth/setup", json={"pin": bad}).status_code == 422


def test_unlock_with_bearer_and_query_token(client) -> None:
    _setup(client)
    app_client = TestClient(client.app)
    token = app_client.post("/auth/unlock", json={"pin": PIN}).json()["token"]
    bare = TestClient(client.app)
    assert bare.get("/library/home", headers={"Authorization": f"Bearer {token}"}).status_code == 200
    assert bare.get("/library/home", params={"token": token}).status_code == 200
    assert bare.get("/library/home", headers={"Authorization": "Bearer nope"}).status_code == 401


def test_setup_only_once(client) -> None:
    _setup(client)
    assert client.post("/auth/setup", json={"pin": "111111"}).status_code == 409


def test_wrong_pins_back_off_globally(client) -> None:
    _setup(client)
    for _ in range(auth.FREE_ATTEMPTS - 1):
        assert client.post("/auth/unlock", json={"pin": "000000"}).status_code == 401
    # The 5th wrong PIN starts the delay; then even the right PIN must wait.
    resp = client.post("/auth/unlock", json={"pin": "000000"})
    assert resp.status_code == 401 and int(resp.headers["Retry-After"]) > 0
    locked = client.post("/auth/unlock", json={"pin": PIN})
    assert locked.status_code == 429 and int(locked.headers["Retry-After"]) >= 1
    assert auth.status().retry_after > 0


def test_delay_doubles_and_survives_restart(monkeypatch) -> None:
    auth.set_pin(PIN)
    now = utcnow()
    for n in range(auth.FREE_ATTEMPTS + 3):
        # Pretend each wait elapsed so we can keep guessing.
        monkeypatch.setattr(auth, "utcnow", lambda n=n: now + timedelta(hours=2 * n))
        assert auth.check_pin("999999") is False
    data = auth._load()
    assert data["failures"] == auth.FREE_ATTEMPTS + 3
    delay = auth._retry_after(data, datetime_from(data["last_failure"]))
    assert delay == auth.BASE_DELAY * 2**3
    auth._cache = None  # a "restart" re-reads the file
    assert auth._load()["failures"] == auth.FREE_ATTEMPTS + 3


def datetime_from(value: str):  # type: ignore[no-untyped-def]
    from datetime import datetime

    return datetime.fromisoformat(value)


def test_lock_ends_the_session(client) -> None:
    _setup(client)
    assert client.post("/auth/lock").status_code == 204
    assert client.get("/library/home").status_code == 401


def test_change_pin_signs_out_other_devices(client) -> None:
    _setup(client)
    other = TestClient(client.app)
    other.post("/auth/unlock", json={"pin": PIN})
    assert other.get("/library/home").status_code == 200

    assert client.post("/auth/pin", json={"current": "000000", "new": "777777"}).status_code == 401
    assert client.post("/auth/pin", json={"current": PIN, "new": "777777"}).status_code == 200
    assert client.get("/library/home").status_code == 200  # this device stays unlocked
    assert other.get("/library/home").status_code == 401
    assert other.post("/auth/unlock", json={"pin": "777777"}).status_code == 200


def test_sessions_expire_when_idle(client) -> None:
    token = _setup(client)
    with session_scope() as session:
        row = session.get(AuthSession, auth._digest(token))
        row.last_seen = utcnow() - auth.SESSION_IDLE - timedelta(minutes=1)
    assert client.get("/library/home").status_code == 401


def test_network_visitors_need_network_access_and_a_pin(client) -> None:
    remote = TestClient(client.app, client=("192.168.1.50", 50000))
    assert remote.get("/").status_code == 403
    assert remote.get("/auth/status").status_code == 403

    assert client.put("/settings", json={"network_access": True}).status_code == 409  # no PIN yet
    _setup(client)
    assert client.put("/settings", json={"network_access": True}).status_code == 200

    status = remote.get("/auth/status").json()
    assert status["pin_set"] and not status["unlocked"] and not status["can_set_up"]
    assert remote.get("/library/home").status_code == 401
    assert remote.post("/auth/setup", json={"pin": "123123"}).status_code in (403, 409)
    assert remote.post("/auth/unlock", json={"pin": PIN}).status_code == 200
    assert remote.get("/library/home").status_code == 200
    # Only the computer itself may turn the lock off.
    assert remote.post("/auth/pin/remove", json={"pin": PIN}).status_code == 403


def test_remote_cannot_create_the_first_pin(client) -> None:
    config.save_settings({"network_access": True})  # stale setting without a PIN
    remote = TestClient(client.app, client=("10.0.0.7", 50000))
    assert remote.post("/auth/setup", json={"pin": "123456"}).status_code == 403


def test_removing_the_pin_closes_network_access(client) -> None:
    _setup(client)
    client.put("/settings", json={"network_access": True})
    assert client.post("/auth/pin/remove", json={"pin": "000000"}).status_code == 401
    assert client.post("/auth/pin/remove", json={"pin": PIN}).status_code == 204
    assert not auth.pin_is_set() and config.load_settings()["network_access"] is False


def test_desktop_app_skips_the_pin_but_only_on_this_computer(client) -> None:
    _setup(client)
    key = auth.ensure_app_key()
    assert len(key) > 30 and auth.ensure_app_key() == key  # created once
    if __import__("os").name == "posix":
        assert auth.app_key_path().stat().st_mode & 0o777 == 0o600

    desktop = TestClient(client.app)
    headers = {"Authorization": f"Bearer {key}"}
    assert desktop.get("/library/home", headers=headers).status_code == 200
    status = desktop.get("/auth/status", headers=headers).json()
    assert status["unlocked"] and status["desktop_app"]

    # The website (no key) is still locked, and a wrong key doesn't help.
    browser = TestClient(client.app)
    assert browser.get("/library/home").status_code == 401
    assert browser.get("/library/home", headers={"Authorization": "Bearer guess"}).status_code == 401

    # Even with the key, another device on the network still needs the PIN.
    client.put("/settings", json={"network_access": True})
    remote = TestClient(client.app, client=("192.168.1.50", 50000))
    assert remote.get("/library/home", headers=headers).status_code == 401
