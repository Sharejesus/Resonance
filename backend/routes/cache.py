"""Private play cache (replaces the spec's catbox.py; see services/cache_service.py for why)."""

from __future__ import annotations

from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from database import get_session
from services.cache_service import clear_cache

router = APIRouter(prefix="/cache", tags=["cache"])


@router.delete("")
def clear(session: Session = Depends(get_session)) -> dict[str, int]:
    return {"removed": clear_cache(session)}
