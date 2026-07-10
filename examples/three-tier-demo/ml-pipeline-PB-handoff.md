# ml-pipeline PB 交接文档

> **样例，内容虚构。** 生成时间：2026-07-08 11:30 · 生成者 `acme-app-ml-pipeline-PB`（上下文将满，计划性换代前自留底座）。
>
> **⚠️ 本文件是「冷启动稳定底座」快照，不是 live 状态**，装不怎么变的东西（使命 / 谱系 / 教训 / 约定），按里程碑更新。
> **当前易变状态以这两个为准**（永远比本文件新）：
> 1. 决策日志 `ml-pipeline-decisions.md`（append-only 完整时间线，单一真相）
> 2. 项目板 `ml-pipeline-session_board.md` + 根板活跃段（grep `acme-app-ml-pipeline-`）
>
> 本文件的作用是**导航指向上面两个**，让后继 PB 5 分钟上手，不替代它们。

## 1. 项目使命 + 当前状态

**ml-pipeline = acme-app 的数据管线子项目**：把裸埋点数据变成"清洗可复跑 + schema 有单一真相 + 评测能挡回归"的管线底座。
当前（7-08）：清洗管线 v2 已过验收（null 率 0.3%），评测骨架在飞收尾（drift 双阈值已拍板待写入），主线三步走完 2.5 步。

## 2. 核心资产谱系 + 结论

| 版本 | 内容 | 状态 / 结论 |
|---|---|---|
| v0 | 半截清洗脚本（接手前遗留） | 已废弃，逻辑并进 v2 |
| v1 | jsonl 直存 + 无 schema | 只读保留 30 天（7-01 拍板），7-31 后清 |
| v2 ⭐当前 | parquet + `schemas/dataset_v2.yaml` 单一真相 + 五步清洗 + 逐列校验器 | **生产版**：null 率 3.7%→0.3%，下游读 IO 省约六成 |

**坐实不通**：jsonl 直存路线（IO 账算不过 parquet）；drift 告警阈值 0.10 档（误报率 22% 太吵）。

## 3. 已上线 / 在跑的

| 资产 | 状态 | 路径 |
|---|---|---|
| 清洗管线 v2 | ✅ 可复跑（主 commit 4a9f2c1） | `ml-pipeline/pipelines/ingest/clean.py` + `validate.py` |
| 评测骨架 | 🟢 在飞（eval-harness 收尾中） | `ml-pipeline/eval/harness.py` + `drift.py` |

无常驻 daemon / 长跑任务。

## 4. 🔑 关键决策 + 教训（后来 PB 别重踩）

1. **schema 单一真相在 yaml，不在代码**（7-01 拍板）：改 schema 只动 `dataset_v2.yaml`，校验器和文档跟着走。
2. **null 超标先查上游再回炉**（7-03 闸口）：3.7% 那次根因是上游新增可选字段，不是清洗 bug——回炉重跑会白烧半天。
3. **阈值类参数一律进配置**（7-07）：`configs/drift.yaml`，别写死代码里。
4. **verbose 产物走协调 worker 窄通道**（7-05）：逐 case 明细 400+ 行别直读，插一个只回紧凑结论的轻量 worker。
5. **子 worker 完工必等 kill-worker，不自 kill**：dataprep 按 brief 待命，PB 核完留痕才收——顺序反了留痕就断。

## 5. 工具 / 约定（接手就能用）

| 用途 | 路径 |
|---|---|
| 决策日志（单一真相） | `ml-pipeline-decisions.md` |
| 项目层变更档（子 worker 写） | `ml-pipeline-claude_changes.md` |
| 项目板（收工历史） | `ml-pipeline-session_board.md`（路由行见 `projects.conf.snippet`） |
| 派子 worker brief 骨架 | `sub-worker-brief.prompt.md` |

派单约定：子 worker 默认 L0；命名空间 `acme-app-ml-pipeline-*`；生命周期两端 talk 真管家（`manager`）；深度报告落 `ml-pipeline/docs/reports/` 不落仓根。

## 6. 当前活跃 worker + 状态（快照 2026-07-08 11:30，实时以 board 为准）

| Session | 状态 | 备注 |
|---|---|---|
| `acme-app-ml-pipeline-PB` | 🟢 本文档写完即换代 | jsonl=9d02e7a1，可 revive 答疑 |
| `acme-app-ml-pipeline-eval-harness` | 🟢 drift 双阈值写入 + golden set 回放收尾 | jsonl=b71c09e2 |

## 7. 开放项 / 下一步

1. eval-harness 收尾验收（双阈值进 `configs/drift.yaml` + 回放跑通）→ 回收。
2. v1 jsonl 只读期 7-31 到期后清理（记得先确认无下游引用）。
3. golden set 扩容（当前 200 条，用户提过想到 1000 条，未拍板 → pending_questions 里挂着）。

## 8. 后来 PB 怎么接手（5 分钟上手清单）

1. 读本文件（底座）→ 2. 读 `ml-pipeline-decisions.md` 顶 10 条（最新态）→ 3. board 活跃段 grep `acme-app-ml-pipeline-`（谁在飞）→ 4. 需要细节再查 `ml-pipeline/docs/reports/`。
**当前在等什么**：eval-harness 收尾 report；golden set 扩容待用户拍板。
**用户工作习惯**：要数据别吹（结论分事实/推断/待确认）；轻量增量不重架构；拍板类问题给对比表不给单方案。

---

> **再次提醒**：本文件是里程碑快照。真相在 `ml-pipeline-decisions.md`（最新）+ board（实时），接手第一件事是读 decisions 顶部，别把本文件当 live。
