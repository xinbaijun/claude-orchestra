# 三层编排样例（butler → 项目 PB → 子 worker）

> **⚠️ 全部内容虚构，仅演示形制。** 项目 `acme-app` / `ml-pipeline`、所有人名会话名、commit hash、数据指标都是编的，
> 用来让你不装系统也能读懂"真管家 → 项目管家（PB）→ 子 worker"三层怎么协作、留痕文件之间怎么串。
>
> **占位符说明**：模板正文用 `${PROJECT_NAME}` 等占位符，但本样例演示的是**装机后的形态**，
> 所以直接用虚构实值（PROJECT_NAME=`acme-app`，前缀 `acme-app-`，真管家 session=`manager`），不再出现 `${...}`。

## 三层是谁

```
manager（真管家：唯一调度中枢，只读总结 + 派单/回收）
  │  bootstrap-pb.prompt.md（提拔 PB 的派单 prompt）
  ▼
acme-app-ml-pipeline-PB（项目管家：ml-pipeline 命名空间内的派单/回收权）
  │  sub-worker-brief.prompt.md（PB 派子 worker 的 brief）
  ├──▶ acme-app-ml-pipeline-dataprep       （清洗管线，完工已回收）
  ├──▶ acme-app-ml-pipeline-eval-harness   （评测骨架，在飞）
  └──▶ acme-app-ml-pipeline-drift-summary  （协调 worker：吞 verbose 报告只回紧凑结论）
```

留痕四象限在三层里的落点：**decisions 按谁管，changes 按谁派**。
PB 管项目 → 写 `ml-pipeline-decisions.md`；子 worker 是 PB 派的 → 写项目层 `ml-pipeline-claude_changes.md`；
子 worker 的收工历史经 `projects.conf` 路由进项目板 `ml-pipeline-session_board.md`（不灌爆根板）。

## 每个文件是什么

| 文件 | 一句话 |
|---|---|
| `bootstrap-pb.prompt.md` | 真管家提拔 PB 的派单 prompt 实例（Step 0 = /rename + /project-butler） |
| `ml-pipeline-decisions.md` | PB 决策日志实例：接手 / 派单🐣 / 闸口判定 / 拍板⏳→✅ / 回收🪦 / 上下文卫生 |
| `ml-pipeline-PB-handoff.md` | PB 换代交接文档实例（照 `scripts/.prompts-templates/pb-handoff.md` 8 段） |
| `sub-worker-brief.prompt.md` | PB 派子 worker 的 brief 实例（含完工四要素 + 等 kill-worker 不自 kill） |
| `ml-pipeline-claude_changes.md` | 项目层变更历史档实例（子 worker 完工 append，四段格式） |
| `ml-pipeline-session_board.md` | 项目板实例（活跃段 1 行在飞 + 历史活跃段已收工的） |
| `projects.conf.snippet` | `.orchestra/projects.conf` 对应的启用行（board 路由注册） |

## 文件之间怎么串（读的时候对着看）

1. `bootstrap-pb.prompt.md` 派出 PB → decisions 7-01 10:05「接手 bootstrap」条。
2. decisions 7-02 / 7-04 两条 🐣 派出 `dataprep` / `eval-harness` → 两个名字出现在 board 和 changes 里。
3. `dataprep` 完工：changes 7-03 / 7-06 两条是它写的 → decisions 7-06 🪦 回收 → board 搬「历史活跃」。
4. `eval-harness` 在飞：board 活跃段那一行；它的 brief 就是 `sub-worker-brief.prompt.md`。
5. decisions 7-05 🧹 插协调 worker `drift-summary` → board 历史里有它（纯读不 commit，所以 changes 里没有它）。
6. PB 快换代 → 7-08 生成 `ml-pipeline-PB-handoff.md`（decisions 顶部 📄 条）。

## 怎么把这套用到你项目（4 步）

1. **改名**：把 `acme-app` 换成你 init.sh 装机时的 PROJECT_NAME，`ml-pipeline` 换成你的子项目名；PB / 子 worker 会话名照 `<前缀><项目>-<角色>` 拼。
2. **注册路由**：照 `projects.conf.snippet` 往 `.orchestra/projects.conf` 加一行（board 路径按你的项目布局改，通常是 `<project>/docs/session_board.md`）。
3. **提拔 PB**：真管家照 `bootstrap-pb.prompt.md` 的骨架写派单 prompt，`tspawn` 起 PB；PB 建自己的 `<project>-decisions.md`。
4. **跑起来**：PB 照 `sub-worker-brief.prompt.md` 骨架派子 worker；子 worker 完工 report PB + append 项目层 changes + 等 `kill-worker` 收回。SOP 详见 `.claude/commands/project-butler.md` 与 CLAUDE.md「两套记录模型」段。
