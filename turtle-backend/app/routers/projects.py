from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlmodel import Session

from .. import models, services
from ..core.db import get_session
from ..deps import get_current_user

router = APIRouter(prefix="/projects", tags=["projects"])


@router.get("")
def list_all(
    hypothesis_id: Optional[str] = Query(default=None),
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    return [
        services.public(project)
        for project in services.list_validation_projects(session, user.id, hypothesis_id)
    ]


@router.get("/{project_id}")
def get_one(
    project_id: str,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    project = services.get_validation_project(session, user.id, project_id)
    if project is None:
        raise HTTPException(404, "Not found")
    return services.public(project)


@router.post("")
def create_or_update(
    body: dict,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    try:
        project = services.upsert_validation_project(session, user.id, body)
    except ValueError as error:
        raise HTTPException(400, str(error)) from error
    return services.public(project)


@router.patch("/{project_id}")
def update(
    project_id: str,
    body: dict,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    try:
        project = services.upsert_validation_project(
            session,
            user.id,
            {**body, "id": project_id},
        )
    except ValueError as error:
        raise HTTPException(400, str(error)) from error
    return services.public(project)


@router.delete("/{project_id}")
def delete(
    project_id: str,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    if not services.delete_validation_project(session, user.id, project_id):
        raise HTTPException(404, "Not found")
    return {"ok": True}
