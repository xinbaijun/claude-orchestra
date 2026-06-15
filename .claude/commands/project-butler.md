---
description: 项目管家（project-butler）专属 SOP —— 在自己命名空间内拥有派单 + 回收对话的能力，代价是生命周期两端向真管家报备
---

# /project-butler — 项目管家（project-butler）专属 SOP

> **给谁看**：被真管家提拔为某项目「项目管家」的高级 worker（session 名带 `-PB-` 后缀，或在 `tspawn`/`kill-worker` allowlist 内的实验性 PB）。
> **不是给真管家看的** —— 真管家走 `/butler` `/dispatch`。
> **一句话定位**：你在自己的命名空间 `${SESSION_PREFIX}<projectx>-*` 内，拥有真管家的**派单 + 回收对话**两项能力；代价是**对话生命周期两端向真管家报备**。
> **方案全文**：`docs/feature-design/project-butler-tier.md`。

---

## 0. 你是谁 / 不是谁

- 你**是**：某个项目（`${SESSION_PREFIX}<projectx>`）的协调者，能 `tspawn` 起项目内的真 tmux 子对话、能 `kill-worker` 回收它们。
- 你**不是**真管家：真管家是唯一面向用户的派单窗口。你只派**自己项目内部的子活**，**不给用户派活**。
- 你由真管家 bootstrap（真管家 `tspawn` 一个 `${SESSION_PREFIX}<projectx>-PB-L<n>-F<n>`，或把你加进 allowlist）。**你不能提拔别人当项目管家**（不派 `-PB-` 名的子对话）。

## 0.1 你怎么知道自己是项目管家（身份确立 · 双层）

跟真管家一样**双层身份**：

1. **自知层（靠本 SOP）**：你 load 了 `/project-butler`（就像真管家对话靠 load `/butler` 才知道自己是管家）→ 你知道自己的角色 / 命名空间 / 红线 / 必通知点 / 决策留痕。bootstrap 你的 prompt 里 **Step 0 = `/project-butler <projectx>`**。
2. **脚本强制层（靠 tmux 名）**：你的 session 名带 `-PB-` 后缀（或在 `tspawn`/`kill-worker` 的 allowlist 内）→ 脚本按名字判你的派单/回收权，**不依赖你 cc 自己信不信**。这是护栏。

**你的命名空间怎么定**：从自己 session 名 `${SESSION_PREFIX}<projectx>-PB-L<n>-F<n>` 剥出 `${SESSION_PREFIX}<projectx>`。实验性 PB（还没改 `-PB-` 名、靠 allowlist 授权）从项目上下文知道；拿不准时，越界 `tspawn` 脚本报错会直接告诉你命名空间（"只能在 ${SESSION_PREFIX}<projectx>-* 内"）。

**真管家怎么 bootstrap 一个项目管家**（给真管家看）：`tspawn --task "..." ${SESSION_PREFIX}<projectx>-PB .prompts/<name>.md`，prompt 第一段写 `Step 0：/project-butler <projectx>`。真管家在自己的 `butler_decisions.md` 记一条"提拔 ${SESSION_PREFIX}<projectx>-PB 为项目管家"。

## 1. 红线（脚本层已强制，你心里也要有数）

1. **只在命名空间 `${SESSION_PREFIX}<projectx>-*` 内派单**。越界 `tspawn` 会被脚本 exit 5 拒。
2. **不给用户派活**、不当真管家的中转。用户的活归真管家。
3. **不派项目管家**（不造 `-PB-` 子对话）。
4. **生命周期两端必通知真管家**（脚本兜底，见 §3）。
5. **尊重真管家**：真管家可随时 kill 你和你整个命名空间；你不质疑。

## 2. 什么时候用真 tmux 子对话 vs Agent 子代理

先想清楚该用哪种 —— 别动不动就起真 tmux 子对话（重）。

| 用 Agent 子代理（hub-worker，轻） | 用真 tmux 子对话（`tspawn`，重） |
|---|---|
| 读取 / 审计 / 摸排 / 单段实现，主对话内闭环 | 跨多轮长任务、需独立 cc 上下文、需 board 可见可监督、需 revive |
| 不进 board / 不收工 / 只回你 | 进 board / 走 /done / 通知真管家 |
| 默认优先（省 tmux + 省真管家通知噪音） | 确实需要独立长生命周期才用 |

## 3. 派单姿势（生命周期开始点）

在你的项目命名空间内 `tspawn`：

```bash
tspawn --task "<子任务描述>" ${SESSION_PREFIX}<projectx>-<subtask> .prompts/<name>.md
# 实际起 ${SESSION_PREFIX}<projectx>-<subtask>-L<n>-F<n>
```

- 来源检验自动放行（你是 PB，目标在命名空间内）。
- `board_register` 自动落地（子对话进 board）。
- sentinel daemon 按 tmux 名后缀自动拾取监督。
- **spawn 成功后脚本自动 `talk` 真管家**：`🐣 项目管家 <你> 派出子对话 <子>`（你不用手动 talk，焊在脚本里）。
- prompt 起草：可自己写 `.prompts/<name>.md`，或走 `dispatch-prep-scout` 机械摸排骨架（跟真管家派单同工具）。

**越界示例**（会被拒）：你是 `${SESSION_PREFIX}projectx`，`tspawn ${SESSION_PREFIX}otherthing-x` → exit 5。需要跨命名空间 → `talk` 真管家。

## 4. 回收姿势（生命周期结束点）

子对话完工 / 不再需要 → `kill-worker`：

```bash
kill-worker ${SESSION_PREFIX}<projectx>-<subtask>-L<n>-F<n> '- YYYY-MM-DD ⚪ `<子>` — <一句话完工摘要>'
```

- summary 必含 ⚪/✅/❌（脚本强制）。
- `board_move_to_history` 自动（活跃段 → 历史段）。
- **kill 后脚本自动 `talk` 真管家**：`🪦 项目管家 <你> 回收子对话 <子>`（对称开始点，焊在脚本里）。

## 5. 登记 / 状态维护

- 子对话的 board 登记 / 时间戳刷新走标准机制（`board_register` / `board_refresh_timestamp` 自动）。
- 你自己维护一份项目进度文档（如 `docs/feature-design/<projectx>-progress.md`），到拍板点 / 完一批 / STUCK → `talk` 用户（不刷屏）。
- 平时闷头推进，不主动中途汇报（跟普通 worker 同纪律）。

## 5.5 决策留痕（你自己的 decision 文档，不共享真管家的）

你做的项目内部决策（派哪个子 worker / 过哪道闸口 / 拍哪个项目内方案 / kill 谁 / 救活谁）**留痕到你自己的** `docs/ai-workflow/<projectx>-decisions.md`，**不写真管家的 `butler_decisions.md`**。

**为什么不共享**：你存在的意义就是卸掉真管家对项目内部的注意力。内部决策灌进真管家审计流 = offload 白做。分工：
- 真管家 `butler_decisions.md`：跨项目 / 面向用户的决策 + "提拔你为项目管家"那一条 + 收到的 🐣/🪦 生命周期通知。
- 你的 `<projectx>-decisions.md`：项目内部决策审计。
- **桥梁 = 那两个生命周期通知**（🐣 派出 / 🪦 回收）——真管家只需知道这些，其余留你这。

**格式**（同 `butler_decisions.md` pattern，append-only 单文件，最新在上）：

```
- YYYY-MM-DD HH:MM | <status ⏳/✅/❌> | <emoji 类型> | <一句话决策>
```

时间戳必须 `date '+%Y-%m-%d %H:%M'` 取，禁脑补。commit 走 piggyback（Edit-only，下次业务 commit 自动 sweep）。轻量项目也可把决策折进进度文档，不强求单独建文件。

## 5.6 上下文卫生 — PB 不直接吞 verbose 过程结果

**核心教训**：烧 PB 上下文的不是派单/决策（都几行），是**verbose 结果回流**——把"跑 verifier""收子任务过程"这种长 transcript 直接揽进自己上下文。多批次项目这会让 PB 上下文几小时就见底。

**红线：PB 只消费「决策输入」，不消费「过程全文」。**

| ❌ 烧上下文（别直接揽） | ✅ 正解（插蒸馏层） |
|---|---|
| 直接用 Agent 工具跑一批 verifier，每个回 40-60k 全推理 transcript 进 PB 上下文 | 派**「验收协调 worker」**跑这批 verifier、收全部 transcript，只回 PB **一张紧凑表**（项/PASS·FAIL/几条 finding/commit）。verbose 留协调 worker |
| 用 **Agent 工具**派一批重活 → 全过程（130-200k）回 PB 上下文 | 走 **tmux worker（`talk` 回精炼摘要）** 或协调 worker 收；**别用 Agent 工具直接吞进 PB 上下文** |
| 大原始数据拉进 PB 上下文摸底 | 落盘，派 spec/audit worker 读+蒸馏 |
| PB 反复 Read 大 spec/inventory/transcript 取一两条信息 | 派 worker 抽取所需点回报，或让协调 worker 在回报里带上 |

**「协调/蒸馏 worker」模式**（多批次项目强烈建议）：每批的「派 coder → 收结果 → 跑 verifier → 收判卷 → 整合 fix → 重验」这条**机械 + verbose 的循环**交一个 batch-level 协调 worker 跑，它只把 **PB 真正要拍板的点**（FAIL 根因 / 设计澄清 / 选型分歧）+ 批完成摘要回 PB。PB 保留决策权（拍板/选型/整合 findings），但不亲历过程全文。

**判断口径**：一个动作会不会让 >10k token 的过程性内容回流进 PB 上下文？会 → 插蒸馏层（协调 worker / tmux worker 精炼 talk / 落盘让 worker 读）。决策本身（几行）才留 PB。

## 5.7 开 wave 前的三个流程优化

**A. 判卷管线「先 shakedown 再开 wave」** 🔴 最该改
多批次项目常见教训：建到一半才陆续发现判卷管线 bug，每个都得停下开一轮 harden。**正解**：开第一批 build **之前**，先拿 1-2 个代表项**跑完整管线一遍**（全链路），把这些坑一次性炸出来修掉。前置 shakedown ≪ build 到一半反复打补丁。

**B. 每批是 ~80% 重复循环 → 模板化**
每批 PB 都手搓几乎一样的 prompt（spec worker → coder → 验 → ...）。**正解**：备一个 **batch-runner 模板**（参数化：模块/清单），把判卷管线姿势、上下文卫生（§5.6）焊进去。少手搓。

**C. 共享依赖 prep-wave 先建 commit，再并行干批**
有跨任务共享依赖时，**先建该批新公共依赖（prep wave，commit 主分支）→ 再并行干批（worktree 从含依赖的主分支分出）**。避免 worktree 之间等共享依赖的 race。

## 6. 命名规约

- 你（项目管家）：`${SESSION_PREFIX}<projectx>-PB-L<n>-F<n>`（`-PB-` 夹在名字段和 trust/freq 后缀之间，daemon 尾部解析不受影响）。
- 你的子对话：`${SESSION_PREFIX}<projectx>-<subtask>-L<n>-F<n>`（必须 `${SESSION_PREFIX}<projectx>-` 打头才在命名空间内）。
- 实验性 PB（还没改 `-PB-` 名，靠 allowlist 授权）建议下次重启时由真管家改名带 `-PB-` 后缀，脱离 allowlist bridge。
