#!/bin/bash
# resolve-target.sh — 共享 resolve_target helper
#
# 治：scripts/sentinel-daemon 的 retier_worker（F 自适应降频）按 idle 时长
# rename-session 改 session 的 -F<n> 后缀（F1↔F4）→ 调用方（含 cc 内部 /rename 冻结的名字）
# 拿的旧后缀名失效 → 跨对话工具报 "target 不存在"。
# 实例：talk <proj>-PB-L0-F3 → daemon 已把 F3 改 F1 → 旧名 miss，手动 tmux ls 捞当前名重发才成。
#
# 被 talk / tpush / approve / look / mcp-reconnect / kill-worker source（统一调，别各写各的）。
# 本 lib 收口给吃 session 名的工具复用基名匹配范式。
#
# 用法（source 后调）—— 注意**不要走命令替换** `$(resolve_target ...)`：那是子 shell，
# 里面 set 的 RESOLVE_KIND/RESOLVE_OUT 全局传不出来（kill-worker 二次确认靠这个）。正确姿势：
#   resolve_target "$INPUT" || { echo "❌ target 不存在: $INPUT" >&2; exit 2; }
#   SESSION="$RESOLVE_OUT"
#   # $RESOLVE_KIND 全局 = butler|passthrough|exact|fuzzy|none，destructive 工具（kill-worker）
#   # 在 fuzzy 命中时走二次确认；非 destructive 工具（talk/look/...）透明用，不看 RESOLVE_KIND。
# resolve_target 不 echo（避免污染工具 stdout），结果走全局 RESOLVE_OUT；返回 0 找到 / 1 没找到。
#
# 优先级（命中即返）：
#   (1) butler ambiguous（$ORCH_SERVICE_SESSION / $ORCH_BUTLER_SESSION）→ $ORCH_SERVICE_SESSION:<live butler 窗名，容忍 -L0-F0 后缀>  RESOLVE_KIND=butler
#   (2) input 含 `:` → 原样（已是 session:window 形式）                       RESOLVE_KIND=passthrough
#   (3) 独立 session 精确（tmux has-session）                                 RESOLVE_KIND=exact
#   (4) $ORCH_SERVICE_SESSION 内 window 精确 → $ORCH_SERVICE_SESSION:<input>  RESOLVE_KIND=exact
#   (5) 独立 session 基名兜底：剥 input 的 -L<n>-F<n> 后缀拿基名 → 匹配
#       live `^<base>-L[012]-F[0-4]$`（head -1 取首个）                      RESOLVE_KIND=fuzzy
#   (6) $ORCH_SERVICE_SESSION 内 window 基名兜底（同 (5)）                    RESOLVE_KIND=fuzzy
#   (7) 都找不到 → 原样 + return 1                                           RESOLVE_KIND=none
#
# 关键设计（区别于 daemon resolve_target）：(5)(6) **先剥 input 自带的（可能 stale）-L<n>-F<n>
#   后缀拿基名再匹配**，覆盖两种调用：
#     ① 拿了 stale 全名（如 <proj>-PB-L0-F3，daemon 改 F3→F1 后失效）→ 剥后缀 = <proj>-PB → 匹配 live F1
#     ② 拿了短名（如 service worker 裸名，无后缀）→ 剥后缀不变 → 匹配 live
# 歧义：基名按命名规约唯一；万一撞多个同基名 session（异常态）head -1 取首个。
#   session 名是 [a-z0-9-] + PB，无 regex 元字符，直接喂 grep -E 安全。

# 防重复 source（多次 source 无害，函数重定义即可，但省一次）
[[ -n "${_RESOLVE_TARGET_LIB_LOADED:-}" ]] && return 0
_RESOLVE_TARGET_LIB_LOADED=1

# 运行时参数（ORCH_SERVICE_SESSION / ORCH_BUTLER_SESSION / ORCH_SESSION_PREFIX 等）单点求值
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/orchestra-env.sh"

resolve_target() {
  local input="$1"
  RESOLVE_KIND=none
  RESOLVE_OUT="$input"
  # (1) butler ambiguous → 显式锚 butler window（butler 带 -L0-F0 后缀让 daemon 监督，
  #     这里动态发现 butler 真实窗名容忍后缀；不再硬编码裸 butler 名）
  case "$input" in
    "$ORCH_SERVICE_SESSION"|"$ORCH_BUTLER_SESSION")
      RESOLVE_KIND=butler
      local _bw
      _bw=$(tmux list-windows -t "$ORCH_SERVICE_SESSION" -F '#W' 2>/dev/null | grep -E "^${ORCH_BUTLER_SESSION}(-L[0-9]-F[0-9])?$" | head -1)
      RESOLVE_OUT="${ORCH_SERVICE_SESSION}:${_bw:-$ORCH_BUTLER_SESSION}"
      return 0 ;;
  esac
  # (2) 已含 : → 原样
  if [[ "$input" == *:* ]]; then
    RESOLVE_KIND=passthrough; RESOLVE_OUT="$input"; return 0
  fi
  # (3) 独立 session 精确（=前缀强制精确名匹配，不走 tmux 的 unique-prefix 匹配 —— 否则
  #     base 名会被当唯一前缀匹到全名，返前缀名 + KIND=exact 致 kill-worker 跳过二次确认。
  #     强制精确 → base 名正确落到下面 (5) fuzzy 路径，RESOLVE_OUT 返 live 全名）
  if tmux has-session -t "=$input" 2>/dev/null; then
    RESOLVE_KIND=exact; RESOLVE_OUT="$input"; return 0
  fi
  # (4) $ORCH_SERVICE_SESSION 内 window 精确
  if tmux list-windows -t "$ORCH_SERVICE_SESSION" -F '#W' 2>/dev/null | grep -qx "$input"; then
    RESOLVE_KIND=exact; RESOLVE_OUT="${ORCH_SERVICE_SESSION}:$input"; return 0
  fi
  # 基名兜底：先剥 input 自带（可能 stale）的 -L<n>-F<n> 后缀拿基名
  local base match
  base="${input%-L[0-9]-F[0-9]}"
  # (5) 独立 session 基名模糊：^<base>-L[012]-F[0-4]$
  match=$(tmux ls -F '#{session_name}' 2>/dev/null | grep -E "^${base}-L[012]-F[0-4]$" | head -1)
  if [[ -n "$match" ]]; then
    RESOLVE_KIND=fuzzy; RESOLVE_OUT="$match"; return 0
  fi
  # (6) $ORCH_SERVICE_SESSION 内 window 基名模糊
  match=$(tmux list-windows -t "$ORCH_SERVICE_SESSION" -F '#W' 2>/dev/null | grep -E "^${base}-L[012]-F[0-4]$" | head -1)
  if [[ -n "$match" ]]; then
    RESOLVE_KIND=fuzzy; RESOLVE_OUT="${ORCH_SERVICE_SESSION}:$match"; return 0
  fi
  # (7) 都没
  RESOLVE_KIND=none; RESOLVE_OUT="$input"; return 1
}

# ── 后端 / 外部 session 白名单 + 发送前缀闸（talk/tpush 共用，kill-worker 不用）──────
#
# 治：resolve_target 的 (3)(4) 精确 + (5)(6) 基名兜底**不限前缀** → talk/tpush 能命中任何
# session（外部后端、别人的非 $ORCH_SESSION_PREFIX 对话）。手滑（名字打错 / 复制错）就把消息
# 发到非咱们的对话污染别人输入框。本闸把 talk/tpush 对齐 kill-worker 的 $ORCH_SESSION_PREFIX 围栏，
# 但 talk/tpush 是**通信**不是 destructive → 加后端白名单豁免跨项目通信。
#
# 配置化：白名单外置到 `${ORCHESTRA_CONF:-$ORCH_WORKSPACE/.orchestra}/backend-whitelist.conf`
# （工作区态），每行一个 session 基名（剥 -L<n>-F<n> 后缀）。
# **默认空 = 只能发本项目 $ORCH_SESSION_PREFIX 前缀对话**。
# 加新后端 / 外部可通信 session：在该 conf 加一行基名即可。
_load_backend_whitelist() {
  BACKEND_WHITELIST=()
  local conf="${ORCHESTRA_CONF:-$ORCH_WORKSPACE/.orchestra}/backend-whitelist.conf"
  [[ -f "$conf" ]] || return 0
  local line
  while read -r line; do
    line="${line%%#*}"; line="${line//[[:space:]]/}"
    [[ -n "$line" ]] && BACKEND_WHITELIST+=("$line")
  done < "$conf"
}

# guard_send_target <resolved-session> — talk/tpush 共用前缀闸。
#   入参传 resolve_target 解析后的 $RESOLVE_OUT（可能是 $ORCH_SERVICE_SESSION:<window> 形式）。
#   返回 0 放行 / 1 拒绝。放行时设全局 GUARD_REASON：
#     prefix            本项目对话（^$ORCH_SESSION_PREFIX，含 $ORCH_SERVICE_SESSION:butler 锚）
#     backend-whitelist 后端白名单豁免（调用方 audit log 标 backend-target 便于回查跨项目通信）
#   拒绝时 GUARD_REASON=rejected（调用方据此打印 --force 提示 + 非 0 退出）。
guard_send_target() {
  local sess="$1"
  GUARD_REASON=rejected
  # 放行：$ORCH_SESSION_PREFIX 前缀（含 $ORCH_SERVICE_SESSION:<window> 形式；butler 锚 resolve 后也命中）
  if [[ "$sess" == "$ORCH_SESSION_PREFIX"* ]]; then
    GUARD_REASON=prefix
    return 0
  fi
  # 放行：后端白名单（按基名比对——剥 session:window 取冒号前 session 段，再剥 -L<n>-F<n> 后缀）
  _load_backend_whitelist
  local sess_session base wl
  sess_session="${sess%%:*}"
  base="${sess_session%-L[0-9]-F[0-9]}"
  for wl in "${BACKEND_WHITELIST[@]}"; do
    if [[ "$base" == "$wl" || "$sess_session" == "$wl" ]]; then
      GUARD_REASON=backend-whitelist
      return 0
    fi
  done
  return 1
}

# ── tpush 专用目标解析（回流自源项目）─────────────────────────────────
#
# 普通 resolve_target 要求精确命中。但 tpush 的调用方常常只记得任务基名，
# 记不住当前挂的是 -L0-F1 还是已被 daemon 降到 -L1-F3 —— 后缀本就是会漂的
# 运行时状态，不该要求人去追。
#
# 于是 tpush 走一条额外的「剥后缀 + 剥前缀后按基名比对」通道：**唯一命中才放行**，
# 多个同基名代际同时存在时 fail closed 并把全部候选交给调用方展示，
# 绝不替用户猜该发给哪一个。

orch_target_exists() {
  local target="$1" session window candidate matches=0
  if [[ "$target" == *:* ]]; then
    session="${target%%:*}"; window="${target#*:}"
    [[ "$session" =~ ^[A-Za-z0-9_.-]+$ && "$window" =~ ^[A-Za-z0-9_.-]+$ ]] || return 1
    tmux has-session -t "=$session" 2>/dev/null || return 1
    while IFS= read -r candidate; do
      [[ "$candidate" == "$window" ]] && matches=$((matches + 1))
    done < <(tmux list-windows -t "=$session" -F '#W' 2>/dev/null)
    [[ "$matches" -eq 1 ]]
  else
    [[ "$target" =~ ^[A-Za-z0-9_.-]+$ ]] || return 1
    tmux has-session -t "=$target" 2>/dev/null
  fi
}
orch_tpush_target_base() {
  local value="$1" prefix="${ORCH_SESSION_PREFIX:-}"
  if [[ "$value" =~ ^(.+)-L[0-9]+-F[0-9]+$ ]]; then
    value="${BASH_REMATCH[1]}"
  fi
  if [[ -n "$prefix" && "$value" == "$prefix"* ]]; then
    value="${value#"$prefix"}"
  fi
  printf '%s\n' "$value"
}
resolve_tpush_target() {
  local input="${1:-}" base candidate candidate_base
  local -a matches=()
  RESOLVE_CANDIDATES=()

  if resolve_target "$input"; then
    return 0
  fi
  # The ordinary resolver may already have found multiple same-prefix L/F
  # generations. Recollect them below with the same normalized-equality rule
  # so the caller can display every candidate while still failing closed.
  [[ -n "$input" && "${#input}" -le 192 ]] || return 1
  [[ "$input" != *:* && "$input" =~ ^[A-Za-z0-9_.-]+$ ]] || return 1
  base=$(orch_tpush_target_base "$input")
  [[ -n "$base" ]] || return 1

  while IFS= read -r candidate; do
    [[ -n "$candidate" ]] || continue
    candidate_base=$(orch_tpush_target_base "$candidate")
    [[ "$candidate_base" == "$base" ]] && matches+=("$candidate")
  done < <(tmux ls -F '#{session_name}' 2>/dev/null)

  while IFS= read -r candidate; do
    [[ -n "$candidate" ]] || continue
    candidate_base=$(orch_tpush_target_base "$candidate")
    [[ "$candidate_base" == "$base" ]] &&
      matches+=("$ORCH_SERVICE_SESSION:$candidate")
  done < <(tmux list-windows -t "=$ORCH_SERVICE_SESSION" -F '#W' 2>/dev/null)

  # bash 3.2（macOS 自带）在 set -u 下展开空数组会报 unbound variable，
  # 必须用 ${arr[@]+"${arr[@]}"} 惯用法兜住「一个候选都没有」这条最常见路径。
  RESOLVE_CANDIDATES=(${matches[@]+"${matches[@]}"})
  if ((${#matches[@]} == 1)); then
    RESOLVE_KIND=fuzzy-prefixless
    RESOLVE_OUT="${matches[0]}"
    return 0
  elif ((${#matches[@]} > 1)); then
    RESOLVE_KIND=ambiguous
  else
    RESOLVE_KIND=none
  fi
  return 1
}
