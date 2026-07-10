# ml-pipeline 项目决策日志

> **样例，内容虚构。** PB = `acme-app-ml-pipeline-PB`（命名空间 `acme-app-ml-pipeline-*`）
> append-only，最新在上。时间戳 `date` 取，禁脑补。
> 配套：子 worker 收工历史 `ml-pipeline-session_board.md`；变更档 `ml-pipeline-claude_changes.md`；深度报告 `ml-pipeline/docs/reports/`。

## 通知流

- 2026-07-08 11:35 | ⏳ | 📄 | **PB 交接文档落档（`ml-pipeline-PB-handoff.md`）**。上下文将满，计划性换代。8 段全填：使命 / 管线谱系 v0→v2 / LIVE 资产 / 关键教训 / 约定路径表 / 在飞 worker / 开放项 / 5 分钟上手清单；显式标"快照非 live，以本日志 + board 为准"。待用户过目验收。
- 2026-07-07 16:20 | ✅ | 📜 | **drift check 阈值拍板：PSI > 0.15 告警、> 0.25 阻断（用户点头）**。eval-harness 用 7-01~7-05 五天特征分布跑出 0.10/0.15/0.25 三档候选，0.10 档误报率 22% 太吵坐实否决。双阈值写死进 `configs/drift.yaml`，以后改阈值只动配置不动代码。
- 2026-07-06 10:15 | ✅ | 🪦 | **kill 回收 `dataprep`（完工）**。清洗管线 + schema v2 校验器 + null 修复全落地（主 commit 4a9f2c1，changes 见项目层 7-03 / 7-06 两条），report 四要素齐（session / commit / 一句话成果 / jsonl=3f8a12c4）→ 核完留痕 `kill-worker` 收回，board 搬历史。已 talk 真管家（manager）报生命周期结束。
- 2026-07-05 16:40 | ✅ | 🧹 | **上下文卫生：插协调 worker `drift-summary`，PB 不直接吞 eval 逐 case 明细**。eval-harness 产出的逐特征 drift 明细 400+ 行 verbose，PB 直读烧上下文 → 派轻量协调 worker 通读后只回 5 行紧凑结论（超阈特征 top3 = session_len / click_gap / geo_bucket + 建议双阈值档）。教训沉淀：verbose 产物一律走「协调 worker 窄通道」，PB 只吃结论。
- 2026-07-04 14:25 | ✅ | 🐣 | **派出 `eval-harness`（板注册 `acme-app-ml-pipeline-eval-harness`，L0）**。任务：golden set 回放骨架 + 特征 drift check 首版（阈值出候选档给 PB 拍，不自定）。brief 见 `sub-worker-brief.prompt.md`；跟 dataprep 收尾不同目录无 race。已 talk 真管家（manager）报生命周期开始。
- 2026-07-03 15:10 | ✅ | 🚦 | **闸口判定：dataprep 首版 null 率 3.7% 超验收线 2% → 不回炉，就地加 imputation**。根因坐实是上游埋点 7-02 起新增可选字段（非清洗 bug），回炉重跑无意义 → 放行进第二轮：数值列中位数填充 + 类别列显式 UNKNOWN 桶，复测线收紧到 < 0.5%。
- 2026-07-02 09:40 | ✅ | 🐣 | **派出 `dataprep`（板注册 `acme-app-ml-pipeline-dataprep`，L0）**。任务：ingest 清洗管线首版 + 按 schema v2 的逐列校验器。红线 = 只动 `ml-pipeline/pipelines/` 与 `ml-pipeline/schemas/`；完工 report PB 四要素 + append 项目层 changes，**不自 kill**。已 talk 真管家（manager）报生命周期开始。
- 2026-07-01 17:05 | ✅ | 📜 | **dataset schema v2 方案拍板：列式 parquet + 显式 schema 文件（⏳ 11:20 提案 → ✅ 用户 17:05 确认）**。对比 jsonl 直存：parquet 列裁剪省下游读 IO 约六成、schema 文件（`schemas/dataset_v2.yaml`）让校验器和文档共用单一真相。迁移策略：v1 jsonl 保留只读 30 天后清。
- 2026-07-01 10:05 | ✅ | 🎩 | **接手 bootstrap，正式就任 ml-pipeline PB**。真管家（manager）派单 prompt 见 `bootstrap-pb.prompt.md`；已 /rename + /project-butler + 根板注册（jsonl=9d02e7a1）。摸排结论：现状 = 裸数据目录 + 半截清洗脚本，主线三步 = schema 定版 → 清洗管线 → 评测骨架；schema 方案对比今天先出。
