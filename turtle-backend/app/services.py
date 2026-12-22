from datetime import date, datetime, time, timezone
from zoneinfo import ZoneInfo
from typing import List, Optional, Tuple
from uuid import UUID

from sqlmodel import Session, select

from . import models


def _id_variants(value: str) -> List[str]:
    """Accept both legacy compact UUIDs and standard hyphenated UUIDs."""
    raw = str(value)
    variants = [raw]
    try:
        parsed = UUID(raw)
    except (ValueError, AttributeError, TypeError):
        return variants
    variants.extend([parsed.hex, str(parsed), parsed.hex.upper(), str(parsed).upper()])
    return list(dict.fromkeys(variants))


def _get_by_flexible_id(session: Session, model, object_id: str):
    for candidate in _id_variants(object_id):
        found = session.get(model, candidate)
        if found is not None:
            return found
    return None


def _get_owned_by_flexible_id(session: Session, model, object_id: str, user_id: str):
    found = _get_by_flexible_id(session, model, object_id)
    return found if found and found.user_id == user_id else None


def _all_owned_by_flexible_id(session: Session, model, object_id: str, user_id: str) -> list:
    """Every row that means this id.

    Older clients and the server itself minted ids in different shapes, so the
    same record can exist twice. Deletes have to remove all of them or the
    leftover row syncs the record straight back to the client.
    """
    rows = []
    seen = set()
    for candidate in _id_variants(object_id):
        row = session.get(model, candidate)
        if row is None or row.user_id != user_id or row.id in seen:
            continue
        seen.add(row.id)
        rows.append(row)
    return rows


def public(obj) -> dict:
    """JSON-serializable dict (dates/datetimes → ISO strings)."""
    return obj.model_dump(mode="json")


def _day_bounds(day: date) -> Tuple[datetime, datetime]:
    local_tz = ZoneInfo("Asia/Shanghai")
    start = datetime.combine(day, time.min, tzinfo=local_tz).astimezone(timezone.utc).replace(tzinfo=None)
    end = datetime.combine(day, time.max, tzinfo=local_tz).astimezone(timezone.utc).replace(tzinfo=None)
    return start, end


def _utc_naive(value):
    if not isinstance(value, str):
        return value
    parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if parsed.tzinfo is not None:
        parsed = parsed.astimezone(timezone.utc).replace(tzinfo=None)
    return parsed


def _ids_match(left: Optional[str], right: Optional[str]) -> bool:
    if not left or not right:
        return False
    return left in _id_variants(right) or right in _id_variants(left)


def get_day_tasks(session: Session, user_id: str, day: date) -> List[models.Task]:
    stmt = (
        select(models.Task)
        .where(
            models.Task.user_id == user_id,
            models.Task.parent_id == None,  # noqa: E711
            models.Task.is_abandoned == False,  # noqa: E712
            models.Task.planned_date == day,
        )
        .order_by(models.Task.order)
    )
    return list(session.exec(stmt).all())


def get_carried_over_tasks(session: Session, user_id: str, day: date) -> List[models.Task]:
    """Unfinished top-level tasks planned before `day`.

    The Mac client shows these in a "继续中" bucket without rewriting
    `planned_date`, so a day query that only matches `planned_date == day`
    would hide parents an agent still needs in order to add subtasks.
    """
    stmt = (
        select(models.Task)
        .where(
            models.Task.user_id == user_id,
            models.Task.parent_id == None,  # noqa: E711
            models.Task.is_abandoned == False,  # noqa: E712
            models.Task.is_done == False,  # noqa: E712
            models.Task.is_parked == False,  # noqa: E712
            models.Task.planned_date != None,  # noqa: E711
            models.Task.planned_date < day,
        )
        .order_by(models.Task.planned_date, models.Task.order)
    )
    return list(session.exec(stmt).all())


def get_task_subtasks(session: Session, user_id: str, parent: models.Task) -> List[models.Task]:
    stmt = (
        select(models.Task)
        .where(
            models.Task.user_id == user_id,
            models.Task.parent_id.in_(_id_variants(parent.id)),
            models.Task.is_abandoned == False,  # noqa: E712
        )
        .order_by(models.Task.order, models.Task.created_at)
    )
    return list(session.exec(stmt).all())


def public_task_tree(session: Session, user_id: str, task: models.Task) -> dict:
    payload = public(task)
    payload["subtasks"] = [public(child) for child in get_task_subtasks(session, user_id, task)]
    return payload


def get_day_sessions(session: Session, user_id: str, day: date) -> List[models.FocusSession]:
    start, end = _day_bounds(day)
    stmt = select(models.FocusSession).where(
        models.FocusSession.user_id == user_id,
        models.FocusSession.kind == "focus",
        models.FocusSession.started_at >= start,
        models.FocusSession.started_at <= end,
    )
    rows = list(session.exec(stmt).all())
    return [row for row in rows if _session_is_credible(row)]


def _session_is_credible(session: models.FocusSession) -> bool:
    if session.ended_at is None:
        return True
    duration = (session.ended_at - session.started_at).total_seconds()
    return 0 <= duration <= 12 * 60 * 60


def list_goals(session: Session, user_id: str, active_only: bool = True) -> List[models.Goal]:
    stmt = select(models.Goal).where(models.Goal.user_id == user_id)
    if active_only:
        stmt = stmt.where(models.Goal.status == "active")
    return list(session.exec(stmt.order_by(models.Goal.order)).all())


def get_task(session: Session, user_id: str, task_id: str) -> Optional[models.Task]:
    return _get_owned_by_flexible_id(session, models.Task, task_id, user_id)


def get_task_variants(session: Session, user_id: str, task_id: str) -> List[models.Task]:
    return _all_owned_by_flexible_id(session, models.Task, task_id, user_id)


def get_goal(session: Session, user_id: str, goal_id: str) -> Optional[models.Goal]:
    return _get_owned_by_flexible_id(session, models.Goal, goal_id, user_id)


def get_goal_variants(session: Session, user_id: str, goal_id: str) -> List[models.Goal]:
    return _all_owned_by_flexible_id(session, models.Goal, goal_id, user_id)


def list_hypotheses(
    session: Session,
    user_id: str,
    goal_id: Optional[str] = None,
) -> List[models.Hypothesis]:
    stmt = select(models.Hypothesis).where(models.Hypothesis.user_id == user_id)
    if goal_id is not None:
        stmt = stmt.where(models.Hypothesis.goal_id == goal_id)
    stmt = stmt.order_by(models.Hypothesis.order, models.Hypothesis.created_at)
    return list(session.exec(stmt).all())


def get_hypothesis(
    session: Session,
    user_id: str,
    hypothesis_id: str,
) -> Optional[models.Hypothesis]:
    return _get_owned_by_flexible_id(
        session, models.Hypothesis, hypothesis_id, user_id
    )


def list_validation_projects(
    session: Session,
    user_id: str,
    hypothesis_id: Optional[str] = None,
) -> List[models.ValidationProject]:
    stmt = select(models.ValidationProject).where(models.ValidationProject.user_id == user_id)
    if hypothesis_id is not None:
        stmt = stmt.where(models.ValidationProject.hypothesis_id == hypothesis_id)
    stmt = stmt.order_by(models.ValidationProject.order, models.ValidationProject.created_at)
    return list(session.exec(stmt).all())


def get_validation_project(
    session: Session,
    user_id: str,
    project_id: str,
) -> Optional[models.ValidationProject]:
    return _get_owned_by_flexible_id(
        session, models.ValidationProject, project_id, user_id
    )


def list_project_updates(
    session: Session,
    user_id: str,
    project_id: Optional[str] = None,
) -> List[models.ProjectUpdate]:
    stmt = select(models.ProjectUpdate).where(models.ProjectUpdate.user_id == user_id)
    if project_id is not None:
        stmt = stmt.where(models.ProjectUpdate.project_id == project_id)
    stmt = stmt.order_by(models.ProjectUpdate.created_at, models.ProjectUpdate.id)
    return list(session.exec(stmt).all())


def get_project_update(
    session: Session,
    user_id: str,
    update_id: str,
) -> Optional[models.ProjectUpdate]:
    return _get_owned_by_flexible_id(session, models.ProjectUpdate, update_id, user_id)


def get_week_note(session: Session, user_id: str, week_start: date) -> Optional[models.WeekNote]:
    stmt = select(models.WeekNote).where(
        models.WeekNote.user_id == user_id,
        models.WeekNote.week_start == week_start,
    )
    return session.exec(stmt).first()


def get_recent_events(session: Session, user_id: str, limit: int = 20) -> List[models.AppEvent]:
    stmt = (
        select(models.AppEvent)
        .where(models.AppEvent.user_id == user_id)
        .order_by(models.AppEvent.timestamp.desc())
        .limit(limit)
    )
    return list(session.exec(stmt).all())


def get_recent_tasks(session: Session, user_id: str, limit: int = 20) -> List[models.Task]:
    stmt = (
        select(models.Task)
        .where(
            models.Task.user_id == user_id,
            models.Task.is_abandoned == False,  # noqa: E712
        )
        .order_by(models.Task.created_at.desc())
        .limit(max(1, min(limit, 100)))
    )
    return list(session.exec(stmt).all())


def _parent_chain_contains(
    session: Session, user_id: str, start: models.Task, task_id: str
) -> bool:
    seen = set()
    current: Optional[models.Task] = start
    while current is not None:
        if _ids_match(current.id, task_id) or current.id in seen:
            return True
        seen.add(current.id)
        if not current.parent_id:
            return False
        current = get_task(session, user_id, current.parent_id)
    return False


def _resolve_parent_task(
    session: Session, user_id: str, parent_id: str, task: models.Task
) -> models.Task:
    parent = get_task(session, user_id, parent_id)
    if parent is None or parent.is_abandoned:
        raise ValueError("Parent task not found")
    if _ids_match(parent.id, task.id):
        raise ValueError("A task cannot be its own parent")
    if parent.parent_id:
        raise ValueError("Parent must be a top-level task")
    if _parent_chain_contains(session, user_id, parent, task.id):
        raise ValueError("Parent relationship would create a cycle")
    if get_task_subtasks(session, user_id, task):
        raise ValueError("A task with subtasks cannot become a subtask")
    return parent


def upsert_task(session: Session, user_id: str, data: dict) -> models.Task:
    task = None
    if data.get("id"):
        task = get_task(session, user_id, data["id"])
    creating = task is None
    if task is None:
        # Clients own UUIDs so a local record keeps the same identity after sync.
        task = models.Task(id=data["id"], user_id=user_id) if data.get("id") else models.Task(user_id=user_id)

    if "parent_id" in data:
        raw_parent_id = data.get("parent_id")
        if raw_parent_id:
            parent = _resolve_parent_task(session, user_id, raw_parent_id, task)
            data = {**data, "parent_id": parent.id}
            # New subtasks follow the Mac client: inherit the parent's day and
            # project/goal unless the caller set those fields explicitly.
            if creating:
                if data.get("planned_date") in (None, "") and parent.planned_date is not None:
                    data = {**data, "planned_date": parent.planned_date}
                if not data.get("project_id") and parent.project_id:
                    data = {**data, "project_id": parent.project_id}
                if not data.get("goal_id") and parent.goal_id:
                    data = {**data, "goal_id": parent.goal_id}
                if "order" not in data:
                    data = {**data, "order": len(get_task_subtasks(session, user_id, parent))}
        else:
            data = {**data, "parent_id": None}

    if data.get("project_id"):
        project = get_validation_project(session, user_id, data["project_id"])
        if project is None:
            raise ValueError("Project not found")
        data = {**data, "project_id": project.id}
        # Project-linked tasks still carry goal_id so old clients and existing
        # goal-level focus/review aggregation continue to work.
        if not data.get("goal_id") and project.hypothesis_id:
            hypothesis = get_hypothesis(session, user_id, project.hypothesis_id)
            if hypothesis:
                data = {**data, "goal_id": hypothesis.goal_id}

    if data.get("goal_id"):
        goal = _get_owned_by_flexible_id(
            session, models.Goal, data["goal_id"], user_id
        )
        if goal is None:
            raise ValueError("Goal not found")
        data = {**data, "goal_id": goal.id}

    allowed = {
        "title", "note", "deliverable", "is_done", "planned_date", "time_slot",
        "priority", "estimated_minutes", "order", "parent_id", "goal_id", "is_abandoned",
        "project_id", "completed_at", "abandoned_at", "is_parked", "parked_at",
        "resume_note", "created_at",
    }
    for key, value in data.items():
        if key not in allowed:
            continue
        if key == "planned_date" and isinstance(value, str):
            value = date.fromisoformat(value) if value else None
        if key in {"completed_at", "abandoned_at", "parked_at", "created_at"} and value:
            value = _utc_naive(value)
        setattr(task, key, value)

    session.add(task)
    session.commit()
    session.refresh(task)
    return task


def upsert_hypothesis(session: Session, user_id: str, data: dict) -> models.Hypothesis:
    hypothesis = (
        _get_by_flexible_id(session, models.Hypothesis, data["id"])
        if data.get("id")
        else None
    )
    if hypothesis and hypothesis.user_id != user_id:
        raise ValueError("Hypothesis not found")
    if hypothesis is None:
        hypothesis = (
            models.Hypothesis(id=data["id"], user_id=user_id)
            if data.get("id")
            else models.Hypothesis(user_id=user_id)
        )

    if data.get("goal_id"):
        goal = _get_owned_by_flexible_id(
            session, models.Goal, data["goal_id"], user_id
        )
        if goal is None:
            raise ValueError("Goal not found")
        data = {**data, "goal_id": goal.id}

    allowed = {
        "title",
        "bottleneck",
        "rationale",
        "success_criteria",
        "status",
        "is_current_focus",
        "goal_id",
        "order",
    }
    for key, value in data.items():
        if key in allowed:
            setattr(hypothesis, key, value)
    if data.get("created_at"):
        hypothesis.created_at = _utc_naive(data["created_at"])

    session.add(hypothesis)
    session.commit()
    session.refresh(hypothesis)
    return hypothesis


def _date_value(value):
    if not isinstance(value, str):
        return value
    return date.fromisoformat(value[:10]) if value else None


def upsert_validation_project(
    session: Session,
    user_id: str,
    data: dict,
) -> models.ValidationProject:
    project = (
        _get_by_flexible_id(session, models.ValidationProject, data["id"])
        if data.get("id")
        else None
    )
    if project and project.user_id != user_id:
        raise ValueError("Project not found")
    if project is None:
        project = (
            models.ValidationProject(id=data["id"], user_id=user_id)
            if data.get("id")
            else models.ValidationProject(user_id=user_id)
        )

    if data.get("hypothesis_id"):
        hypothesis = get_hypothesis(session, user_id, data["hypothesis_id"])
        if hypothesis is None:
            raise ValueError("Hypothesis not found")
        data = {**data, "hypothesis_id": hypothesis.id}

    allowed = {
        "title",
        "question",
        "success_criteria",
        "status",
        "hypothesis_id",
        "order",
    }
    for key, value in data.items():
        if key in allowed:
            setattr(project, key, value)
    if "start_date" in data and data["start_date"]:
        project.start_date = _date_value(data["start_date"])
    if "decision_date" in data:
        project.decision_date = _date_value(data["decision_date"])
    if data.get("created_at"):
        project.created_at = _utc_naive(data["created_at"])

    session.add(project)
    session.commit()
    session.refresh(project)
    return project


def upsert_project_update(
    session: Session,
    user_id: str,
    data: dict,
) -> models.ProjectUpdate:
    update = get_project_update(session, user_id, data["id"]) if data.get("id") else None
    if update is None:
        update = (
            models.ProjectUpdate(id=data["id"], user_id=user_id)
            if data.get("id")
            else models.ProjectUpdate(user_id=user_id)
        )

    if data.get("project_id"):
        project = get_validation_project(session, user_id, data["project_id"])
        if project is None:
            raise ValueError("Project not found")
        data = {**data, "project_id": project.id}

    for key in ("observation", "conclusion", "next_move", "project_id"):
        if key in data:
            setattr(update, key, data[key])
    if data.get("created_at"):
        update.created_at = _utc_naive(data["created_at"])

    session.add(update)
    session.commit()
    session.refresh(update)
    return update


def _delete_validation_project(
    session: Session,
    user_id: str,
    project: models.ValidationProject,
) -> None:
    tasks = session.exec(
        select(models.Task).where(
            models.Task.user_id == user_id,
            models.Task.project_id == project.id,
        )
    ).all()
    for task in tasks:
        task.project_id = None
        session.add(task)
    updates = session.exec(
        select(models.ProjectUpdate).where(
            models.ProjectUpdate.user_id == user_id,
            models.ProjectUpdate.project_id == project.id,
        )
    ).all()
    for update in updates:
        session.delete(update)
    # Flush dependent deletes/nullifications before removing the parent. This
    # keeps the lightweight manual cascade valid on databases that enforce FKs.
    session.flush()
    session.delete(project)


def delete_validation_project(session: Session, user_id: str, project_id: str) -> bool:
    project = get_validation_project(session, user_id, project_id)
    if project is None:
        return False
    _delete_validation_project(session, user_id, project)
    session.commit()
    return True


def _delete_hypothesis(
    session: Session,
    user_id: str,
    hypothesis: models.Hypothesis,
) -> None:
    projects = session.exec(
        select(models.ValidationProject).where(
            models.ValidationProject.user_id == user_id,
            models.ValidationProject.hypothesis_id == hypothesis.id,
        )
    ).all()
    for project in projects:
        _delete_validation_project(session, user_id, project)
    session.flush()
    session.delete(hypothesis)


def delete_hypothesis(session: Session, user_id: str, hypothesis_id: str) -> bool:
    hypothesis = get_hypothesis(session, user_id, hypothesis_id)
    if hypothesis is None:
        return False
    _delete_hypothesis(session, user_id, hypothesis)
    session.commit()
    return True


def delete_goal_hypotheses(session: Session, user_id: str, goal_id: str) -> None:
    hypotheses = session.exec(
        select(models.Hypothesis).where(
            models.Hypothesis.user_id == user_id,
            models.Hypothesis.goal_id == goal_id,
        )
    ).all()
    for hypothesis in hypotheses:
        _delete_hypothesis(session, user_id, hypothesis)


def delete_project_update(session: Session, user_id: str, update_id: str) -> bool:
    update = get_project_update(session, user_id, update_id)
    if update is None:
        return False
    session.delete(update)
    session.commit()
    return True


def upsert_goal(session: Session, user_id: str, data: dict) -> models.Goal:
    goal = (
        _get_by_flexible_id(session, models.Goal, data["id"])
        if data.get("id")
        else None
    )
    if goal and goal.user_id != user_id:
        goal = None
    if goal is None and data.get("title"):
        # Older server versions generated their own IDs even when a client ID
        # was supplied. Reuse an exact semantic match instead of duplicating it.
        stmt = select(models.Goal).where(
            models.Goal.user_id == user_id,
            models.Goal.title == data["title"],
            models.Goal.detail == data.get("detail", ""),
            models.Goal.status == data.get("status", "active"),
            models.Goal.color_tag == data.get("color_tag", "turtle"),
            models.Goal.horizon == data.get("horizon", "longTerm"),
        )
        goal = session.exec(stmt.order_by(models.Goal.created_at)).first()
    if goal is None:
        goal = models.Goal(id=data["id"], user_id=user_id) if data.get("id") else models.Goal(user_id=user_id)
    for key in ("title", "detail", "status", "color_tag", "horizon", "order"):
        if key in data:
            setattr(goal, key, data[key])
    if "target_date" in data:
        value = data["target_date"]
        goal.target_date = date.fromisoformat(value) if isinstance(value, str) and value else value
    if data.get("created_at"):
        goal.created_at = _utc_naive(data["created_at"])
    session.add(goal)
    session.commit()
    session.refresh(goal)
    return goal


def upsert_daily_review(
    session: Session, user_id: str, day: date,
    reflection: Optional[str] = None, energy: Optional[int] = None,
    mood: Optional[int] = None,
) -> models.DailyReview:
    stmt = select(models.DailyReview).where(
        models.DailyReview.user_id == user_id,
        models.DailyReview.date == day,
    )
    review = session.exec(stmt).first()
    if review is None:
        review = models.DailyReview(user_id=user_id, date=day)
    if reflection is not None:
        review.reflection = reflection
    if energy is not None:
        review.energy = energy
    if mood is not None:
        review.mood = mood
    session.add(review)
    session.commit()
    session.refresh(review)
    return review


def upsert_focus_session(session: Session, user_id: str, data: dict) -> models.FocusSession:
    focus = (
        _get_owned_by_flexible_id(session, models.FocusSession, data["id"], user_id)
        if data.get("id")
        else None
    )
    if focus is None:
        focus = (
            models.FocusSession(id=data["id"], user_id=user_id, started_at=datetime.utcnow())
            if data.get("id")
            else models.FocusSession(user_id=user_id, started_at=datetime.utcnow())
        )

    for key in ("task_id", "kind", "source", "was_completed"):
        if key in data:
            setattr(focus, key, data[key])
    for key in ("started_at", "ended_at", "planned_ends_at"):
        if key in data:
            value = data[key]
            setattr(focus, key, _utc_naive(value))

    session.add(focus)
    session.commit()
    session.refresh(focus)
    return focus


def upsert_event(session: Session, user_id: str, data: dict) -> models.AppEvent:
    event = session.get(models.AppEvent, data["id"]) if data.get("id") else None
    if event and event.user_id != user_id:
        event = None
    if event is None:
        event = (
            models.AppEvent(id=data["id"], user_id=user_id)
            if data.get("id")
            else models.AppEvent(user_id=user_id)
        )
    for key in ("type", "payload", "task_id", "goal_id"):
        if key in data:
            setattr(event, key, data[key])
    if data.get("timestamp"):
        event.timestamp = _utc_naive(data["timestamp"])
    session.add(event)
    session.commit()
    session.refresh(event)
    return event
