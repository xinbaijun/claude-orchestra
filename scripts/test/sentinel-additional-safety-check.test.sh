#!/bin/bash
# Codex Additional safety checks → Keep waiting 独立回归。
# 从 sentinel-daemon 提取生产函数；fake tmux 只记录键并按 fixture 推进画面，不连接真实 session。

set -uo pipefail

# ── 前置：本测试与被测 daemon 都用关联数组，需要 bash ≥ 4 ──────────────
# 不加这道守卫的话，在 bash 3.2（macOS 自带）下 declare -A 静默失败，
# 测试会停在半路、**退出码仍是 0**，看起来像跑完了。宁可显式拒绝。
if ((BASH_VERSINFO[0] < 4)); then
  echo "SKIP: 需要 bash >= 4（当前 ${BASH_VERSION}）。" >&2
  echo "      本测试与 sentinel-daemon 都依赖关联数组；macOS 自带 bash 是 3.2，" >&2
  echo "      请用 brew 安装的 bash 运行：/opt/homebrew/bin/bash \$0" >&2
  exit 127
fi

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
DAEMON="${DAEMON:-$ROOT/scripts/sentinel-daemon}"
FIXDIR="$ROOT/scripts/test/fixtures/sentinel-additional-safety-check"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# shellcheck source=/dev/null
source "$ROOT/scripts/prompt-transport.sh"
eval "$(grep -E '^ADDITIONAL_SAFETY_(TITLE|BODY|OPT[123])=' "$DAEMON")"
eval "$(sed -n '/^additional_safety_candidate_present() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^additional_safety_frame_state() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^additional_safety_log() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^handle_additional_safety_check() {/,/^}/p' "$DAEMON")"
# 7-27 返工：nudge/verify 生产路径已接入 rate-limit handler，harness 必须装载同族依赖，
# 否则 127 被 if 吞掉、计数虚绿（reviewer 实锤）。stderr 为空在末尾单独断言。
eval "$(grep -E '^RATE_LIMIT_MODEL_(TITLE|BODY_RE|OPT2|OPT3)=' "$DAEMON")"
eval "$(sed -n '/^rate_limit_model_candidate_present() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^rate_limit_model_frame_state() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^rate_limit_model_log() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^handle_rate_limit_model_switch() {/,/^}/p' "$DAEMON")"
eval "$(grep -E '^(PERM_FRAME_REGEX|IDLE_CURSOR_REGEX|FRAME_KIND_REGEX|PERM_FOOTER_REGEX)=' "$DAEMON")"
eval "$(sed -n '/^frame_scan_window() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^perm_frame_present() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^classify_frame() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^verify_frame_still_present() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^nudge_stuck_frame() {/,/^}/p' "$DAEMON")"

ADDITIONAL_SAFETY_LOG="$TMP/audit.log"
RATE_LIMIT_MODEL_LOG="$TMP/audit-rl.log"
declare -A ADDITIONAL_SAFETY_LATCH
declare -A RATE_LIMIT_MODEL_LATCH
STDERR_LOG="$TMP/harness-stderr.log"
exec 2>"$STDERR_LOG"
declare -A ENTRY_STATE_FRAME_PRESENT
declare -A ENTRY_STATE_FRAME_KIND
declare -A ENTRY_STATE_TMUX_ALIVE
declare -A ENTRY_STATE_USER_AGE_MIN
declare -A ENTRY_STATE_LAST_NUDGE_TS
NUDGE_IDLE_MIN=3
NUDGE_THROTTLE_SEC=180

worker_base() { printf '%s\n' "${1%%:*}"; }
log_line() { printf '%s\n' "$1" >> "$TMP/daemon.log"; }
sleep() { :; }

PASS=0
FAIL=0
fail() { printf '  ❌ %s\n' "$1"; FAIL=$((FAIL + 1)); }
pass() { printf '  ✅ %s\n' "$1"; PASS=$((PASS + 1)); }

assert_state() {
  local fixture="$1" expected="$2" desc="$3" got
  if got=$(additional_safety_frame_state "$(<"$FIXDIR/$fixture")"); then
    [[ "$got" == "$expected" ]] && pass "$desc" || fail "$desc (expected=$expected got=$got)"
  else
    fail "$desc (detector rejected fixture)"
  fi
}

assert_reject() {
  local fixture="$1" desc="$2" got
  if got=$(additional_safety_frame_state "$(<"$FIXDIR/$fixture")"); then
    fail "$desc (unexpected state=$got)"
  else
    pass "$desc"
  fi
}

assert_text_reject() {
  local text="$1" desc="$2" got
  if got=$(additional_safety_frame_state "$text"); then
    fail "$desc (unexpected state=$got)"
  else
    pass "$desc"
  fi
}

printf 'detector fixtures\n'
assert_state active-selected-2.txt 2 '完整活跃 frame：已高亮 Keep waiting'
assert_state active-wrapped-selected-1.txt 1 '正文换行、❯ glyph 和空白差异仍精确识别'
assert_state active-selected-3.txt 3 '> glyph 高亮第三项可识别'
assert_reject stale-scrollback.txt 'stale scrollback 后已有新输出/输入，不触发'
assert_reject ordinary-three-choice.txt '普通三选一恰有 Keep waiting，不触发'
assert_reject usage-limit-menu.txt '真实 usage-limit 三选一不是 safety frame'
assert_reject user-input.txt '相同文本位于用户 composer，不触发'
assert_reject code-output.txt '相同文本位于代码/工具输出，不触发'

base=$(<"$FIXDIR/active-selected-2.txt")
assert_text_reject "$(printf '%s\n' "$base" | sed '/Additional safety checks/d')" '缺标题 fail closed'
assert_text_reject "$(printf '%s\n' "$base" | sed '/This request requires additional safety checks/d')" '缺正文 fail closed'
assert_text_reject "$(printf '%s\n' "$base" | sed '/Retry with a faster model/d')" '缺选项 1 fail closed'
assert_text_reject "$(printf '%s\n' "$base" | sed '/Keep waiting/d')" '缺选项 2 fail closed'
assert_text_reject "$(printf '%s\n' "$base" | sed '/Learn more/d')" '缺选项 3 fail closed'
wrong_order=$(printf '%s\n' "$base" | awk '
  /1\. Retry with a faster model/ { one=$0; next }
  /2\. Keep waiting/ { two=$0; print two; print one; next }
  { print }
')
assert_text_reject "$wrong_order" '选项顺序错误 fail closed'

# fake tmux state machine: capture-pane reads $TMP/state; send-keys advances only the configured scenario.
tmux() {
  case "$1" in
    display-message)
      case "${@: -1}" in
        '#{window_height}') printf '40\n' ;;
        *) printf '0\n' ;;
      esac
      ;;
    capture-pane)
      local state_name; state_name=$(<"$TMP/state")
      [[ "$state_name" == EMPTY ]] || "${SHELL:-/bin/bash}" -c 'printf "%s" "$(<"$1/$2")"' _ "$FIXDIR" "$state_name"
      ;;
    send-keys)
      local key="${@: -1}"
      printf '%s\n' "$key" >> "$TMP/keys.log"
      case "$(<"$TMP/scenario"):$key" in
        selected1-success:Down) printf '%s' active-selected-2.txt > "$TMP/state" ;;
        selected1-disappears:Down) printf '%s' resolved-working.txt > "$TMP/state" ;;
        selected1-success:Enter|selected2-success:Enter) printf '%s' resolved-working.txt > "$TMP/state" ;;
        selected2-empty:Enter) printf '%s' EMPTY > "$TMP/state" ;;
        selected3-success:Up) printf '%s' active-selected-2.txt > "$TMP/state" ;;
        selected3-success:Enter) printf '%s' resolved-working.txt > "$TMP/state" ;;
      esac
      ;;
    resize-window|set-option) : ;;
    *) return 1 ;;
  esac
}

resolve_target() { printf '%s\n' "$1"; }
handle_frame() {
  printf 'GENERIC\n' >> "$TMP/keys.log"
  tmux send-keys -t "$1" Enter
}

reset_scenario() {
  : > "$TMP/keys.log"
  : > "$TMP/audit.log"
  : > "$TMP/audit-rl.log"
  ADDITIONAL_SAFETY_LATCH=()
  RATE_LIMIT_MODEL_LATCH=()
  ENTRY_STATE_FRAME_PRESENT=()
  ENTRY_STATE_FRAME_KIND=()
  ENTRY_STATE_TMUX_ALIVE=()
  ENTRY_STATE_USER_AGE_MIN=()
  ENTRY_STATE_LAST_NUDGE_TS=()
  printf '%s' "$1" > "$TMP/scenario"
  printf '%s' "$2" > "$TMP/state"
}

assert_keys() {
  local expected="$1" desc="$2" got
  got=$(paste -sd, "$TMP/keys.log")
  [[ "$got" == "$expected" ]] && pass "$desc" || fail "$desc (expected=$expected got=$got)"
}

route_like_main() {
  local frame="$1"
  if handle_additional_safety_check worker-L0-F1:0 "$frame" worker-L0-F1:0; then
    :
  elif perm_frame_present "$frame"; then
    handle_frame worker-L0-F1:0 "$frame" 1000
  fi
}

printf '\naction fixtures\n'
reset_scenario selected2-success active-selected-2.txt
handle_additional_safety_check worker-L0-F1:0 "$(<"$FIXDIR/active-selected-2.txt")" worker-L0-F1:0
assert_keys Enter '已高亮 2：仅一次 Enter，复核后成功'
grep -q 'result=confirmed_cleared' "$TMP/audit.log" && pass '成功动作写 confirmed_cleared 审计' || fail '缺 confirmed_cleared 审计'

reset_scenario selected1-success active-wrapped-selected-1.txt
handle_additional_safety_check worker-L0-F1:0 "$(<"$FIXDIR/active-wrapped-selected-1.txt")" worker-L0-F1:0
assert_keys Down,Enter '高亮 1：一次 Down，证明到 2 后一次 Enter'

reset_scenario selected3-success active-selected-3.txt
handle_additional_safety_check worker-L0-F1:0 "$(<"$FIXDIR/active-selected-3.txt")" worker-L0-F1:0
assert_keys Up,Enter '高亮 3：一次 Up，证明到 2 后一次 Enter'

reset_scenario enter-stuck active-selected-2.txt
handle_additional_safety_check worker-L0-F1:0 "$(<"$FIXDIR/active-selected-2.txt")" worker-L0-F1:0
handle_additional_safety_check worker-L0-F1:0 "$(<"$FIXDIR/active-selected-2.txt")" worker-L0-F1:0
assert_keys Enter 'Enter 后菜单仍在：同 episode 第二 tick 不重复 Enter'
grep -q 'result=fail_closed_candidate_still_present' "$TMP/audit.log" && pass '复核失败写 fail_closed 审计' || fail '缺 candidate_still_present 审计'

reset_scenario selected1-disappears active-wrapped-selected-1.txt
handle_additional_safety_check worker-L0-F1:0 "$(<"$FIXDIR/active-wrapped-selected-1.txt")" worker-L0-F1:0
assert_keys Down '方向键后二抓菜单消失：零 Enter'
grep -q 'result=fail_closed_direction_verify' "$TMP/audit.log" && pass '方向后二抓失败写 fail_closed 审计' || fail '缺 direction_verify 审计'

reset_scenario selected2-empty active-selected-2.txt
handle_additional_safety_check worker-L0-F1:0 "$(<"$FIXDIR/active-selected-2.txt")" worker-L0-F1:0
handle_additional_safety_check worker-L0-F1:0 "$(<"$FIXDIR/active-selected-2.txt")" worker-L0-F1:0
assert_keys Enter 'Enter 后空 capture：不确认且同 episode 不重复 Enter'
grep -q 'result=unconfirmed_empty_capture' "$TMP/audit.log" && pass '空 capture 写 unconfirmed 审计' || fail '缺 unconfirmed_empty_capture 审计'

reset_scenario selected2-success active-selected-2.txt
incomplete=$(printf '%s\n' "$base" | sed '/Retry with a faster model/d')
handle_additional_safety_check worker-L0-F1:0 "$incomplete" worker-L0-F1:0
handle_additional_safety_check worker-L0-F1:0 "$(<"$FIXDIR/active-selected-2.txt")" worker-L0-F1:0
assert_keys Enter 'incomplete candidate 不锁死随后出现的完整菜单'

printf '\nrouting race fixtures\n'
reset_scenario generic-switch active-selected-2.txt
if verify_frame_still_present worker-L0-F1:0 worker-L0-F1:0; then
  tmux send-keys -t worker-L0-F1:0 Enter
fi
assert_keys '' 'generic 二抓切成 safety candidate：零 generic Enter'

usage_frame=$(<"$FIXDIR/usage-limit-menu.txt")
if perm_frame_present "$usage_frame"; then
  fail 'usage-limit 被误判 generic permission'
else
  pass 'usage-limit 不进入 generic permission detector'
fi
if [[ "$(classify_frame "$usage_frame")" == 'false|' ]]; then
  pass 'usage-limit 不被 classify 为 permission'
else
  fail "usage-limit classify 非预期 ($(classify_frame "$usage_frame"))"
fi

reset_scenario usage-limit-main usage-limit-menu.txt
route_like_main "$usage_frame"
assert_keys '' '真实 usage-limit 主路由：零 generic Enter'

reset_scenario usage-limit-nudge usage-limit-menu.txt
ENTRY_STATE_TMUX_ALIVE[worker-L0-F1:0]=true
ENTRY_STATE_FRAME_PRESENT[worker-L0-F1:0]=false
ENTRY_STATE_USER_AGE_MIN[worker-L0-F1:0]=5
nudge_stuck_frame worker-L0-F1:0 1000
assert_keys '' '真实 usage-limit nudge 路由：零 generic Enter'

reset_scenario codex-command-permission codex-command-permission.txt
route_like_main "$(<"$FIXDIR/codex-command-permission.txt")"
assert_keys GENERIC,Enter '现役 Would you/› 权限框仍进入一次 generic Enter'

reset_scenario selected2-success active-selected-2.txt
ENTRY_STATE_TMUX_ALIVE[worker-L0-F1:0]=true
ENTRY_STATE_FRAME_PRESENT[worker-L0-F1:0]=false
ENTRY_STATE_USER_AGE_MIN[worker-L0-F1:0]=5
nudge_stuck_frame worker-L0-F1:0 1000
assert_keys Enter 'nudge 重抓出现 safety：只走专用 handler 的一次 Enter'
if grep -q '^GENERIC$' "$TMP/keys.log"; then fail 'nudge safety 误入 generic route'; else pass 'nudge safety 未进入 generic route'; fi

printf '\nharness 完整性\n'
for fn in handle_rate_limit_model_switch rate_limit_model_candidate_present rate_limit_model_frame_state; do
  [[ "$(type -t "$fn")" == "function" ]] && pass "harness 已装载 $fn" || fail "harness 缺 $fn"
done
if [[ -s "$STDERR_LOG" ]]; then
  fail 'harness stderr 非空(存在未装载依赖或运行报错):'
  sed 's/^/    /' "$STDERR_LOG"
else
  pass 'harness stderr 为空'
fi

printf '\nsummary PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
