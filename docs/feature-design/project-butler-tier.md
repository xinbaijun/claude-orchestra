# 项目管家（project-butler）层级 — 设计方案

> **状态**：方案 + demo + 落地。用户拍板定位见 §0。
> **关联**：`.claude/commands/dispatch.md`（派单红线）/ `scripts/tspawn` / `scripts/kill-worker`。

---

## 0. 用户拍板的定位（verbatim 要点）

> 高级派单 worker 可以给一个特殊的定位，比如**项目管家**：在这个项目里他可以获得管家的**派单和回收对话的能力**，当然原本的管家才是**真的管家**，并且项目管家**尊重管家的核心地位**，所以干完派单、登记、回收自己项目的对话、kill 项目对话，也就是**对话生命周期的开始和结束两个关键点上，要通知管家**；可以给他加一个**后缀表示他的地位**，tspawn 脚本可以**检验派单来源**，或者专门给该等级的对话添加一个**特殊 SOP**；保留命名空间 `${SESSION_PREFIX}<projectx>-*`。

提炼成 5 条硬约束：

1. **项目管家 = 项目内的派单/回收权**，但只在自己的命名空间 `${SESSION_PREFIX}<projectx>-*` 内。
2. **真管家是唯一的真管家**，项目管家由真管家提拔（bootstrap），尊重其核心地位。
3. **生命周期两端必通知真管家**：① 派出子对话（开始） ② kill/回收子对话（结束）。
4. **地位后缀**标识身份；**tspawn 检验来源**做闸门；**专属 SOP** 规范行为。
5. 命名空间锁死 `${SESSION_PREFIX}<projectx>-*`。

---

## 1. 为什么需要这个层级（跟 hub-worker 先例的区别）

一个"自主导项目"的高级 worker 派活可以走 **Agent 工具（hub-worker 模式）**：

> 派 coder/verifier 都走 Agent 工具（hub-worker 模式：子 agent **不进 board / 不收工 / 只回你**）。

Agent 子代理对管家**完全透明**：不占 tmux、不进 board、不收工、不需要通知。够用于"我自己读一堆东西/写一段代码"的活。

但有些场景需要**真 tmux 子对话**：跨多轮长任务、需要 revive、需要独立 cc 上下文、需要在 board 上可见可监督。这时就超出了 hub-worker 模式 —— 需要一个能 spawn 真 tmux worker 的角色。这正是用户要的"项目管家"。

| 维度 | hub-worker（Agent 子代理） | 项目管家派的子对话（真 tmux worker） |
|---|---|---|
| 占 tmux | ❌ | ✅ |
| 进 board | ❌ | ✅（走同样 board_register） |
| 走 /done | ❌ | ✅ |
| 可 revive | ❌（随主对话结束） | ✅（jsonl 留着） |
| 通知管家 | 不需要（透明） | **需要**（生命周期两端） |
| 适用 | 读取/审计/单段实现，主对话内闭环 | 长任务、需独立上下文/监督/救活 |
| 谁能派 | 任何 worker | **真管家 + 项目管家**（命名空间内） |

**一句话**：项目管家 = hub-worker 模式管不了的"重活子对话"的派单权，授给项目命名空间内一个够格的 worker，代价是生命周期两端向真管家报备。

---

## 2. 命名 / 地位后缀

现有命名：`${SESSION_PREFIX}<task>-L<n>-F<n>`，daemon 从右尾解析 `-L[012]-F[0-4]$`，前面整段是"名字"daemon 不关心。

**项目管家命名**：

```
${SESSION_PREFIX}<projectx>-PB-L<n>-F<n>
              │        │   └─ trust/freq 后缀（daemon 原样解析，零改动）
              │        └─ PB = project-butler 地位标记（大写，hyphen 分隔，唯一可识别）
              └─ 项目命名空间名
```

例：`${SESSION_PREFIX}demoX-PB-L2-F1`，命名空间 = `${SESSION_PREFIX}demoX`，它派的子对话必须 `${SESSION_PREFIX}demoX-*` 打头。

**子对话命名**：`${SESSION_PREFIX}<projectx>-<subtask>-L<n>-F<n>`（如 `${SESSION_PREFIX}demoX-coder-a-L2-F1`）。

**为什么 `-PB-` 夹在中间而不是最尾**：
- daemon 尾部 trust/freq 解析 `-L[012]-F[0-4]$` 必须留在最后，不能动。
- `-PB-` 作为名字段的一部分，daemon 当作普通名字忽略，零改动。
- tspawn 提取命名空间 = 剥掉 `-PB-L<n>-F<n>$` 剩下的 `${SESSION_PREFIX}<projectx>`（正则 `^(${SESSION_PREFIX}.+)-PB-L[012]-F[0-4]$` 捕获组 1）。
- 大写 `PB` + 双 hyphen 包裹，跟小写任务名不会混淆。

**trust 维度不重载**：`-PB-` 是跟 `-L<n>`（撞框信任档）**正交**的标记。项目管家照样有自己的 trust 档（决定它自己的权限框怎么处理），`-PB-` 只表派单权。不把派单权塞进 L0-L2 信任档里（那会污染撞框语义）。

---

## 3. tspawn 来源检验（核心闸门）

加在 `scripts/tspawn` 计算完最终 `SESSION` 名之后、真正 spawn 之前。

```
caller = tmux display-message -p '#{session_name}'   # 跟 board-sweep 同招
```

**4 路判定表**：

| 调用者 caller | 判定 | 副作用 |
|---|---|---|
| `${SERVICE_SESSION}`（真管家） | ✅ 放行一切 | 无（行为零变化，向后兼容） |
| `${SESSION_PREFIX}*-PB-L*-F*`（项目管家） | 目标在 `<ns>-*` 内 → ✅；越界 → ❌ | 放行时记 `PB_SPAWN=1` + `PB_CALLER`，spawn 成功后自动 `talk` 真管家 |
| 空（不在 tmux / 手动跑） | ✅ 放行 | 无（fail-open，保留手动/脚本/测试灵活性） |
| 其它（普通 worker / chore-runner / `${SESSION_PREFIX}*-L*-F*` 无 PB） | ❌ 拒绝 | stderr 提示"派单管家/项目管家专属，普通 worker 不能 tspawn，如需派单 talk 管家" |

**意义**：
- 把现在只写在 `dispatch.md` / `dispatch-prep.md` 的"派单管家专属"红线**从 SOP 措辞下沉到脚本层强制**（治 chore-runner / worker 漂移自跑 tspawn）。
- 同时给项目管家开命名空间内的口子。
- 真管家路径**完全不变**（caller=${SERVICE_SESSION} 早放行）。

**override（极少用）**：`TSPAWN_FORCE=1` 环境变量跳过来源检验（loud log），给 bootstrap PB / 测试 / 应急用。

---

## 4. 生命周期通知（脚本兜底，忘不了）

按项目哲学（脚本兜底治漂移），通知**不靠 SOP 让 PB 手动做**，而是**焊进脚本**：

- **开始点（派单成功）**：`tspawn` 检测 `PB_SPAWN=1` → spawn 成功后自动
  `talk ${BUTLER_SESSION} "🐣 项目管家 <PB> 派出子对话 <子> (命名空间 ${SESSION_PREFIX}<projectx>-*)"`
- **结束点（kill/回收）**：`kill-worker` 检测调用者是 PB 且被 kill 的是其命名空间内子对话 → kill 后自动
  `talk ${BUTLER_SESSION} "🪦 项目管家 <PB> 回收子对话 <子>"`

**为什么用 `talk` 不用 `notifications.md`**：
- `notifications.md` 是 worker `/done` 完工事件流，管家 `/butler` Step 1 pull；daemon notif-watch 会在文件变更时 30s 内 tpush 管家。
- 生命周期 ping 用 `talk` 直推（即时 + 落 `var/audit/talk.log` 留痕），避免跟 notif-watch 重复推送（append notifications → notif-watch 又推一次 = 双响）。
- 两个渠道职责清晰：notifications.md = 完工事件（pull）；talk = 即时生命周期 ping（push）。

通知**best-effort**：talk 失败不阻断 spawn/kill（不让通知故障卡住主流程）。

---

## 5. 复用 vs 改动清单

| 部件 | 复用 / 改动 |
|---|---|
| `-L<n>-F<n>` 后缀解析 | **复用零改**（`-PB-` 在名字段，不碰尾部） |
| `board_register` | **复用零改**（项目管家派子对话照样自动注册） |
| sentinel daemon discover | **复用零改**（按 tmux 名后缀拾取，不在乎 `-PB-`） |
| `${SESSION_PREFIX}` 前缀自动加 | **复用零改** |
| `talk` 通知 | **复用零改**（焊进 tspawn/kill-worker 调它） |
| `scripts/tspawn` | **改**：加来源检验闸门 + PB 通知 + `--dry-run`（测试用） |
| `scripts/kill-worker` | **改**：加 PB 调用者检测 + 通知 |
| `.claude/commands/project-butler.md` | **新建**：项目管家专属 SOP |
| `dispatch.md` / `dispatch-prep.md` | 文档补一句"红线已脚本层强制 + 项目管家例外"（措辞，非逻辑） |

---

## 6. 红线（项目管家不能做的）

1. **不能跨命名空间派单**：只能 `${SESSION_PREFIX}<projectx>-*`，tspawn 脚本层拦。
2. **不能给用户派活**：真管家才是面向用户的派单窗口；项目管家只派自己项目的内部子活。
3. **不能自升级 / 提拔别人当项目管家**：项目管家由真管家 bootstrap（真管家 tspawn 一个 `${SESSION_PREFIX}<projectx>-PB-*`）；PB 不能再造 PB（子对话名不带 `-PB-`，且即使带也越不过来源检验 = 普通 worker 路径）。

   > 补充：子对话即使被命名为 `${SESSION_PREFIX}<projectx>-sub-PB-...`，它对 tspawn 来说也是合法 PB（命名空间内）。为防 PB 链式繁殖，SOP 约束「PB 不派 PB」+ 未来可在 tspawn 加「目标名含 -PB- 时要求 caller=${SERVICE_SESSION}」硬拦（本轮 SOP 约束为主，留 backlog）。
4. **生命周期两端必通知真管家**（脚本兜底，但 SOP 也写明 PB 心里要有数）。
5. **尊重真管家**：真管家可随时 kill 项目管家及其整个命名空间；项目管家不质疑真管家决策。

---

## 7. 过渡期 allowlist bridge（实验性项目管家零打断）

如果项目里已经有一个**先于本方案存在**的自主导项目 worker，它名字没带 `-PB-` 后缀但真的在用 tspawn 派单，本轮上线的来源检验会把它当普通 worker 拒掉 → 会**当场打断它正在用的派单链**。

**处理（过渡期 allowlist bridge，零打断）**：

- `scripts/tspawn` + `scripts/kill-worker` 内置 `declare -A LEGACY_PB=( [${SESSION_PREFIX}<projectx>-orchestrator]="${SESSION_PREFIX}<projectx>" )`。
- 来源检验匹配顺序：`-PB-` 后缀 → **allowlist（剥 `-L<n>-F<n>` 的 base 名查表）** → 普通 worker 拒。
- 命中后该 orchestrator 被当项目管家，命名空间对应表里的值，可派同命名空间子对话 + 自动通知真管家。
- **为什么不直接重命名**：它是 live cc session，rename 会动 board 主键 / daemon discover / cc 上下文名，有打断风险。allowlist 立即授权、零打断。
- **建议**：下次它自然重启时，由真管家用 `${SESSION_PREFIX}<projectx>-PB-L0-F1` 重新 spawn，脱离 allowlist bridge。allowlist 是桥不是终点。

---

## 8. demo 验证项

- [ ] 来源检验：真管家放行 / PB 命名空间内放行 / PB 越界拒 / 普通 worker 拒 / 空 caller 放行
- [ ] PB spawn 子对话 → 自动 talk 真管家（开始点）
- [ ] PB kill 子对话 → 自动 talk 真管家（结束点）
- [ ] 子对话正常进 board + daemon 拾取
- [ ] 真管家路径回归（caller=${SERVICE_SESSION} 行为零变化）

---

## 9. 身份模型 + 决策留痕

### 9.1 项目管家怎么知道自己是项目管家（双层身份，镜像真管家）

| 层 | 真管家 | 项目管家 |
|---|---|---|
| **自知层（SOP）** | 对话 load `/butler` SOP → 知道自己是管家（`dispatch.md` 靠"上下文有无 /butler 硬约束"判定） | bootstrap prompt Step 0 = `/project-butler <projectx>` → load SOP → 知道角色/命名空间/红线/通知点 |
| **脚本强制层（锚点）** | `${BUTLER_SESSION}` → talk/脚本识别 | session 名 `-PB-` 后缀（或 allowlist）→ tspawn/kill-worker 判权，不依赖 cc 自信 |

- **命名空间确立**：从 session 名 `${SESSION_PREFIX}<projectx>-PB-L<n>-F<n>` 剥出 `${SESSION_PREFIX}<projectx>`；实验性 PB 从项目上下文 + allowlist 知道，越界时脚本报错直接告知。
- **bootstrap**：真管家 `tspawn ${SESSION_PREFIX}<projectx>-PB .prompts/<name>.md`（prompt Step 0 = `/project-butler <projectx>`）+ 在 `butler_decisions.md` 记"提拔"一条。

### 9.2 decision 文档：自己维护，不共享真管家的

**拍板：项目管家维护自己的 `docs/ai-workflow/<projectx>-decisions.md`，NOT 共享 `butler_decisions.md`。**

理由：项目管家存在的意义 = 卸掉真管家对项目内部的注意力。内部决策（派子 worker / 过闸口 / 拍项目内方案）灌进真管家审计流 = offload 白做。分工：

| 文档 | 谁写 | 记什么 |
|---|---|---|
| `butler_decisions.md` | 真管家 | 跨项目 / 面向用户决策 + "提拔 X 为项目管家" + 收到的 🐣/🪦 生命周期通知 |
| `docs/ai-workflow/<projectx>-decisions.md` | 项目管家 | 项目内部决策审计（append-only 同 pattern） |
| 桥梁 | 脚本自动 | 🐣 派出 / 🪦 回收 两个生命周期通知 —— 真管家只需知道这些 |

`/daily` 按 `docs/ai-workflow/*decisions*.md` glob 一起捞。轻量项目可把决策折进进度文档不强求单独建。

### 9.3 实验性 orchestrator 的缺口（已知，建议而非强改）

靠 allowlist 授权的实验性 orchestrator 是**脚本强制层 PB**，但它如果跑的是项目自己的手册而不是 `/project-butler` SOP → **自知层缺**（不会主动维护 `<projectx>-decisions.md`、不会有意识守 PB 红线）。但生命周期通知是脚本兜底的（auto-talk），所以最关键的"报备真管家"不受影响。建议：下次重启由真管家用 `${SESSION_PREFIX}<projectx>-PB-L0-F1` 重 spawn + Step 0 `/project-butler <projectx>`，补齐自知层 + 脱离 allowlist。**不强改 live session。**
