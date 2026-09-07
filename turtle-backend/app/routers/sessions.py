from datetime import date
from typing import Optional

from fastapi import APIRouter, Depends, Query
from sqlmodel import Session, select

from .. import models, services
from ..core.db import get_session
from ..deps import get_current_user

router = APIRouter(prefix="/sessions", tags=["sessions"])


@router.get("")
def list_sessions(
    date_: Optional[str] = Query(None, alias="date"),
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    if date_:
        rows = services.get_day_sessions(session, user.id, date.fromisoformat(date_))
    else:
        rows = session.exec(
            select(models.FocusSession)
            .where(models.FocusSession.user_id == user.id)
            .order_by(models.FocusSession.started_at)
        ).all()
    return [services.public(s) for s in rows]


@router.post("")
def create_session(
    body: dict,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    return services.public(services.upsert_focus_session(session, user.id, body))


@router.patch("/{session_id}")
def update_session(
    session_id: str,
    body: dict,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    return services.public(services.upsert_focus_session(session, user.id, {**body, "id": session_id}))
