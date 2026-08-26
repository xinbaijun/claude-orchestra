---
description: 强制走完本次会话的收尾流程，避免漏写日志/漏更新待办/忘 commit
---

你现在进入「收工模式」。**不要省略任何一步，长对话也必须按顺序走完**。

> **触发口径（2026-07 收紧）**：本流程**只由用户显式打 `/done`（或中文别名 `/收工`）触发**。口语结束类话语（「先到这」「我去吃饭」「明天继续」等）**一律不触发**——不做语义猜测，最多回一句「要收尾请打 /done」然后正常待命。尾步 = **回报派单人，等派单人 `kill-worker` 收回，不自收**（Step 8）。

如果本次会话什么实质代码改动都没有（纯讨论 / 纯阅读），直接告诉用户「无需收尾」即可，不要走下面流程。

---

## Step 0（推荐）— 前置摸排 `worker-closeout-scan`

走 8 步前先跑一行拿 brief，省 5-10 次单独 grep + `${GIT_WRAPPER} status`：

```bash
worker-closeout-scan                    # 自动取本 session（tmux 内）
worker-closeout-scan --session <name>   # 显式指定
```

brief 一份给齐：

- 🔹 `${GIT_WRAPPER} status` 改动文件白名单（Step 6 add 抄）
- 🔹 状态文件（resume_here / pending_questions / pending_tests / session_board）grep 本 session 命中（决定 Step 2/3/4 跳/走）
- 🔹 claude_changes 顶部上下文（Step 1 参考）
- 🔹 改动文件性质分类 + commit 主题推荐（Step 6 抄）
- 🔹 项目特定检测（接口接入 / 真机测启发式，按项目改 pattern）
- 🔹 SOP 走步总结（哪几步跳、哪几步必走）

如果不跑也行，但你得自己把这些信息一条条 grep 出来。

---

## Step 1 — 更新 `claude_changes.md`（如有功能/Bug 修复）

如果本次有完成的功能或 Bug 修复，按 ORCHESTRA.md 规定格式 append 到中央 `docs/ai-workflow/claude_changes.md` 顶部说明块下方（最新在上）。**推荐 `changes-append central "<标题>"`**（正文 heredoc 进 stdin，自动 date 填日期 + 定位插入点 + 超阈自动归档；触发归档时切片是新文件，Step 6 commit 白名单记得带上）：

```markdown
## YYYY-MM-DD — 功能标题

### 新建文件
- 文件路径：说明

### 修改文件
- 文件路径：改了什么

### Bug 修复
- 问题 → 修复方式

### 设计要点
- 关键实现细节
```

如果只是讨论 / 调研 / 改文档，跳过这一步。changes 是**只写不读**的历史归档，写完不用回读核对格式以外的内容。

> 多项目 monorepo（PB 项目层）的记录路由见 ORCHESTRA.md「两套记录模型」段——PB 派的子 worker 不走 /done，本步天然不命中。

## Step 2 — 更新待测队列 `docs/ai-workflow/pending_tests.md`

本次有没有"代码改了但当场没真机/iOS/Android/长跑测过"的内容？有就 append 到 `docs/ai-workflow/pending_tests.md` 的「待测」段最上面，格式见该文件顶部模板。

也检查一下：本次有没有**完成**了之前登记的待测项？真机测过了 → 把对应条目 `- [ ]` 翻成 `- [x]`、行尾补 `→ YYYY-MM-DD 测毕`、下面加一行 `**结果：**`（pass/fail/关键发现 + 设备型号·系统版本），整条移到文件底部「已测」段。**不再直接删** —— 测试结果 git 不见证，删了就丢；保留可回查，积累多了由归档 sweep 按尺寸处理。

没有变更就明确说"无新增/完成的待测项"。

## Step 3 — 检查 `docs/ai-workflow/resume_here.md`

- 本次有没有**没干完**的任务？有就 append 到 `docs/ai-workflow/resume_here.md` 最上面（按该文件顶部模板）
- 本次有没有**完成**了 resume_here 里**之前登记的**任务？有就把对应条目从 resume_here.md 删掉
- 无变更就说"无未完成任务残留"

**会话名字段处理**（写新条目时）：

- 模板里有一行「Claude Code 会话名：」。如果你不知道本会话叫什么（用户没主动说过、也没 /rename 过），**主动提醒用户**：
  > 💡 建议给本会话起个名（`/rename <任务简称>`），写进 resume 后明天能在 Claude Code 会话列表里直接搜到。要起名告诉我，不起名我先填"未命名"。
- 用户给名字（或刚 /rename）→ 直接填进字段
- 用户不愿意起 → 填「未命名」，**不要追问**

## Step 4 — 检查 `docs/ai-workflow/pending_questions.md`

- 本次有没有新的"需要用户拍板才能继续"的问题？有就 append。存疑但不阻塞的项也编号占位写进来（不当场问）
- 之前登记的问题有没有在本次得到答案？有就勾掉挪到「解决记录」段
- 无变更就说"无待确认问题变化"

## Step 5 —（已裁撤，2026-07 收紧的口径；编号占位）

原「业务侧附加 / 主动问一句补漏」已裁撤——**不再主动问用户"还有没有忘的"**，用户有要补的自己说；有存疑项在 Step 3/4 编号占位写进 resume/pending 文件即可。编号保留防「8 步流程」引用错位，**本步一律跳过**。全流程从此**没有任何等用户的点**，Step 0-8 一口气走完。

## Step 6 — 工作日志 + 执行 commit

**先跑 `${GIT_WRAPPER} status` 看现状**，再输出工作日志 + commit 计划（必须有，即使前面几步都跳过）：

```
📋 工作日志（复制到你的文档）：
- ...
- ...

💾 计划 commit：
<type>: <简短描述>

待 stage 文件（白名单）：
- path/to/file1
- path/to/file2
```

**然后执行 commit**：

1. `${GIT_WRAPPER} add <白名单文件>` —— stage 用**白名单 explicit 路径**，**永远不要 `-A` / `.`**，避免误带上其它 worker / 调试脚本的产物
2. message 走 stdin 绕开 shell 转义：
   ```bash
   cat <<'EOF' | ${GIT_WRAPPER} commit -F -
   <type>: <简短描述>
   EOF
   ```
   （如果你的 `${GIT_WRAPPER}` 提供 add+commit 一步原子的动词，优先用它——add 和 commit 之间可能被别的 worker 加塞）
3. 输出结果：`✅ commit <hash> 已落地（N 文件 / +X / -Y）`；push 策略按项目 wrapper 约定（自动 push 的报同步结果，不自动的提示补推命令）

**防呆（写死，不要绕）**：

- **交付型 untracked 必须纳入 commit**：本任务产生的新文件（新脚本 / 新文档 / 新状态种子）是交付的一部分，**不能留成 untracked 交给别人**。临时或过程文件按任务约定清理，或依据明确规则 / 用户授权 ignore、外置。**不得把未分类 untracked 留给 manager/reviewer**。
- **opt-out**：用户本会话说过"先别 commit / 我等会儿合并 commit / 我自己 commit"任一种 → 本步只给"💾 建议 commit message"不执行。
  ⚠️ **「等 manager/reviewer 看完再 commit」不是 opt-out**——opt-out 只免除你这次的 commit 动作，**不会把未提交的 worktree 变成可验收对象**。需要 review 就必须先形成 commit SHA（见 Step 8）。
- **失败不重试**：commit 报错（pre-commit hook / 格式错 / nothing to commit 这类）→ 停下来把错误原样给用户，**不要自动 amend / 不要绕过 / 不要换姿势重试**
- **多主题分多 commit**：一组同主题改动 → 一条合并 commit；几个完全无关的改动 → 分次执行 add + commit
- **不改写 author**：commit author 由用户 git config 决定，worker 不得在 commit 时改 author 身份
- **时间戳现场取 + 偏移自检，禁止脑补**：任何带时间字段的写入前跑 `orch_now`（等价于 `TZ=${TZ_SPEC} date '+%Y-%m-%d %H:%M'`）。`%z` 若不是 `${TZ_OFFSET}` 就是**取时失败**——停止写入并上报，不要把该值写进任何 state/board/decision。commit 时间用 `${GIT_WRAPPER} log --pretty='%h %ai' <hash>` 查

（type: feat / fix / refactor / docs / chore / style / test）

## Step 7 — `worker-finalize-board` 一行（board + notifications）

原 Step 7.5（session_board upsert）+ 7.6（notifications append）+ 8.5（push 通知管家）合并为一行工具调用：

```bash
# 完工分支（board ⚪ + notifications 顶部插一行 push 通知）
worker-finalize-board <session> --task "<本次任务一句话>" --status ⚪ \
  --commit <hash> --summary "<完工一句话>" --notify

# 没干完分支（只更 board，不推 notifications）
worker-finalize-board <session> --task "<desc>" --status 🟡   # 或 ⚫ blocked / 🔴 待收工
```

行为：

- **完工**（resume_here 没残留 + commit 已给）→ `--status ⚪ + --commit + --summary + --notify`：
  - board 备注列自动填 `` `<hash>`; <summary> ``，行**不在这里搬历史段**（派单人 `kill-worker` 收回时内置搬，见 Step 8）
  - notifications.md 顶部插一行 push 通知（紧贴 marker 下方首条位，管家 `/butler` Step 1 必读 + daemon notif-watch tpush 管家）
- **没干完**（resume_here 留了条目）→ `--status 🟡/⚫/🔴`，备注保留旧的，时间戳刷新，**不**触发 notifications
- **本会话从没 rename 过**（拿不到主键）→ 跳过这步，在最终报告里提醒"建议起名 + 记 board"

> ℹ️ /done 完工 `--notify` 是合理流程（管家需要知道 worker 完工 + 主 commit hash 串联 audit），跟「worker 工作期间不主动 talk 管家」规则**不冲突**——那条只覆盖工作中途汇报，完工通知本身是 SOP 设计内的节奏渠道。

字段：

- **时间戳**：脚本自动 `date '+%Y-%m-%d %H:%M'` 取，禁止脑补
- **commit-hash**：Step 6 主 commit 的 7 位短 hash；纯文档收工没 commit 填 `(no-commit)`
- **一句话结果**：≤ 80 字，突出**这次完工带来的能力**（不是改了啥文件）

**commit 姿势**：board + notifications 是工作流元数据，工具本身 Edit-only 不 commit。项目 `${GIT_WRAPPER}` 带元数据 sweep 的 → 下次业务 commit 自动带走；没有的 → 单独补一条 `chore(notify): <session> 完工` 小 commit（**不要** amend 进 Step 6 主 commit）。

**并发安全**：notifications.md 多 worker 共写，Edit 工具乐观锁；撞了重试即可。

## Step 8 — 回报派单人，等收回（2026-07 收紧的口径：收回权归派单人，不自 kill）

Step 7 完工分支之后，尾步 = **回报派单人**（路由键 = 谁派的，与「两套记录模型」的 changes 路由同键），然后**等派单人 `kill-worker` 收回——不自 kill、不自搬 board 历史**（kill-worker 内置搬历史）：

- **管家派的 / 独立任务** → Step 7 命令带 `--notify --talk-butler` 即完成回报（notifications 留 audit + talk 直达管家）；没走 worker-finalize-board 的手动 `talk ${BUTLER_SESSION}` 一条。汇报必含 4 要素：**session 名 / 主 commit / 一句话成果 / jsonl 前缀**（供 revive）
- **PB 派的子 worker**（不走 /done，此处仅对齐口径）→ report 各自 PB，同含 4 要素；PB 核变更留痕后 `kill-worker` 收回（见 `/项目收工`）
- 回报完即**待命等收回**，不要 `tmux kill-session` 自己；派单人漏收由 daemon board sweep「⚪ + 长 idle」兜底补收
- **适用**：完工 ⚪ 分支。Step 7 没干完分支（🟡/⚫/🔴，resume_here 已记）本来就不收回——会话继续活着等用户
- **不适用**：`${BUTLER_SESSION}` / `${SERVICE_SESSION}` 等服务 session（不走 /done）；非 tmux 会话（用户桌面直开的对话）走完 Step 7 即止，口头告知「已收尾，可关窗」

### 你的回报 = 申请验收，不等于验收通过

这一步要满足的 **clean gate**（不满足就先回去补，不要带着脏工作树申请）：

- 本任务 owned 路径**不得残留** staged / unstaged / untracked 内容；**staged 区必须为空**
- 无关的用户或其他 owner 的 untracked **不归你清理**，也不要求为了本次验收处理它们
- 汇报里给出**主 commit SHA** —— reviewer 审的是这个不可变快照，不是你的工作树

之后会发生什么（知道流程你才不会白等）：

1. 派单人**保持你存活**，另派一个 **有界 fresh reviewer**（必须是**独立新会话**，上下文不得从实现方 fork/继承——fork 出来的进程内子代理**不算 review**），以你的 SHA 为对象独立做语义 diff 审查 + 相称的验证/测试
2. **你不得自审**，也不会由派单人代替 reviewer 重跑一遍完整审查
3. review 要求修改 → **退回你**返工。返工必须在**已审 commit 基础上新增 follow-up commit**，
   **不得 `amend` / 不得 rewrite 历史**。**每件工作只有一次 review**——你依该次结论
   **一次返工到位**后**直接进入下一阶段，不再送审、不等复验**
4. 全部通过后派单人才 `kill-worker` 收回

> **为什么不许 amend**：reviewer 审过的那个 SHA 是验收留痕的锚点。amend 之后它消失了，
> 「上一轮审了什么、这轮改了什么」就不可复现，返工审查退化成重新全审。

> 沿革：上游曾短暂实行「通知后必定自收回」，随即改回**收回权归派单人**（worker 回报，派单人核对后收），以本版为准。

---

**重要：** 不要把这 8 步并行汇总进一个长 message。**每一步都要明确说"Step X：……"并给出结果**（即使是"跳过"或"无变更"），方便用户核对你真的走完了。全流程没有等用户的点，Step 0-8 一口气走完（Step 8 回报后待命等收回，不算等用户）。
