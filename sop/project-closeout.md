---
description: PB 阶段收工 SOP — 整个项目干到一个阶段要封存时，项目管家（PB）发起收工 + 真管家外部回收的完整流程（防漏 handoff 步）
---

你现在进入「**PB 阶段收工模式**」。**这是给项目管家（PB）走的，不是普通 worker 的 `/收工`。** 不要省略任何一步，长对话也必须按顺序走完。

> ⚠️ **别跟「PB 换代交接」搞混**：本 SOP = **项目阶段封存**（项目停下、很久不用、真管家外部回收）。如果项目**没停、只是 PB 上下文满换个新对话续接**（项目继续跑），走 `/project-butler` §0.2 冷启动 + §0.3 `gen-pb-handoff`（换班不停工），不是本 SOP（关灯锁门）。

> **从 `/项目管家` 的「阶段收工」段抽出来落地为独立命令**，同 `/dispatch-prep` 从 `/派单` 拆出的范式：内嵌流程口头复述/漂移/漏步 → 搬独立命令做单一真相。
> **抽取动机**：PB 首次实战漏了「刷 handoff 文档」这步。本命令把 handoff 刷新 + **等就绪** 两步显式拎出来，防漏。

---

## 0. 先分清：这跟前面两种「结束」不是一回事

| 结束类型 | 是什么 | 谁走 |
|---|---|---|
| 普通 worker `/收工` | 单个工作对话干完一件事的 8 步收尾 | 普通 worker（**你 PB 不走它**） |
| `/项目管家` `kill-worker` | 回收**某一个子对话**，项目还在飞、你还活着 | PB 回收子 worker |
| **本命令「阶段收工」** | **整个项目干到一个阶段、要封存**了，**你（PB）自己连同项目一起收**，更高一层 | PB 发起 + 真管家外部回收 |

**典型场景**：当前一波目标全达成、项目要搁置很久 / 转给将来再 revive 接手。

---

## 前置闸（不满足别开始）：名下子 worker 必须全部结束

没结束就阶段收工，你一 kill 自己，在飞的子对话立刻成孤儿（没人收判卷、没人 revive）。先逐个处理干净：

- 完工的 → `/项目管家` `kill-worker` 收掉；
- 没完但该挂起的 → 等它干完，或派 worker 往 `resume_here.md` 登一条带触发条件（参 ORCHESTRA.md「长 idle worker 两步法」），再 `kill-worker` 释放。

**验证这步真做了**：
```bash
# 确认 board 活跃段已无本项目子 worker
grep "${SESSION_PREFIX}<projectx>-" docs/ai-workflow/session_board.md   # 应只剩 PB 自己那行（或都已搬历史）
```
活跃段还有名下子 worker → **回头清干净再往下**，别开始第 1 步。

---

## Step 1 — 写阶段封口线

往 `docs/ai-workflow/<projectx>-decisions.md` append 一条阶段小结 / 里程碑封口决策：谱系到哪、这一波达成了什么、留了什么开放项。

- 格式 / 时间戳（`date '+%Y-%m-%d %H:%M'` 取，禁脑补）/ commit 姿势全照 `/项目管家` 的 decisions 维护段，**不在这重复展开**。
- commit 走 piggyback（Edit-only，下次业务 commit 自动 sweep）。

**验证**：`head` 一眼 `<projectx>-decisions.md` 顶部，封口那条在最上方。

---

## Step 2 — 派 handoff worker 刷交接文档（async 启动）⚠️ 关键步，最易漏

```bash
gen-pb-handoff <projectx>            # 如 gen-pb-handoff myproj
```

派 L0 worker 刷 `docs/ai-workflow/<projectx>-PB-handoff.md`（状态族落位，与 `gen-pb-handoff` 输出一致）。封存前留一份**最新稳定底座**，是将来 `revive` 把项目接回来的接力棒 —— **没它，冷启动的后继 PB（或被 revive 的你）只能从零重建**。

- 用法 + 「PB 自己不写、派 L0 worker 合成」语义见 `/项目管家` 的「刷新交接文档」段，**不在这重复展开**。
- ⚠️ **这步是 async**：worker 起在独立 cc 后台刷，你先往下走 Step 3，**但务必等它回报（Step 4）再触发 kill** —— 别在它刷完前就收掉自己，否则交接文档没保证就绪 = **接力棒断了**。

**验证这步真做了**：`gen-pb-handoff` 输出里有 `tspawn` 成功 + `${SESSION_PREFIX}<projectx>-handoff` worker 起来了（或 board 活跃段出现该 handoff worker）。**没成功起来 → 重跑，别跳过往下走**。

---

## Step 3 — 向用户汇报阶段成果

一段话讲清：这一波做完了什么、谱系/里程碑到哪、有哪些开放项留着将来接。

**必须告知用户**：handoff 正在后台刷新，**就绪后由真管家从外部 `kill-worker` 把你（PB）回收封存**（jsonl 留着，将来 `revive` 可重启）。

---

## Step 4 — 等 handoff worker 完工回报（⚠️ kill 前置硬门槛）

handoff worker 刷完会 `talk` 回**你**（机制不变，回报对象仍是 PB，模板/`gen-pb-handoff` 脚本零改）。

**收到它的回报 = 交接文档已就绪**，才能进 Step 5。**没收到别往下走** —— 这是修旧版盲区 #1（旧版汇报后就自 kill，worker 可能还在刷，kill 时交接文档没保证就绪 = 接力棒断了）。

**验证这步真做了**：
```bash
# 确认 handoff 文档已落盘且非空
ls -la docs/ai-workflow/<projectx>-PB-handoff.md
```
- 收到 handoff worker `talk` 回报 ✅ → 进 Step 5；
- 文件还没刷新 / 没收到回报 → **继续等**，别 kill。

---

## Step 5 — `talk` 真管家触发外部 kill

handoff 就绪后 ——

```bash
talk ${SERVICE_SESSION}:${BUTLER_SESSION} '${SESSION_PREFIX}<projectx>-PB 阶段收工，handoff 已就绪（落 docs/ai-workflow/<projectx>-PB-handoff.md），可 kill 我封存。小结：<项目阶段一句话>'
```

真管家按既有「收到 worker 可 kill 通知 → `kill-worker`」惯例从**外部**回收你（两件套原子：kill-session + board 搬历史；sentinel unregister 已删——tmux 名作真相后 kill 完 daemon 自然找不到；summary 含 ⚪/✅/❌）。

**为啥改成管家外部 kill**（修旧版盲区 #2）：PB 被 **attach** 时自跑 `kill-worker` 会把用户从 window 踢出、干不净；外部 kill 你 attach 与否都无所谓。这一跳 `talk` 管家是 PB **生命周期信号**（不是内容汇报），属本流程焊死的生命周期例外，不违「就地汇报用户不中转」规则。

jsonl 留在 `${JSONL_DIR}`，将来 `revive` 一行救活热上下文重启项目。

---

## 不留 resume_here 条目

这是「项目阶段封存、很久不用」，没有具体触发条件，handoff（Step 2）已自包含将来接手所需的一切；再往 `resume_here.md` 塞一条只是噪音。这跟 `/项目管家`「子 worker 没干完挂起」要登触发条件的场景不同 —— 那是单个未完任务等条件续，这是整个项目主动封口。

---

## 一句话七步速查

1. **前置闸**：名下子 worker 全收（board 活跃段无本项目子对话）
2. **decisions 封口**：append 阶段小结到 `<projectx>-decisions.md`
3. **gen-pb-handoff（async）**：派 L0 worker 刷 handoff ⚠️ 最易漏
4. **汇报用户**：阶段成果 + 告知「就绪后管家外部 kill」
5. **等 handoff worker 回报**（kill 前置硬门槛，handoff 文件落盘）
6. **PB `talk` 真管家**「可 kill 我」
7. **真管家外部 `kill-worker`** 回收封存
