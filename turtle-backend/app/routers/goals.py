from fastapi import APIRouter, Depends, HTTPException
from sqlmodel import Session, select

from .. import models, services
from ..core.db import get_session
from ..deps import get_current_user

router = APIRouter(prefix="/goals", tags=["goals"])


@router.get("")
def list_all(
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    return [services.public(g) for g in services.list_goals(session, user.id, active_only=False)]


@router.post("")
def create_goal(
    body: dict,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    return services.public(services.upsert_goal(session, user.id, body))


@router.patch("/{goal_id}")
def update_goal(
    goal_id: str,
    body: dict,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    return services.public(services.upsert_goal(session, user.id, {**body, "id": goal_id}))


@router.delete("/{goal_id}")
def delete_goal(
    goal_id: str,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    goals = services.get_goal_variants(session, user.id, goal_id)
    if not goals:
        raise HTTPException(404, "Not found")
    for goal in goals:
        tasks = session.exec(
            select(models.Task).where(
                models.Task.user_id == user.id,
                models.Task.goal_id == goal.id,
            )
        ).all()
        for task in tasks:
            task.goal_id = None
            session.add(task)
        services.delete_goal_hypotheses(session, user.id, goal.id)
        session.delete(goal)
    session.commit()
    return {"ok": True}
