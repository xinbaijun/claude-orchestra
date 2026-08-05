#!/bin/bash
# board drift-fix — /peek Step 5 + chore-monitor /monitor Step 2.5
# 一键板漂自动修复（5 类异常 A/B/C/D/F 全脚本化，无 LLM 判断）
#
# 替代管家 cc 每次 /peek 手动解析 peek 输出 + 依次调 4-5 个 bash function。
# 链路对比：
#   旧版：peek → cc 解析 4 段 → 依次 board_register / board_move_to_history /
#         board_refresh_timestamp / watchlist-sync --sweep（4-5 步管家手调）
#   新版：peek → 本脚本（一行）→ 4 个 function 全调一遍 + 异常 F watchlist sweep
#
# 异常类型（详 /peek SOP Step 5）：
#   A. tmux 有 + board 没    → board_register（task 用 "待补 worker 摸排" placeholder + myjsonl 拿 jsonl 前缀）
#   B. board 有 + tmux 没    → board_move_to_history（summary 从 board task 字段拼）
#   C. board 时间戳 > 30 min → board_refresh_timestamp（仅 tmux 仍活 + 非异常 B 时）
#   D. board 状态 ⚪ + 在活跃段 → board_move_to_history（worker /收工 没自搬历史）
#   F. 已废（tmux 名作 watchlist 真相后，daemon discover 直接枚举 tmux，无盲区）
#
# 异常 E（resume_here 死引用）只读 / 报告管家手动核，**本脚本不动**（语义判断不是机械活）
#
# 用法：
#   board drift-fix             跑全部 5 类异常修复
#   board drift-fix --dry-run   只看会修啥不真改板
#   peek --no-commit | board drift-fix --from-stdin
#                                                  接管家 cc 已跑过的 peek 输出（省一次跑）
#
# 输出（一行一异常）：
#   FIX-A	<session>	<placeholder task>
#   FIX-B	<session>	<summary line>
#   FIX-C	<session>	timestamp refreshed
#   FIX-D	<session>	moved to history (⚪ /收工)
#   SKIP-<X>	<session>	<reason>
#
# 末尾 1 行汇总：`✅ N 类异常已处理 / W 个 SKIP`，或 `✅ 板态一致 + watchlist 无盲区` 全无异常时

# 运行时参数（ORCH_*）——scripts/orchestra-env.sh 单点求值（本文件在 scripts/lib/board/ 下，回溯两级）
# shellcheck source=/dev/null
source "$(dirname "$(readlink -f "$0")")/../../orchestra-env.sh"

set -uo pipefail

source ${ORCH_ROOT}/scripts/lib/board/lib.sh

DRY_RUN=0
FROM_STDIN=0
PEEK_OUT=""

while [[ "${1:-}" == --* ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --from-stdin) FROM_STDIN=1; shift ;;
    *) echo "❌ 未知 flag: $1" >&2; exit 1 ;;
  esac
done

# 数据源：peek 输出（含 board drift check 段）
if (( FROM_STDIN == 1 )); then
  PEEK_OUT=$(cat)
else
  PEEK_OUT=$(peek --no-commit 2>&1)
fi

BOARD=${ORCH_WORKSPACE}/docs/ai-workflow/session_board.md
NOW_EPOCH=$(date +%s)
STALE_THRESHOLD=$((30 * 60))   # 30 min

declare -i count_a=0 count_b=0 count_c=0 count_d=0 count_skip=0

# ────────── 异常 A：tmux 有 + board 没（peek 段 TMUX - BOARD）──────────
sessions_a=$(echo "$PEEK_OUT" | awk '
  /^TMUX - BOARD/ { in_a=1; next }
  /^BOARD - TMUX/ { in_a=0 }
  /^=== / { in_a=0 }
  in_a && /^[a-zA-Z]/ { print }
')

while IFS= read -r session; do
  [[ -z "$session" ]] && continue
  # tspawn 自带 board_register 后 异常 A 很少；命中 = 手动起 cc / tspawn board_register 失败
  jsonl_prefix=$(myjsonl "$session" 2>/dev/null | cut -c1-8)
  jsonl_prefix="${jsonl_prefix:-待补}"
  task="待补 worker 摸排"
  if (( DRY_RUN == 1 )); then
    echo "DRY-A	${session}	${task} (jsonl=${jsonl_prefix})"
  else
    out=$(board_register "$session" "$task" "$jsonl_prefix" 2>&1)
    if echo "$out" | grep -qE '已注册|跳过'; then
      echo "FIX-A	${session}	${task} (jsonl=${jsonl_prefix})"
      (( count_a++ ))
    else
      echo "SKIP-A	${session}	board_register 失败: $out"
      (( count_skip++ ))
    fi
  fi
done <<< "$sessions_a"

# ────────── 异常 B：board 有 + tmux 没（peek 段 BOARD - TMUX）──────────
sessions_b=$(echo "$PEEK_OUT" | awk '
  /^BOARD - TMUX/ { in_b=1; next }
  /^=== / { in_b=0 }
  /^[[:space:]]*$/ { if (in_b) in_b=0 }
  in_b && /^[a-zA-Z]/ { print }
')

while IFS= read -r session; do
  [[ -z "$session" ]] && continue
  # 从 board 抽 task 字段拼 summary
  task=$(awk -F' \\| ' -v sess="\`$session\`" '
    /^## 活跃对话/ { in_active=1 }
    /^## 历史活跃/ { in_active=0 }
    in_active && $2 == sess { print $3; exit }
  ' "$BOARD")
  task="${task:-未知任务（worker 已 kill）}"
  summary="- $(date '+%Y-%m-%d') ⚪ \`${session}\` — ${task}（chore-monitor 自动搬：tmux 已死）"
  if (( DRY_RUN == 1 )); then
    echo "DRY-B	${session}	${summary}"
  else
    out=$(board_move_to_history "$session" "$summary" 2>&1)
    if echo "$out" | grep -qE '已搬|跳过'; then
      echo "FIX-B	${session}	${summary}"
      (( count_b++ ))
    else
      echo "SKIP-B	${session}	board_move_to_history 失败: $out"
      (( count_skip++ ))
    fi
  fi
done <<< "$sessions_b"

# ────────── 异常 C/D：解析 board 表格自查（不靠 peek）──────────
# 抽活跃段所有 ` <session> ` | <task> | <timestamp> | <status> | <remark> 行
# 注：board status 列含 emoji（🟢/🟡/🔴/⚫/⚪），UTF-8 多字节，用 grep -F 匹配
board_rows=$(awk '
  /^## 活跃对话/ { in_active=1; next }
  /^## 历史活跃/ { in_active=0 }
  in_active && /^\| `/ { print }
' "$BOARD")

# 把异常 B 的 session 收集进 set 避免 C 误命中
declare -A in_b_set
while IFS= read -r s; do
  [[ -n "$s" ]] && in_b_set["$s"]=1
done <<< "$sessions_b"

while IFS= read -r row; do
  [[ -z "$row" ]] && continue
  # awk 拆 5 字段：| `name` | task | timestamp | status | remark |
  session=$(echo "$row" | awk -F' \\| ' '{ gsub(/^\| `|`$/, "", $1); print $1 }')
  task=$(echo "$row" | awk -F' \\| ' '{ print $2 }')
  timestamp=$(echo "$row" | awk -F' \\| ' '{ print $3 }')
  status=$(echo "$row" | awk -F' \\| ' '{ print $4 }')

  # 异常 D：status 含 ⚪ + 仍在活跃段
  if [[ "$status" == *"⚪"* ]]; then
    summary="- $(date '+%Y-%m-%d') ⚪ \`${session}\` — ${task}（chore-monitor 自动搬：worker 标⚪未自搬）"
    if (( DRY_RUN == 1 )); then
      echo "DRY-D	${session}	${summary}"
    else
      out=$(board_move_to_history "$session" "$summary" 2>&1)
      if echo "$out" | grep -qE '已搬|跳过'; then
        echo "FIX-D	${session}	${summary}"
        (( count_d++ ))
      else
        echo "SKIP-D	${session}	board_move_to_history 失败: $out"
        (( count_skip++ ))
      fi
    fi
    continue   # D 优先于 C，已搬则不再 refresh
  fi

  # 异常 C：board 时间戳 > 30 min + tmux 仍活 + 不在异常 B 集
  if [[ -n "${in_b_set[$session]:-}" ]]; then
    continue   # 走异常 B 不重复
  fi
  ts_epoch=$(date -d "$timestamp" +%s 2>/dev/null || echo 0)
  if (( ts_epoch == 0 )); then
    continue   # timestamp 解析失败（脏行）→ skip
  fi
  age=$(( NOW_EPOCH - ts_epoch ))
  if (( age <= STALE_THRESHOLD )); then
    continue   # 新鲜，不动
  fi
  # tmux 不活 → 跟异常 B 语义一样但 peek 没列（peek 的 BOARD_SET regex 只 match
  # lowercase ASCII，过滤掉非 ASCII 遗留 entry）→ SKIP 不动 + 提示管家手动处理
  if ! tmux has-session -t "$session" 2>/dev/null; then
    echo "SKIP-C	${session}	timestamp 老 ${age}s + tmux 不活（peek 不列；如确认废弃 → 管家手动 board_move_to_history）"
    (( count_skip++ ))
    continue
  fi
  if (( DRY_RUN == 1 )); then
    echo "DRY-C	${session}	timestamp 老 ${age}s → refresh"
  else
    out=$(board_refresh_timestamp "$session" 2>&1)
    if echo "$out" | grep -qE '刷新'; then
      echo "FIX-C	${session}	timestamp 老 ${age}s → refreshed"
      (( count_c++ ))
    else
      echo "SKIP-C	${session}	board_refresh_timestamp 失败: $out"
      (( count_skip++ ))
    fi
  fi
done <<< "$board_rows"

# ────────── 异常 F：废 ──────────
# tmux 名作 watchlist 真相后，daemon discover_workers 直接枚举 tmux —— 不再有"盲区"概念。
# 想让 worker 被监督 → 命名带 `-L<n>-F<n>` 后缀（tspawn 已自动注入）。
# watchlist-sync 脚本已删。

# ────────── 汇总 ──────────
total=$(( count_a + count_b + count_c + count_d ))
if (( DRY_RUN == 1 )); then
  echo "ℹ️  dry-run 完成（无副作用，未真改 board / watchlist）"
elif (( total == 0 && count_skip == 0 )); then
  echo "✅ 板态一致 + watchlist 无盲区（无异常）"
else
  echo "✅ A=${count_a} B=${count_b} C=${count_c} D=${count_d} / SKIP=${count_skip}"
fi
