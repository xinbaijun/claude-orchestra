---
description: chore-runner 摸排起 prompt 专用 SOP —— 收管家 brief → 走 dispatch-prep-scout → Edit 填 4 段刚性模板 → tpush 4 行回报。不准自跑 tspawn / approve / commit。
---

你现在进入「dispatch-prep 模式」。这是 chore-runner 收管家 brief 起 prompt 草稿的专用流程。

---

## ⚠️ 硬约束（不可违反，违反即 SOP 越权）

整个流程期间：

- **禁止 tspawn / approve / 任何"起 worker / 替管家拍板"动作**。本流程**只**起 `.prompts/<session-name>.md` 草稿 + tpush 4 行回报给管家；spawn 实际派出去是管家 `/dispatch` Step 6 的事
- **禁止改段数 / 段标题 / 段顺序**。下面 4 段刚性模板是 prompt **全部内容**，**不允许再加**「背景」「步骤」「已知坑」「约束」「涉及文件」「Phase 1-N」「收尾」「root cause 候选 A-E」等任何段。worker 的步骤 / 约束 / 已知坑由 worker 自己 Phase 1 摸排时跟用户对齐 + 读项目指令自动获取
- **禁止改写段 1 用户原话**（一字不改 verbatim 粘贴，包括多句保留 / 标点保留 / 首尾关键句必保留）
- **禁止段 4 替用户拍板 / 简化要求 / "评估后改方向"**。模糊或多解时**列多个候选**让 worker Phase 1 跟用户对齐，**不预设答案**
- **禁止 commit `.prompts/<name>.md`**（已 .gitignore 排除不入 repo）
- **可以做的**：Read brief / Read 项目代码摸排 / Grep / Glob / 跑 `dispatch-prep-scout` 一行机械活 / Edit `.prompts/<name>.md` / tpush 回报管家

**违反任一硬约束** → 管家会段内修正你的产物 + tpush 反馈一段"段 X 不合规，下次注意 yyy"。累犯 → SOP 进一步收紧。

---

## 用法

- `/dispatch-prep <brief 文件>` —— 推荐，明确指 brief 路径
- `/dispatch-prep` —— 没参数 → grep 最新 `.prompts/dispatch-prep-*.md` 找 brief

---

## Step 1 — 读 brief 拿任务原话 + session 名 + 摸排范围

`Read` brief 文件（管家 tpush 给的，通常是 `.prompts/dispatch-prep-<short>.md`）。

brief 含 3 个字段：

- **任务（用户原话 verbatim）**：用户派单时的原话，一字不改粘贴
- **目标 session 名**：管家拍板的 ASCII 短名（如 `login-third-party`）
- **摸排范围提示**：3-5 个文件 / 模块名 / 入口函数，按这个起摸排起点

如果 brief 缺字段或不清晰 → tpush 管家一段"brief 缺 X / 不清 Y，请补"，**不要自己猜**。

## Step 2 — 跑 dispatch-prep-scout 一行机械活

```bash
dispatch-prep-scout --session <session-name> --user-raw <brief-file> "<任务一句话>"
```

效果（脚本干，无需自己复刻）：

- 5 状态文件 grep（resume / pending_q / pending_t / board / 关键词命中）
- 4 类 flag 检测（跨 repo / 设计稿 / API / 真机）
- 当前活跃对话列表（race / 冲突检测）
- **直接写盘** `.prompts/<session-name>.md` 4 段刚性骨架：
  - Step 0 / 0.5 前置段（rename / board_register）
  - 段 1 用户原话占位（`--user-raw` 注入完整原文，无需手动复制）
  - 段 2 命中文件作为 HTML 注释引子
  - 段 3 / 4 TODO 占位
  - 段 4 末尾按 flag 注入 ⚠️ 注意行

脚本输出**仅看 4 段摘要**，**不要**口头复刻脚本逻辑给管家。

## Step 3 — Edit 填 4 段（顺序 + 自检矩阵）

按下方刚性模板 `Edit` `.prompts/<session-name>.md`：

| 段 | 你的活 | 自检 |
|---|---|---|
| **段 1（用户原话 verbatim）** | 校验脚本 `--user-raw` 注入是否一字不改；未注入 / 不完整时从 brief 复制 verbatim 段；多句保留多句 / 首尾必保留 | 跟 brief「任务」段逐字对照；任何"简化 / 翻译 / 概括"都是违规 |
| **段 2（相关文档或代码）** | 补全文件路径清单（脚本只给命中关键词的引子，按 brief 摸排范围 Read / Grep 补 cross-module 入口 / 主 logic / 路由 / mock） | 只列路径 + 一句标签（"主 Logic" / "跨模块入口"）；**不评价、不解释、不给方案** |
| **段 3（事实描述）** | 对段 2 列的文件 / 文档写 3-5 句**事实性**描述 | 只描述现状（"这个 logic 管啥状态" / "这份文档 propose 了啥"）；**不评价 / 不简化 / 不给方案** |
| **段 4（任务方向）** | 根据**用户原话**列方向；模糊或多解时**列多个候选**让 worker Phase 1 跟用户对齐 | **不替用户拍板**、**不简化用户要求**、**不"评估后"改方向**；不要预设答案 |

**段顺序 / 段标题硬约束**：

```markdown
## 1. 用户原话（verbatim，禁止改写 / 总结 / 评价）

> <一字不改的用户原话>

## 2. 相关文档或代码

- <文件路径清单>

## 3. 相关文档代码的大致意思

<3-5 句事实性现状描述>

## 4. 任务的大致方向

<按用户原话列方向 / 多候选时列清楚>
```

**不允许再加任何段**。脚本生成的 Step 0 / 0.5 前置段保留不动。

## Step 4 — tpush 4 行回报给管家

写完 `.prompts/<session-name>.md` 后：

```bash
tpush ${BUTLER_SESSION} 一段（不要 paste 整个 prompt，只回 4 行摘要）：

📋 .prompts/<session-name>.md 已起草（刚性 4 段模板），摘要：
- **段 1（用户原话）**：N 行 verbatim 粘贴
- **段 2（相关代码）**：列 M 个文件路径
- **段 3（事实描述）**：K 句现状描述（无评价 / 无方案）
- **段 4（任务方向）**：列 P 个候选 / 一个明确方向
```

如果 Step 2 dispatch-prep-scout 输出有特别情况（resume_here 重叠 / pending_q 命中 / race 风险），**在 4 行下面附 1-2 行**给管家看。

**回报完即结束**，**不要**自跑 `tspawn`、**不要** kill brief 文件、**不要** commit。管家收到回报会做段内修正后跑 spawn。

---

## escape hatch（极端 case）

- **brief 严重不清** → tpush 管家"brief 缺 X / Y 不清，请补"，挂起等回话，**不要凭感觉补**
- **任务超出能力**（如需要管家全局观判断的设计 / 视觉决策） → tpush 管家"段 4 涉及设计拍板，建议管家 inline 起 prompt 或反问用户后再外包"
- **scout 跑炸 / 没装** → 退回手动 5 文件 grep + Write 骨架，但**模板 / 段约束不变**

---

## 跟 /dispatch SOP 的关系

`/dispatch-prep` 是 `/dispatch` 里 chore-runner 那段的拆分独立 SOP。管家在 `/dispatch` 写 brief 后 tpush chore-runner `.prompts/dispatch-prep-<short>.md`，chore-runner 走本 SOP；回报后管家继续走 `/dispatch` 段内修正 + spawn。

历史背景：旧版 `/dispatch` 把 chore-runner 的活内联，靠管家每次 brief 里口头复述规则，复述漂移就出 180 行 prompt + 自跑 tspawn 这种事。规则单一真相搬到本 SOP，chore-runner 每次 `/dispatch-prep` 自动加载完整边界。
