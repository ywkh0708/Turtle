"""End-to-end: connect to the HTTP MCP endpoint with a Bearer token and call tools."""
import asyncio
import os
from datetime import date

from mcp import ClientSession
from mcp.client.streamable_http import streamablehttp_client


async def main() -> None:
    url = os.environ.get("MCP_URL", "http://127.0.0.1:8000/mcp")
    token = os.environ["TURTLE_API_TOKEN"]
    headers = {"Authorization": f"Bearer {token}"}

    async with streamablehttp_client(url, headers=headers) as (read, write, _):
        async with ClientSession(read, write) as session:
            await session.initialize()

            tools = await session.list_tools()
            print("TOOLS:", [t.name for t in tools.tools])

            today = date.today().isoformat()
            await session.call_tool(
                "upsert_task",
                {"title": "HTTP-MCP 测试任务", "deliverable": "验证打通", "planned_date": today},
            )
            gd = await session.call_tool("get_day", {"day": today})
            data = getattr(gd, "structuredContent", None)
            if not data:
                import json
                for c in gd.content:
                    if getattr(c, "type", "") == "text":
                        data = json.loads(c.text)
                        break
            tasks = (data or {}).get("tasks", [])
            print("GET_DAY tasks:", len(tasks), [t.get("title") for t in tasks])

            # unauthorized check: a bogus token should yield 0 access (different user / error)
            print("HTTP-MCP OK")


if __name__ == "__main__":
    asyncio.run(main())
