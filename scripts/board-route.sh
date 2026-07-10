#!/bin/bash
# board-route.sh — 「收工历史」路由单一真相（H2 分层，session-board-tiering）
#
# 背景：多项目 monorepo 里，根板 `docs/ai-workflow/session_board.md` 历史段容易被几个
# 大 PB 项目的子 worker 灌满，主线/独立任务被淹没。
#
# H2 分层：PB 项目子 worker 的**收工历史**路由到 `<project>/docs/session_board.md`，
# **活跃段仍留根板不动**（所以 peek 漂移 / daemon discover+撞框 / git B1 自动 upsert /
# board_register 全零改动——这是 H2 比"全分文件"便宜的根本）。唯一消费者是
# butler-helpers.sh 的 board_move_to_history（搬历史路径）。
#
# 路由规则（取首个命中，顺序重要）：
#   1. `*-PB` 结尾（PB 本身）→ 根板。PB 收工 = 项目里程碑，留根板醒目。
#      注意必须排在项目前缀之前：<proj>-PB 同时匹配 *-PB 和 <proj>-*，要走 *-PB。
#   2. projects.conf 里已注册的 PB 项目前缀 → 对应 <project>/docs/session_board.md
#   3. 其它（主线 / 独立任务 / 未知前缀）→ 根板（安全兜底 = 现状，无破坏）
#
# 配置化（脱敏 + 通用化的关键）：项目路由表外置到
# `${ORCHESTRA_CONF:-$ORCH_WORKSPACE/.orchestra}/projects.conf`（工作区态），格式每行：
#     <session基名 glob><TAB><board 相对 ORCH_WORKSPACE 路径>
# **默认空 = 全留根板**（扁平单项目仓用不到 PB 路由，本文件留空即可）。
# 加新 PB 项目 = 在 projects.conf 加一行；没加 → 落根板兜底，不会出错。
#
# 测试可覆盖：ORCH_WORKSPACE=<tmp> 重定向所有项目板根；BOARD=<tmp根板> 重定向根板；
# ORCHESTRA_CONF=<tmp> 喂自定义 projects.conf。
#
# 用法（source 后调）：
#   source "$ORCH_ROOT/scripts/board-route.sh"   # 同目录兄弟库亦可 dirname ${BASH_SOURCE[0]} 姿势
#   hist=$(board_route "$session")   # → 目标历史板绝对路径

# 防重复 source
[[ -n "${_BOARD_ROUTE_LIB_LOADED:-}" ]] && return 0 2>/dev/null
_BOARD_ROUTE_LIB_LOADED=1

# 运行时参数（ORCH_WORKSPACE 等）单点求值
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/orchestra-env.sh"

# 依赖 board_basename（剥 -L<n>-F<n> / -watched 后缀）——同目录兄弟库
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/board-name.sh" 2>/dev/null || \
  board_basename() { printf '%s' "${1:-}" | sed -E 's/-watched$//; s/-L[0-9]+-F[0-9]+$//'; }

# board_route <session> → stdout 目标历史板绝对路径
board_route() {
  local base; base=$(board_basename "${1:-}")
  local root="$ORCH_WORKSPACE"
  local root_board="${BOARD:-$root/docs/ai-workflow/session_board.md}"
  # 1. *-PB 本身 → 根板（项目里程碑留根板醒目）
  case "$base" in
    *-PB) echo "$root_board"; return ;;
  esac
  # 2. projects.conf 路由表（默认空文件 = 跳过，全落根板兜底；conf 挂工作区态）
  local conf="${ORCHESTRA_CONF:-$ORCH_WORKSPACE/.orchestra}/projects.conf"
  if [[ -f "$conf" ]]; then
    local glob path
    while IFS=$'\t' read -r glob path; do
      [[ -z "$glob" || "$glob" == \#* ]] && continue
      # shellcheck disable=SC2053
      case "$base" in
        $glob) echo "$root/$path"; return ;;
      esac
    done < "$conf"
  fi
  # 3. 主线 / 未知前缀 → 根板（安全兜底）
  echo "$root_board"
}
