"""In-process smoke test: register → login → api token → task → get_day → review."""
from datetime import date
from uuid import uuid4

from fastapi.testclient import TestClient
from sqlmodel import Session

from app import services
from app.core.db import engine
from app.main import app


def main() -> None:
    with TestClient(app) as c:
        c.post("/auth/register", json={"email": "a@b.com", "password": "pw12345"})  # ok if exists

        r = c.post("/auth/login", json={"email": "a@b.com", "password": "pw12345"})
        assert r.status_code == 200, r.text
        jwt = r.json()["access_token"]
        H = {"Authorization": f"Bearer {jwt}"}

        r = c.post("/auth/tokens", json={"name": "agent"}, headers=H)
        assert r.status_code == 200, r.text
        api_token = r.json()["token"]

        goal_id = str(uuid4())
        goal_body = {"id": goal_id, "title": f"同步 ID 检查 {goal_id}"}
        first_goal = c.post("/goals", json=goal_body, headers=H)
        assert first_goal.status_code == 200, first_goal.text
        assert first_goal.json()["id"] == goal_id
        duplicate_goal = c.post("/goals", json={**goal_body, "id": str(uuid4())}, headers=H)
        assert duplicate_goal.status_code == 200, duplicate_goal.text
        assert duplicate_goal.json()["id"] == goal_id

        hypothesis_id = str(uuid4())
        r = c.post(
            "/hypotheses",
            json={
                "id": hypothesis_id,
                "title": "成都前置预订能增加正利润订单",
                "bottleneck": "高峰期有效供给不足",
                "rationale": "过去 30 天存在缺车流失",
                "success_criteria": "7 天内形成至少 10 笔支付订单",
                "status": "testing",
                "is_current_focus": True,
                "goal_id": goal_id,
            },
            headers=H,
        )
        assert r.status_code == 200, r.text
        assert r.json()["goal_id"] == goal_id
        assert len(c.get(f"/hypotheses?goal_id={goal_id}", headers=H).json()) == 1

        project_id = str(uuid4())
        r = c.post(
            "/projects",
            json={
                "id": project_id,
                "title": "成都前置预订实验 v1",
                "question": "前置预订能否把潜在需求转成可承接订单？",
                "success_criteria": "支付后履约率不低于普通订单 5 个百分点以上",
                "status": "running",
                "start_date": "2026-07-26",
                "decision_date": "2026-08-01",
                "hypothesis_id": hypothesis_id,
            },
            headers=H,
        )
        assert r.status_code == 200, r.text
        assert r.json()["hypothesis_id"] == hypothesis_id
        assert len(c.get(f"/projects?hypothesis_id={hypothesis_id}", headers=H).json()) == 1

        first_update_id = str(uuid4())
        first_update = {
            "id": first_update_id,
            "project_id": project_id,
            "observation": "提交 18 人，商家可承接 7 人",
            "conclusion": "商家承接可能是当前瓶颈",
            "next_move": "补 3 家热门车型商家",
            "created_at": "2026-07-26T09:00:00Z",
        }
        assert c.post("/project-updates", json=first_update, headers=H).status_code == 200
        second_update_id = str(uuid4())
        second_update = {
            "id": second_update_id,
            "project_id": project_id,
            "observation": "新增商家后可承接率提高",
            "conclusion": "补充商家方向得到支持",
            "next_move": "继续验证支付转化",
            "created_at": "2026-07-27T09:00:00Z",
        }
        assert c.post("/project-updates", json=second_update, headers=H).status_code == 200
        updates = c.get(f"/project-updates?project_id={project_id}", headers=H).json()
        assert len(updates) == 2
        assert updates[-1]["observation"] == second_update["observation"]
        assert c.delete(f"/project-updates/{second_update_id}", headers=H).status_code == 200
        updates = c.get(f"/project-updates?project_id={project_id}", headers=H).json()
        assert len(updates) == 1
        assert updates[0]["observation"] == first_update["observation"]

        today = date.today().isoformat()
        r = c.post(
            "/tasks",
            json={
                "title": "写周报",
                "deliverable": "周报发给老板",
                "planned_date": today,
                "estimated_minutes": 60,
                "project_id": project_id,
            },
            headers=H,
        )
        assert r.status_code == 200, r.text
        task_id = r.json()["id"]
        assert r.json()["project_id"] == project_id
        assert r.json()["goal_id"] == goal_id

        # Completion timestamps are required for day/week review statistics on
        # another device. Incoming ISO timestamps are normalized to UTC.
        r = c.patch(
            f"/tasks/{task_id}",
            json={
                "is_done": True,
                "completed_at": "2026-07-19T12:30:00+08:00",
                "is_parked": True,
                "parked_at": "2026-07-19T12:00:00+08:00",
                "resume_note": "从第二段继续",
            },
            headers=H,
        )
        assert r.status_code == 200, r.text
        assert r.json()["completed_at"].startswith("2026-07-19T04:30:00")
        assert r.json()["is_parked"] is True
        assert r.json()["resume_note"] == "从第二段继续"
        # Older clients omit project_id. Their upserts must not erase a
        # relationship already stored by a newer client.
        assert r.json()["project_id"] == project_id

        r = c.get(f"/tasks?date={today}", headers=H)
        assert r.status_code == 200, r.text
        today_tasks = r.json()

        r = c.put(
            "/reviews/daily",
            json={"date": today, "reflection": "今天推进了供给", "energy": 4},
            headers=H,
        )
        assert r.status_code == 200, r.text

        # A client-owned session ID makes retries safe: syncing twice must not
        # create two focus records.
        session_id = uuid4().hex
        session_body = {
            "id": session_id,
            "task_id": task_id,
            "started_at": "2026-07-19T09:00:00+00:00",
            "ended_at": "2026-07-19T09:25:00+00:00",
            "planned_ends_at": "2026-07-19T09:25:00+00:00",
            "kind": "focus",
            "source": "pomodoro",
            "was_completed": True,
        }
        assert c.post("/sessions", json=session_body, headers=H).status_code == 200
        assert c.post("/sessions", json=session_body, headers=H).status_code == 200
        sessions = c.get("/sessions", headers=H).json()
        assert len([s for s in sessions if s["id"] == session_id]) == 1

        # The server stores UTC, but MCP/day queries use Turtle's China-local
        # calendar day. 00:30 CST is still part of July 19.
        boundary_session = {
            **session_body,
            "id": uuid4().hex,
            "started_at": "2026-07-18T16:30:00Z",
            "ended_at": "2026-07-18T17:00:00Z",
            "planned_ends_at": "2026-07-18T16:55:00Z",
        }
        assert c.post("/sessions", json=boundary_session, headers=H).status_code == 200
        local_day_sessions = c.get("/sessions?date=2026-07-19", headers=H).json()
        assert any(s["id"] == boundary_session["id"] for s in local_day_sessions)

        r = c.put(
            "/reviews/week",
            json={"week_start": "2026-07-19", "intention": "完成同步", "reflection": "接口已验证"},
            headers=H,
        )
        assert r.status_code == 200, r.text
        assert isinstance(c.get("/reviews/daily", headers=H).json(), list)
        assert isinstance(c.get("/reviews/week", headers=H).json(), list)

        # App events are uploaded as first-class records, so MCP recent activity
        # observes the same data as the Mac client.
        event_id = uuid4().hex
        event_body = {
            "id": event_id,
            "timestamp": "2026-07-19T13:00:00+08:00",
            "type": "taskCompleted",
            "payload": "写周报",
            "task_id": task_id,
        }
        assert c.post("/events", json=event_body, headers=H).status_code == 200
        assert c.post("/events", json=event_body, headers=H).status_code == 200
        events = c.get("/events", headers=H).json()
        assert len([event for event in events if event["id"] == event_id]) == 1

        # API-token auth path (what the MCP server uses)
        r = c.get("/auth/me", headers={"Authorization": f"Bearer {api_token}"})
        assert r.status_code == 200, r.text
        with Session(engine) as session:
            recent = services.get_recent_tasks(session, r.json()["id"], limit=20)
            assert any(task.id == task_id for task in recent)

        # Removing an experiment keeps its actions and their legacy goal
        # alignment, while dependent feedback is removed.
        assert c.delete(f"/projects/{project_id}", headers=H).status_code == 200
        remaining_task = next(task for task in c.get("/tasks", headers=H).json() if task["id"] == task_id)
        assert remaining_task["project_id"] is None
        assert remaining_task["goal_id"] == goal_id
        assert c.get(f"/project-updates?project_id={project_id}", headers=H).json() == []

        print("SMOKE OK", {
            "task_id": task_id,
            "today_tasks": len(today_tasks),
            "review_reflection": c.get(f"/reviews/daily?date={today}", headers=H).json()["reflection"],
            "focus_records": len([s for s in sessions if s["id"] == session_id]),
            "api_token_user": r.json()["email"],
        })


if __name__ == "__main__":
    main()
