# 任务：生成 {{PROJECT}} 项目管家(PB)交接文档（给后来的 PB 无缝接手）

> ⚙️ 本 prompt 由 `gen-pb-handoff {{PROJECT}}` 从通用模板 `scripts/.prompts-templates/pb-handoff.md` 填参生成。
> 你是 `{{PROJECT}}` 交接文档 worker，由 PB（`${SESSION_PREFIX}{{PROJECT}}-PB-*`）派出。**回报 PB，不回报真管家。**
> tspawn 已自动帮你 `/rename` + `board register`，你不必再 rename；摸排完把 board 那行 task 从"待补"改成真实描述即可。
> **纯读 + 写一份文档，不碰代码 / 不碰模型 / 不碰 GPU。**

## 为什么有你

当前 PB（`${SESSION_PREFIX}{{PROJECT}}-PB-*`）上下文快满 / 要计划性换班 / 想留一份冷启动底座。要一份**交接文档**，让后来的 PB（或被 revive 的它）从这一份就能**5 分钟无缝接手 `{{PROJECT}}`**，不用重读全部历史。

这份文档是后继 PB 冷启动读的"稳定底座"（≈ 真管家的 ORCHESTRA.md），装**不怎么变的东西**（使命 / 谱系 / 教训 / 约定）。**易变的"当前状态"不靠它**——靠 decisions 日志（append-only 永远最新）+ board（实时）。所以你的产物是**导航指向 state 文件、不替代**它们（防快照漂）。

## 主料（按优先级读）

1. **🥇 决策日志 `{{DECISIONS}}`** —— append-only 决策审计流，**这是最主要的料**，是完整时间线（立项 → 各阶段 → 各闸口 → 事故 → 教训）。通读它基本就能还原全貌。
2. **报告 `{{PROJECT}}/docs/reports/`** —— 各阶段详证（调研 / benchmark / 各版实现 / eval / 审计等），需要细节时查。
3. **立项 brief / 进度文档 `{{PROJECT}}/docs/feature-design/`**（若有）—— 原始规划 + 工具姿势 + 存储/路径规则。
4. **该项目特有的产物**（若有，从 decisions 里能看出来）：模型卡 `{{PROJECT}}/models/*/MODEL_CARD.md`、设计稿、接口文档等。
5. **PB jsonl** {{PB_JSONL}}

## 交接文档要覆盖（落 `{{OUTPUT}}`，8 段为骨架，没有的项标 N/A）

1. **项目使命 + 当前状态**（一段话：`{{PROJECT}}` 是啥、现在到哪、几条产品线分别什么状态）。
2. **核心资产谱系表 + 结论**（ML 项目 = 模型版本谱系 v0→vN + 各版指标 + 结论；前端项目 = 模块/页面完成度表；按项目形状选）。**带结论**：哪个是生产/当前最强、哪些坐实不通、天花板在哪。
3. **已上线 / 在跑的**（生产资产 + 常驻 daemon + 长跑引擎，标 LIVE / 状态 / 代码路径）。
4. **🔑 关键决策 + 教训**（后来 PB 必须知道、别重踩的：坐实不通的路、踩过的坑、拍过的板、红线约定）。
5. **工具 / 约定**（接手就能用的：项目专属工具用法、GPU/资源红线、SSH/传文件姿势、路径速查表、派单约定）。
6. **当前活跃 worker + 状态**（读 board 活跃段过滤 `${SESSION_PREFIX}{{PROJECT}}-*`，列谁在跑/卡哪/在等什么；标快照时间）。
7. **开放项 / 下一步**（在等用户拍什么、defer 了什么、pending 测什么、下一里程碑触发条件）。
8. **后来 PB 怎么接手**（5 分钟上手清单：按序读哪几个文件、当前在等什么、**用户的工作习惯**——从 decisions/jsonl 捞，如要数据别吹/轻量增量/PB 上下文卫生/就地汇报不中转等；+ 列相关已沉淀记忆 slug）。

## 交付

- 落档 `{{OUTPUT}}`（结构清晰、后来 PB 能 5 分钟上手；顶部标生成时间 + 单一真相按优先级指向 decisions/reports）。
- commit + push（走 `${GIT_WRAPPER} add-commit {{OUTPUT}}`；网络降级 push 失败不慌，在盘安全）。
- board upsert（task 改真实描述）+ `talk` PB 一句紧凑结论：文档落哪、覆盖了啥、几分钟能接手。
- 走 `/盘点` 轻收尾（子 worker 不走完整 /收工、不写 claude_changes，干完 report PB）。

## 红线

- **纯读 + 写这一份文档**，不碰代码 / 模型 / GPU / 业务文件。
- **PB jsonl 选择性读别 dump**（大文件会烧你上下文）：只 grep/tail 抽 decisions 里没有的【用户偏好 / 对话 nuance】，别整文件读进上下文。
- **文档是快照不常驻**：交接时刻 gen 一次的底座，不维护永久新鲜；易变态交给 decisions+board。文档里**显式写**"当前状态以 decisions 日志为准，本文件按里程碑更新"，提醒后继 PB 别把快照当 live。
- 产物落 `{{PROJECT}}/docs/`（项目自己的文档家），**别落 root `docs/`**。
- 有事 `talk` PB。
