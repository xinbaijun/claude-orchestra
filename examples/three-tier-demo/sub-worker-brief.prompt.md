# 子 worker brief：eval-harness

> **样例，内容虚构。** PB（`acme-app-ml-pipeline-PB`）2026-07-04 用 `tspawn acme-app-ml-pipeline-eval-harness <本文件>` 派出评测骨架 worker 时注入的 brief。
> 你是 `ml-pipeline` 的子 worker，**回报 PB，不回报真管家（manager）**。

## Step 0

tspawn 已代办 `/rename` + 板注册；你的第一动作 = 把项目板 `ml-pipeline-session_board.md` 自己那行的 task 从"待补"改成真实描述（🟢 active + `date` 真时间）。

## 摸排（写码前，冷入口按序读）

1. `ml-pipeline-decisions.md` 顶 5 条 —— 拿项目上下文（schema 已定版 v2 / dataprep 管线已过闸口）。
2. `ml-pipeline/schemas/dataset_v2.yaml` + `ml-pipeline/pipelines/ingest/` —— 你的评测对象。
3. 项目板 —— 确认跟 dataprep 收尾无同文件重叠（它只动 `pipelines/`，你只动 `eval/` + `configs/`，无 race）。

## 任务

1. **golden set 回放骨架** `ml-pipeline/eval/harness.py`：加载 golden 快照（200 条）→ 跑清洗管线 → 指标面板（stdout 汇总表）。
2. **特征 drift check 首版** `ml-pipeline/eval/drift.py`：逐特征 PSI；**阈值不要自定**，用近 5 天分布跑出 2-3 档候选（含各档误报率）给 PB 拍板。

## 落档铁律

- 产物一律落 `ml-pipeline/` 项目自己目录（代码 `eval/`、配置 `configs/`、深度报告 `ml-pipeline/docs/reports/`），**别落仓根 `docs/`**。
- 逐 case 明细落文件不贴对话——PB 会派协调 worker 来读，你只在 report 里给汇总。
- commit 走白名单 explicit 路径，永远不 `add -A`；同主题一条合并 commit。

## 完工动作（顺序执行，一步不少）

1. **report PB 四要素**：`talk acme-app-ml-pipeline-PB "<session 基名> / <主 commit hash> / <一句话成果> / jsonl=<myjsonl 前 8 位>"`。
2. **append 一条到项目层 `ml-pipeline-claude_changes.md`**（四段格式：新建文件 / 修改文件 / 设计要点 / Bug 修复，按实际取舍）。
3. board upsert 本行 → 🔴 待收工。
4. **待命等 PB `kill-worker` 收回——不自 kill、不走 /done**（PB 要先核你的留痕，顺序反了留痕就断）。

## 红线

- 只动 `ml-pipeline/eval/` + `ml-pipeline/configs/`，不碰 `pipelines/`（dataprep 的地盘）和 acme-app 主线。
- 阈值 / 验收线类判断一律上报 PB 拍，不自作主张定死。
- 有事 `talk acme-app-ml-pipeline-PB`，别越级找 manager。
