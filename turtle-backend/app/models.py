import datetime as dt
from typing import List, Optional
from uuid import uuid4

from sqlalchemy import Column, JSON
from sqlmodel import Field, SQLModel


def _new_id() -> str:
    return uuid4().hex


class User(SQLModel, table=True):
    id: str = Field(default_factory=_new_id, primary_key=True)
    email: str = Field(index=True, unique=True)
    password_hash: str
    created_at: dt.datetime = Field(default_factory=dt.datetime.utcnow)


class ApiToken(SQLModel, table=True):
    id: str = Field(default_factory=_new_id, primary_key=True)
    user_id: str = Field(index=True, foreign_key="user.id")
    token: str = Field(index=True, unique=True)
    name: str = ""
    created_at: dt.datetime = Field(default_factory=dt.datetime.utcnow)


class Goal(SQLModel, table=True):
    id: str = Field(default_factory=_new_id, primary_key=True)
    user_id: str = Field(index=True, foreign_key="user.id")
    title: str = ""
    detail: str = ""
    status: str = "active"       # active / archived / done
    color_tag: str = "turtle"
    horizon: str = "longTerm"    # longTerm / quarter / month
    target_date: Optional[dt.date] = None
    order: int = 0
    created_at: dt.datetime = Field(default_factory=dt.datetime.utcnow)


class Hypothesis(SQLModel, table=True):
    id: str = Field(default_factory=_new_id, primary_key=True)
    user_id: str = Field(index=True, foreign_key="user.id")
    title: str = ""
    bottleneck: str = ""
    rationale: str = ""
    success_criteria: str = ""
    status: str = "pending"
    is_current_focus: bool = False
    goal_id: Optional[str] = Field(default=None, index=True, foreign_key="goal.id")
    order: int = 0
    created_at: dt.datetime = Field(default_factory=dt.datetime.utcnow)


class ValidationProject(SQLModel, table=True):
    id: str = Field(default_factory=_new_id, primary_key=True)
    user_id: str = Field(index=True, foreign_key="user.id")
    title: str = ""
    question: str = ""
    success_criteria: str = ""
    status: str = "preparing"
    start_date: dt.date = Field(default_factory=dt.date.today)
    decision_date: Optional[dt.date] = None
    hypothesis_id: Optional[str] = Field(
        default=None,
        index=True,
        foreign_key="hypothesis.id",
    )
    order: int = 0
    created_at: dt.datetime = Field(default_factory=dt.datetime.utcnow)


class ProjectUpdate(SQLModel, table=True):
    id: str = Field(default_factory=_new_id, primary_key=True)
    user_id: str = Field(index=True, foreign_key="user.id")
    observation: str = ""
    conclusion: str = ""
    next_move: str = ""
    created_at: dt.datetime = Field(default_factory=dt.datetime.utcnow)
    project_id: Optional[str] = Field(
        default=None,
        index=True,
        foreign_key="validationproject.id",
    )


class Task(SQLModel, table=True):
    id: str = Field(default_factory=_new_id, primary_key=True)
    user_id: str = Field(index=True, foreign_key="user.id")
    title: str = ""
    note: str = ""
    deliverable: str = ""
    is_done: bool = False
    completed_at: Optional[dt.datetime] = None
    is_abandoned: bool = False
    abandoned_at: Optional[dt.datetime] = None
    is_parked: bool = False
    parked_at: Optional[dt.datetime] = None
    resume_note: str = ""
    planned_date: Optional[dt.date] = Field(default=None, index=True)
    time_slot: str = "anytime"   # anytime / morning / afternoon / evening
    priority: int = 1
    estimated_minutes: int = 0
    order: int = 0
    parent_id: Optional[str] = Field(default=None, foreign_key="task.id")
    goal_id: Optional[str] = Field(default=None, foreign_key="goal.id")
    project_id: Optional[str] = Field(
        default=None,
        index=True,
        foreign_key="validationproject.id",
    )
    created_at: dt.datetime = Field(default_factory=dt.datetime.utcnow)


class FocusSession(SQLModel, table=True):
    id: str = Field(default_factory=_new_id, primary_key=True)
    user_id: str = Field(index=True, foreign_key="user.id")
    task_id: Optional[str] = Field(default=None, foreign_key="task.id")
    started_at: dt.datetime = Field(index=True)
    ended_at: Optional[dt.datetime] = None
    planned_ends_at: Optional[dt.datetime] = None
    kind: str = "focus"          # focus / shortBreak / longBreak
    source: str = "pomodoro"     # pomodoro / freeTimer
    was_completed: bool = False


class DailyReview(SQLModel, table=True):
    id: str = Field(default_factory=_new_id, primary_key=True)
    user_id: str = Field(index=True, foreign_key="user.id")
    date: dt.date = Field(index=True)
    reflection: str = ""
    energy: int = 0
    mood: int = 0
    created_at: dt.datetime = Field(default_factory=dt.datetime.utcnow)


class WeekNote(SQLModel, table=True):
    id: str = Field(default_factory=_new_id, primary_key=True)
    user_id: str = Field(index=True, foreign_key="user.id")
    week_start: dt.date = Field(index=True)
    intention: str = ""
    reflection: str = ""
    focus_goal_ids: List[str] = Field(default_factory=list, sa_column=Column(JSON))
    created_at: dt.datetime = Field(default_factory=dt.datetime.utcnow)


class AppEvent(SQLModel, table=True):
    id: str = Field(default_factory=_new_id, primary_key=True)
    user_id: str = Field(index=True, foreign_key="user.id")
    timestamp: dt.datetime = Field(default_factory=dt.datetime.utcnow, index=True)
    type: str = "other"
    payload: str = ""
    task_id: Optional[str] = None
    goal_id: Optional[str] = None
