# claude-orchestra

> 多 worker 并行的 Claude Code 工作流方法论 — 附一份参考实现。

从一个真实项目 35 天 / 8000+ commit 的 dogfood 迭代里长出来。**这个 repo 主要传递的是"使用方法"**（10 个核心 Pattern），代码是参考实现，可整套 clone 也可只拿走 1-2 个 pattern 在你自己的 repo 手动复刻。

---

## What & Why

**痛点**：单对话 Claude Code 跑久了上下文会漂、被压缩；多对话并行起 3-5 个又容易忘了哪个在干啥 / 哪个该测 / 哪个等用户回话；跨天回来更是抓瞎。

**解决思路**：

- **真相在文件里不在对话里** — 任何未登记的状态视为不存在
- **管家 vs 工作 Claude 角色分离** — 一个对话只做全局总结 + 决策，其它对话只干自己那摊活
- **append-only 事件流** — worker 完工 / 管家决策 / 通知都追加不修改，留 audit trail
- **dogfood 迭代** — 工作流自己用自己跑出来，每次改 SOP 都有真实 case 背书

读完下面 10 个 Pattern，你可以：

- **装成 skill**：把 `skill/claude-orchestra/` 拷进你项目的 `.claude/skills/`，让你的 AI 按你的项目习惯接进去（自包含，不用 clone 本仓、不用 tmux）
- **轻量借鉴**：抄 1-2 个 pattern 手动复刻，最低门槛是建几个 markdown 文件 + 在规则文件里加一段读法
- **全套复用**：clone + `bash init.sh -y` 装一套（详见底部「想直接试」段）

---

## 10 个核心 Pattern

### Pattern 1: butler / worker 角色分离

**做法**：起一个固定 tmux session 当**管家 Claude**，硬约束「**只读总结 + 决策派活 + append-only 写日志**，不动业务代码不 commit」；其它任务 session 是**工作 Claude**，专注自己那一摊。管家通过读状态文件 + tmux capture-pane 拿到全局视图。

**为什么有效**：单 Claude 同时做"全局调度 + 写代码"会漂；分离后管家上下文只装"决策与状态"，工作 Claude 上下文只装"当前任务"，各自远不到压缩阈值。

**自己怎么借鉴**（不装本 repo）：
- 在你的 `ORCHESTRA.md` 加一段"管家 vs 工作角色"说明 + 硬约束清单
- 起一个 tmux session 命名为 `manager` / `butler`，跑 Claude Code
- 在 `manager` 对话里开头说一句"你是管家，本会话只读总结不动代码"，让 Claude 自己守约束
- 别的活全开新 session

### Pattern 2: append-only 事件流

**做法**：两个永不修改过去条目的文件 —

- `notifications.md` — worker 完工/中场状态推送给管家
- `butler_decisions.md` — 管家做决策当下立即 Edit append 自己留痕（默认 `⏳` 待验收，用户口头说"验收 14:50 那条"管家自己改 `⏳` → `✅`）

新条目永远加在「通知流」段顶部，看头 N 行就拿到最新 N 条，不需要 tail。

**为什么有效**：改写历史 = 上下文不可信。append-only 让任何时刻的 git diff 都是"新增了什么"，跨天回顾 + 老板对账 + 日报对账都靠这两个文件。

**自己怎么借鉴**：
- 新建一个 `worker_log.md` 头部写「最新在上 / 永不修改过去」schema
- 让 worker 完工时 Edit 在顶部 append 一行（不用 tpush 不用 Bash）
- 想要管家决策审计加第二个 `butler_log.md`，同 schema

### Pattern 3: 板漂自动检测 + worker 自注册

**做法**：`session_board.md` 维护一张「当前活跃对话」表（session 名 / 当前任务 / 最后活跃 / 状态 / 备注）。两个机制保持新鲜：

- **worker 自注册**（Step 0.5）：新 worker `/rename` 完**立刻**自己 upsert 一行，不等管家预登记
- **板漂检测**（`/peek` 跑 `tmux ls` vs board 一致性 diff）：3 种异常（tmux 有 board 无 / board 有 tmux 无 / 时间戳过期）自动派 chore-runner 补登记

**为什么有效**：管家预登记会触发 scope creep（管家越界改业务文件），worker 自注册 + 兜底巡检最稳定。

**自己怎么借鉴**：
- 在你的 `docs/` 加 `session_board.md` 单表
- 在 `ORCHESTRA.md` 加一段"开新对话 Step 0.5 必须 upsert 一行"
- 每周手动跑 `tmux ls` 对账（不必上 daemon，少 session 量级人眼足够）

### Pattern 4: 真相在文件里不在对话里

**做法**：5 个状态文件覆盖所有"对话过程中产生但容易丢"的状态：

| 文件 | 装什么 | 何时写 | 何时清 |
|---|---|---|---|
| `resume_here.md` | 未完成任务栈 | 中止 / 收工 | 任务做完即删 |
| `pending_questions.md` | 待用户拍板的问题 | 对话里问的同时 append | 答完勾掉挪解决记录 |
| `pending_tests.md` | 改了代码当场没法测的真机/iOS/Android/长跑项 | 改代码当场 | 测过即删 |
| `session_board.md` | 当前活跃对话表 | 开头 + commit / 盘点 / 收工 upsert | 完工搬「历史活跃」 |
| `known_pitfalls.md` | 域特定坑点库 | 撞到诡异问题事后写 | 修了挪「已不再相关」段（不删） |
| `claude_changes.md` | 变更历史档（**只写不读**） | 完工时 append（`changes-append`） | 写入时超阈自动归档切片 |

**为什么有效**：Claude 注意力会漂，对话会被压缩，唯一可信的状态是文件。所以任务中止 / 切上下文 / 阻塞 / 完工，**必须物化到对应状态文件**才算"做了"。

> 「只写不读」是后来收紧的口径：changes 类历史档只在完工时 append，**开局不默认读**（省固定开局成本），需要近期改动上下文时再按需 grep。配套 `changes-append` 写入时自动检查行数、超阈自动切片归档，彻底去掉"定期人工归档"这个维护动作。

**自己怎么借鉴**：
- 在你 repo 新建 `docs/ai-workflow/` 目录 + 6 个空文件 + 各自 schema header
- `ORCHESTRA.md` 顶部加一段"每次会话开头按顺序读这几个地方"（历史档除外）
- 强制规则：任务中止前必须 append `resume_here.md`，不准只在对话里说"先这样"

### Pattern 5: 小活不破戒（两种实现，按规模选）

管家硬约束不能 commit / Edit 业务文件 / 派新 worker，但很多"明摆着的小活"（一次性 SOP 文档小改 / 单文件 audit / 修 typo / 紧急救火）开新 worker 太重。怎么兜住这层、让管家保持纯粹决策角色不破戒，有**两种实现，按你的规模选**：

**轨 A — chore-runner 常驻小弟（轻量起步，推荐 token 紧 / 不想上 daemon 的项目）**

派 1-2 个**长期共生**的 service worker（跟普通 worker 一任务一 session 模型不同，长期挂着）：

- **chore-runner 小弟** — 干所有不值得开新 worker 的小活。**不走 /收工 SOP**；接活 = 管家 tpush → 干 → append `notifications.md` → 等下一个 tpush
- **chore-monitor 监督员**（可选）— 收到 sentinel 通知撞框时按「安全清单」自动批 / push 管家

借鉴最低门槛：不上 sentinel 也行，只起一个 chore-runner 长期挂着；在 `scripts/.prompts-templates/chore-runner.md` 写它的硬约束；管家想委托小活 → tpush 一个 prompt 文件给它。slash 见 `/dispatch-prep`（chore-runner 收 brief → 摸排 → 填 prompt）。

**轨 B — daemon 接管 + 即用即抛 fresh L0（进阶推荐）**

跑到一定规模后**取消了两个常驻 service worker**，改成：

- **纯机械 board 维护**（完工 ⚪ 自动 kill / stale 搬历史 / 时间戳漂移修正 / 板漂自愈）由 daemon 周期脚本（`board sweep` / `board drift-fix`）接管，全程无 LLM
- **撞框处理** 由 sentinel daemon 直接做（safe 清单自批 / 不安全直接 PUSH-BUTLER，见 Pattern 6），不再经一个常驻 monitor cc 中转
- **真要委托小活** 时，管家**写一份薄 brief 直接 `tspawn` 一个 fresh L0 一次性 worker**（小活自起草自执行），干完即 kill，不留常驻

进阶优势：少 2 个常驻 cc（省 token / 少 hot context 维护）；机械活脚本化后零 LLM 抖动。代价：要把 sentinel daemon 跑起来（Pattern 6）。**实证依据**：两周观测发现常驻 monitor 的 LLM 判断 ~5 次且全是只读自批、零真高危升级 → 砍掉中转，safe 清单 + 管家兜底就够。

**怎么选**：worker 少（≤3）/ 刚起步 → 轨 A 够用且简单；多项目并行 / 想无人值守长跑 → 轨 B。两轨不互斥，可从 A 起步、长大了切 B。

### Pattern 6: 监督 daemon 自动批安全权限框

**做法**：单 daemon (`sentinel`) + keeper wrapper（15s 自动 respawn）。**watchlist = tmux session 名后缀本身**（无独立注册表文件）：daemon 枚举 `^<prefix>` session，按名字尾巴 `-L<n>-F<n>` 解码 **trust 档**（撞框怎么处理）+ **freq 档**（多久扫一次）。没有完整后缀的 session daemon 不管（opt-in）。

worker 撞权限框时按 trust 档分流（**L1/L2 行为已合一**：safe 清单自批 / 不安全直接 PUSH-BUTLER，不再经常驻 monitor cc 中转跑 LLM 判断 —— 实证那层判断几乎全是只读自批、零真高危升级，砍掉省一个常驻 cc）：

- **L0**（service worker / 显式信全档）：秒自动按 Yes，不 extract 不 escalate
- **L1 / L2**（业务 worker）：safe 清单内自批 Enter / 不安全（含 `rm -rf`、`sudo` 类高危否决）→ **PUSH-BUTLER 直连管家**等人决策。L1 vs L2 现仅 throttle cooldown 不同（L1 30s / L2 60s，撞框反应窗口）

freq 档 F0-F4（5s / 8s / 30s / 600s / 3600s）让 daemon 对深 idle worker 自适应降频。

**横幅自动恢复（长跑 worker 必备）**：cc 偶发 5 类服务端/网络临时错误横幅（限流 / `529 Overloaded` / `ECONNRESET` / socket 断 / Stream idle timeout）会停住等人。daemon 检测到 → **指数退避**（30→60→120→240→300s 封顶）后发一段续写 prompt 让 cc 接着干；首次检测先等一个退避间隔给 cc 自身 retry 留机会，横幅消失自动 reset 退避态。安全门控：仅当输入框空闲（末行有空 `❯` cursor）才发，绝不拼到用户半截输入后面；卡横幅的 worker jsonl 冻结时**钉死 F1** 不被误判深 idle 降频冻死恢复。这是纯方法论、与项目无关的硬核能力，无人值守长跑必备。

daemon 自身 fail-fast：sshfs 健康连挂 5 次或 flock 连挂 10 次 → exit 99 自杀（keeper 抓到判定致命停 respawn 写状态文件）。daemon 主 tick 末尾 atomic write `var/sentinel/state.json`（含 cc 上下文 token），`peek` 直接读不重新 scrape。

**为什么有效**：散在多处的 N 个 watchdog-light bash 进程难 debug 难重启，统一成单 daemon 后可观测可重启；watchlist 收敛到 tmux 名后缀后零状态文件漂移（kill session 即自动剔除）。safe 清单自动批掉 95% 的 Read/Glob/Grep/git status 安全框 + 5 类横幅自愈，用户只看真危险的。

`sentinel register <session> <L0|L1|L2> [F<n>]` 改的就是 tmux 名后缀；`set-trust` / `set-freq` 同理。

> **两层命名（治后缀漂移）**：`-L<n>-F<n>` 后缀只活在 **tmux 真名**（daemon 物理层单一真相，会随自适应降频漂）。**board / 工具 / 文档 / 对话间一律用剥后缀的「基名」**（`board-name.sh` 的 `board_basename` normalize，幂等）。否则以"带后缀全名"做 board 主键的地方会留同 worker 多变体行。`resolve-target.sh` 是反向（任意/stale 入参 → 当前 live tmux 全名，给 talk/tpush/kill-worker 用）。

**自己怎么借鉴**：
- 用户量少 / worker 少（≤3）可不上 daemon，手动批就够了
- 想要的话**只装一个 `chore-monitor`** 让它定时 `peek` 一圈，撞框场景用 `tmux capture-pane` 看末 30 行手判 — 不强制 daemon

### Pattern 7: in-place 重启 / cc --resume 救活

**做法**：两个工具兜底 cc 崩 / hot context 太大场景：

- `revive <name>` — 一行 cc --resume 救活：until-loop 120s 等 cc UI 真就绪 + 自动 sentinel register + 板自动搬
- `restart-chore [name] [--reload]` — service worker hot context 太大 / 卡 cc parser quirk / prompt 模板改了想重 load 时，一行替代手敲 11 步 tmux 序列。`--reload` 模式不 kill cc 安全

**为什么有效**：Claude Code 偶尔 parser stuck / 内存撑爆 / 用户误触 Kill pane，没救活机制只能从头开新对话丢 hot context。

**自己怎么借鉴**：
- 最低门槛：记住 `cc --resume <jsonl-uuid>` 这条命令 + `~/.claude/projects/-<repo>/` 路径，崩了手动 resume
- 进阶：`myjsonl <name>` 一行反查当前 session 的 jsonl UUID，写到 board 备注里崩了好查

### Pattern 8: 项目管家层级（三层编排，规模化的主体结构）

项目多了以后，真管家一个上下文装不下所有项目的内部细节。**把"项目内的调度"整层下放**：

```
                ┌─────────────┐
                │  真管家 butler │  跨项目决策 / 面向用户 / 提拔与回收 PB
                └──────┬──────┘
          bootstrap ↓        ↑ 静默 pb-lifecycle.log（不刷屏）
        ┌──────────────────────────┐
        │  项目管家 PB（每项目一个）   │  命名空间内派单+回收权 / 项目内拍板
        │  <prefix><project>-PB-*   │  维护 <project>-decisions.md + handoff
        └──────┬────────────┬──────┘
        tspawn ↓            ↓ kill-worker（子 worker report 完等收回，不自 kill）
      ┌────────────┐  ┌────────────┐
      │ 子 worker A │  │ 子 worker B │  只干项目内的活 / report PB
      └────────────┘  └────────────┘
```

**做法**：真管家 `tspawn` 一个 `<prefix><project>-PB-*` 并在 bootstrap prompt 里 Step 0 让它 load `/project-butler`；从此该项目内部的派单、验收、回收、拍板全归 PB，真管家只在两处出现——提拔时记一条 decisions、要看进度时 `/peek`。脚本层护栏：`tspawn` 来源检验让 PB 只能在自己命名空间 `<prefix><project>-*` 内派单（越界 exit 5），不能再提拔别的 PB。

**记录路由（四象限）**：decisions 按谁管（真管家写 `butler_decisions.md`，PB 写自己的 `<project>-decisions.md`）；changes 按谁派（PB 派的子 worker 写项目层 `<project>-claude_changes.md`，真管家派的写中央档）。PB 的生命周期事件（🐣 派出 / 🪦 回收）由脚本静默 append `var/pb-lifecycle.log`，不 talk 刷真管家的屏。

**为什么有效**：三层每层只装自己高度的上下文——真管家装"哪些项目在飞、要不要人拍板"，PB 装"本项目的方案与闸口"，子 worker 装"手头这个任务"。配合 PB 的上下文卫生纪律（verbose 过程插协调 worker 蒸馏，只回决策点，见 `/project-butler` §5.6）和换代机制（`gen-pb-handoff` 派 worker 合成交接文档，新 PB 冷启动 2-3 个文件重建状态），单个 PB 命名空间能跑几十个子 worker 而三层都不爆上下文。

**自己怎么借鉴**：
- 不装本 repo：在你的规则文件里加一段"PB 角色 + 命名空间约定"，起一个 `<project>-PB` session 口头约定它只管该项目，人肉当护栏
- 装本 repo：读 `/project-butler`（SOP 全文）+ `/项目收工`（阶段封存流程）
- **先看长什么样**：`examples/three-tier-demo/` 一套全虚构的真实感文件（bootstrap prompt / PB 决策流 / 换代 handoff / 子 worker brief / 项目板 / 项目层 changes），免安装 5 分钟看懂三层怎么在文件里留痕

### Pattern 9: 规则真相层级（一份 canonical + 一堆薄指针）

**做法**：规则只写一份，其余全是指向它的薄壳。四层各司其职：

```
CLAUDE.md          薄加载入口 —— 只 include，一条规则都不定义
  └─ ORCHESTRA.md  公共制度 canonical（角色/红线/生命周期/Git 纪律/连续性）
  └─ PROJECT.md    这个项目自己的事实（技术栈/目录/部署铁律/坑）
sop/*.md           各命令的 canonical 语义（真身）
  └─ .claude/commands/*  中英双语薄壳，只做路由
  └─ .agents/skills/*    其它运行时的并列薄壳，同样只做路由
docs/reference/*   工具全表与机制细节 —— 不默认读，需要时 grep
```

**为什么有效**：两个独立的问题被同一个结构解决了。

其一是**漂移**。规则散在 N 个文件里各写一遍，改一处就漏三处，最后每个会话读到的是
不同版本的制度。收敛成「一份 canonical + 薄指针」后，改规则只改一处，指针天然跟随；
薄壳里写着「本文件只做路由，不承载规则；任何规则冲突以真身为准」，冲突时无需仲裁。

其二是**开局固定成本**。规则正文是每个会话开局必吃的 token。实测把规则从
600+ 行瘦到 ~200 行后，开局负担降到约 1/3，而**规则遵守率反而上升**——
规则越少越显眼。判据很简单：**改变每一轮行为的规则进正文；查一次用一次的表进参考层**。

**自己怎么借鉴**：
- 不装本 repo：把你 `CLAUDE.md` 里的「工具速查表 / 目录说明 / 机制细节」整段搬到
  `docs/reference/`，正文只留祈使句规则。这一步不需要任何工具，立竿见影
- 判断标准：每条规则问一句「它会改变模型下一轮的动作吗？」——不会的就往下沉
- 装本 repo：`init.sh` 自动把三个模板落位，`sop/` 与两套薄壳已经建好

### Pattern 10: 任务代理人（用户在单个任务上的代理）

**做法**：给一个复杂任务配一个**只装它一件事**的会话（`<归属>-<task>-AGENT`），
依据用户确认的《委托书》推进到 DoD。委托书六段（目标/DoD、边界、口味、保留决策、
升级条件、时限依赖）由**用户与立项调研 worker 逐段共创**，确认后不得改写。

AGENT 的四条红线：**不亲自实现**（唯一可写文件是自己的委托书维护段）、
**不亲自派单/回收**（经管家准入执行）、**不扩大委托**（加项只能向用户提议）、
**不决定验收**（验收决定与 reviewer 委派仍在管家）。

对 AGENT 而言**管家退化成派单与回收工具**：两者只同步「派单请求」与「回收请求」
两类票据，任务内容由 AGENT 直接下达给本卡 worker，管家不再逐条中转。

**为什么有效**：管家的上下文装的是「哪些任务在飞、要不要人拍板」，装不下任何单个
任务的完整意图。任务一旦复杂到「每个里程碑都要回头判断这算不算达标」，管家就被迫在
任务内部反复做代理判断——而它手里并没有用户的完整口味。

早期版本是「AGENT → 管家 → worker」逐条转达，实测管家变成人肉转发器，
既拖慢节奏又在转述中丢细节，而它并没有能力复审任务内部的排序。于是把任务内容的
指挥权整条给 AGENT，管家只留四个真正需要全局视图的介入面：派单、回收、
资源冲突裁决、reviewer 派单与验收路由。

**跟 Pattern 8（PB）的分工**：PB 是**按项目**切分的常设协调者；AGENT 是**按任务**
配置的临时代理，用完即收。两者可以并存——AGENT 向 PB 提派单请求，PB 负责准入与验收。
是否给某个任务配 AGENT **由用户逐任务决定**，不是默认动作。

**自己怎么借鉴**：
- 不装本 repo：给复杂任务先写一页《委托书》（就那六段），起一个会话让它对着这页推进，
  你只在「保留决策」清单命中时才被打扰。光是把「目标/边界/口味/什么必须问我」写下来，
  就能消掉大半的来回确认
- 装本 repo：读 `sop/task-agent.md`（含委托书模板与四类票据表）

---

## 速查表

### slash 命令

所有命令的**真身在 `sop/`**；`.claude/commands/`（中英双语）与 `.agents/skills/`
只是并列薄壳（Pattern 9）。

| 命令 | 中文别名 | 触发场景 | 谁用 |
|---|---|---|---|
| `/butler` | `/管家` | 全局只读总结 + 决策建议 | 管家 |
| `/dispatch <task>` | `/派单` | 派新 worker 起 session 干新活 | 管家 |
| `/dispatch-prep` | — | 收管家 brief → 摸排 → 填 prompt 模板 | chore-runner |
| `/peek` | `/巡视` | 轻量看每个 worker 在干啥 + 板漂 check | 管家 |
| `/done` | `/收工` | worker 完工收尾（只认显式触发；尾步回报派单人等收回） | worker |
| `/revive` | `/复活` | 复活已 kill 的 worker（自动注册 daemon/board） | 管家 / PB |
| `/project-butler` | `/项目管家` | 项目管家专属 SOP（可选高级用法） | 项目管家 |
| `/project-closeout` | `/项目收工` | PB 阶段收工 SOP（清子 worker → decisions 封口 → 刷 handoff → 等管家外部 kill） | 项目管家 |
| `/task-agent` | `/任务代理人` | 任务代理人专属 SOP（委托书 / 四红线 / 四票据） | AGENT |
| `/chore-monitor` | — | 小活监督员 SOP（Pattern 5 轨 A，可选） | chore-monitor |

> `/catchup`（`/盘点`）与 `/daily`（`/日报`）**已退役**：前者是 `/done` 前几步的
> 不完整子集，想收尾的人打了还得再打 `/done`，只想 commit 的人不需要走一个 3 步流程；
> 后者能被 `git log` 直接替代。把「里程碑落盘」写成常规纪律比包装成命令更管用。

### 状态文件

| 文件 | 类型 | 备注 |
|---|---|---|
| `workflow.md` | 工作流总览地图 | 是地图不是规则；冲突以 `ORCHESTRA.md` 为准 |
| `resume_here.md` | 未完成任务栈 | 写到 fresh 会话可直接接手 |
| `pending_questions.md` | 待用户拍板问题 | 对话里问的**同时**登记 |
| `pending_tests.md` | 待测试队列 | 别人登记的不要误清 |
| `session_board.md` | 活跃对话表 | 主键是剥掉 `-L<n>-F<n>` 的稳定基名 |
| `notifications.md` | append-only worker 完工事件流 | |
| `butler_decisions.md` | append-only 管家决策事件流 | 决定形成即写，不攒到末尾补记 |
| `claude_changes.md` | 变更历史档 | **只写不读**，超阈自动切片归档 |
| `known_pitfalls.md` | 域特定坑点库 | 不默认读，排查时 grep |
| `tasks/<task-id>.md` | 《委托书》账本 | 仅配了 AGENT 的任务才有（Pattern 10） |
| `resource-ownership.md` | 共享独占资源台账 | 唯一 writer 是调度者，其余只读；没有独占资源可删 |
| `README.md` | 目录索引 | |

两层路由：`docs/ai-workflow/` 是公共层，`docs/ai-workflow/<project>/` 是项目层。
**状态只维护一份**，不为某个运行时另建 ledger。

### 工具

`scripts/install.sh` 装 launcher 到 `/usr/local/bin/`，全 PATH 直调：

**基础 worker / session 管理**：`tspawn` / `tpush` / `revive` / `jsonl-status` / `myjsonl` / `work_log`

**worker 生命周期 / 巡视**：`peek`（巡视 dashboard） / `look`（瞬瞄单 session） / `talk`（跨对话短消息，带前缀闸防误发） / `approve`（批权限框） / `kill-worker`（完工两件套原子 cleanup：kill-session + board 搬历史；支持基名 fuzzy 唯一命中直杀，多候选才二次确认；PB 回收自动记 pb-lifecycle.log） / `mcp-reconnect`（重连 MCP）

**会话导航**：`hubmenu`（按角色分组的会话选择菜单 —— tmux 自带的 `choose-tree` 只能按 index/name/time 排序，做不到自定义分组；会话上到几十个之后，人要找的是「哪个是 AGENT、哪个是某项目的 worker」，分层是这个问题的答案）

**append-only 状态文件写入**（2026-07 新增）：`stamp-append <file|butler> "<内容>"`（带真时间戳往决策/事件流文件顶插一条——时间戳脚本内 `date` 取，杜绝 LLM 脑补时间漂移） / `changes-append <central|项目名> "<标题>"`（变更历史档 append + 超阈自动切片归档）

> `talk` / `tpush` 默认只放行 `^${SESSION_PREFIX}` 前缀的本项目对话 + 后端白名单（`.orchestra/backend-whitelist.conf`，默认空），防手滑把消息发到别人的 tmux session 污染其输入框；要发外部 session 加 `--force`。

**派单 / 收尾辅助**：`dispatch-prep-scout`（派单摸排 + prompt 骨架） / `worker-closeout-scan`（收尾前置摸排） / `worker-finalize-board`（收尾 board upsert + notifications；`--talk-butler` 顺手给管家发一行汇报——收工尾步回报派单人的主渠道）

**board 操作（单一顶层入口）**：`board register` / `refresh` / `move-history` / `set-summary` / `upsert` / `sweep` / `drift-fix`

> 早期是 `board_register` / `board-upsert` / `board-sweep` / `board-drift-fix` 等七个顶层名并存，
> 调用点散落在 daemon、commit 钩子和 SOP 文档里，改一个语义要追七八处。现在 PATH 上只有
> `board` 一个名字，函数层与实现体全在 `scripts/lib/board/`。
>
> 板写入一律经四道安全闸（awk 退出码 / tmp 0 字节 / 行数突缩 / cp+sync+大小核对再 mv），
> 任一不过就**保持原板不变** —— 裸 `awk > tmp && mv` 在网络文件系统上会静默留下半写入或 0 字节的板。
>
> 板写入是 **Edit-only**（工作流元数据不单独 commit，等下次业务 commit 由 sweep 携带并附
> `Workflow-Sweep` trailer）。`board move-history` 支持 **H2 收工历史分层**：PB 项目子 worker
> 的完工历史按 `.orchestra/projects.conf`（默认空 = 全留根板）路由到 `<project>/docs/session_board.md`，
> 活跃段始终在根板。

**其余管家 helper**：`butler_commit`（显式 commit 决策档；wrapper 没有 `add-commit` 原子动词时自动降级两步走）

**PB（项目管家）层**：`gen-pb-handoff <project>`（派 L0 worker 合成 8 段交接文档，给后继 PB 5 分钟接手）—— 配合 `/项目收工` 用

**监督 / 自动批 / 服务 worker 重启**：`sentinel`（统一 daemon CLI） / `restart-chore` / `sshfs-check` / `chore-monitor-*` 自动化套件（board sweep / drift-auto-fix / doc-archive-sweep / route / tick 等，daemon + chore-monitor 内部调）

**REST API 测试**（opt-in）：`orchapi` / `orchapi-token-load`

详细用法见 `scripts/<name>` 头注释（每个工具自带 usage 段）。

---

## 想直接试

三条路，按你想投入多少选。**推荐从第一条开始。**

### 路 A — 装成 skill（最轻，不改你的项目结构）

把 `skill/claude-orchestra/` 拷进你自己项目的 `.claude/skills/`，然后在对话里说
「把编队工作流接进来」即可。

```bash
mkdir -p .claude/skills
cp -r <本仓>/skill/claude-orchestra .claude/skills/
```

它**自包含**——不需要 clone 本仓、不装脚本、不要 tmux。你的 AI 会先问你
「同时开几个对话、会不会隔天接着做」，据此决定装到哪一档，然后把状态层与规则层
按**你的项目习惯**建起来。已有的文件不覆盖。

**适合**：想先要方法不想要工具链、项目目录已有自己的约定、或者只想拿 1-2 个 pattern。

### 路 B — clone 全套（要 tmux 派单、可靠投递、监督 daemon 时）

```bash
git clone git@github.com:xinbaijun/claude-orchestra.git
cd claude-orchestra
bash init.sh -y     # 零提问，全默认（想逐项过一遍就去掉 -y）
bash scripts/install.sh
```

**别在 `init.sh` 里纠结参数**。所有值事后都能改：部署参数编辑仓根
`orchestra.local.conf`（脚本运行时读取，改完立即生效，不用重跑 init）；
项目事实编辑 `PROJECT.md`。而且你多半是**让 AI 在用这套东西**——把项目情况告诉它，
它自己会调。先 `-y` 装上跑起来，比在这儿逐项想清楚划算得多。

`init.sh` 会把三个模板落位（已存在的不覆盖，重跑不会冲掉你填过的内容）：

| 文件 | 谁维护 | 要不要动 |
|---|---|---|
| `CLAUDE.md` | 模板 | 不用动（薄加载入口，只 include） |
| `ORCHESTRA.md` | 模板 | 不用动（公共制度，升级 `git pull` 即可） |
| `PROJECT.md` | **你** | **要填**：技术栈 / 目录 / 部署铁律 / 项目坑 |

跑完起管家 `tmux new -s manager -d` → `claude` → 在管家对话里打 `/butler` 看全局。

### 路 C — 什么都不装，手抄 1-2 个 pattern

读上面 10 个 Pattern，每个都带「自己怎么借鉴（不装本 repo）」小节。
最低门槛是建几个 markdown 文件 + 在你的规则文件里加一段读法。

想先看**三层编排**（真管家 → 项目 PB → PB 自派子 worker）的真实感文件长什么样：读 `examples/three-tier-demo/README.md`——全虚构、免安装、5 分钟看懂留痕文件怎么串（Pattern 8 的实例）。

完整 setup / 参数解释 / 自定义路径 / Bell 配置见下一段「参考实现详细文档」。

---

## 参考实现详细文档

### 前置

- Linux 或 macOS（Windows 用 WSL2）
- tmux ≥ 3.0
- bash ≥ 4
- Claude Code 已安装（命令 `claude` 或自定义 `cc`）
- git

### init.sh 5-7 个参数

| 问题 | 默认 | 说明 |
|---|---|---|
| `PROJECT_NAME` | `my-project` | kebab-case，写进 `ORCHESTRA.md` / `PROJECT.md` 顶部 |
| 工作区根（`ORCH_WORKSPACE`） | 本仓根 | 状态层/worker cwd 在哪；单仓形态就是仓根 |
| `BUTLER_SESSION` | `manager` | 管家 tmux session 名 |
| `CLI_CMD` | `claude` | Claude Code CLI 命令名 |
| `GIT_WRAPPER` | `git` | git 命令名，可填 wrapper |
| `TZ_SPEC` | 按本机偏移反推 | 取时用的 **POSIX 固定偏移**串（`LOC-8` → `+0800`，符号与偏移相反）。init 当场自检并回显实得偏移 |
| `COORD_LANG` | `中文` | 协调文本统一语言（brief / 纠偏 / handoff / 验收说明） |
| 装 orchapi？(y/N) | `N` | REST API curl wrapper（opt-in） |
| `API_HOST` / `API_PREFIX` / `TEST_ACCOUNT` | — | 仅装 orchapi 时问（`API_PREFIX` 默认 `/v3`，示例 path 用） |

> **为什么时区要单独问一个参数**：所有带时间的状态写入都必须现场取真时间，
> 而 `TZ=Asia/Shanghai` 这类**地区名写法**在缺 zoneinfo 的容器镜像里**不报错、
> 只静默回退 UTC** —— 错误时间就这么安静地写进了 board 和 decisions。
> POSIX 固定偏移写法不查 zoneinfo，宿主和容器里恒定；配套的 `orch_now` 每次取时
> 都核对 `%z`，对不上就 fail closed 拒绝输出，而不是给你一个可疑的时间戳。

`GIT_AUTHOR_NAME` / `GIT_AUTHOR_EMAIL` 静默从你的 `git config` 派生（不额外问），给「自由定制」段自写 git wrapper 时引用。

**参数怎么进系统（2026-07 起两层结构，runtime 参数化）**：

- **脚本层零 sed**：全部 `scripts/*` 开头 `source scripts/orchestra-env.sh` 运行时取参——env.sh 用自身位置定位仓根（`ORCH_ROOT`），读仓根 `orchestra.local.conf`（init.sh 生成，**不入 git**），其余参数 `${VAR:-默认}`。**改参数直接编辑 conf，不用重跑 init；升级 `git pull` 即可，脚本文本从不被本地改写、永远 fast-forward**。全参数注释样例见 `orchestra.local.conf.example`
- **文档层仍 sed 实例化**：`*.md.template`、`sop/*.md`、`.claude/commands/*.md`、`.agents/skills/**`、`docs/**/*.md`、`.prompts-templates/`、`.orchestra/*.conf` 注释是给模型/人读的文本，init.sh 把占位符替换成实值（装机时快照；后来在 conf 改参数，文档示例不会自动跟）
- **两根语义**：`ORCH_ROOT` = 工具链仓根（脚本 / `var/` 运行态）；`ORCH_WORKSPACE` = 被管项目工作区（状态层 `docs/ai-workflow/`、`.prompts/`、worker cwd），**缺省同根**。单仓形态不用管；把工具链装成独立"编队仓"管别的项目仓时，conf 改一行 `ORCH_WORKSPACE=` 即两根分离

init.sh 尾部照旧跑 `scripts/install.sh` 装 launcher 到 `/usr/local/bin/`（exec 转发薄壳，天然兼容 runtime 自定位），生成最小 `.claude/settings.local.json`。

**进阶配置文件 `.orchestra/`（默认空，扁平单项目仓不用碰）**：

- `projects.conf` — H2 收工历史路由表（`<session基名 glob><TAB><board 相对路径>`）。多项目 monorepo 把某 PB 项目的子 worker 收工历史分流到该项目自己的板时加一行；默认空 = 全留根板。
- `backend-whitelist.conf` — `talk`/`tpush` 可通信的后端/外部 session 白名单（每行一个 session 基名）。默认空 = 只能发本项目 `${SESSION_PREFIX}` 前缀对话。

### 工作流生命周期

```
阶段 1 — 开新工作对话
路径 A（管家帮你开门）：/butler 看现状 → /dispatch <task>
路径 B（直接开）：tmux new -s <name> -d → claude → /rename <name> → 读开局状态文件 + 注册 board

阶段 2 — 干活中
- 任何 Edit/Write → 必须 commit + upsert session_board
- 遇到问题 → 对话里问 + 同步 append pending_questions.md
- 改代码没法测 → 登记 pending_tests.md
- commit 时顺手做会话名偏离检查

阶段 3 — 中场补漏（可选）/catchup
- 执行 commit + upsert board + append notifications + 列候选待测 / 待答

阶段 4 — 收工 /done（只认用户显式打 /done 触发，口语"先到这/收工"不触发）
8 步走完：changes → 待测/待答/resume → commit → worker-finalize-board 推完工通知
→ 尾步回报派单人（--talk-butler），等派单人 kill-worker 收回（不自 kill）
```

### 自由定制

- **git wrapper**：默认 `git`，有 wrapper（自写 / `gh`）→ init.sh 填 `GIT_WRAPPER`
- **自写 git wrapper 的 pattern（可选，模板不实体收录凭据缠绕的脚本）**：一个长出来的 git wrapper 往往把好几样东西焊在一处，**你想要哪样自己拼**：① **强制 commit author**（脚本层 `export GIT_AUTHOR_NAME/GIT_AUTHOR_EMAIL` —— 模板已留 `${GIT_AUTHOR_NAME}`/`${GIT_AUTHOR_EMAIL}` 占位符从你 `git config` 派生，自写 wrapper 直接引用）；② **`add-commit` 原子动词**（`/tmp/<repo>.lock` mkdir 锁罩 stage+commit，防多 worker 并行 stage race）；③ **危险操作硬拦**（`reset --hard` / `clean -f` / `push --force` 脚本层拒绝 + exit 1，不依赖 settings 前缀匹配）；④ **commit 后 auto-push**（push 进锁内串行，失败不阻塞 commit）；⑤ **白名单 stage**（拒绝 `add -A` / `add .` 防污染别 worker 产物）。这些都是纯方法论，但凭据相关（author 邮箱 / ssh key 路径）请填你自己的，别照抄。
- **cli 命令**：默认 `claude`，自定义 alias（如 `cc`）→ init.sh 填 `CLI_CMD`
- **管家 session 名**：默认 `manager`，偏好 `butler` / `boss` → init.sh 填 `BUTLER_SESSION`
- **中英文 slash**：英文是主源，中文别名指针自动复制（sshfs 环境 / 中文输入兜底）
- **更多状态文件**：照搬 `docs/ai-workflow/` schema pattern 加 `xxx.md`，建议 schema header + append-only
- **bell 通知**：`.claude/settings.json` 已配 Notification hook + tmux `bell-action any`，外层终端标签页红点

### 其它实战 case（深度细节）

只看 Pattern 段够用了，下面是踩过的具体坑：

- **cc auto-suggest 输入框不可信** — capture-pane 末尾的 `❯ <字符>` 可能是 cc 自动塞历史输入拼出的 auto-suggest，不是用户真输入。`/peek` Step 3 状态判断优先级：spinner > Baked/Cooked > jsonl mtime > 完工证据 > 权限框，**不信输入框文本**
- **jsonl 实时反查（不读 board uuid drift）** — `/peek` 信号 B 不读 board 备注里的 `jsonl=<前8位>`（cc `/clear` 会换 uuid，board 字段会漂），改成实时反查：tmux pane_pid → cc_pid → `~/.claude/sessions/<pid>.json` → 拿 jsonl mtime
- **Bundled-Workspace-Changes-From race trailer** — 多 worker 并行 commit 时，stage+commit 中间 working tree 被其它 worker 改的"幽灵字节"。脚本层检测到 stage 之外仍有 modified 文件，自动在 commit message 末尾注入 `Bundled-Workspace-Changes-From: ...` trailer，让 git log 显式记录归属
- **长 idle worker 两步法** — worker jsonl > 72h 不动 + 用户主动判"等触发条件" → 不简单 kill，走两步：① `tmux kill-session` 释放 session（jsonl 留着 `revive` 救活 hot context） ② 派 chore-runner append `resume_here.md` 一条**必含「触发条件」段**
- **inline_launcher** — `sshfs-check` 这种救活类工具需要 sshfs 死时仍能跑 → install.sh 把 $target 全文 inline 进 launcher，sed 替换 `source` 行为库内容
- **`add-commit` 原子动词**（可选） — 多 worker 并行 commit 用 `/tmp/<repo>.lock` mkdir 锁罩着 stage+commit + 开始前 stage 区干净检查 + commit message 走 stdin

### Tabby / iTerm / Windows Terminal Bell 配置

**Tabby**：Preferences → Terminal → **Terminal bell**，多 worker 场景推荐 **Audible**（播 bell.ogg 声音）；可选加 manager tab 右键 → **Notify on activity**（系统通知）

**iTerm2**：Preferences → Profiles → Terminal → **Silence bell** 取消勾选 + **Show bell icon in tabs**

**Windows Terminal**：settings.json 加 `"bellStyle": "window"` 或 `"taskbar"`

---

## 番外：架构演进（2026-07 → 2026-08）

规模长到 8 个项目仓并行后做了两轮架构升级。**runtime 参数化**（2026-07）与
**规则真相层级重构**（2026-08，见 Pattern 9）都已**实体迁入本模板**；其余保持
"单仓起步"形态、只做 pattern 叙事回流（长大了再抄）：

- **管家系统拆独立仓 + 项目仓平铺**：工作流基建（scripts/ + 状态层 + 规则）从业务 monorepo 独立成一个"编队仓"，被管项目仓平铺在它下面、各自是独立 git 仓。编队仓 clone 即运行位置，改动即 commit 即 push，随时保持真实系统最新完整态——本模板 repo 本身就是这个形态的脱敏镜像。
- **状态层两层拆分**：编队仓根 `ai-workflow/` = 公共层（基建/运维/跨项目条目）；`ai-workflow/<仓名>/` = 项目层（该项目的 resume/pending/decisions/板/changes）。项目仓内放一个 symlink 视图指回真身，cwd 在哪都能就近读写。会话开局按"公共层 + 自己项目层"各读一份。
- **规则真相层级重构**（✅ 本模板已迁入，2026-08）：`CLAUDE.md` 降为薄加载入口，制度收敛到单一 `ORCHESTRA.md`，命令语义收敛到 `sop/**`，两套入口（`.claude/commands/` 与 `.agents/skills/`）降为并列薄壳，工具全表与机制细节沉 `docs/reference/`。规则正文 600+ 行 → ~200 行，开局固定成本降到约 1/3 且遵守率反升。详见 Pattern 9。
- **provider-neutral 多运行时**（✅ 已随上一条迁入）：同一套制度适用于任何运行时；native resume / 会话 JSONL / thread ID 全部降级为**可选考古材料**，不作任务身份、不作 board 主键、不作 closeout 前置。继续旧任务的默认路径是 **fresh session 冷读状态文件接手**，救活工具失败不构成 blocker。
- **委派与验收红线成体系**（✅ 已迁入）：worker 先 commit 再以 SHA 申请验收、必须交独立 fresh reviewer、实现者不得自审、返工只加 follow-up commit 不 amend、owned 路径 untracked 清零门；管家/PB 的「独立核验」限定为**评估 reviewer 证据**而非亲自复审。
- **任务代理人（AGENT）层**（✅ 已迁入）：见 Pattern 10。
- **共享资源单账本**（✅ 范式已迁入，实体不迁）：独占物（真机/模拟器/独占端口/外部账号）的所有权收敛成一份台账 + 唯一 writer，整资源区间 grant、FIFO 排队、safe release。具体设备 registry 绑死机器名与端口，对别人没有意义，故只回流范式。
- **运行时参数化取代装机 sed**（✅ 本模板已迁入）：工具链收敛到一个 `orchestra-env.sh` 统一参数点（根路径自定位 + 每台差异写根下 `orchestra.local.conf` 不入 git + 全参数 `${VAR:-默认}` 可 override），部署新机 = clone + init + install，零 sed 重放；`ORCH_ROOT` / `ORCH_WORKSPACE` 两根分离支持"编队仓管别的项目仓"形态。文档层保留 sed 实例化。
- **git 纪律脚本化**：自写 git wrapper（见「自由定制」段 pattern 清单）+ commit 后 auto-push + 工作流元数据 piggyback（board/notifications 等 Edit-only 不单独 commit，搭下次业务 commit 自动 sweep 带走，附 trailer 记录归属）。

---

## 番外：Web 面板（有这个形态，但本模板不收）

上游确实做了一个只读 Web 驾驶舱：FastAPI 单文件后端 + 单页前端，把全部会话现场
与 board/state 摘要渲染成一页，唯一写路径是经既有投递工具发话。约 2900 行。

**本模板不收它**，理由写在这里供你判断要不要自己做：

- 它提供的是**另一种查看方式**，不是新机制。本仓的主张是「真相在文件里」——
  面板是那些文件的渲染器，删掉它，状态一条都不少。
- 它会带进一整条依赖链：Web 框架 + 反向代理 + HTTPS + 登录 + 常驻服务。
  而本模板现在的前置只有 tmux / bash / git / CLI。**加它等于把接入门槛整体抬高一档**，
  与「装成 skill 就能用」「`init.sh -y` 零提问」这个方向相反。
- 「看全局」和「找会话」这两个真实需求，`peek` 与 `hubmenu` 已经覆盖，纯 CLI 零额外依赖。

**你要是想自己做**：所有数据源都是现成的——`session_board.md`、`notifications.md`、
`butler_decisions.md`、`tmux list-sessions` 加 `capture-pane`。难点不在渲染，
在两件事：① 解析要**全程宽容**，任何一处格式意外都降级返回原文、不许把页面搞崩；
② 写路径**只留一条**并复用既有投递工具，别让面板自己拼 tmux 命令——
否则你会得到第二套投递实现，而它不会有 transport 那些校验。

---

## 番外：跨主机源切换（环境特化，未抽进模板）

把 Windows / Mac 端的 git 工作树 sshfs 挂到 Linux 服务器跑时，会衍生出一套「切源工具 + git dispatcher」。**模板未集成**（多数项目 git 在本地），但 pattern 可借鉴：

- **sshfs 挂主代码 + git 本机直跑** — sshfs 跑 git status 慢 100-200x，分离即可
- **dispatcher 模式** — `/tmp/<project>-current-source` state 文件 + wrapper 读 state 选 backend
- **占用检测拒切** — `lsof` 列 fd 占用，`--force` 强切

---

## 致谢

这套东西不是设计出来的，是一个真实项目连续 35 天、8000+ commit 的 dogfood 迭代里被逼出来的——每次改 SOP 背后都有一个具体踩坑的 case。模板里的 case 编号已收敛成 "5-14 / 5-15 / 5-20" 这类日期短码。

---

## License

MIT
