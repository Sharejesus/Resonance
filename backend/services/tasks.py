"""Deduplicated fire-and-forget background tasks keyed by name."""

from __future__ import annotations

import asyncio
import logging
from collections.abc import Coroutine
from typing import Any

log = logging.getLogger("resonance.tasks")

_running: dict[str, asyncio.Task[Any]] = {}


def spawn(key: str, coro: Coroutine[Any, Any, Any]) -> bool:
    """Start `coro` unless a task with `key` is still running. Returns True if started."""
    existing = _running.get(key)
    if existing is not None and not existing.done():
        coro.close()
        return False
    task = asyncio.get_running_loop().create_task(coro, name=key)
    _running[key] = task

    def _done(t: asyncio.Task[Any]) -> None:
        if _running.get(key) is t:
            _running.pop(key, None)
        if not t.cancelled() and t.exception() is not None:
            log.error("background task %s crashed", key, exc_info=t.exception())

    task.add_done_callback(_done)
    return True


def is_running(key: str) -> bool:
    task = _running.get(key)
    return task is not None and not task.done()


async def wait_all() -> None:
    if _running:
        await asyncio.gather(*list(_running.values()), return_exceptions=True)
