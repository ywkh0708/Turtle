from contextlib import asynccontextmanager

from fastapi import FastAPI

from .core.db import init_db
from .mcp_server import MCPAuthMiddleware, mcp
from .routers import (
    auth,
    events,
    goals,
    hypotheses,
    project_updates,
    projects,
    reviews,
    sessions,
    tasks,
)

# Build the MCP Streamable-HTTP ASGI app (creates the session manager).
mcp_app = mcp.streamable_http_app()


@asynccontextmanager
async def lifespan(app: FastAPI):
    init_db()
    async with mcp.session_manager.run():
        yield


app = FastAPI(title="Turtle Backend", version="0.1.0", lifespan=lifespan)

app.include_router(auth.router)
app.include_router(tasks.router)
app.include_router(sessions.router)
app.include_router(goals.router)
app.include_router(hypotheses.router)
app.include_router(projects.router)
app.include_router(project_updates.router)
app.include_router(reviews.router)
app.include_router(events.router)

# Agent connects here (Streamable HTTP), authenticated per request by Bearer token.
app.mount("/mcp", MCPAuthMiddleware(mcp_app))


@app.get("/health")
def health():
    return {"ok": True}
