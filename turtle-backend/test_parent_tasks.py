"""Parent/subtask coverage for REST upserts and MCP task tools."""
import os
from datetime import date, timedelta
from pathlib import Path
from uuid import uuid4

TEST_DB = Path(__file__).resolve().parent / "test_parent_tasks.db"
if TEST_DB.exists():
    TEST_DB.unlink()
os.environ["DATABASE_URL"] = f"sqlite:///{TEST_DB}"

from fastapi.testclient import TestClient  # noqa: E402

from app.main import app  # noqa: E402
from app.mcp_server import current_user_id, get_day, get_recent_tasks, upsert_task  # noqa: E402


def _auth_headers(client: TestClient, email: str) -> tuple[dict, str]:
    registered = client.post("/auth/register", json={"email": email, "password": "pw12345"})
    assert registered.status_code == 200, registered.text
    login = client.post("/auth/login", json={"email": email, "password": "pw12345"})
    assert login.status_code == 200, login.text
    headers = {"Authorization": f"Bearer {login.json()['access_token']}"}
    me = client.get("/auth/me", headers=headers)
    assert me.status_code == 200, me.text
    return headers, me.json()["id"]


def _create_task(client: TestClient, headers: dict, **body) -> dict:
    response = client.post("/tasks", json=body, headers=headers)
    assert response.status_code == 200, response.text
    return response.json()


def _expect_error(client: TestClient, headers: dict, body: dict, fragment: str) -> None:
    response = client.post("/tasks", json=body, headers=headers)
    assert response.status_code == 400, response.text
    assert fragment in response.json()["detail"]


def main() -> None:
    today = date.today()
    yesterday = today - timedelta(days=1)

    with TestClient(app) as client:
        headers, user_id = _auth_headers(client, f"parent-{uuid4().hex}@example.com")
        other_headers, _ = _auth_headers(client, f"other-{uuid4().hex}@example.com")

        project = client.post(
            "/projects",
            json={"title": "Parent project", "question": "Does nesting work?"},
            headers=headers,
        )
        assert project.status_code == 200, project.text
        project_id = project.json()["id"]

        parent = _create_task(
            client,
            headers,
            title="Launch checklist",
            planned_date=today.isoformat(),
            project_id=project_id,
            estimated_minutes=90,
        )
        parent_id = parent["id"]
        assert parent["parent_id"] is None

        subtask = _create_task(
            client,
            headers,
            title="Draft announcement",
            parent_id=parent_id,
        )
        assert subtask["parent_id"] == parent_id
        assert subtask["planned_date"] == today.isoformat()
        assert subtask["project_id"] == project_id
        assert subtask["order"] == 0

        second = _create_task(
            client,
            headers,
            title="Book venue",
            parent_id=parent_id,
            planned_date=today.isoformat(),
        )
        assert second["parent_id"] == parent_id
        assert second["order"] == 1

        day_tasks = client.get(f"/tasks?date={today.isoformat()}", headers=headers).json()
        day_ids = {task["id"] for task in day_tasks}
        assert parent_id in day_ids
        assert subtask["id"] not in day_ids

        renamed = client.patch(
            f"/tasks/{subtask['id']}",
            json={"title": "Draft announcement v2"},
            headers=headers,
        )
        assert renamed.status_code == 200, renamed.text
        assert renamed.json()["parent_id"] == parent_id
        assert renamed.json()["title"] == "Draft announcement v2"

        standalone = _create_task(
            client,
            headers,
            title="Existing top-level",
            planned_date=today.isoformat(),
        )
        reparented = client.patch(
            f"/tasks/{standalone['id']}",
            json={"parent_id": parent_id},
            headers=headers,
        )
        assert reparented.status_code == 200, reparented.text
        assert reparented.json()["parent_id"] == parent_id
        preserved = client.patch(
            f"/tasks/{standalone['id']}",
            json={"deliverable": "Venue confirmed"},
            headers=headers,
        )
        assert preserved.status_code == 200, preserved.text
        assert preserved.json()["parent_id"] == parent_id
        assert preserved.json()["deliverable"] == "Venue confirmed"

        detached = client.patch(
            f"/tasks/{standalone['id']}",
            json={"parent_id": None},
            headers=headers,
        )
        assert detached.status_code == 200, detached.text
        assert detached.json()["parent_id"] is None

        _expect_error(
            client,
            headers,
            {"title": "Missing parent", "parent_id": uuid4().hex},
            "Parent task not found",
        )

        foreign_parent = _create_task(
            client,
            other_headers,
            title="Someone else's task",
            planned_date=today.isoformat(),
        )
        _expect_error(
            client,
            headers,
            {"title": "Cross-user parent", "parent_id": foreign_parent["id"]},
            "Parent task not found",
        )

        self_parent = client.patch(
            f"/tasks/{parent_id}",
            json={"parent_id": parent_id},
            headers=headers,
        )
        assert self_parent.status_code == 400, self_parent.text
        assert "own parent" in self_parent.json()["detail"]

        nested = client.post(
            "/tasks",
            json={"title": "Grandchild", "parent_id": subtask["id"]},
            headers=headers,
        )
        assert nested.status_code == 400, nested.text
        assert "top-level" in nested.json()["detail"]

        parent_as_child = client.patch(
            f"/tasks/{parent_id}",
            json={"parent_id": standalone["id"]},
            headers=headers,
        )
        assert parent_as_child.status_code == 400, parent_as_child.text
        assert "subtasks" in parent_as_child.json()["detail"]

        carried = _create_task(
            client,
            headers,
            title="Rolled over parent",
            planned_date=yesterday.isoformat(),
        )
        carried_child = _create_task(
            client,
            headers,
            title="Rolled over child",
            parent_id=carried["id"],
        )
        assert carried_child["planned_date"] == yesterday.isoformat()

        token = current_user_id.set(user_id)
        try:
            mcp_parent = upsert_task(
                title="MCP parent",
                planned_date=today.isoformat(),
            )
            mcp_child = upsert_task(
                title="MCP child",
                parent_id=mcp_parent["id"],
            )
            assert mcp_child["parent_id"] == mcp_parent["id"]
            assert mcp_child["planned_date"] == today.isoformat()

            mcp_existing = upsert_task(
                title="MCP standalone",
                planned_date=today.isoformat(),
            )
            mcp_reparented = upsert_task(
                title="MCP standalone",
                task_id=mcp_existing["id"],
                parent_id=mcp_parent["id"],
            )
            assert mcp_reparented["parent_id"] == mcp_parent["id"]

            mcp_preserved = upsert_task(
                title="MCP standalone renamed",
                task_id=mcp_existing["id"],
            )
            assert mcp_preserved["parent_id"] == mcp_parent["id"]
            assert mcp_preserved["title"] == "MCP standalone renamed"

            mcp_detached = upsert_task(
                title="MCP standalone renamed",
                task_id=mcp_existing["id"],
                parent_id="null",
            )
            assert mcp_detached["parent_id"] is None

            day = get_day(today.isoformat())
            mcp_parent_row = next(task for task in day["tasks"] if task["id"] == mcp_parent["id"])
            child_ids = {child["id"] for child in mcp_parent_row["subtasks"]}
            assert mcp_child["id"] in child_ids
            assert mcp_existing["id"] not in child_ids
            carried_row = next(task for task in day["carried_over"] if task["id"] == carried["id"])
            assert any(child["id"] == carried_child["id"] for child in carried_row["subtasks"])

            recent = get_recent_tasks(limit=50)
            recent_ids = {task["id"] for task in recent}
            assert mcp_parent["id"] in recent_ids
            assert mcp_child["id"] in recent_ids
            recent_child = next(task for task in recent if task["id"] == mcp_child["id"])
            assert recent_child["parent_id"] == mcp_parent["id"]

            try:
                upsert_task(title="Bad parent", parent_id=uuid4().hex)
                raise AssertionError("expected invalid parent_id to fail")
            except ValueError as error:
                assert "Parent task not found" in str(error)
        finally:
            current_user_id.reset(token)

        print("PARENT TASKS OK", {
            "parent_id": parent_id,
            "subtask_id": subtask["id"],
            "carried_over": carried["id"],
        })


if __name__ == "__main__":
    main()
