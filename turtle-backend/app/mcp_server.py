"""Turtle MCP server — tools so an agent can do daily review + planning.

Two transports:
- HTTP (Streamable), mounted into FastAPI at /mcp — per-request Bearer auth via
  `MCPAuthMiddleware` (multi-user, for the cloud). This is the production path.
- stdio (`python -m app.mcp_server`) — single user via TURTLE_API_TOKEN env, handy
  for a local agent.
"""
import contextvars
import os
from datetime import date
from typing import Optional

from mcp.server.fastmcp import FastMCP
from sqlmodel import Session, select

from app import models, services
from app.core.db import engine

mcp = FastMCP("Turtle", streamable_http_path="/")

# Set per-request by MCPAuthMiddleware (HTTP) or resolved from env (stdio).
current_user_id: contextvars.ContextVar[Optional[str]] = contextvars.ContextVar(
    "current_user_id", default=None
)


def resolve_token(token: str) -> Optional[str]:
    if not token:
        return None
    with Session(engine) as s:
        row = s.exec(select(models.ApiToken).where(models.ApiToken.token == token)).first()
        return row.user_id if row else None


def _uid() -> str:
    uid = current_user_id.get()
    if uid:
        return uid
    env_token = os.environ.get("TURTLE_API_TOKEN", "").strip()  # stdio fallback
    if env_token:
        uid = resolve_token(env_token)
        if uid:
            return uid
    raise ValueError("Unauthorized: missing or invalid API token.")


class MCPAuthMiddleware:
    """Pure-ASGI middleware: resolve the Bearer token → user_id per request."""

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope.get("type") != "http":
            await self.app(scope, receive, send)
            return
        headers = dict(scope.get("headers") or [])
        auth = headers.get(b"authorization", b"").decode()
        token = auth.split(" ", 1)[1].strip() if auth.lower().startswith("bearer ") else ""
        reset = current_user_id.set(resolve_token(token) if token else None)
        try:
            await self.app(scope, receive, send)
        finally:
            current_user_id.reset(reset)


@mcp.tool()
def get_day(day: str) -> dict:
    """Return a day's top-level tasks and focus sessions. `day` is YYYY-MM-DD.

    Each task includes a nested `subtasks` list. `carried_over` holds unfinished
    top-level tasks planned before `day`, matching the Mac client's 继续中 bucket
    so an agent can still find a parent that rolled forward.
    """
    d = date.fromisoformat(day)
    uid = _uid()
    with Session(engine) as s:
        return {
            "date": day,
            "tasks": [
                services.public_task_tree(s, uid, t) for t in services.get_day_tasks(s, uid, d)
            ],
            "carried_over": [
                services.public_task_tree(s, uid, t)
                for t in services.get_carried_over_tasks(s, uid, d)
            ],
            "focus_sessions": [services.public(x) for x in services.get_day_sessions(s, uid, d)],
        }


@mcp.tool()
def get_week_focus(week_start: str) -> dict:
    """This week's focus note (intention + reflection). `week_start` is YYYY-MM-DD."""
    ws = date.fromisoformat(week_start)
    uid = _uid()
    with Session(engine) as s:
        note = services.get_week_note(s, uid, ws)
        return services.public(note) if note else {}


@mcp.tool()
def list_goals() -> list:
    """List the user's goals (north stars / work threads)."""
    uid = _uid()
    with Session(engine) as s:
        return [services.public(g) for g in services.list_goals(s, uid, active_only=False)]


@mcp.tool()
def list_hypotheses(goal_id: str = "") -> list:
    """List business hypotheses, optionally limited to one goal."""
    uid = _uid()
    with Session(engine) as s:
        rows = services.list_hypotheses(s, uid, goal_id or None)
        return [services.public(row) for row in rows]


@mcp.tool()
def upsert_hypothesis(
    title: str,
    goal_id: str = "",
    bottleneck: str = "",
    rationale: str = "",
    success_criteria: str = "",
    status: str = "pending",
    is_current_focus: bool = False,
    order: int = 0,
    hypothesis_id: str = "",
) -> dict:
    """Create or update a falsifiable business hypothesis."""
    data = {
        "title": title,
        "bottleneck": bottleneck,
        "rationale": rationale,
        "success_criteria": success_criteria,
        "status": status,
        "is_current_focus": is_current_focus,
        "order": order,
    }
    if goal_id:
        data["goal_id"] = goal_id
    if hypothesis_id:
        data["id"] = hypothesis_id
    uid = _uid()
    with Session(engine) as s:
        return services.public(services.upsert_hypothesis(s, uid, data))


@mcp.tool()
def list_projects(hypothesis_id: str = "") -> list:
    """List validation projects, optionally limited to one hypothesis."""
    uid = _uid()
    with Session(engine) as s:
        rows = services.list_validation_projects(s, uid, hypothesis_id or None)
        return [services.public(row) for row in rows]


@mcp.tool()
def upsert_project(
    title: str,
    hypothesis_id: str = "",
    question: str = "",
    success_criteria: str = "",
    status: str = "preparing",
    start_date: str = "",
    decision_date: str = "",
    order: int = 0,
    project_id: str = "",
) -> dict:
    """Create or update a bounded project that tests a hypothesis."""
    data = {
        "title": title,
        "question": question,
        "success_criteria": success_criteria,
        "status": status,
        "order": order,
    }
    if hypothesis_id:
        data["hypothesis_id"] = hypothesis_id
    if start_date:
        data["start_date"] = start_date
    if decision_date:
        data["decision_date"] = decision_date
    if project_id:
        data["id"] = project_id
    uid = _uid()
    with Session(engine) as s:
        return services.public(services.upsert_validation_project(s, uid, data))


@mcp.tool()
def list_project_updates(project_id: str) -> list:
    """List the feedback history for a validation project, oldest first."""
    uid = _uid()
    with Session(engine) as s:
        rows = services.list_project_updates(s, uid, project_id)
        return [services.public(row) for row in rows]


@mcp.tool()
def record_project_update(
    project_id: str,
    observation: str,
    conclusion: str = "",
    next_move: str = "",
    update_id: str = "",
) -> dict:
    """Record one fact → interpretation → next-move feedback entry."""
    data = {
        "project_id": project_id,
        "observation": observation,
        "conclusion": conclusion,
        "next_move": next_move,
    }
    if update_id:
        data["id"] = update_id
    uid = _uid()
    with Session(engine) as s:
        return services.public(services.upsert_project_update(s, uid, data))


@mcp.tool()
def get_recent_events(limit: int = 20) -> list:
    """Recent activity events (append-only signal), newest first."""
    uid = _uid()
    with Session(engine) as s:
        return [services.public(e) for e in services.get_recent_events(s, uid, limit)]


@mcp.tool()
def get_recent_tasks(limit: int = 20) -> list:
    """Most recently created active tasks, independent of planned date.

    Includes both top-level tasks and subtasks. Use `parent_id` to see nesting.
    """
    uid = _uid()
    with Session(engine) as s:
        return [services.public(t) for t in services.get_recent_tasks(s, uid, limit)]


_DETACH_PARENT_VALUES = {"null", "none", "nil"}


@mcp.tool()
def upsert_task(
    title: str,
    deliverable: str = "",
    planned_date: str = "",
    time_slot: str = "anytime",
    estimated_minutes: int = 0,
    goal_id: str = "",
    task_id: str = "",
    project_id: str = "",
    parent_id: str = "",
) -> dict:
    """Create or update a task (for planning). Pass task_id to update. planned_date is YYYY-MM-DD.

    Pass parent_id to create a subtask or reparent an existing top-level task.
    Omit parent_id (or leave it empty) to keep the current parent on update.
    Pass parent_id="null" to detach a subtask back to a top-level task.
    Turtle supports one level of subtasks: the parent must itself be top-level.
    """
    data = {
        "title": title,
        "deliverable": deliverable,
        "time_slot": time_slot,
        "estimated_minutes": estimated_minutes,
    }
    if planned_date:
        data["planned_date"] = planned_date
    if goal_id:
        data["goal_id"] = goal_id
    if task_id:
        data["id"] = task_id
    if project_id:
        data["project_id"] = project_id
    parent_id = (parent_id or "").strip()
    if parent_id:
        data["parent_id"] = None if parent_id.lower() in _DETACH_PARENT_VALUES else parent_id
    uid = _uid()
    with Session(engine) as s:
        task = services.upsert_task(s, uid, data)
        if task.parent_id:
            return services.public(task)
        return services.public_task_tree(s, uid, task)


@mcp.tool()
def upsert_daily_review(day: str, reflection: str = "", energy: int = 0) -> dict:
    """Create or update the daily review — the agent can draft the reflection.
    `day` is YYYY-MM-DD; energy is 0-5 (0 = unset)."""
    d = date.fromisoformat(day)
    uid = _uid()
    with Session(engine) as s:
        review = services.upsert_daily_review(s, uid, d, reflection or None, energy or None)
        return services.public(review)


if __name__ == "__main__":
    from app.core.db import init_db

    init_db()
    mcp.run()  # stdio
