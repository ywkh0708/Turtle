from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlmodel import Session

from .. import models, services
from ..core.db import get_session
from ..deps import get_current_user

router = APIRouter(prefix="/hypotheses", tags=["hypotheses"])


@router.get("")
def list_all(
    goal_id: Optional[str] = Query(default=None),
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    return [
        services.public(hypothesis)
        for hypothesis in services.list_hypotheses(session, user.id, goal_id)
    ]


@router.get("/{hypothesis_id}")
def get_one(
    hypothesis_id: str,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    hypothesis = services.get_hypothesis(session, user.id, hypothesis_id)
    if hypothesis is None:
        raise HTTPException(404, "Not found")
    return services.public(hypothesis)


@router.post("")
def create_or_update(
    body: dict,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    try:
        hypothesis = services.upsert_hypothesis(session, user.id, body)
    except ValueError as error:
        raise HTTPException(400, str(error)) from error
    return services.public(hypothesis)


@router.patch("/{hypothesis_id}")
def update(
    hypothesis_id: str,
    body: dict,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    try:
        hypothesis = services.upsert_hypothesis(
            session,
            user.id,
            {**body, "id": hypothesis_id},
        )
    except ValueError as error:
        raise HTTPException(400, str(error)) from error
    return services.public(hypothesis)


@router.delete("/{hypothesis_id}")
def delete(
    hypothesis_id: str,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    if not services.delete_hypothesis(session, user.id, hypothesis_id):
        raise HTTPException(404, "Not found")
    return {"ok": True}
