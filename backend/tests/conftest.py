from __future__ import annotations

from collections.abc import Callable, Iterator
from typing import Any

import pytest
from fastapi.testclient import TestClient

import config
import database
from services import browse_service, yt_dlp_service


class FakeRunner(yt_dlp_service.YtDlpRunner):
    """Routes yt-dlp calls to a handler: handler(args) -> dict, or raises YtDlpError."""

    def __init__(self, handler: Callable[[list[str]], dict[str, Any]]) -> None:
        self.handler = handler
        self.calls: list[list[str]] = []

    async def run_json(self, args: list[str], timeout: float = 90.0) -> dict[str, Any]:
        self.calls.append(args)
        return self.handler(args)


@pytest.fixture(autouse=True)
def isolated_home(tmp_path, monkeypatch) -> Iterator[None]:
    monkeypatch.setenv("RESONANCE_HOME", str(tmp_path / ".resonance"))
    config.get_paths.cache_clear()
    database.reset_for_tests()
    database.init_db()
    browse_service._search_cache.clear()
    browse_service._trending_cache.clear()
    original = yt_dlp_service.get_runner()
    yield
    yt_dlp_service.set_runner(original)
    database.get_engine().dispose()
    database.reset_for_tests()
    config.get_paths.cache_clear()


@pytest.fixture
def fake_runner() -> Callable[[Callable[[list[str]], dict[str, Any]]], FakeRunner]:
    def install(handler: Callable[[list[str]], dict[str, Any]]) -> FakeRunner:
        runner = FakeRunner(handler)
        yt_dlp_service.set_runner(runner)
        return runner

    return install


@pytest.fixture
def client() -> Iterator[TestClient]:
    from main import app

    with TestClient(app) as test_client:
        yield test_client


@pytest.fixture
def no_cache(monkeypatch) -> None:
    config.save_settings({"cache_enabled": False})
