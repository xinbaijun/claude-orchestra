# 工具索引

> 行为制度在根 `ORCHESTRA.md`，命令语义在 `sop/**`；**本文只列工具边界**。
>
> 这是**参考层**文档：新会话不默认读，需要时 grep。把工具全表从规则正文里搬到这里，
> 是为了让每个会话的开局固定成本只包含「改变每一轮行为的规则」。

管家/PB/worker 的公开会话管理接口只有下列 runner/transport/reclaim 与 state helpers，
**不存在另一套 provider adapter**。

## 公开会话接口

| 工具 | 用途 | 关键契约 |
|---|---|---|
| `tspawn prepare [facts/boundaries] <name> <user-request-file>` | 只准备**规范派单稿** | 复用生产 dry-run 取得可信来源 cwd/项目/session；收集 Git dirty 和状态关键词候选；生成四段稿但**绝不 spawn**；缺少人工判断处留下 `TSPAWN_PREPARE_TODO` |
| `tspawn launch [--proj <project>] --task ... --summary ... <name> <prepared-prompt-file>` | 校验并启动 fresh manager/PB/worker | 只接受顺序正确、四段都有内容、无段外正文和 TODO 的 prepare 稿；然后复用既有 cwd、prompt、board 与固定 `-L0-F1` 生命周期 |
| `tspawn [flags] <name> <prompt-file>` | 兼容既有启动调用 | legacy 调用不强制四段校验；运行时选择只决定送入 tmux pane 的启动命令，不改变 cwd、命名、来源校验、transport、board 或监督生命周期 |
| `tpush <session> <prompt-file> [--force]` | 可靠投递多行 brief/返工单 | exact-first 目标解析；UTF-8/NUL/空内容校验；tmux buffer 字节回读；选择/忙态防误投；**提交不可确认则 fail closed** |
| `talk <session> "<single-line>"` | 带来源标记的短消息 | 单行；多行转 `tpush`；与 `tpush` 共用同一可靠 transport |
| `look <session> [N]` | 只读查看精确 session 末屏 | N 限 5–500；不改现场 |
| `hubmenu` | 按角色分组的会话选择菜单 | 分组顺序 ① AGENT（含 charter 席）→ ② PB/service → ③ 各项目 worker → ④ 跨项目 → ⑤ 系统本体 → ⑥ 外部会话。归属解析的第一判据是会话前缀；**没有该前缀就整名进「内容」列，不做分段猜测** |
| `approve <session>` | 只读代批其他 session 的权限确认框 | 只按 safe 清单；不安全项不自批 |
| `kill-worker <session> "<summary>"` | **派单人验收后**回收 worker | 拒绝 manager/service/非本项目目标；exact/unique 解析；kill 后 board 搬历史；summary 必含状态 |
| `revive <session>` | 便利救活既有会话 | until-loop 等 UI 真就绪 + 自动注册监督/board；**失败不构成 blocker**，默认路径仍是 fresh session 接手 |
| `restart-chore [name] [--reload]` | service worker 重启 | `--reload` 模式不 kill 进程，只重载 prompt 模板 |
| `check-project-onboarding <project>` | 新被管项目 / PB bootstrap 前的**只读**预检 | 检 git root 独立性、slash 命令可解析、状态层目录、ignore 规则等；只报不改 |

> **为什么不用 tmux 自带的 `choose-tree`**：它只能按 index / name / time 排序
> （man：`-O` 只接受这三种），**做不到自定义分组**。会话上到几十个之后，人要找的是
> 「哪个是 AGENT、哪个是服务、哪个是某项目的 worker」，而不是「按名字排第几」——
> 分层是这个问题的答案，`choose-tree` 结构上给不了。

命令级 canonical SOP 见 `sop/{butler,dispatch,dispatch-prep,peek,revive,done,project-butler,project-closeout,task-agent,chore-monitor}.md`。

## State 与 Git helpers

| 工具 | 用途 |
|---|---|
| `board <sub>` | **board 操作单一顶层入口**：`register` / `refresh` / `move-history` / `set-summary` / `upsert` / `sweep` / `drift-fix`。函数层与实现体在 `scripts/lib/board/` |
| `board drift-fix [--dry-run]` | 直接比对 tmux 与 board，处理 A/B/C/D 四类机械偏移；**预检失败零写入** |
| `worker-finalize-board` | 可验证里程碑/收工时同步 task、status、summary、commit 和可选 notification（`--talk-butler` 顺手回报派单人） |
| `worker-closeout-scan` | 收工前**只读**汇总 diff/state 候选，结果需 worker 自己核对 |
| `stamp-append <file\|butler> "<内容>"` | 用**现场时间**顶插 append 现有 decisions/notifications 事件流，杜绝脑补时间漂移 |
| `changes-append <central\|<project>> "<标题>"` | 按派单归属路由 append 公共或项目 `claude_changes.md`，超阈自动切片归档 |
| `gen-pb-handoff <project>` | 派一次性 worker 合成 8 段 PB 交接文档 |
| `dispatch-prep-scout` | 派单摸排 + prompt 骨架 |
| `${GIT_WRAPPER}` | 独立 Git root 的只读命令、白名单 `add-commit`、危险操作阻断与部署 push 边界 |

> **board 单入口的由来**：早期是 `board_register` / `board-upsert` / `board-sweep` /
> `board-drift-fix` 四五个顶层名并存，调用点散落在 daemon、commit 钩子、SOP 文档里，
> 改一个语义要追七八处。收敛成 `board <子命令>` 之后，顶层只有一个名字，
> 实现体统一在 `scripts/lib/board/`，旧名保留薄 shim 转发不进 launcher。

## 监督与自动批

| 工具 | 用途 |
|---|---|
| `sentinel` | 统一 daemon CLI：`register <session> <L0\|L1\|L2> [F<n>]` / `set-trust` / `set-freq` / `restart`。改的就是 tmux 名后缀 |
| `sentinel-daemon` / `-keeper` | 主循环与 15s 自动 respawn wrapper |
| `chore-monitor-*` | Pattern 5 轨 A 的自动化套件（board-sweep / drift-auto-fix / doc-archive-sweep / route / tick 等），daemon 与 chore-monitor 内部调用 |
| `classify-cmd` / `data/safe-cmd-rules.json` | 权限框安全分类规则集，daemon 自批的判据来源 |
| `mcp-detect` / `mcp-reconnect` / `data/mcp-mute-rules.json` | MCP 连接检测与重连 |

> ⚠️ 改了 daemon / `tspawn` / board 等运行时核心后，**存量 daemon 仍在跑旧代码**，
> 必须 `sentinel restart` 才生效（pidfile 类改动尤其如此）。

## 公共库

| 库 | 责任 |
|---|---|
| `scripts/orchestra-env.sh` | root/workspace/bin/agent 部署参数与路径校验（三层求值：自定位 → `orchestra.local.conf` → `${VAR:-默认}`） |
| `scripts/prompt-transport.sh` | 统一 prompt snapshot、fingerprint、tmux buffer 回读、界面分类与 fail-closed submit |
| `scripts/resolve-target.sh` | exact-first target 解析与发送围栏 |
| `scripts/lib/board/` | board 稳定逻辑主键、项目历史路由与安全写原语 |

## opt-in / 环境相关

`orchapi` / `orchapi-token-load`（REST API curl wrapper，`init.sh` 询问是否安装）、
`sshfs-check` / `sshfs_healthy.sh`（sshfs 环境健康检查，非 sshfs 部署可忽略）、
`jsonl-status` / `myjsonl` / `jsonl-tail-probe`（会话记录反查，仅作**可选考古**用途——
不写入 board 作为恢复凭据，不在运行时之间转换）。

## 不属于本层的东西

宿主运维工具（ssh wrapper、文件传输、构建发布等）是**对应宿主/项目的业务工具**，
不是第二套会话生命周期，也不在本模板内。使用前按项目自己的 `ORCHESTRA.md` 确认授权。
