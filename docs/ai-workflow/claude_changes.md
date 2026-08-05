# Claude Changes Log — 中央层变更历史档

> **用途**：worker 完工时 append 一条结构化变更条目，形成可 grep 的项目变更历史。**只写不读**——会话开局不默认读（开局读 ORCHESTRA.md / pending_tests / resume_here / pending_questions 四件），后续任务依赖近期改动上下文时再按需 grep。配合 `changes-append` 工具写入（自动 date 填标题日期 + 定位插入点 + 超阈自动归档），不必手工 Edit。

---

## 规则

- **只写不读**：历史归档性质，永远不修改过去条目；查询靠 grep，不靠通读
- **最新在上**：新条目插在「变更流」段内最上方（`changes-append` 自动定位；手工 Edit 也照此）
- **两层路由（键 = 谁派的，不看 cwd，不存在双写）**：
  - **本文件（中央层）**：管家（butler）直派的 worker / 独立任务对话完工时写 → `changes-append central`
  - **项目层** `<项目名>-claude_changes.md`（同目录，多项目 monorepo 用）：项目管家（PB）派出的子 worker 完工时写 → `changes-append <项目名>`（文件不存在会自动创建）
- **超阈自动归档**：`changes-append` 写入后超 1500 行（`--threshold` 可调）自动切最老整段条目到 `docs/_archive/claude_changes/`（模板 .gitignore 默认不入库），本文件保持轻量

## 条目格式

```markdown
## YYYY-MM-DD — 功能标题

### 新建文件
- 文件路径：说明

### 修改文件
- 文件路径：改了什么

### 设计要点
- 关键实现细节

### Bug 修复
- 问题 → 修复方式
```

字段约束：

| 部分 | 说明 |
|---|---|
| 标题日期 | `changes-append` 用 `date` 真时间生成，禁止脑补；正文不要自带 `## ` 条目头 |
| 四段小节 | 按实际情况取舍（纯新增可只留「新建文件」；没修 bug 就不写「Bug 修复」段） |
| 粒度 | 一个功能/任务一条；同主题多文件合并写，别按文件拆碎 |

---

## 变更流

<!-- 真实条目从下面追加，最新在上（changes-append 自动定位，条目头形如 ## YYYY-MM-DD — 标题） -->
