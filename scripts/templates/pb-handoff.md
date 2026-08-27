任务：生成 {{PROJECT}} 项目管家交接文档

> 本 prompt 由 `gen-pb-handoff {{PROJECT}}` 从 tracked 模板
> `scripts/templates/pb-handoff.md` 生成。
> 你是 `{{PROJECT}}` 交接文档 worker，运行身份为 `{{SESSION}}`，
> PB namespace 为 `{{NAMESPACE}}`；由该项目当前管家派出并回报派单人。
> 纯读项目事实，只写一份交接文档，不碰代码、模型、GPU 或生产运行态。

目标：

生成一份后来管家可冷启动读取的稳定底座。项目连续性来自 canonical decisions、
reports、pending/resume、Git 事实和 session board；对话可以更换，不依赖继承旧对话身份。

这份文档保存不常变化的使命、谱系、教训和约定。易变的当前状态继续以 canonical
state 和 board 为准，交接文档不得复制出第二套账。

主料（按优先级）：

1. `{{DECISIONS}}`：append-only 决策时间线，是首要事实源。
2. `docs/ai-workflow/{{PROJECT}}/`：当前 handoff、resume、pending questions/tests、项目 board 等状态文件。
3. 根 `docs/ai-workflow/session_board.md`：当前活跃会话和任务状态。
4. `{{PROJECT}}/docs/reports/` 及项目特有报告、模型卡、接口或设计文档。
5. 项目 Git：当前分支、HEAD、worktree/dirty 状态和近期相关提交。

缺失的文件明确标注“无/未建立”，不得用猜测补齐。

交接文档结构：

落到 `{{OUTPUT}}`，至少覆盖以下八段：

1. 项目使命和当前阶段。
2. 核心资产或版本谱系，以及已经证实的结论。
3. 已上线、正在运行或当前采用的实现。
4. 关键决策、失败路线、事故教训和红线。
5. 工具、路径、资源与协作约定。
6. 当前活跃 worker、任务和阻塞项，并注明快照时间。
7. 开放问题、待测项、下一里程碑及触发条件。
8. 后来管家的五分钟冷启动清单：按顺序读哪些 canonical 文件、先核哪些 Git/runtime 事实。

交付：

- 文档顶部标注生成时间，并声明“当前状态以 decisions/state/board 为准”。
- 走 `${GIT_WRAPPER} add-commit {{OUTPUT}}` 提交明确路径；push 失败按现有降级规则报告。
- 更新自己的 board task，并通过 `talk` 向派单人报告文档路径、覆盖范围和剩余风险。
- 轻量收尾，不自行销毁会话。

红线：

- 不从对话运行时身份推断项目事实或管理权限。
- 不把交接文档变成常驻第二账本，不覆盖 decisions/state/board。
- 不改写历史 handoff；只更新 `{{OUTPUT}}` 指定的当前交接文档。
- 不碰项目代码、模型、GPU、生产 state 或无关 dirty 文件。
