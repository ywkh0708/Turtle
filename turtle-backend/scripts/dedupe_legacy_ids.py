"""Merge rows that duplicate a record under a second id spelling.

The server mints ids as ``uuid4().hex`` while the macOS client sends
``UUID.uuidString``. Before the flexible-id lookups landed, pushing a record
the server had created inserted a *second* row instead of updating the first,
so a single task or goal can exist twice under two spellings of one UUID.

Run without arguments for a report; pass --apply to actually merge.
Rows are merged into the newest one (by created_at), foreign keys are
repointed, and the leftovers are deleted.

    python scripts/dedupe_legacy_ids.py                 # dry run
    DATABASE_URL=... python scripts/dedupe_legacy_ids.py --apply
"""
import sys
from collections import defaultdict
from pathlib import Path
from uuid import UUID

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from sqlmodel import Session, select  # noqa: E402

from app import models  # noqa: E402
from app.core.db import engine  # noqa: E402

# model -> other tables pointing at it, as (model, column) pairs
REFERENCES = {
    models.Task: [(models.Task, "parent_id"), (models.FocusSession, "task_id")],
    models.Goal: [(models.Task, "goal_id"), (models.Hypothesis, "goal_id")],
    models.Hypothesis: [(models.ValidationProject, "hypothesis_id")],
    models.ValidationProject: [
        (models.Task, "project_id"),
        (models.ProjectUpdate, "project_id"),
    ],
    models.ProjectUpdate: [],
    models.FocusSession: [],
}


def normalized(value: str) -> str:
    try:
        return UUID(str(value)).hex
    except (ValueError, AttributeError, TypeError):
        return str(value)


def created_at(row):
    return getattr(row, "created_at", None) or getattr(row, "started_at", None)


def describe(row) -> str:
    label = getattr(row, "title", None) or getattr(row, "note", None) or ""
    return f"{row.id}  {label[:40]!r}"


def inherit_missing(keep, drop) -> list:
    """Copy fields the surviving row never received from the row being dropped."""
    filled = []
    for column in type(keep).__table__.columns:
        name = column.name
        if name in {"id", "user_id"}:
            continue
        current = getattr(keep, name, None)
        if current not in (None, ""):
            continue
        replacement = getattr(drop, name, None)
        if replacement in (None, ""):
            continue
        setattr(keep, name, replacement)
        filled.append(name)
    return filled


def repoint(session: Session, model, old_id: str, new_id: str) -> int:
    moved = 0
    for other, column in REFERENCES[model]:
        rows = session.exec(
            select(other).where(getattr(other, column) == old_id)
        ).all()
        for row in rows:
            setattr(row, column, new_id)
            session.add(row)
            moved += 1
    return moved


def main() -> int:
    apply = "--apply" in sys.argv
    total_groups = 0
    total_removed = 0

    with Session(engine) as session:
        for model in REFERENCES:
            groups = defaultdict(list)
            for row in session.exec(select(model)).all():
                groups[(row.user_id, normalized(row.id))].append(row)

            for (user_id, _), rows in groups.items():
                if len(rows) < 2:
                    continue
                total_groups += 1
                rows.sort(key=lambda r: (created_at(r) is not None, created_at(r)))
                keep, drop = rows[-1], rows[:-1]
                print(f"\n{model.__name__} (user {user_id[:8]}…)")
                print(f"  keep   {describe(keep)}")
                for row in drop:
                    notes = []
                    if apply:
                        moved = repoint(session, model, row.id, keep.id)
                        if moved:
                            notes.append(f"+{moved} references repointed")
                        filled = inherit_missing(keep, row)
                        if filled:
                            session.add(keep)
                            notes.append("kept fields: " + ", ".join(filled))
                    suffix = f"  ({'; '.join(notes)})" if notes else ""
                    print(f"  remove {describe(row)}{suffix}")
                    if apply:
                        session.delete(row)
                    total_removed += 1

        if apply:
            session.commit()

    if not total_groups:
        print("No duplicate ids found.")
        return 0
    verb = "Removed" if apply else "Would remove"
    print(f"\n{verb} {total_removed} duplicate row(s) across {total_groups} record(s).")
    if not apply:
        print("Re-run with --apply to make the changes.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
