from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlmodel import Session

from .. import models, services
from ..core.db import get_session
from ..deps import get_current_user

router = APIRouter(prefix="/project-updates", tags=["project updates"])


@router.get("")
def list_all(
    project_id: Optional[str] = Query(default=None),
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    return [
        services.public(update)
        for update in services.list_project_updates(session, user.id, project_id)
    ]


@router.get("/{update_id}")
def get_one(
    update_id: str,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    update = services.get_project_update(session, user.id, update_id)
    if update is None:
        raise HTTPException(404, "Not found")
    return services.public(update)


@router.post("")
def create_or_update(
    body: dict,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    try:
        update = services.upsert_project_update(session, user.id, body)
    except ValueError as error:
        raise HTTPException(400, str(error)) from error
    return services.public(update)


@router.patch("/{update_id}")
def update(
    update_id: str,
    body: dict,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    try:
        update = services.upsert_project_update(
            session,
            user.id,
            {**body, "id": update_id},
        )
    except ValueError as error:
        raise HTTPException(400, str(error)) from error
    return services.public(update)


@router.delete("/{update_id}")
def delete(
    update_id: str,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    if not services.delete_project_update(session, user.id, update_id):
        raise HTTPException(404, "Not found")
    return {"ok": True}
