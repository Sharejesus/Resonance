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

    if len(sys.argv) > 1 and sys.argv[1] in ("--set-pin", "--remove-pin"):
        _pin_command(sys.argv[1])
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
    """Loopback unless the user turned on network access, which also requires a PIN."""
    if os.environ.get("RESONANCE_HOST"):
        return os.environ["RESONANCE_HOST"]
    from config import load_settings
    from services import auth_service

    if load_settings().get("network_access") and auth_service.pin_is_set():
        return "0.0.0.0"
    return "127.0.0.1"


def _pin_command(command: str) -> None:
    """Set or remove the PIN from a terminal (e.g. if it was forgotten)."""
    import getpass

    from config import save_settings
    from database import init_db, session_scope
    from services import auth_service

    init_db()
    if command == "--remove-pin":
        auth_service.clear_pin()
        save_settings({"network_access": False})
        print("PIN removed; network access turned off.")
    else:
        try:
            pin = getpass.getpass("New PIN (6-12 digits): ")
            repeat = getpass.getpass("Repeat it: ")
        except (EOFError, KeyboardInterrupt):
            sys.exit("No PIN entered. Run this in a terminal to type the PIN.")
        if pin != repeat:
            sys.exit("The PINs don't match.")
        try:
            auth_service.set_pin(pin)
        except ValueError as exc:
            sys.exit(str(exc))
        print("PIN set.")
    with session_scope() as session:
        auth_service.end_all_sessions(session)


if __name__ == "__main__":
    main()
