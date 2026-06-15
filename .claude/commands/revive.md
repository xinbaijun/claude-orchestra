---
description: 复活已 kill 的 worker（cc --resume + tmux 名带 `-L<n>-F<n>` 后缀自动注册 daemon + board_register 兜底）— 二合一 wrap scripts/revive base + skill 决策层
---

你现在进入「复活模式」。把 `scripts/revive` 机械活包成 cc 全流程不怕中断，**最关键**是 base 脚本 board C 路（全空）时由你写 task summary + 调 board_register 兜底落地。

---

## 用法

- `/revive <session-name>` —— 复活 + 跟用户 ack board_register（推荐，互动）
- `/revive <session-name> --auto` —— 跳过 ack 自动落地 board_register（cron / 批量场景）
- `/revive`（无参）—— 反问"复活哪个 session"

---

## 背景为啥要 skill 不只 base 脚本

实测踩坑：`revive <session>` 时管家中断 scripts/revive 后续 → board_register 兜底提示丢 → board 长时间没自注册 → chore-monitor cron 也撞断没自动救。

二合一架构：
- **Layer 1 scripts/revive**（base 机械活，tmux 独立可调）：cc --resume + 等 UI + suffix 检查（daemon 按 tmux 名 `-L<n>-F<n>` 后缀注册，缺后缀 warn）+ 输出 board 3 路状态
- **Layer 2 /revive skill**（决策活）：cc 跑 base + 解析输出 + 写 task summary + 调 board_register 兜底

跑 skill 时 cc 一步步走不怕中断（cc 状态连续），base 输出 3 路 marker（active 已有 / history 有 ⚪ / 全空）skill 据此决策。

---

## Step 0 — 参数解析

- `/revive <session>` → SESSION=<session>，AUTO=0
- `/revive <session> --auto` → SESSION=<session>，AUTO=1
- `/revive`（无参）→ 问用户：
  > 复活哪个 session？回 session 名（如 `weekly-detail-audit`）。

  等用户答复后继续。

校验 session 名：ASCII 小写 + 短横线（session 名规则）。

---

## Step 1 — 跑 `scripts/revive` base 脚本

```bash
revive <SESSION>
```

Bash tool 调，捕获完整 stdout + stderr。期待 base 脚本：
- 找到 jsonl UUID（路线 A board 反查 / 路线 B grep rename event）
- tmux new-session + cc --resume
- until-loop 120s 等 cc UI ready（看 `❯ Try|❯ Edit|❯ how does|❯ write a test`）
- session 名带 `-L<n>-F<n>` 后缀 → daemon discover_workers 自动注册（缺后缀 → warn 提示手动 `tmux rename-session` 补 `-L2-F1`）
- 输出 board 3 路状态报告

**失败 fast-path**：
- exit 1 "缺参数" → 不该发生（Step 0 已校验）
- exit 2 "session 已存在" → 报告用户 + 建议 `tmux attach -t <session>` 看是否真活着，跳过后续
- exit 3 "找不到 jsonl UUID" → 报告用户 + skip
- exit 2 (UI timeout 120s) → 报告 "真挂了 / UUID 不对 / jsonl 损坏" + skip

---

## Step 2 — 解析 base 输出判断 board 3 路

grep base 输出末段（应含 `🔄 检测 board 状态...` 后的文本）：

| base 输出 marker | board 路径 | skill 动作 |
|---|---|---|
| `ℹ️ worker 已在 session_board 活跃段` | A：active 有 | 不动 board，skip 到 Step 5 完工汇报 |
| `✅ board 自动搬板完成` | B：history 有 ⚪ → 自动搬过来 | 不动 board，skip 到 Step 5 完工汇报 |
| `⚠️ board 上找不到 $SESSION` | C：全空 | 进 Step 3 写 task summary 兜底 |

**关键**：只有 C 路才进 Step 3-4-5，A/B 路直接 Step 5（base 已自处理）。

---

## Step 3 — 写 task summary（C 路兜底，cc 决策）

base 输出 `board_register $SESSION "<task description>" $JSONL_SHORT` 提示但 description 留 placeholder。skill 在这步**写真 task description**。

数据源（cc 自己摸排）：

### 3.1 grep jsonl tail 看最近活动

```bash
# 从 base 输出取 jsonl UUID（base 已 echo "🔍 找到 UUID: $uuid"）
# 或重新跑 myjsonl <session>
JSONL=$(myjsonl <SESSION> 2>/dev/null | head -1)
JSONL_PREFIX="${JSONL:0:8}"

# tail 看最近 200 entries 找用户最近 message + assistant 上下文
tail -200 ${JSONL_DIR}/${JSONL}.jsonl \
  | jq -r 'select(.type=="user") | .message.content' 2>/dev/null \
  | tail -3
```

或 capture-pane 看 worker 当下状态：

```bash
tmux capture-pane -t <SESSION>:0 -p -S -60 | tail -50
```

### 3.2 grep notifications.md 看 worker 历史 push

```bash
grep -F "\`<SESSION>\`" ${PROJECT_ROOT}/docs/ai-workflow/notifications.md | head -3
```

通常 worker /done push 的最后一条 entry 有"完工 + 接力续作"信息可直接借用。

### 3.3 写 task summary

按 cc 摸排出的信号写一句话 ≤ 60 字描述：
- 如果是续作（jsonl 有最近用户 input）→ `"<最近任务摘要>（hot context revive 续作）"`
- 如果是 idle 待命（jsonl 末段是完工 echo / 卡 prompt）→ `"hot context revive 待用户拍下个活"`
- 如果摸排不到任何信号（罕见）→ `"<session> hot context revive 续作（task TBD）"`

---

## Step 4 — 跟用户 ack（除非 --auto）

输出建议给用户：

```
📝 准备 board_register（按 ack 落地 / 修正 / 跳过）：

  session: <SESSION>
  task:    <task summary 一句话>
  jsonl:   <JSONL_PREFIX>

回 ✅ ack / 改 "<新 task 描述>" / ❌ skip
```

**等用户回应**：
- ✅ / 是 / OK / go → 进 Step 5 用建议 task 落地
- 用户回新 task 描述 → 用新 task 落地
- ❌ / 不 / skip → 不落地（仍 Step 5 完工汇报但 skip board_register 那段）

**--auto 模式**：跳过 ack 直接走建议 task 进 Step 5。

---

## Step 5 — 调 `board_register` 兜底（C 路只跑 + ack=✅）

```bash
board_register <SESSION> "<task summary>" <JSONL_PREFIX>
```

bash function 自带 race check（同 session 已在 active 段则跳过），重复调安全。

如果 race check 提示 "已在活跃段" → 说明 worker 自己刚 commit 触发 auto-upsert 抢先了 → OK skip 这步。

---

## Step 6 — 完工汇报

按本次走的路径输出：

```
🆘 /revive 完工 — <SESSION>:

  ✅ cc UI ready after <N>s
  ✅ session 名后缀 -L<n>-F<n> daemon 自动 discover（或 ⚠️ 缺后缀需手动 rename 补 -L2-F1）

  board 路径：<A active / B history→active 自动搬 / C 全空 ack 落地 / C skip>
  jsonl=<前 8 位> 留着可未来再 revive

  下一步：tmux attach -t <SESSION> 切过去 / 或 tpush 任务给它
```

如果 Step 5 跑了 board_register 落地 → 备注 "board Edit-only 已落地，等下次业务 commit 自动 piggyback sweep"（board_register 不再内部 commit）。

如果 Step 4 用户 skip → 备注 "C 路 board 仍空，未来 worker commit 时自动 upsert / 或用户后续 board_register"。

---

## 跟其它 slash 命令的关系

- `/dispatch` — 起**新** session 干**新**活；本 skill 复活**老** session 接力 hot context
- `/butler` — 决策视角，可触发 /revive（如 jsonl 还在但 tmux 死了 → "建议 /revive X"）
- `/peek` — 检测板漂时如发现"board 历史段 ⚪ 但 jsonl mtime 最近"暗示该 revive → 提建议给管家
- `/done` — worker 完工流程，跟 /revive 时间线相反但语义对偶（kill 走 /done + 救活走 /revive）

---

## 退路

- base scripts/revive 输出格式变了 grep marker 不到 → Step 2 退回让用户手动判断 board 路径
- board_register race check 假阴性（同 session 但 jsonl-prefix 不同算不同行） → 退到 `board_refresh_timestamp <session>` 刷时间戳
- cc 摸排 task summary 找不到任何信号 → 用 generic "<session> hot context revive 续作（task TBD）" 加 --auto 落地后用户后续改

---

## 参考实现

- `scripts/revive` —— base layer 机械活实现
- `scripts/butler-helpers.sh` `board_register` —— C 路兜底落地函数
- `scripts/sentinel` —— Step 1 内 base 已自动 register
- `myjsonl <session>` —— Step 3.1 反查 jsonl UUID
- `peek <session>` / `tmux capture-pane` —— Step 3.1 看 worker 当下状态
