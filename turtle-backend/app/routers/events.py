from fastapi import APIRouter, Depends
from sqlmodel import Session

from .. import models, services
from ..core.db import get_session
from ..deps import get_current_user

router = APIRouter(prefix="/events", tags=["events"])


@router.get("")
def list_events(
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    return [services.public(event) for event in services.get_recent_events(session, user.id, 10_000)]


@router.post("")
def create_or_update(
    body: dict,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    return services.public(services.upsert_event(session, user.id, body))
