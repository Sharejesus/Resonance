"""Entry point for the packaged (PyInstaller) backend binary."""

from __future__ import annotations

import os
import sys


def main() -> None:
    # A frozen binary has no `python -m yt_dlp`; the backend re-invokes this same
    # executable with this flag to run yt-dlp as a subprocess (see yt_dlp_service).
    if len(sys.argv) > 1 and sys.argv[1] == "--run-yt-dlp":
        import yt_dlp

        sys.argv = ["yt-dlp", *sys.argv[2:]]
        yt_dlp.main()
        return

    import uvicorn

    from main import app

    uvicorn.run(
        app,
        host=_listen_host(),
        port=int(os.environ.get("RESONANCE_PORT", "8090")),
        log_level="info",
        # The API is plain HTTP; skipping websocket support avoids importing an unused library.
        ws="none",
    )


def _listen_host() -> str:
    """Loopback unless the user turned on network access."""
    if os.environ.get("RESONANCE_HOST"):
        return os.environ["RESONANCE_HOST"]
    from config import load_settings

    if load_settings().get("network_access"):
        return "0.0.0.0"
    return "127.0.0.1"


if __name__ == "__main__":
    main()
