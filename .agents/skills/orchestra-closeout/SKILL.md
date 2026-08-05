---
name: orchestra-closeout
description: "用于用户显式调用 `$orchestra-closeout` 收工；普通收工路由 `sop/done.md`，用户明确要求 PB 项目阶段收工时路由 `sop/project-closeout.md`，默认禁止隐式调用。"
---

# 编队收工 — 薄路由

1. 定位本 skill 所属、同时包含根 `ORCHESTRA.md`、`sop/done.md` 与 `sop/project-closeout.md` 的工作区根；无法唯一定位就停止。
2. 普通收工从头到尾完整读取 `<工作区根>/sop/done.md`；仅当用户明确要求 PB 项目阶段收工时，改为完整读取 `<工作区根>/sop/project-closeout.md`。
3. 严格执行所选 SOP。

本文件只做路由，不承载规则；任何规则冲突以真身文档为准。
