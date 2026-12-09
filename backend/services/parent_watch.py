"""Exit the packaged backend when the app that launched it is gone (crash, kill, force-quit)."""

from __future__ import annotations

import asyncio
import logging
import os
import sys

log = logging.getLogger("resonance.parent")


def process_alive(pid: int) -> bool:
    if sys.platform == "win32":
        # os.kill(pid, 0) would *terminate* the process on Windows; query it instead.
        import ctypes

        kernel32 = ctypes.windll.kernel32  # type: ignore[attr-defined]
        handle = kernel32.OpenProcess(0x1000, False, pid)  # PROCESS_QUERY_LIMITED_INFORMATION
        if not handle:
            return False
        code = ctypes.c_ulong()
        kernel32.GetExitCodeProcess(handle, ctypes.byref(code))
        kernel32.CloseHandle(handle)
        return code.value == 259  # STILL_ACTIVE
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


async def watch_parent(interval: float = 2.0) -> None:
    raw = os.environ.get("RESONANCE_PARENT_PID", "")
    if not raw.isdigit():
        return
    pid = int(raw)
    while True:
        await asyncio.sleep(interval)
        if not process_alive(pid):
            log.info("app (pid %d) exited; shutting down backend", pid)
            os._exit(0)
