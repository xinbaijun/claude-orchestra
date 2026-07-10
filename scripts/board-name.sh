#!/bin/bash
# board-name.sh — 「基名」normalize 单一真相（board-basename-key）
#
# 背景（板漂根源）：sentinel daemon 把 trust+freq 编码进 tmux session 名后缀
# `-L<n>-F<n>`（「tmux 名作 watchlist 单一真相」）。这个后缀**会漂移**：
#   - F 自适应降频（F1→F2→F3→F4，retier 每 tick 可能改）
#   - L set-trust 改
# 凡是以「带后缀全名」做 board 主键 / 跨工具主键的东西都遭殃 → 同一 worker 因
# tspawn(带后缀注册) / worker 自注册(裸名) / set-trust 改后缀 在 board 留多个变体行。
#
# 解法（治本）：分两层 ——
#   - **物理层**（daemon 的单一真相）：tmux 真名继续带 `-L<n>-F<n>` 后缀，daemon
#     discover_workers / 撞框 dispatch 全靠它。本 lib **不碰** tmux 真名。
#   - **逻辑层**（board / 工具 / 文档 / 对话间的主键）：一律用「基名」（剥后缀）。
#     凡是写 board 主键 / 按 session 名查 board 行 / tmux 名 vs board 主键比对的地方，
#     都先过 board_basename 收敛到基名 → 源头只存基名 → 不再有变体行。
#
# 用法（source 后调）：
#   source "$ORCH_ROOT/scripts/board-name.sh"   # 同目录兄弟库亦可 dirname ${BASH_SOURCE[0]} 姿势
#   base=$(board_basename "$session")          # 函数形式（pure string）
#   echo "$names" | sed -E "$BOARD_BASENAME_SED"  # pipeline 形式（同一 regex 源）
#
# normalize 规则（幂等：已是基名再过零副作用）：
#   1. 剥结尾 `-watched`（旧派单后缀，历史遗留）
#   2. 剥结尾 `-L<n>-F<n>`（daemon trust+freq 后缀；L0-2 / F0-4 均单位数）
#
# ⚠️ 跟 resolve-target.sh 的关系：那个是 **resolve 正向**（任意/stale 入参 → 当前
#    live tmux 全名，给 talk/tpush/kill-worker 等"对 tmux 动手"的工具用），内部自带一份
#    `${input%-L[0-9]-F[0-9]}` 剥后缀（单位数 glob，等价本 lib）。本 lib 是 **normalize
#    反向**（任意入参 → board 逻辑基名，给写/查 board 的地方用）。两者方向相反、消费者不同，
#    各保留一份剥后缀实现是有意的分层，不是重复。

# 防重复 source
[[ -n "${_BOARD_NAME_LIB_LOADED:-}" ]] && return 0 2>/dev/null
_BOARD_NAME_LIB_LOADED=1

# 运行时参数单点求值（本 lib 自身纯字符串零参数，source 保持库族一致姿势，幂等无害）
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/orchestra-env.sh"

# pipeline 形式复用的同一 regex（sed -E 语法）；函数与管道共用此唯一定义
BOARD_BASENAME_SED='s/-watched$//; s/-L[0-9]+-F[0-9]+$//'

# board_basename <name> → stdout 基名
board_basename() {
  printf '%s' "${1:-}" | sed -E "$BOARD_BASENAME_SED"
}
