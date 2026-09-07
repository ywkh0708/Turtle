from datetime import date
from typing import Optional

from fastapi import APIRouter, Depends, Query
from sqlmodel import Session, select

from .. import models, services
from ..core.db import get_session
from ..deps import get_current_user

router = APIRouter(prefix="/reviews", tags=["reviews"])


@router.get("/daily")
def get_daily(
    date_: Optional[str] = Query(default=None, alias="date"),
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    if not date_:
        rows = session.exec(
            select(models.DailyReview)
            .where(models.DailyReview.user_id == user.id)
            .order_by(models.DailyReview.date)
        ).all()
        return [services.public(row) for row in rows]
    day = date.fromisoformat(date_)
    stmt = select(models.DailyReview).where(
        models.DailyReview.user_id == user.id,
        models.DailyReview.date == day,
    )
    review = session.exec(stmt).first()
    return services.public(review) if review else None


@router.put("/daily")
def put_daily(
    body: dict,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    day = date.fromisoformat(body["date"])
    review = services.upsert_daily_review(
        session, user.id, day, body.get("reflection"), body.get("energy"), body.get("mood")
    )
    return services.public(review)


@router.get("/week")
def get_week(
    week_start: Optional[str] = Query(default=None, alias="week_start"),
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    if not week_start:
        rows = session.exec(
            select(models.WeekNote)
            .where(models.WeekNote.user_id == user.id)
            .order_by(models.WeekNote.week_start)
        ).all()
        return [services.public(row) for row in rows]
    note = services.get_week_note(session, user.id, date.fromisoformat(week_start))
    return services.public(note) if note else None


@router.put("/week")
def put_week(
    body: dict,
    user: models.User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    week_start = date.fromisoformat(body["week_start"])
    note = services.get_week_note(session, user.id, week_start)
    if note is None:
        note = models.WeekNote(user_id=user.id, week_start=week_start)
    if "intention" in body:
        note.intention = body["intention"]
    if "reflection" in body:
        note.reflection = body["reflection"]
    if "focus_goal_ids" in body:
        note.focus_goal_ids = body["focus_goal_ids"]
    session.add(note)
    session.commit()
    session.refresh(note)
    return services.public(note)
