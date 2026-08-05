# AI Workflow — Claude 协作基础设施

> 这个目录放的是**纯 AI 协作流程文件**，不是项目交付物。
>
> 跟 `CHANGELOG.md` / `README.md` 那类「AI 写、人也看、可能要给别人看」的项目日志不同——这里的文件**主要给 Claude 读写**，是流程状态的物化。
>
> 真相在文件里，不在对话里。任何未登记的状态都视为不存在。

---

## 文件清单

| 文件 | 干什么用 | 谁写 | 何时写/读 |
|---|---|---|---|
| [`workflow.md`](workflow.md) | 整套工作流的总览地图（阶段 / 角色 / 触发方式 / 文档分工） | 用户 + Claude 共同维护 | `/butler` 启动时必读；用户随时翻阅 |
| [`resume_here.md`](resume_here.md) | 未完成任务索引，下次会话从最上面那条接手 | Claude | 任务没干完要中止时，或走 `/done` 流程时 |
| [`pending_questions.md`](pending_questions.md) | 集中收所有"需要用户拍板"的问题 | Claude | 对话里问的同时**必须同步追加**到这里，不要只在对话里问完算 |
| [`pending_tests.md`](pending_tests.md) | 待测试队列（代码已改但当场没法测：真机 / iOS / Android / 长跑） | Claude | 改完代码当场没法测时立即追加；测过即删 |
| [`session_board.md`](session_board.md) | 当前活跃对话面板（一张表看清谁在干啥/卡哪/最后什么时候动） | 每个会话自己 | 会话开始 / commit / 可验证里程碑 / 挂起 / 收工时 upsert 本会话那行；管家启动必读 |
| [`notifications.md`](notifications.md) | worker 完工 push 给管家的事件流（append-only） | worker | `/done` Step 7（完工分支 `--notify`） |
| `tasks/<task-id>.md` | 《委托书》账本，一任务一文件（仅配了 AGENT 的任务才有） | 该任务的 AGENT（唯一 writer） | 立项共创定稿后创建；此后只追加维护段，六段确认后不改写 |
| [`butler_decisions.md`](butler_decisions.md) | 管家决策 audit trail（append-only） | 管家自己 | 管家做决策当下立即 Edit append |
| [`known_pitfalls.md`](known_pitfalls.md) | 域特定坑点库（splash / 原生 / SDK / 构建等） | Claude | 撞到诡异问题事后写 |
| `<project>-decisions.md` / `<project>-PB-handoff.md` / `<project>-claude_changes.md` | PB 项目族状态文件（决策流 / 换代交接底座 / 项目层变更档），PB 项目才有 | PB 及其子 worker | 见 `/project-butler` §5.5 / §0.3；子 worker 完工 append changes |

---

## 配套机制（在别处）

| 位置 | 作用 |
|---|---|
| `/ORCHESTRA.md`「显式收工」段 | 收尾只认显式 `/done`（不做语义猜测），打了必须完整走完 |
| `/ORCHESTRA.md`「两层状态与路由」段 | 本目录每个文件由谁写、何时写、公共层还是项目层 |
| `sop/done.md` | `/done` 命令的 8 步 SOP |
| `sop/butler.md` | `/butler` 命令的 5 段 SOP |
| `sop/dispatch.md` | `/dispatch` 命令的 6 步派单 SOP |
| `sop/peek.md` | `/peek` 命令的 4 步巡视 SOP |
| `sop/task-agent.md` | 任务代理人（AGENT）SOP；配了 AGENT 的任务其 `tasks/<task-id>.md` 委托书也归本状态层 |
| `docs/reference/tool-index.md` | 工具全表（按需 grep，不默认读） |

> `/catchup`（中场补漏）与 `/daily`（工作日报）已退役：前者与 `/done` 的前几步高度重叠、
> 却又不完整，实际使用中两头不靠；后者能被 `git log` 直接替代。删掉比留着更少歧义。

---

## 给未来 Claude / 接手者的备忘

- **看路径前先看这个 README**：这几个文件名简短，容易跟项目其它日志混
- **不要新增文件不沟通**：未来如果要加 `session_handoff.md` / `agent_chat_history/` 这类新基础设施，先跟用户讨论再加，避免重复发明
- **8 个文件 8 种生命周期**：
  - `workflow.md`：工作流变更时更新（地图，不是规则本体；规则在 ORCHESTRA.md）
  - `resume_here.md`：未完成任务**栈**，做完即删
  - `pending_questions.md`：问题**队列**，答完勾掉挪「解决记录」，定期清理
  - `pending_tests.md`：待测**队列**，测完即删，不归档（被测过的事实由 git/commit 见证）
  - `session_board.md`：活跃对话**面板**（实时灰盒），完工即从表里删，简短搬到「历史活跃」段
  - `notifications.md`：append-only worker 完工事件流，超 5000 行切片归档
  - `butler_decisions.md`：append-only 管家决策事件流，超 5000 行切片归档
  - `known_pitfalls.md`：坑点库，修了挪「已不再相关」段（不删，保留历史价值）
