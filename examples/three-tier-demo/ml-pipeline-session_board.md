# ml-pipeline Session Board — 项目板

> **样例，内容虚构。** 本项目命名空间 `acme-app-ml-pipeline-*` 的 board 条目由 `.orchestra/projects.conf` 路由到此
> （对应行见 `projects.conf.snippet`），子 worker 的收工历史不再灌爆根板。
> 规则同根板：活跃一行一 worker（基名做主键），完工搬「历史活跃」（最新搬入在上）。

---

## 活跃对话

| Session 名 | 当前任务 | 最后活跃 | 状态 | 备注 |
|---|---|---|---|---|
| acme-app-ml-pipeline-eval-harness | drift 双阈值写入 configs/drift.yaml + golden set 回放收尾 | 2026-07-08 09:50 | 🟢 active | jsonl=b71c09e2 |

---

## 历史活跃

- 2026-07-06 ⚪ `acme-app-ml-pipeline-dataprep` — 清洗管线 + schema v2 校验器完工（主 commit 4a9f2c1）：五步清洗（去重/类型/imputation/异常裁剪/parquet 落盘）+ dataset_v2.yaml 逐列校验 fail-fast；null 率 3.7%→0.3% 过收紧线；report PB 四要素齐（jsonl=3f8a12c4），PB 核留痕后 kill-worker 收回
- 2026-07-05 ⚪ `acme-app-ml-pipeline-drift-summary` — 协调 worker：通读 eval-harness 逐特征 drift 明细 400+ 行 → 回 PB 5 行紧凑结论（超阈特征 top3 = session_len/click_gap/geo_bucket + 建议 0.15/0.25 双阈值档）；纯读不 commit 不写 changes，当日回收
