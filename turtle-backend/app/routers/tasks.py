from datetime import date
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlmodel import Session, select

from .. import models, services
from ..core.db import get_session
from ..deps import get_current_user

router = APIRouter(prefix="/tasks", tags=["tasks"])


@router.get("")
def list_tasks(
    date_: Optional[str] = Query(None, alias="date"),
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    if date_:
        return [services.public(t) for t in services.get_day_tasks(session, user.id, date.fromisoformat(date_))]
    stmt = select(models.Task).where(
        models.Task.user_id == user.id,
        models.Task.is_abandoned == False,  # noqa: E712
    )
    return [services.public(t) for t in session.exec(stmt).all()]


@router.post("")
def create_or_update(
    body: dict,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    try:
        task = services.upsert_task(session, user.id, body)
    except ValueError as error:
        raise HTTPException(400, str(error)) from error
    return services.public(task)


@router.patch("/{task_id}")
def update_task(
    task_id: str,
    body: dict,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    try:
        task = services.upsert_task(session, user.id, {**body, "id": task_id})
    except ValueError as error:
        raise HTTPException(400, str(error)) from error
    return services.public(task)


@router.delete("/{task_id}")
def delete_task(
    task_id: str,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    tasks = services.get_task_variants(session, user.id, task_id)
    if not tasks:
        raise HTTPException(404, "Not found")
    for task in tasks:
        _delete_task_tree(session, user.id, task)
    session.commit()
    return {"ok": True}


def _delete_task_tree(session: Session, user_id: str, task: models.Task) -> None:
    children = session.exec(
        select(models.Task).where(
            models.Task.user_id == user_id,
            models.Task.parent_id == task.id,
        )
    ).all()
    for child in children:
        _delete_task_tree(session, user_id, child)
    focus_sessions = session.exec(
        select(models.FocusSession).where(
            models.FocusSession.user_id == user_id,
            models.FocusSession.task_id == task.id,
        )
    ).all()
    for focus in focus_sessions:
        focus.task_id = None
        session.add(focus)
    session.delete(task)
