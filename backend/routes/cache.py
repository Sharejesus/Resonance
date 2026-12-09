"""Private play cache (local files; encrypted catbox backups live in services/catbox_service.py)."""

from __future__ import annotations

from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from database import get_session
from services.cache_service import clear_cache

router = APIRouter(prefix="/cache", tags=["cache"])


@router.delete("")
def clear(session: Session = Depends(get_session)) -> dict[str, int]:
    return {"removed": clear_cache(session)}
