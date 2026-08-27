#!/bin/bash
# Codex Approaching rate limits → Keep current model 独立回归。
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
FIXDIR="$ROOT/scripts/test/fixtures/sentinel-rate-limit-model-switch"
FIXDIR_AS="$ROOT/scripts/test/fixtures/sentinel-additional-safety-check"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# shellcheck source=/dev/null
source "$ROOT/scripts/prompt-transport.sh"
eval "$(grep -E '^RATE_LIMIT_MODEL_(TITLE|BODY_RE|OPT2|OPT3)=' "$DAEMON")"
eval "$(grep -E '^ADDITIONAL_SAFETY_(TITLE|BODY|OPT[123])=' "$DAEMON")"
eval "$(sed -n '/^rate_limit_model_candidate_present() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^rate_limit_model_frame_state() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^rate_limit_model_log() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^handle_rate_limit_model_switch() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^additional_safety_candidate_present() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^additional_safety_frame_state() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^additional_safety_log() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^handle_additional_safety_check() {/,/^}/p' "$DAEMON")"
eval "$(grep -E '^(PERM_FRAME_REGEX|IDLE_CURSOR_REGEX|FRAME_KIND_REGEX|PERM_FOOTER_REGEX)=' "$DAEMON")"
eval "$(sed -n '/^frame_scan_window() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^perm_frame_present() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^classify_frame() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^verify_frame_still_present() {/,/^}/p' "$DAEMON")"
eval "$(sed -n '/^nudge_stuck_frame() {/,/^}/p' "$DAEMON")"

RATE_LIMIT_MODEL_LOG="$TMP/audit.log"
ADDITIONAL_SAFETY_LOG="$TMP/audit-as.log"
STDERR_LOG="$TMP/harness-stderr.log"
exec 2>"$STDERR_LOG"
declare -A RATE_LIMIT_MODEL_LATCH
declare -A ADDITIONAL_SAFETY_LATCH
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
  if got=$(rate_limit_model_frame_state "$(<"$FIXDIR/$fixture")"); then
    [[ "$got" == "$expected" ]] && pass "$desc" || fail "$desc (expected=$expected got=$got)"
  else
    fail "$desc (detector rejected fixture)"
  fi
}

assert_reject() {
  local fixture="$1" desc="$2" got
  if got=$(rate_limit_model_frame_state "$(<"$FIXDIR/$fixture")"); then
    fail "$desc (unexpected state=$got)"
  else
    pass "$desc"
  fi
}

assert_text_reject() {
  local text="$1" desc="$2" got
  if got=$(rate_limit_model_frame_state "$text"); then
    fail "$desc (unexpected state=$got)"
  else
    pass "$desc"
  fi
}

printf 'detector fixtures\n'
assert_state active-selected-1.txt 1 '真实撞框画面：高亮在 1（默认建议切小模型）'
assert_state active-selected-2.txt 2 '完整活跃 frame：已高亮 Keep current model'
assert_state active-selected-3.txt 3 '❯ glyph 高亮第三项（never show again）可识别'
assert_state active-wrapped-selected-1.txt 1 '正文换行、宽缩进 glyph 和尾注差异仍精确识别'
assert_reject stale-scrollback.txt 'stale scrollback 后已有新输出/输入，不触发'
assert_reject ordinary-three-choice.txt '普通三选一恰有 Keep current model，不触发'
assert_reject user-input.txt '相同文本位于用户 composer，不触发'
assert_reject code-output.txt '相同文本位于代码/工具输出，不触发'

base=$(<"$FIXDIR/active-selected-2.txt")
assert_text_reject "$(printf '%s\n' "$base" | sed '/Approaching rate limits/d')" '缺标题 fail closed'
assert_text_reject "$(printf '%s\n' "$base" | sed '/for lower credit usage/d')" '缺正文 fail closed'
assert_text_reject "$(printf '%s\n' "$base" | sed '/1\. Switch to/d')" '缺选项 1 fail closed'
assert_text_reject "$(printf '%s\n' "$base" | sed '/2\. Keep current model$/d')" '缺选项 2 fail closed'
assert_text_reject "$(printf '%s\n' "$base" | sed '/never show again/d')" '缺选项 3 fail closed'
assert_text_reject "$(printf '%s\n' "$base" | sed 's/Switch to gpt-5.4-mini for lower credit usage?/Switch to gpt-5.9-nano for lower credit usage?/')" '正文与选项 1 模型名不一致 fail closed'
wrong_order=$(printf '%s\n' "$base" | awk '
  /1\. Switch to gpt-5.4-mini/ { one=$0; next }
  /2\. Keep current model$/ { two=$0; print two; print one; next }
  { print }
')
assert_text_reject "$wrong_order" '选项顺序错误 fail closed'

printf '\ncross-menu isolation\n'
if rate_limit_model_candidate_present "$(<"$FIXDIR_AS/active-selected-2.txt")"; then
  fail 'Additional safety 菜单被误认为 rate-limit 候选'
else
  pass 'Additional safety 菜单不进入 rate-limit 候选'
fi
if additional_safety_candidate_present "$(<"$FIXDIR/active-selected-1.txt")"; then
  fail 'rate-limit 菜单被误认为 Additional safety 候选'
else
  pass 'rate-limit 菜单不进入 Additional safety 候选'
fi
if got=$(additional_safety_frame_state "$(<"$FIXDIR/active-selected-1.txt")"); then
  fail "rate-limit 菜单被 AS detector 误判 (state=$got)"
else
  pass 'rate-limit 菜单被 AS detector 正确拒绝'
fi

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
  : > "$TMP/audit-as.log"
  RATE_LIMIT_MODEL_LATCH=()
  ADDITIONAL_SAFETY_LATCH=()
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
  elif handle_rate_limit_model_switch worker-L0-F1:0 "$frame" worker-L0-F1:0; then
    :
  elif perm_frame_present "$frame"; then
    handle_frame worker-L0-F1:0 "$frame" 1000
  fi
}

printf '\naction fixtures\n'
reset_scenario selected1-success active-selected-1.txt
handle_rate_limit_model_switch worker-L0-F1:0 "$(<"$FIXDIR/active-selected-1.txt")" worker-L0-F1:0
assert_keys Down,Enter '真实撞框（高亮 1）：一次 Down，证明到 2 后一次 Enter'
grep -q 'result=confirmed_cleared' "$TMP/audit.log" && pass '成功动作写 confirmed_cleared 审计' || fail '缺 confirmed_cleared 审计'
grep -q 'action=keep_current_model' "$TMP/audit.log" && pass '审计 action 字段为 keep_current_model' || fail '缺 keep_current_model action'

reset_scenario selected2-success active-selected-2.txt
handle_rate_limit_model_switch worker-L0-F1:0 "$(<"$FIXDIR/active-selected-2.txt")" worker-L0-F1:0
assert_keys Enter '已高亮 2：仅一次 Enter，复核后成功'

reset_scenario selected3-success active-selected-3.txt
handle_rate_limit_model_switch worker-L0-F1:0 "$(<"$FIXDIR/active-selected-3.txt")" worker-L0-F1:0
assert_keys Up,Enter '高亮 3（never show again）：一次 Up，证明到 2 后一次 Enter'

reset_scenario enter-stuck active-selected-2.txt
handle_rate_limit_model_switch worker-L0-F1:0 "$(<"$FIXDIR/active-selected-2.txt")" worker-L0-F1:0
handle_rate_limit_model_switch worker-L0-F1:0 "$(<"$FIXDIR/active-selected-2.txt")" worker-L0-F1:0
assert_keys Enter 'Enter 后菜单仍在：同 episode 第二 tick 不重复 Enter'
grep -q 'result=fail_closed_candidate_still_present' "$TMP/audit.log" && pass '复核失败写 fail_closed 审计' || fail '缺 candidate_still_present 审计'

reset_scenario selected1-disappears active-selected-1.txt
handle_rate_limit_model_switch worker-L0-F1:0 "$(<"$FIXDIR/active-selected-1.txt")" worker-L0-F1:0
assert_keys Down '方向键后二抓菜单消失：零 Enter'
grep -q 'result=fail_closed_direction_verify' "$TMP/audit.log" && pass '方向后二抓失败写 fail_closed 审计' || fail '缺 direction_verify 审计'

reset_scenario selected2-empty active-selected-2.txt
handle_rate_limit_model_switch worker-L0-F1:0 "$(<"$FIXDIR/active-selected-2.txt")" worker-L0-F1:0
handle_rate_limit_model_switch worker-L0-F1:0 "$(<"$FIXDIR/active-selected-2.txt")" worker-L0-F1:0
assert_keys Enter 'Enter 后空 capture：不确认且同 episode 不重复 Enter'
grep -q 'result=unconfirmed_empty_capture' "$TMP/audit.log" && pass '空 capture 写 unconfirmed 审计' || fail '缺 unconfirmed_empty_capture 审计'

reset_scenario selected2-success active-selected-2.txt
incomplete=$(printf '%s\n' "$base" | sed '/1\. Switch to/d')
handle_rate_limit_model_switch worker-L0-F1:0 "$incomplete" worker-L0-F1:0
handle_rate_limit_model_switch worker-L0-F1:0 "$(<"$FIXDIR/active-selected-2.txt")" worker-L0-F1:0
assert_keys Enter 'incomplete candidate 不锁死随后出现的完整菜单'

printf '\nrouting race fixtures\n'
reset_scenario generic-switch active-selected-1.txt
if verify_frame_still_present worker-L0-F1:0 worker-L0-F1:0; then
  tmux send-keys -t worker-L0-F1:0 Enter
fi
assert_keys '' 'generic 二抓切成 rate-limit candidate：零 generic Enter'
grep -q 'switched-to-rate-limit-model' "$TMP/daemon.log" && pass 'generic 让路写 switched-to-rate-limit-model 日志' || fail '缺 switched-to-rate-limit-model 日志'

reset_scenario main-route active-selected-1.txt
route_like_main "$(<"$FIXDIR/active-selected-1.txt")"
if grep -q '^GENERIC$' "$TMP/keys.log"; then fail '主路由 rate-limit 误入 generic route'; else pass '主路由 rate-limit 未进入 generic route'; fi

reset_scenario codex-command-permission codex-command-permission.txt
route_like_main "$(<"$FIXDIR_AS/codex-command-permission.txt")"
assert_keys GENERIC,Enter '现役 Would you/› 权限框仍进入一次 generic Enter'

reset_scenario selected2-success active-selected-2.txt
ENTRY_STATE_TMUX_ALIVE[worker-L0-F1:0]=true
ENTRY_STATE_FRAME_PRESENT[worker-L0-F1:0]=false
ENTRY_STATE_USER_AGE_MIN[worker-L0-F1:0]=5
nudge_stuck_frame worker-L0-F1:0 1000
assert_keys Enter 'nudge 重抓出现 rate-limit：只走专用 handler 的一次 Enter'
if grep -q '^GENERIC$' "$TMP/keys.log"; then fail 'nudge rate-limit 误入 generic route'; else pass 'nudge rate-limit 未进入 generic route'; fi
grep -q 'keep-current-model route' "$TMP/daemon.log" && pass 'nudge 救回写 keep-current-model 日志' || fail '缺 keep-current-model nudge 日志'

if [[ -s "$STDERR_LOG" ]]; then
  fail 'harness stderr 非空(存在未装载依赖或运行报错):'
  sed 's/^/    /' "$STDERR_LOG"
else
  pass 'harness stderr 为空'
fi

printf '\nsummary PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
