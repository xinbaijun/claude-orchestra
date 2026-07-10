# ml-pipeline Claude Changes Log — 项目层变更历史档

> **样例，内容虚构。** **只写不读**：PB（`acme-app-ml-pipeline-PB`）派出的子 worker 完工时 append 一条，最新在上，查询靠 grep。
> 路由键 = 谁派的（不看 cwd）：真管家直派的活写中央 `docs/ai-workflow/claude_changes.md`，本文件只收本项目 PB 派的。

---

## 变更流

## 2026-07-07 — eval harness 骨架 + 特征 drift check 首版

### 新建文件
- ml-pipeline/eval/harness.py：golden set 回放入口（加载 200 条快照 → 跑清洗管线 → 指标汇总表 stdout）
- ml-pipeline/eval/drift.py：逐特征 PSI 计算 + 双阈值告警/阻断（读 configs/drift.yaml）
- ml-pipeline/configs/drift.yaml：阈值配置（告警 0.15 / 阻断 0.25，PB 7-07 拍板）

### 设计要点
- 阈值全走配置文件，改阈值不动代码
- 逐 case 明细落 eval/reports/ 文件，stdout 只出汇总表（防 verbose 灌爆调用方）

## 2026-07-06 — dataprep null 修复 + 管线收尾

### 修改文件
- ml-pipeline/pipelines/ingest/clean.py：加 imputation 步（数值列中位数填充 / 类别列显式 UNKNOWN 桶）

### 设计要点
- imputation 只对 schema 里标记 nullable 的列生效，非 nullable 列缺失仍 fail-fast

### Bug 修复
- null 率 3.7% 超验收线 → 根因 = 上游埋点 7-02 起新增可选字段（非清洗 bug，PB 7-03 闸口判定不回炉）→ 加 imputation 后复测 0.3%，过 0.5% 收紧线

## 2026-07-03 — ingest 清洗管线首版 + schema v2 校验器

### 新建文件
- ml-pipeline/pipelines/ingest/clean.py：清洗四步（去重 / 类型规整 / 异常裁剪 / parquet 落盘）
- ml-pipeline/pipelines/ingest/validate.py：按 dataset_v2.yaml 逐列校验，fail-fast 报第一个违规列
- ml-pipeline/schemas/dataset_v2.yaml：列 schema 单一真相（列名 / 类型 / 可空 / 取值域）

### 设计要点
- schema 文件是校验器与文档的共用单一真相，改 schema 只动 yaml
- 清洗各步独立可关（CLI flag），方便定位是哪步引入的分布偏移
