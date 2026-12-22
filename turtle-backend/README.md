# Turtle Backend (Phase 1)

FastAPI + SQLModel backend + MCP server for **Turtle / 归途**.
Local dev uses **SQLite** (zero setup); production uses **Postgres**.

## Quickstart (local)

```bash
python3.11 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
uvicorn app.main:app --reload --port 8000
# API docs: http://localhost:8000/docs
```

## Auth (multi-user)

- `POST /auth/register` `{email, password}`
- `POST /auth/login` → `{access_token}` (JWT) — send as `Authorization: Bearer <jwt>`
- `POST /auth/tokens` → a long-lived **per-user API token** for the agent / MCP

## MCP server

```bash
TURTLE_API_TOKEN=<your api token> python -m app.mcp_server   # stdio
```

Tools include `get_day`, `get_recent_tasks`, `get_week_focus`, `list_goals`,
`list_hypotheses`, `upsert_hypothesis`, `list_projects`, `upsert_project`,
`list_project_updates`, `record_project_update`, `get_recent_events`,
`upsert_task`, and `upsert_daily_review`.
Together they support **daily review + next-day planning** and the
goal → hypothesis → validation project → action feedback loop.

`upsert_task` accepts optional `parent_id` to create a subtask or reparent an
existing top-level task. Omit `parent_id` on update to keep the current parent;
pass `parent_id="null"` to detach a subtask. `get_day` nests each parent's
`subtasks` and also returns unfinished earlier tasks in `carried_over`.

The Mac client writes through to this API automatically. SwiftData is retained
as an offline cache; pending changes and deletes retry after connectivity
returns, and the client refreshes server state in the background.

## Production notes

- Set `DATABASE_URL=postgresql+psycopg://user:pass@host/db`, a strong `JWT_SECRET`.
- Deploy the API (Fly.io / Railway) + managed Postgres (Neon/Supabase).
- Add Alembic for migrations (not yet wired — Phase 1 uses `create_all`).
- MCP: move from stdio + env-token to **Streamable HTTP + per-request Bearer auth** for the cloud.

## Phase 2

Point the Mac app at this API (login + sync local SwiftData ⇄ backend) so the agent
operates on real data.
