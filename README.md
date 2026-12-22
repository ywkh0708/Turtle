<div align="center">

<img src="Turtle/Brand/TurtleLogoConcept-v1.png" width="120" alt="Turtle">

# 归途 · Turtle

**一个把「长期目标」和「今天做什么」真正连起来的 macOS 专注工具**

macOS 客户端（SwiftUI + SwiftData） · FastAPI 后端 · 内置 MCP Server

</div>

---

## 这是什么

大多数待办工具只回答「我今天要做什么」，却回答不了「我今天做的事，到底有没有把我推向想去的地方」。

Turtle 用一条显式的链路把这两端接上：

```
Goal 长期目标
 └─ Hypothesis 关键假设
     └─ ValidationProject 验证项目
         └─ TaskItem 今日任务
             └─ FocusSession 专注记录

TaskItem + FocusSession        ──►  Review 日/周复盘
ProjectUpdate 观察→结论→下一步  ──►  回流修正 Hypothesis
```

- **目标（Goal）** — 你真正想抵达的地方，可标注长期 / 本季 / 本月。
- **关键假设（Hypothesis）** — 一个可证伪的判断：为什么这条路线值得走。记录当前瓶颈、依据和成立标准，状态在「待验证 / 验证中 / 成立 / 部分成立 / 证据不足 / 不成立」之间流转。
- **验证项目（ValidationProject）** — 一次有边界的实验，目的是**产出证据**而不只是交付功能。它只回答一个问题，并有明确的成功标准和决策日期。
- **任务（TaskItem）** — 落到具体某天的行动，归属于某个验证项目。
- **专注记录（FocusSession）** — 番茄钟或自由计时产生的原始时间信号。
- **复盘（Review）** — 日/周两级，完成率、专注时长、目标对齐度等指标全部从上面的记录**实时推导**，不需要手工填。

所有操作还会写入一份只增不删的事件日志（`AppEvent`），供后续的 Agent 分析你的真实优先级与行为模式。

## 功能

### 今日面板
- 今天 / 明天双栏规划，未完成任务自动「继续中」滚动到今天，并标注已拖延天数
- 支持一级子任务、优先级、时段（上午/下午/晚上）、预估分钟数、**交付物**（definition of done）
- **搁置（Park）** — 被更高优先级挤掉的任务不算失败，记录「续点」后低优先级保留，随时捡回
- **放弃（Abandon）** — 软删除，从活跃列表消失但保留信号

### 番茄钟与专注
- 纯函数状态机 [`FocusCore`](Turtle/FocusCore) —— 引擎不持有时钟，所有依赖时间的方法都以 `now` 为入参，因而可完全确定性地测试
- 倒计时基于**绝对结束时间**（`running(endsAt:)`）而非递减计数器，睡眠、重启、跨设备同步后读数依然正确
- **离开检测** — 息屏、锁屏、快速用户切换时自动冻结计时并关闭当前 session，避免无人的 Mac 一直「专注」；唤醒后**不会自动恢复**，因为 Mac 醒了不等于人回来了
- 专注块到点后不强制打断：进入「加时」状态继续累计，由你决定休息还是继续
- 桌面**悬浮窗**（始终置顶，记住尺寸与位置）+ **菜单栏**常驻计时
- 开始专注前，若任务还没写交付物，会先弹一句「这次要产出什么？」

### 复盘
- 日视图：完成率、专注时长、番茄数、各任务耗时、精力自评、**预估校准**（计划 vs 实际）
- 周视图：每日专注分布柱状图、目标投入占比、本周聚焦目标、周反思

### 云端同步
- 邮箱注册 / 登录（JWT），本地 SwiftData 作为离线缓存
- 写操作直接透传后端；断网时挂起的变更与删除会在恢复连接后重试
- 切换标签页、窗口激活、定时器都会触发后台刷新，工具栏也有手动「立即同步」

### Agent 接入（MCP）
后端内置 MCP Server，以 Streamable HTTP 挂载在 `/mcp`，按请求用 Bearer token 鉴权。可用工具：

| 读取 | 写入 |
|---|---|
| `get_day` `get_week_focus` | `upsert_task` |
| `list_goals` `list_hypotheses` | `upsert_hypothesis` |
| `list_projects` `list_project_updates` | `upsert_project` `record_project_update` |
| `get_recent_tasks` `get_recent_events` | `upsert_daily_review` |

这套工具足以支撑「每日复盘 + 次日规划」，以及目标→假设→验证→反馈的完整闭环。

## 项目结构

```
Turtle/                         macOS 客户端
├── App/
│   ├── Models/                 SwiftData 模型（Goal/Hypothesis/Project/Task/Session/…）
│   ├── Today/                  今日面板
│   ├── Review/                 日/周复盘
│   ├── Goals/                  目标 · 假设 · 验证项目
│   ├── Pomodoro/               计时控制、通知、设置
│   ├── Floating/               桌面悬浮窗
│   ├── MenuBar/                菜单栏常驻
│   └── Cloud/                  登录与同步客户端
├── FocusCore/                  独立 SwiftPM 包：纯函数番茄钟引擎
├── Tests/                      客户端单元测试
└── project.yml                 XcodeGen 工程定义

turtle-backend/                 FastAPI 后端
├── app/
│   ├── routers/                auth / tasks / sessions / goals / hypotheses
│   │                           projects / project-updates / reviews / events
│   ├── models.py               SQLModel 表定义
│   ├── mcp_server.py           MCP Server + 鉴权中间件
│   └── core/                   配置、数据库、安全
├── Dockerfile
└── docker-compose.yml          API + Postgres
```

## 技术栈

| | |
|---|---|
| 客户端 | Swift · SwiftUI · SwiftData · Swift Charts · macOS 15+ |
| 引擎 | FocusCore（SwiftPM，swift-tools 6.0，支持 macOS 14 / iOS 17 / watchOS 10）|
| 后端 | Python 3.11 · FastAPI · SQLModel · PyJWT · passlib |
| 数据库 | 本机开发 SQLite（零配置）· 生产 Postgres |
| Agent | MCP（Streamable HTTP + 每请求 Bearer 鉴权）|

## 快速开始

### 后端

```bash
cd turtle-backend
python3.11 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
uvicorn app.main:app --reload --port 8000
```

API 文档：http://localhost:8000/docs · 健康检查：`GET /health`

主要接口：

```
POST /auth/register    {email, password}
POST /auth/login       → {access_token}   请求头带 Authorization: Bearer <jwt>
POST /auth/tokens      → 长期 API token，供 Agent / MCP 使用
```

### macOS 客户端

```bash
cd Turtle
xcodegen generate     # 可选：从 project.yml 重新生成工程
open Turtle.xcodeproj
```

用 Xcode 直接 Run 即可（工程已配置为本地 ad-hoc 签名，无需 Apple Developer 账号）。

Turtle 是自托管的，客户端不内置任何服务器地址：首次启动会要求登录，在登录面板填入你自己部署的后端地址、邮箱和密码即可，地址会被记住。

### 测试

```bash
swift test --package-path Turtle/FocusCore   # 番茄钟引擎（仅需命令行工具）
cd turtle-backend && python smoke_test.py    # 后端冒烟测试（进程内，无需先起服务）
cd turtle-backend && python test_parent_tasks.py  # 子任务 / parent_id 集成测试
```

客户端测试（`Turtle/Tests`）在 Xcode 里按 ⌘U 运行。仓库未提交 xcscheme，首次打开工程时由 Xcode 自动生成。

## 部署

```bash
cd turtle-backend
cp .env.production.example .env    # 填入强随机 POSTGRES_PASSWORD 和 JWT_SECRET
docker compose up -d --build
```

API 只监听 `127.0.0.1:8000`，前面请自行加反向代理和 HTTPS。

> `Dockerfile` 与 `docker-compose.yml` 默认使用了国内镜像源（daocloud / 阿里云 PyPI），部署在境外服务器时可以换回官方源。

## 当前状态与已知限制

版本 **0.3.3**，个人自用中，接口和数据结构仍可能变动。

- **尚未接入数据库迁移** — 后端目前用 `SQLModel.create_all()`，模型改动需要手工处理，Alembic 待接入
- **客户端开启了 `NSAllowsArbitraryLoads`** — 为兼容仅有 IP 的开发服务器，等 API 换到可信 HTTPS 域名后应移除
- **无 Apple 开发者签名** — 本地 ad-hoc 签名，分发给他人需自行处理公证
- 客户端界面目前只有中文

## License

暂未指定。
