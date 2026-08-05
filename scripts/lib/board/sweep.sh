#!/bin/bash
# board sweep — Tier 1 件套 2+3+4 集成
#
# 替代 chore-monitor cc 现造的"扫 board → 找 ⚪ / 找 stale / 修时间漂移"三类机械活，
# 让 monitor 从纯监督员升级成"状态维护 daemon"。
#
# 用法：board sweep [--dry-run]
#
# 行为（每轮 /monitor 主循环 Step 2.5 调一次）：
#
#   件套 4 - 完工 ⚪ 自动 kill:
#     status=⚪ + tmux 活 + jsonl idle > 30min → kill-worker（两件套搬历史）
#     status=⚪ + tmux 死                     → 直接搬历史（kill 跳过；daemon discover 自动停管）
#
#   件套 3 - stale board sweep:
#     非 ⚪ status + tmux 死 → board_move_to_history + 备注 "<崩溃 HH:MM>"（daemon discover 自动停管）
#
#   件套 2 - 时间戳漂移修正:
#     tmux 活 + board "最后活跃" > now + 5min（未来漂移） → board_refresh_timestamp
#     tmux 活 + board "最后活跃" < jsonl mtime - 30min（落后漂移） → board_refresh_timestamp
#
#   改名同步（治 set-freq/set-trust rename 误判崩溃）:
#     board 主键 tmux 查无 + 剥 -L<n>-F<n> 后缀按基名比对 tmux ls 命中
#     → 同步 board 行主键到新 tmux 名（RENAME-SYNC），不搬历史
#
# 安全护栏：
#   - 拒绝处理服务 session（chore-monitor / chore-runner / butler / ${ORCH_SERVICE_SESSION}）
#   - 完工 kill 双条件（⚪ + 30min idle）防误杀
#   - 漂移修正只在超 5min/30min 窗口才动，常态波动不触发
#   - 全部 Edit-only 不 commit（沿用 monitor "永不 commit" 原则，piggyback sweep）
#   - --dry-run 模式仅输出动作不执行，便于 debug
#
# 输出（每行 TAB 分隔 action / session / detail）：
#   KILL-COMPLETED    <session>   idle=Ns
#   STALE-COMPLETED   <session>   tmux-dead-completed
#   STALE-CRASHED     <session>   tmux-dead-status=<old>
#   RENAME-SYNC       <session>   -> <new-name>
#   DRIFT-FUTURE      <session>   board=<bts> now=<now>
#   DRIFT-STALE       <session>   board=<bts> jsonl=<jts>
#   SKIP              <session>   reason
#   FAIL-*            <session>   subop-failed
#
# 退出码：
#   0 — sweep 完成（无论各 worker 动作成败）
#   1 — 参数错 / board.md 不存在

# 运行时参数（ORCH_*）——scripts/orchestra-env.sh 单点求值（本文件在 scripts/lib/board/ 下，回溯两级）
# shellcheck source=/dev/null
source "$(dirname "$(readlink -f "$0")")/../../orchestra-env.sh"

set -uo pipefail

BOARD_FILE="${BOARD_FILE:-${ORCH_WORKSPACE}/docs/ai-workflow/session_board.md}"
JSONL_DIR="${ORCH_JSONL_DIR}"
DRY_RUN=0

if [[ "${1:-}" == "--dry-run" ]]; then
  DRY_RUN=1
elif [[ "${1:-}" == "-h" ]] || [[ "${1:-}" == "--help" ]]; then
  sed -n '2,42p' "$0"
  exit 0
fi

if [[ ! -f "$BOARD_FILE" ]]; then
  echo "❌ board 文件不存在: $BOARD_FILE" >&2
  exit 1
fi

# source butler-helpers 拿 board_refresh_timestamp / board_move_to_history / _board_safe_write
# （直接 source 比 launcher exec 快，sweep 调几十次时显著）
source ${ORCH_ROOT}/scripts/lib/board/lib.sh
# 对齐 helpers 的 BOARD 到本脚本的 BOARD_FILE（默认值相同；测试 env 覆盖 BOARD_FILE 时
# helpers 函数也跟着写测试副本，否则 move/refresh/rename 会绕过沙盒写真 board）
BOARD="$BOARD_FILE"

# 改名同步：board 行主键 old → new（活跃段内，仅第一列 session 名替换）
rename_board_key() {
  local old="$1" new="$2"
  local tmp awk_rc
  tmp=$(mktemp)
  awk -v old="$old" -v new="$new" '
    /^## 活跃对话/{in_active=1}
    /^## 历史活跃/{in_active=0}
    in_active && $0 ~ "^\\| `" old "` " {
      sub("^\\| `" old "`", "| `" new "`")
      print; next
    }
    { print }
  ' "$BOARD_FILE" > "$tmp"
  awk_rc=$?
  _board_safe_write "$tmp" "rename_board_key" "$awk_rc"
}

NOW_EPOCH=$(date +%s)
NOW_HHMM=$(date '+%H:%M')
TODAY=$(date '+%Y-%m-%d')

# 提取活跃段所有 markdown table 行（开头 | ` 的行，| --- | 表头不取）
ACTIVE_ROWS=$(awk '
  /^## 活跃对话/{in_active=1; next}
  /^## 历史活跃/{in_active=0}
  in_active && /^\| `/ { print }
' "$BOARD_FILE")

if [[ -z "$ACTIVE_ROWS" ]]; then
  echo "SKIP-ALL no-active-rows"
  exit 0
fi

# 服务 session 黑名单（永不动）
is_service_session() {
  case "$1" in
    chore-monitor|chore-runner|butler|${ORCH_SERVICE_SESSION}) return 0 ;;
    *) return 1 ;;
  esac
}

# 解析单行 board → echo 5 列 TAB 分隔
parse_row() {
  local row="$1"
  local session task last_active status remark
  session=$(echo "$row" | awk -F'`' '{print $2}')
  task=$(echo "$row" | awk -F'|' '{print $3}' | sed 's/^ *//;s/ *$//')
  last_active=$(echo "$row" | awk -F'|' '{print $4}' | sed 's/^ *//;s/ *$//')
  status=$(echo "$row" | awk -F'|' '{print $5}' | sed 's/^ *//;s/ *$//')
  remark=$(echo "$row" | awk -F'|' '{print $6}' | sed 's/^ *//;s/ *$//')
  printf '%s\t%s\t%s\t%s\t%s\n' "$session" "$task" "$last_active" "$status" "$remark"
}

# 拿 jsonl mtime（从 remark 抽 jsonl=<8位> + glob 找完整文件）
get_jsonl_mtime() {
  local remark="$1"
  local prefix
  prefix=$(echo "$remark" | grep -oE 'jsonl=[0-9a-f]+' | head -1 | cut -d= -f2)
  [[ -z "$prefix" ]] && { echo 0; return; }
  local jsonl
  jsonl=$(ls "$JSONL_DIR"/${prefix}*.jsonl 2>/dev/null | head -1)
  [[ -z "$jsonl" ]] && { echo 0; return; }
  stat -c %Y "$jsonl" 2>/dev/null || echo 0
}

# board 时间戳 → epoch（YYYY-MM-DD HH:MM 格式）
board_ts_epoch() {
  local ts="$1"
  [[ "$ts" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2}$ ]] || { echo 0; return; }
  date -d "$ts" +%s 2>/dev/null || echo 0
}

# 主循环
while IFS= read -r row; do
  [[ -z "$row" ]] && continue
  parsed=$(parse_row "$row")
  IFS=$'\t' read -r session task last_active status remark <<< "$parsed"

  [[ -z "$session" ]] && continue

  # 服务 session 永不动
  if is_service_session "$session"; then
    echo "SKIP	${session}	service-session"
    continue
  fi

  # tmux 存活
  if tmux has-session -t "$session" 2>/dev/null; then
    tmux_alive=1
  else
    tmux_alive=0
  fi

  # ── 改名同步：monitor set-freq/set-trust 改 tmux 名后缀（如 -F1→-F2）
  # 会让 board 旧名行查无 session 被误判崩溃搬历史。判死前先剥
  # -L<n>-F<n> 后缀按基名比对 tmux ls，命中 = 改名不是死 → 同步 board 主键
  if (( tmux_alive == 0 )); then
    base=$(echo "$session" | sed -E 's/-L[0-9]-F[0-9]$//')
    renamed_to=""
    while IFS= read -r t; do
      [[ -z "$t" || "$t" == "$session" ]] && continue
      tb=$(echo "$t" | sed -E 's/-L[0-9]-F[0-9]$//')
      [[ "$tb" == "$base" ]] && { renamed_to="$t"; break; }
    done < <(tmux ls -F '#{session_name}' 2>/dev/null)
    if [[ -n "$renamed_to" ]]; then
      if (( DRY_RUN == 1 )); then
        echo "DRY-RUN	${session}	RENAME-SYNC -> ${renamed_to}"
        continue
      fi
      if rename_board_key "$session" "$renamed_to" >/dev/null 2>&1; then
        echo "RENAME-SYNC	${session}	-> ${renamed_to}"
      else
        echo "FAIL-RENAME	${session}	board-key-rewrite-failed"
      fi
      continue
    fi
  fi

  jsonl_mtime=$(get_jsonl_mtime "$remark")
  board_epoch=$(board_ts_epoch "$last_active")

  # ── 件套 4: ⚪ 完工 ──────────────────────────────────────────
  if [[ "$status" == *⚪* ]]; then
    if (( tmux_alive == 0 )); then
      # tmux 已死，仅搬历史段（kill-session 也白调）
      summary="- $TODAY ⚪ \`$session\` — $task (已完工 + tmux 死，monitor sweep $NOW_HHMM)"
      if (( DRY_RUN == 1 )); then
        echo "DRY-RUN	${session}	STALE-COMPLETED"
        continue
      fi
      # sentinel unregister 删（tmux 已死，daemon discover 自动找不到）
      if board_move_to_history "$session" "$summary" >/dev/null 2>&1; then
        echo "STALE-COMPLETED	${session}	tmux-dead-completed"
      else
        echo "FAIL-MOVE	${session}	board-move-failed"
      fi
      continue
    fi

    # tmux 还活，看 idle
    if (( jsonl_mtime == 0 )); then
      echo "SKIP	${session}	completed-but-no-jsonl"
      continue
    fi
    idle_sec=$(( NOW_EPOCH - jsonl_mtime ))
    if (( idle_sec > 1800 )); then
      summary="- $TODAY ⚪ \`$session\` — $task (完工 + idle ${idle_sec}s, monitor auto-kill $NOW_HHMM)"
      if (( DRY_RUN == 1 )); then
        echo "DRY-RUN	${session}	KILL-COMPLETED idle=${idle_sec}s"
        continue
      fi
      if kill-worker "$session" "$summary" >/dev/null 2>&1; then
        echo "KILL-COMPLETED	${session}	idle=${idle_sec}s"
      else
        echo "FAIL-KILL	${session}	kill-worker-failed"
      fi
      continue
    fi

    echo "SKIP	${session}	completed-but-idle=${idle_sec}s(<1800)"
    continue
  fi

  # ── 件套 3: 非 ⚪ + tmux 死 ────────────────────────────────────
  if (( tmux_alive == 0 )); then
    summary="- $TODAY ❌ \`$session\` — $task (tmux 崩 / cc 死 ${NOW_HHMM}；原 status=$status)"
    if (( DRY_RUN == 1 )); then
      echo "DRY-RUN	${session}	STALE-CRASHED"
      continue
    fi
    # sentinel unregister 删（tmux 已死，daemon discover 自动找不到）
    if board_move_to_history "$session" "$summary" >/dev/null 2>&1; then
      echo "STALE-CRASHED	${session}	tmux-dead-status=${status}"
    else
      echo "FAIL-MOVE	${session}	board-move-failed"
    fi
    continue
  fi

  # ── 件套 2: 时间戳漂移修正 ───────────────────────────────────
  if (( board_epoch > 0 )) && (( jsonl_mtime > 0 )); then
    # 未来漂移：board > now + 5min
    if (( board_epoch > NOW_EPOCH + 300 )); then
      if (( DRY_RUN == 1 )); then
        echo "DRY-RUN	${session}	DRIFT-FUTURE board=${last_active}"
        continue
      fi
      if board_refresh_timestamp "$session" >/dev/null 2>&1; then
        echo "DRIFT-FUTURE	${session}	board=${last_active}"
      else
        echo "FAIL-REFRESH	${session}	board-refresh-failed"
      fi
      continue
    fi

    # 落后漂移：board < jsonl mtime - 30min
    if (( board_epoch < jsonl_mtime - 1800 )); then
      jsonl_ts=$(date -d "@$jsonl_mtime" '+%Y-%m-%d %H:%M' 2>/dev/null || echo "?")
      if (( DRY_RUN == 1 )); then
        echo "DRY-RUN	${session}	DRIFT-STALE board=${last_active} jsonl=${jsonl_ts}"
        continue
      fi
      if board_refresh_timestamp "$session" >/dev/null 2>&1; then
        echo "DRIFT-STALE	${session}	board=${last_active} jsonl=${jsonl_ts}"
      else
        echo "FAIL-REFRESH	${session}	board-refresh-failed"
      fi
      continue
    fi
  fi

  echo "SKIP	${session}	status=${status}"
done <<< "$ACTIVE_ROWS"
