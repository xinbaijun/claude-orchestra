# Claude 协作工作流总览

> 本文件是工作流的**地图**，不是规则本体。规则本体在 `ORCHESTRA.md`。
>
> **谁需要读：**
> - `/butler` 启动时必读（Step 1），确保管家清楚整个机制
> - 新加入项目的 Claude 对话可以读这里快速理解整体设计
> - 用户随时翻阅，快速回忆整个流程
>
> **更新原则：** 如果工作流真的变了，更新本文件 + 同步更新 `ORCHESTRA.md` 中的规则段。两者不一致时，**以 `ORCHESTRA.md` 为准**。

---

## 🎭 两种对话角色

```
默认（不打任何命令）  →  工作 Claude    实操：写代码 / 调试 / 接 API
打 /butler            →  管家 Claude    彻底只读：汇总状态 / 给建议 / 派活
                                       + 帮你开新工作对话（起 tmux session / 启 cc / rename）
                                       绝不动任何 git tracked 文件
                                       任何文件编辑都派 chore-runner 或专门 worker
                                       例外：.prompts/*.md 派单 prompt + plan mode 下的 plans/*.md
                                       例外：docs/ai-workflow/butler_decisions.md（管家自己 append 决策）
```

**不可就地切换。** 在管家里想干活 → 让管家先生成交接 prompt + 帮你开新工作对话。

---

## 🖥️ 终端架构：tmux + 一任务一 session

**为什么用 tmux**：服务器侧 session 持久化。本地 SSH 断 ≠ Claude 死；明天 `tmux attach -t <name>` 一切回来。

**一任务一 session**：每开一个新任务就 `tmux new -s <task-name> -d` 起一个 detached session。**不要**在已有 session 里 `tmux new-window`（同一 session 多 client attach 时窗口光标和输入会同步，多窗口工作时互相打扰）。

**从本地 attach**：`tmux ls` 看任务清单，`tmux attach -t <task-name>` 进想要的那个。多终端窗口可同时挂不同 session，互不干扰。

**关键约定：**

- **CC 命令是 `${CLI_CMD}`**（init.sh 配置）。所有自动化脚本和交接 prompt 里都用 `${CLI_CMD}`
- **tmux session 名 ≡ CC `/rename` 名**：ASCII 限定（小写英文 + 短横线 2-4 词，如 `login-thirdparty-bottom`）。tmux 对中文 session 名容忍度差
- **总览靠 session_board.md**：`tmux ls` 只看到 session 名，要看每个对话在干啥/卡哪去 `docs/ai-workflow/session_board.md`
- **关机不收摊**：晚上 `Ctrl+b d` detach 即可

---

## 🔔 等用户输入时的标签页红点提示（BEL 链路）

**痛点**：4-5 个工作对话同时跑，Claude 等权限弹框 / 等用户回复时**没外部提示**，用户切到别的 tab 干别的就漏了。

**链路**：

```
Claude 等输入（权限 / 闲置）
  └── Notification hook（.claude/settings.json）触发
        └── printf '\a' > /dev/tty （兜底 >&2）
              └── tmux 收到 bell（bell-action any）
                    └── 外层终端（Tabby / iTerm / WT）标签页红点 / 系统通知
```

**服务器侧已配好**（`scripts/install.sh` 跑过即生效，重装幂等恢复）：

- `.claude/settings.json` 配 Notification hook，matcher `permission_prompt|idle_prompt`
- `~/.tmux.conf` 加 `set -g bell-action any` + `set -g visual-bell off`

**外层终端配法**：

- **Tabby**：Preferences → Terminal → Terminal bell → 选 **Audible**（推荐多 worker 场景）或 **Visual**（容易错过 1 秒蓝点）
- **iTerm2**：Preferences → Profiles → Terminal → 取消 **Silence bell** + 勾 **Show bell icon in tabs**
- **Windows Terminal**：settings.json 加 `"bellStyle": "window"` 或 `"taskbar"`

---

## 🔄 工作流生命周期（4 阶段）

### 阶段 1 — 开新工作对话

**两种路径**：

**路径 A（推荐）：管家帮你开门**

```
用户   →  打 /butler 进管家对话
管家   →  Step 1-3 输出全局摘要，告诉用户应该接什么任务 / 阻塞在哪
用户   →  「就接 X 任务」或「开新任务 Y」
管家   →  /dispatch <任务>，由派单 SOP 接管：
          ① 摸排 → 反问 → 写 prompt → tspawn 起 worker
          ② worker 起来后自己 /rename + upsert session_board（Step 0.5）
用户   →  attach 过去看进度：tmux attach -t <name>
```

**路径 B：直接开新对话**

```
用户   →  tmux new -s <name> -d → ${CLI_CMD} → /rename <name>
工作 Claude →  读 4 个状态文件 + upsert session_board.md（开头注册）
用户   →  贴 prompt 或直接开始描述任务
```

**工作 Claude 开头读的 4 个文件**（按顺序）：

| 顺序 | 文件 | 干什么 |
|---|---|---|
| 1 | `ORCHESTRA.md` | 规则真相 |
| 2 | `docs/ai-workflow/pending_tests.md` | 该测但还没测的 |
| 3 | `docs/ai-workflow/resume_here.md` | 上次没干完的，最上面那条 |
| 4 | `docs/ai-workflow/pending_questions.md` | 还没答的问题 |

→ 简短告诉用户：上次做到哪、有没有待答、有没有该测的、想接哪个任务。

---

### 阶段 2 — 干活中

| 情境 | 工作 Claude 该做的 |
|---|---|
| 写代码前 | 看 common/ 组件复用 → 列计划等用户确认 |
| 遇到要用户拍板的问题 | 对话里问 **同时** 写到 `pending_questions.md` |
| 改了代码但当场没法测 | 写到 `docs/ai-workflow/pending_tests.md` |
| **每次改完代码（任何 Edit/Write 调用）** | **必须执行 commit** + 顺手 upsert `session_board.md` 自己那行 |
| 执行 commit 时 | 顺手做一次"会话名偏离检查" |

---

### 阶段 3 — 里程碑落盘（无独立命令）

工作对话改完代码后**容易忘 commit / 待测 / 待答**。这件事不再有独立的 `/catchup` 命令，
而是并进「每个可验证里程碑」的常规动作：

```
运行相称检查 → 按白名单 commit → upsert session_board 自己那行
→ 该登的待测登 pending_tests / 该问的问题登 pending_questions
→ 等待、阻塞或换手时，把「做到哪、卡在哪、下一步、owned dirty、验证状态」写进 resume/handoff
```

判据是**新的会话应能只靠这些文件继续**。

> **为什么退役 `/catchup`**：它做的是 `/done` 前几步的一个不完整子集，于是两头不靠——
> 想收尾的人打了它还得再打 `/done`，只想 commit 的人不需要走一个 3 步流程。
> 把「里程碑落盘」写成常规纪律比包装成命令更管用。

---

### 阶段 4 — 收工 `/done`

**触发方式只有一个（源项目 2026-07 口径收紧）：**

- 用户显式打 **`/done`**（或中文别名 `/收工`）。口语结束话语一律不触发，不做语义猜测——最多回一句「要收尾请打 /done」然后待命。

**强制走 8 步**（详见 `sop/done.md`）：

```
0. （推荐）worker-closeout-scan 前置摸排
1. 更新中央 claude_changes.md（推荐 changes-append central；只写不读）
2. 更新 pending_tests.md（新增待测 / 测毕翻勾移已测段）
3. 检查 resume_here.md（没干完进栈 / 干完出栈）
4. 检查 pending_questions.md（新问题编号占位入队 / 答完出队）
5. （已裁撤，编号占位——全流程零等待点，不主动问补漏）
6. 工作日志 + 执行 commit
7. worker-finalize-board 一行（board upsert + notifications append）
8. 回报派单人（--talk-butler / talk 一条，含 session/commit/成果/jsonl 四要素）→ 等派单人 kill-worker 收回，不自 kill
```

---

## 📂 文档地图

```
${PROJECT_ROOT}/
├── CLAUDE.md                              ⭐ 薄加载入口（只 include，不定义规则）
├── ORCHESTRA.md                           ⭐⭐ 公共制度 canonical（工作流真相在这）
├── PROJECT.md                             项目自己的事实（技术栈/目录/铁律/坑）
│
├── sop/                                   ⭐ 各命令 canonical 语义（真身）
│   ├── done.md                            8 步收尾
│   ├── butler.md                          管家 5 段只读总结
│   ├── dispatch.md                        6 步派单（仅管家）
│   ├── dispatch-prep.md                   chore-runner 侧摸排起 prompt
│   ├── peek.md                            4 步巡视（仅管家）
│   ├── revive.md                          救活已 kill 的 worker
│   ├── project-butler.md                  项目管家（PB）专属 SOP
│   ├── project-closeout.md                PB 阶段收工（整项目封存）
│   ├── task-agent.md                      任务代理人（AGENT）专属 SOP
│   └── chore-monitor.md                   小活监督员（Pattern 5 轨 A）
│
├── .claude/
│   ├── settings.json                      Notification hook + 通用 allow rules
│   ├── settings.local.json                项目个人配置（.gitignore，init.sh 生成）
│   └── commands/                          薄壳入口（中英双语，全部指向 sop/ 真身）
├── .agents/skills/                        并列薄入口（其它运行时用，同样指向 sop/）
│
├── orchestra.local.conf                   每台部署差异参数（init.sh 生成，不入 git；样例 .example）
├── scripts/                               工具链源码（重装 → `bash scripts/install.sh` 一键恢复）
│   ├── orchestra-env.sh                   统一参数点（脚本 runtime source 取参，根自定位 + conf override）
│   ├── install.sh                         往 /usr/local/bin/ 装薄壳 launcher
│   ├── tspawn                             一键 spawn worker
│   ├── tpush                              push prompt 到现存 worker（权限框防呆）
│   ├── revive                             cc --resume 救活 + 自动搬板
│   ├── jsonl-status                       反查 cc jsonl mtime 拿活跃度
│   ├── myjsonl                            当前 cc 进程 jsonl UUID
│   └── work_log                           git log dump 工作日志原料
│
└── docs/
    ├── reference/                         参考层（不默认读，需要时 grep）
    │   ├── tool-index.md                  工具全表
    │   └── orchestra-internals.md         daemon 档位 / transport / Git 机制细节
    └── ai-workflow/                       AI 协作基础设施（流程状态物化）
        ├── README.md                      目录索引
        ├── workflow.md                    本文件（工作流总览）
        ├── resume_here.md                 未完成任务索引（栈，新在上）
        ├── pending_questions.md           待用户拍板的问题（队列）
        ├── pending_tests.md               待测试队列（真机/iOS/Android/长跑）
        ├── session_board.md               活跃对话面板（5-10 分钟粒度灰盒）
        ├── notifications.md               worker /done → 管家 push 渠道（append-only）
        ├── butler_decisions.md            管家决策 audit trail（append-only）
        ├── claude_changes.md              变更历史档（只写不读，changes-append 写入）
        ├── known_pitfalls.md              域特定坑点库
        ├── tasks/<task-id>.md             《委托书》账本（配了 AGENT 的任务才有）
        ├── <project>-decisions.md         各 PB 的项目内决策流（append-only，PB 项目才有）
        ├── <project>-PB-handoff.md        PB 换代交接底座（gen-pb-handoff 生成/刷新）
        └── <project>-claude_changes.md    项目层变更档（PB 派的子 worker 写）
```

**9 个状态文件的生命周期对比：**

| 文件 | 结构 | 何时写 | 何时清 | 归档 |
|---|---|---|---|---|
| `workflow.md` | 文档 | 工作流变更时 | — | — |
| `resume_here.md` | 栈 | 任务中止时 | 任务完成时 | 不归档 |
| `pending_questions.md` | 队列 | 对话里遇到时 | 答完勾掉，定期清 | 不归档 |
| `pending_tests.md` | 队列 | 改完代码当场没法测 | 测过即删 | 不归档（事实由 git 见证）|
| `session_board.md` | 表格 | 开头注册 + commit / 里程碑 / 挂起 / done 时 upsert | 完工搬历史活跃段 | 不归档 |
| `notifications.md` | append-only 事件流（栈，新在上） | /done Step 7（仅完工分支 `--notify`） | 不修改过去条目 | 超 5000 行归档 |
| `butler_decisions.md` | append-only 事件流（栈，新在上） | 管家决策当下自己 Edit append（白名单例外；推荐 `stamp-append butler`） | 不修改过去条目 | 超 5000 行归档 |
| `claude_changes.md` | append-only 历史档（**只写不读**，新在上） | /done Step 1（推荐 `changes-append central`） | 不修改过去条目 | 写入时超阈自动归档切片 |
| `known_pitfalls.md` | 知识库 | 撞到坑事后写 | 修了挪「已不再相关」段（不删） | 不归档 |

---

## 📐 强制规则速查

ORCHESTRA.md 写死的强制行为，所有运行时的所有会话都遵守：

| # | 规则 | 触发 | 后果 |
|---|---|---|---|
| 1 | **强制 /rename Step 0** | 新任务交接 prompt 必须把 `/rename <name>` 拎成独立 Step 0 | 不能塞标题行；board 主键用剥后缀的稳定基名 |
| 2 | **强制执行 commit** | 任何一轮有 owned 交付改动（含新建的 untracked） | 回复结尾必走"💾 计划 commit" 并真的落地；除非用户明示稍后统一 commit。**「等待 reviewer」不是 opt-out** |
| 3 | **会话名偏离检查** | 执行 commit 时 | 主题**完全**切到另一件事才提议 rename / 新开；正常范围扩展不算偏离 |
| 4 | **session_board.md upsert** | 会话开始 / commit / 可验证里程碑 / 挂起 / 收工 | 不写就触发 board 落后 |
| 5 | **时间戳现场取 + 偏移自检** | 任何带时间字段的写入前 | 用 `orch_now`（或 `TZ=${TZ_SPEC} date '+%Y-%m-%d %H:%M'`）；`%z` 不等于 `${TZ_OFFSET}` 即取时失败，**停止写入并上报**，禁止脑补 |
| 6 | **白名单 stage** | 每次 commit | 只列显式 owned 路径；禁止 `add .` / `add -A`；工作流元数据走 sweep 例外并附 trailer |
| 7 | **实现者不自审** | 申请验收时 | 必须先 commit 并以 SHA 交独立 fresh reviewer；owned 路径不得残留未提交内容 |

---

## ⌨️ Slash 命令速查

| 命令 | 中文别名 | 用途 | 步骤数 |
|---|---|---|---|
| `/done` | `/收工` | 收尾会话，写日志，执行 commit（只认显式触发；尾步回报派单人等收回） | 8 步 |
| `/butler` | `/管家` | 进只读模式，看全局，给建议 | 1+5+建议+5 步 |
| `/peek` | `/巡视` | **仅管家可用**。轻量看每个 worker 状态 | 4 步 + 板漂 check + butler_decisions batch commit |
| `/dispatch <任务>` | `/派单 <任务>` | **仅管家可用**。标准化派单 | 6 步 |
| `/project-butler` | `/项目管家` | PB 专属 SOP（命名空间/派单回收/换代/上下文卫生） | SOP |
| `/project-closeout` | `/项目收工` | PB 阶段收工：清子 worker → 刷 handoff → 等管家收 | 7 步 |
| `/task-agent` | `/任务代理人` | AGENT 专属 SOP（委托书/四红线/四票据/直接指挥） | SOP |
| `/revive` | `/复活` | 救活已 kill 的 worker | SOP |
| `/dispatch-prep` | — | chore-runner 侧摸排起 prompt | SOP |
| `/chore-monitor` | — | 小活监督员（Pattern 5 轨 A，可选） | SOP |
| `/rename <name>` | — | 运行时内置，改 session 名 | — |

> `/catchup`（`/盘点`）与 `/daily`（`/日报`）已退役，理由见上方「阶段 3」与本文件末尾。
> 所有命令的**真身在 `sop/`**；`.claude/commands/` 与 `.agents/skills/` 只是并列薄壳。

---

## ⌨️ tmux 键位速查

| 键位 | 作用 |
|---|---|
| `tmux new -s <name>` | 起 session |
| `tmux attach -t <name>` | 接回 session |
| `tmux ls` | 列 session |
| `Ctrl+b d` | detach（保活退出）|
| `Ctrl+b &` | 杀当前 window（确认）|

---

## 🔗 会话名 ↔ 任务关联机制

为了关机重开后能找回当时的对话，**每条 resume_here 条目都带「Claude Code 会话名」字段**。

**操作约定：**

1. 开新任务 → 一开始就 `/rename <任务简称>`（小写英文 + 短横线 2-4 词）
2. Claude 写 resume / session_board 条目时把这个名字填进字段
3. 关机重开 → 看 session_board.md 知道每条任务在哪个 session 里 → `tmux attach -t <name>`

**两条恢复路径都通：**

- **要老对话上下文** → tmux attach 续上
- **不要老上下文（推荐，对话越长越漂）** → 新 session → `/butler` 帮你整理 resume 条目成 prompt → 复制喂新工作对话

**Claude 能读到自己的 session 名**：cc 把 `/rename` 结果作为消息注入对话上下文，工作 Claude 能实时看到当前会话名，所以"偏离检查" / "session_board upsert 主键" 都能工作。

---

## 🛡️ 权限闸门

`.claude/settings.json`（团队共享，进 git）+ `.claude/settings.local.json`（个人配置，不进 git）：

| 类别 | 行为 | 例 |
|---|---|---|
| **allow** | 不打扰 | `tmux ls` / `tmux capture-pane` / `tspawn` / `tpush` / `jsonl-status` / 只读类 |
| **ask** | 每次弹框确认 | `${GIT_WRAPPER} commit` / `${CLI_CMD}` 启动 / 写文件 |
| **deny** | 直接拒绝 | `rm -rf` / `${GIT_WRAPPER} push --force` / `${GIT_WRAPPER} reset --hard` |

---

## ⚠️ 几个易踩坑

| 坑 | 解 |
|---|---|
| 期待口语「收工/先到这」触发收尾 | 已废除语义触发（误触发/漏触发两头坑）。收尾**只认显式 `/done`** |
| 旧对话不会 upsert session_board | 显式让它重读 `ORCHESTRA.md`，或直接给它 `board register` 一行 |
| 管家对话想动任何文件 | 拒绝；派 chore-runner（小修）或新开 worker（大活）。管家彻底只读 |
| resume_here.md 全部条目灌进上下文 | 新对话先告诉 Claude 要做哪个，只取那一条作为工作上下文 |
| slash command 中文名失败 | sshfs 偶发；用 ASCII 别名 |
| workflow.md 和 ORCHESTRA.md 不一致 | 以 ORCHESTRA.md 为准；workflow.md 是地图，ORCHESTRA.md 是法典 |
| ORCHESTRA.md 和 sop/ 不一致 | 命令语义以 `sop/` 为准；薄壳（`.claude/commands` / `.agents/skills`）永远不是真相 |
| 多对话同时改同一个流程文件冲突 | 暂无文件锁，靠 Edit 工具"File modified since read"兜底重试 |

---

## 🤖 Agent 子代理 vs tmux worker 速查

cc 的 Agent 工具（subagent）和 tmux worker 不是替代关系，是**嵌套关系**——
worker / PB 手里都能拿 agent 当"一次性望远镜"。选错会烧调用方上下文。

**机制**：agent 在独立 context window 跑（过程不占调用方），但 final result 作为
tool result 回流进调用方（占）。**agent 省「过程」不省「结论」**。

| 你要干的活 | 用什么 | 一句话理由 |
|---|---|---|
| 读一堆文件 / 审计 / 摸排，回紧凑结论 | **agent** | 冷入口 + 过程 verbose 结论紧凑，过程不回流 |
| 判卷 verifier（读代码截图 → PASS/FAIL+几条） | **agent** | 结论紧凑 |
| 读大 spec / inventory 抽 1-2 个点 | **agent** | 冷入口、抽取式 |
| 建页 / 建组件 / 结论本身就 >10k 的活 | **worker** | agent 宽通道把大结论全砸回你；worker 窄通道只回摘要 |
| 长跑 / 跨多轮 / 要可监督可救活可留痕 | **worker** | agent 一次性闭环撑不住 |
| 数据已在你热上下文里，只是要整理 | **inline 自己干** | agent 重读=净亏 |
| 一批 verbose 循环（派→收→验→整合）要管 | **协调 worker** | verbose 留它，只回你拍板点（蒸馏 worker 模式） |

**判断口径**：一个动作会不会让 >10k token 过程性内容回流进调用方上下文？
会 → 插蒸馏层（worker / 协调 worker / 落盘让 worker 读）；不会（结论几行）→ agent 或 inline。

---

## 🚫 这套工作流不解决什么

避免错觉，列出来：

- **不解决：长对话注意力漂移**——只能靠显式 `/done` + 规则层瘦身（正文只留改变每一轮行为的规则）兜底
- **不解决：多对话真正并行修改同一文件**——靠管家定期检查，不靠系统层文件锁
- **不解决：工作 Claude 在管家模式偶尔主动想动手**——靠 `sop/butler.md` 顶部硬约束 + 用户警觉
- **不解决：用户彻底不写文档**——这套系统的真相在文档里，没文档就没真相
- **不解决：自动化开门礼时序故障**（cc 启动慢 / send-keys 错位）——tspawn 内置 poll 等就绪 + timeout；失败老实报，让用户切过去手动救场
