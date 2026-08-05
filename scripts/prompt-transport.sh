#!/usr/bin/env bash
# prompt-transport.sh — sourceable, provider-neutral tmux prompt transport.
#
# Contract: reject NUL/invalid UTF-8/empty input; snapshot once; fingerprint
# bytes/SHA-256; named-buffer load/save exact readback; bracketed paste; one
# Enter only after pane-tail readback; then fail-closed submit confirmation.
# PROMPT_TRANSPORT_UNPROVEN_SUBMIT=1（tpush/talk 默认开启）把"paste 已发出但
# 回读证明拿不到（unknown/busy）"改为仍发送 Enter 的 fail-open 语义；
# choice/fatal 与 fold-* 内容改动证据仍无条件 fail closed。

[[ -n "${_PROMPT_TRANSPORT_LIB_LOADED:-}" ]] && return 0 2>/dev/null
_PROMPT_TRANSPORT_LIB_LOADED=1

PROMPT_TRANSPORT_ANSI_SGR_PREFIX_REGEX=$'^\033\\[([0-9:;]*)m'
PROMPT_TRANSPORT_CHOICE_OPTION_REGEX='^[[:space:]]*(›|❯)[[:space:]]+[0-9]+\.'
PROMPT_TRANSPORT_FOLD_INPUT_REGEX='^[[:space:]]*(›|❯)[[:space:]]*\[Pasted Content ([0-9]+) chars\][[:space:]]*$'
PROMPT_TRANSPORT_FOLD_ANY_REGEX='\[Pasted Content [0-9]+ chars\]'
# Claude Code TUI chrome (host-verified against a 2026-07 build):
# composer prefix is ❯ + U+00A0 NBSP (no ASCII space); the empty idle composer
# shows an SGR-dim placeholder; large pastes fold as "[Pasted text #N +M lines]"
# where M equals the newline count of the pasted bytes; the composer box is
# bounded by full-width ─ rules with a mode footer below.
PROMPT_TRANSPORT_CC_NBSP=$' '
PROMPT_TRANSPORT_CC_EMPTY_COMPOSER_REGEX='^[[:space:]]*❯'$' ''[[:space:]]*$'
PROMPT_TRANSPORT_CC_FOLD_INPUT_REGEX='^[[:space:]]*❯'$' ''\[Pasted text #[0-9]+ \+([0-9]+) lines\][[:space:]]*$'
PROMPT_TRANSPORT_CC_FOLD_ANY_REGEX='\[Pasted text #[0-9]+ \+[0-9]+ lines\]'
PROMPT_TRANSPORT_CC_MODE_FOOTER_REGEX='^(⏸|⏵⏵)[[:space:]](manual mode on|auto mode on|plan mode on|accept edits on|bypass permissions on)( \(shift\+tab to cycle\))?( · (esc to interrupt|\? for shortcuts|[←↑↓→] [0-9]+ agents?|[1-9][0-9]* shells?|[0-9]+% context left))*$'
PROMPT_TRANSPORT_CC_BUSY_FOOTER_REGEX='^[[:space:]]*(⏸|⏵⏵)[[:space:]].*·[[:space:]]esc to interrupt'
PROMPT_TRANSPORT_CC_SPINNER_REGEX='^[[:space:]]*[✳✻✽✢·✶✷✸∗*+][[:space:]][A-Z][A-Za-z-]+…[[:space:]]\('
# Codex renders varying gerunds; the stable UI-owned shape is the status glyph
# plus a parenthesized elapsed time ending in "esc to interrupt".
PROMPT_TRANSPORT_BUSY_STRUCT_REGEX='^[[:space:]]*[•◦●◉][[:space:]].*\(([0-9]+m[[:space:]])?[0-9]+s[[:space:]][•·][[:space:]]esc to interrupt\)'
# TUI hazards must be recognized from UI-owned lines or structures.  Prompt,
# folded-input, and queued-input text is untrusted data and may contain any of
# these words without representing the current Codex state.
PROMPT_TRANSPORT_STARTUP_UI_REGEX='^[[:space:]│┃║]*model:[[:space:]]*(loading|starting|initializing)([[:space:]│┃║].*)?$'
PROMPT_TRANSPORT_QUEUED_UI_REGEX='^[[:space:]]*(•[[:space:]]+)?Queued follow-up inputs([[:space:](].*)?$'
PROMPT_TRANSPORT_BUSY_UI_REGEX='^[[:space:]]*[•●◉][[:space:]]+(Working|Thinking|Running command|Executing)([[:space:](]|$)'
PROMPT_TRANSPORT_CHOICE_UI_REGEX='^[[:space:]]*(Do you want to proceed\?|Would you like to (run|execute)|Press (Enter|return) to confirm|Esc to cancel|Select an option|Choose an option|approval required|permission required)'
PROMPT_TRANSPORT_FATAL_UI_REGEX='^((fatal error|command not found|permission denied|cannot connect to the docker daemon|container .* is not running|failed to start)([[:space:]:]|$)|[[:space:]]*[✗✘⨯×][[:space:]]*(fatal error|command not found|permission denied|cannot connect to the docker daemon|container .* is not running|failed to start)([[:space:]:]|$))'
PROMPT_TRANSPORT_SNAPSHOT=""
PROMPT_TRANSPORT_BYTES=""
PROMPT_TRANSPORT_SHA256=""
PROMPT_TRANSPORT_CHARS=""
PROMPT_TRANSPORT_NEWLINES=""
PROMPT_TRANSPORT_END_MARKER=""
PROMPT_TRANSPORT_RESULT=""
PROMPT_TRANSPORT_STATE=""
PROMPT_TRANSPORT_SUBMIT_ATTEMPTS=0
# send 的 paste 证明终值（marker/folded/unproven/失败态），供调用方审计。
PROMPT_TRANSPORT_PASTE_PROOF=""

prompt_transport_fingerprint() {
  local file="${1:?缺少 prompt 文件}" bytes digest
  [[ -f "$file" ]] || return 1
  bytes=$(wc -c <"$file") || return 1
  bytes="${bytes//[[:space:]]/}"
  digest=$(sha256sum -- "$file") || return 1
  digest="${digest%% *}"
  [[ "$bytes" =~ ^[1-9][0-9]*$ && "$digest" =~ ^[0-9a-f]{64}$ ]] || return 1
  printf '%s\t%s\n' "$bytes" "$digest"
}

prompt_transport_prepare() {
  local source="${1:?缺少 prompt 文件}" content="" snapshot tmp_dir chars newlines
  local nul_prefix="" final_line="" line=""
  PROMPT_TRANSPORT_SNAPSHOT=""
  PROMPT_TRANSPORT_BYTES=""
  PROMPT_TRANSPORT_SHA256=""
  PROMPT_TRANSPORT_CHARS=""
  PROMPT_TRANSPORT_NEWLINES=""
  PROMPT_TRANSPORT_END_MARKER=""
  [[ -f "$source" && -r "$source" ]] || {
    echo "❌ prompt 文件不存在或不可读: $source" >&2
    return 1
  }
  command -v iconv >/dev/null 2>&1 && command -v sha256sum >/dev/null 2>&1 || {
    echo "❌ prompt transport 缺少 iconv/sha256sum" >&2
    return 1
  }
  if IFS= read -r -d '' nul_prefix <"$source"; then
    echo "❌ prompt 含 NUL byte；拒绝投递" >&2
    return 1
  fi
  IFS= read -r -d '' content <"$source" || true
  while [[ "$content" == *$'\n' ]]; do content="${content%?}"; done
  [[ -n "$content" ]] || { echo "❌ prompt 规范化后为空；拒绝投递" >&2; return 1; }
  tmp_dir="${PROMPT_TRANSPORT_TMPDIR:-${TMPDIR:-/tmp}}"
  mkdir -p "$tmp_dir" || return 1
  snapshot=$(umask 077; mktemp "$tmp_dir/orch-prompt.XXXXXX") || return 1
  printf '%s' "$content" >"$snapshot" || { rm -f -- "$snapshot"; return 1; }
  if ! iconv -f UTF-8 -t UTF-8 "$snapshot" >/dev/null 2>&1; then
    rm -f -- "$snapshot"
    echo "❌ prompt 不是合法 UTF-8；拒绝投递" >&2
    return 1
  fi
  IFS=$'\t' read -r PROMPT_TRANSPORT_BYTES PROMPT_TRANSPORT_SHA256 \
    < <(prompt_transport_fingerprint "$snapshot") || { rm -f -- "$snapshot"; return 1; }
  chars=$(LC_ALL=C.UTF-8 wc -m <"$snapshot") || {
    rm -f -- "$snapshot"
    echo "❌ 无法计算规范化 UTF-8 prompt 字符数" >&2
    return 1
  }
  chars="${chars//[[:space:]]/}"
  [[ "$chars" =~ ^[1-9][0-9]*$ ]] || { rm -f -- "$snapshot"; return 1; }
  PROMPT_TRANSPORT_CHARS="$chars"
  newlines=$(tr -cd '\n' <"$snapshot" | wc -c) || { rm -f -- "$snapshot"; return 1; }
  newlines="${newlines//[[:space:]]/}"
  [[ "$newlines" =~ ^[0-9]+$ ]] || { rm -f -- "$snapshot"; return 1; }
  PROMPT_TRANSPORT_NEWLINES="$newlines"
  while IFS= read -r line || [[ -n "$line" ]]; do final_line="$line"; done <"$snapshot"
  [[ -n "$final_line" ]] || {
    rm -f -- "$snapshot"
    echo "❌ prompt 缺少可回读的末尾内容" >&2
    return 1
  }
  if ((${#final_line} > 64)); then
    PROMPT_TRANSPORT_END_MARKER="${final_line: -64}"
  else
    PROMPT_TRANSPORT_END_MARKER="$final_line"
  fi
  [[ -n "$PROMPT_TRANSPORT_END_MARKER" ]] || {
    rm -f -- "$snapshot"
    echo "❌ prompt 末尾 marker 为空" >&2
    return 1
  }
  PROMPT_TRANSPORT_SNAPSHOT="$snapshot"
}

prompt_transport_count_literal() {
  local pane="${1:-}" needle="${2:-}" count
  [[ -n "$needle" ]] || { printf '0\n'; return 0; }
  count=$(printf '%s\n' "$pane" | grep -Fo -- "$needle" | wc -l) || true
  count="${count//[[:space:]]/}"
  printf '%s\n' "${count:-0}"
}

prompt_transport_known_composer_chrome_line() {
  local line="${1-}" trimmed model effort cwd
  trimmed="${line#"${line%%[![:space:]]*}"}"
  trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"
  case "$trimmed" in
    ""|'tab to queue message'|'? for shortcuts') return 0 ;;
    'paste again to expand'|'ctrl+g to edit in Vim'|'Ctrl+Y to paste deleted text') return 0 ;;
  esac
  if [[ "$trimmed" =~ ^tab[[:space:]]+to[[:space:]]+queue[[:space:]]+message[[:space:]]+[0-9]+%[[:space:]]+context[[:space:]]+left$ ]]; then
    return 0
  fi
  # Codex 在 composer 内容形似计划时，会在正下方渲染一行
  # "Create a plan?  shift + tab use Plan mode   esc dismiss" 提示（live
  # 8-01 真实现场实捕）。它不拦 Enter 正常提交；整行必须只由这些
  # 固定 token 组成，携带任何附加 payload 的近似行仍 fail closed。
  if [[ "$trimmed" =~ ^Create[[:space:]]+a[[:space:]]+plan\?([[:space:]]+shift[[:space:]]*\+[[:space:]]*tab[[:space:]]+use[[:space:]]+Plan[[:space:]]+mode)?([[:space:]]+esc[[:space:]]+dismiss)?$ ]]; then
    return 0
  fi
  # Claude Code composer-box rule lines are full-width runs of ─ only, and the
  # mode footer is a fixed-token line; both carry no user-controllable payload.
  if [[ "$trimmed" =~ ^─+$ && "${#trimmed}" -ge 10 ]]; then
    return 0
  fi
  if [[ "$trimmed" =~ $PROMPT_TRANSPORT_CC_MODE_FOOTER_REGEX ]]; then
    return 0
  fi
  # Claude Code 会在 mode footer 行右侧对齐一个 "/<name> active" 状态徽标
  # （8-01 真实现场实捕：`/rc active`）；
  # 155 列等窄 pane 下徽标被截断为纯 "/<name>"（live 2026-08-01 review
  # canary c1 实捕：`/rc`）。徽标与 footer token 之间隔 ≥2 空格排版间隙。
  # 只剥这两个窄形状，剩余部分仍须逐 token 通过固定 footer 校验，任意
  # 自由文本前缀无法冒充。
  if [[ "$trimmed" =~ ^(.*[^[:space:]])[[:space:]][[:space:]]+/[A-Za-z0-9_-]+([[:space:]]active)?$ ]] &&
     [[ "${BASH_REMATCH[1]}" =~ $PROMPT_TRANSPORT_CC_MODE_FOOTER_REGEX ]]; then
    return 0
  fi
  # Codex collaboration mode appends this exact UI-owned badge after cwd.
  # Strip only the live-proven literal; arbitrary branch/mode text remains
  # user-controlled suffix and must keep the ownership proof fail-closed.
  if [[ "$trimmed" =~ ^(.+)[[:space:]]+·[[:space:]]+Main[[:space:]]+\[default\]$ ]]; then
    trimmed="${BASH_REMATCH[1]}"
  fi
  # 只接受现有真实现场/fixture 已证明的 Codex footer。model 与 effort 都是有限
  # allowlist；cwd 只接受由保守路径 segment 组成的绝对 POSIX 路径。
  [[ "$trimmed" =~ ^([^[:space:]]+)[[:space:]]+([^[:space:]]+)[[:space:]]+·[[:space:]]+([^[:space:]]+)$ ]] ||
    return 1
  model="${BASH_REMATCH[1]}"
  effort="${BASH_REMATCH[2]}"
  cwd="${BASH_REMATCH[3]}"
  # model 是保守单 token（gpt-<digit> 开头、无空格）；effort 是 Codex 的完整
  # 有限档位集合（live 2026-07-23 实测出现过 low、2026-07-24 实测出现过
  # max/ultra，窄集合多次导致真实 footer 无法剥离）。任意自由文本仍被 effort
  # 集合拒绝。
  [[ "$model" =~ ^gpt-[0-9][A-Za-z0-9._-]{0,24}$ ]] || return 1
  [[ "$effort" == minimal || "$effort" == low || "$effort" == medium ||
     "$effort" == high || "$effort" == xhigh || "$effort" == max ||
     "$effort" == ultra ]] || return 1
  [[ "$cwd" =~ ^/([[:alnum:]_.-]+(/[[:alnum:]_.-]+)*)?$ ]]
}

prompt_transport_joined_body_matches_snapshot() {
  local body="${1:-}" snapshot="${2:-${PROMPT_TRANSPORT_SNAPSHOT:-}}"
  local line target segment candidate assembled="" matched start=-1 source_index=0 display_index=0 i
  local -a source_lines=() pane_lines=() display_segments=()
  [[ -n "$body" && -f "$snapshot" ]] || return 1
  mapfile -t source_lines <"$snapshot"
  mapfile -t pane_lines <<<"$body"
  ((${#source_lines[@]} > 0 && ${#pane_lines[@]} > 0)) || return 1
  # Real tmux capture-pane -J pads display rows with trailing spaces up to the
  # pane width. Strip only trailing ASCII spaces from display rows; a source
  # line that genuinely ends in spaces then stays unprovable and fails closed.
  for ((i = 0; i < ${#pane_lines[@]}; i++)); do
    line="${pane_lines[i]}"
    pane_lines[i]="${line%"${line##*[! ]}"}"
  done
  for ((i = ${#pane_lines[@]} - 1; i >= 0; i--)); do
    line="${pane_lines[i]}"
    if [[ "$line" == '› '* || "$line" == '❯ '* ||
          "$line" == "❯${PROMPT_TRANSPORT_CC_NBSP}"* ]]; then
      start="$i"
      break
    fi
  done
  ((start >= 0)) || return 1
  line="${pane_lines[start]}"
  if ((${#pane_lines[@]} - start == ${#source_lines[@]})); then
    matched=1
    [[ "${line:2}" == "${source_lines[0]}" ]] || matched=0
    for ((i = 1; matched == 1 && i < ${#source_lines[@]}; i++)); do
      [[ "${pane_lines[start + i]}" == "${source_lines[i]}" ]] || matched=0
    done
    ((matched == 0)) || return 0
  fi
  display_segments+=("${line:2}")
  for ((i = start + 1; i < ${#pane_lines[@]}; i++)); do
    line="${pane_lines[i]}"
    # Blank source lines render as truly empty rows (no continuation indent)
    # in the live Codex composer; they contribute empty segments that add no
    # bytes, so byte-exact reassembly below stays authoritative.
    if [[ -z "$line" ]]; then
      display_segments+=("")
    elif [[ "$line" == '  '* ]]; then
      display_segments+=("${line:2}")
    else
      return 1
    fi
  done
  # Codex may hard-render a long source line as several +2-space rows even
  # under capture-pane -J. Reassemble only when every source line can be
  # partitioned into display rows whose bytes reconstruct the source exactly.
  # Word-wrap elides exactly one delimiter space at a row boundary; the source
  # is known, so that single space is reinstated by account. Space runs, row
  # bytes that diverge anywhere else, or leftover rows stay unprovable and
  # fail closed.
  for ((source_index = 0; source_index < ${#source_lines[@]}; source_index++)); do
    target="${source_lines[source_index]}"
    assembled=""
    matched=0
    while ((display_index < ${#display_segments[@]})); do
      segment="${display_segments[display_index]}"
      display_index=$((display_index + 1))
      candidate="$assembled$segment"
      if [[ "$target" != "$candidate" && "$target" != "$candidate"* ]] &&
         [[ -n "$assembled" && -n "$segment" &&
            "${target:${#assembled}:1}" == ' ' &&
            "${target:$((${#assembled} + 1)):1}" != ' ' &&
            "${segment:0:1}" != ' ' ]]; then
        candidate="$assembled $segment"
      fi
      assembled="$candidate"
      if [[ "$assembled" == "$target" ]]; then
        matched=1
        break
      fi
      [[ "$target" == "$assembled"* ]] || return 1
    done
    ((matched == 1)) || return 1
  done
  ((display_index == ${#display_segments[@]}))
}

prompt_transport_joined_current_snapshot_exact() {
  local pane="${1:-}" snapshot="${2:-${PROMPT_TRANSPORT_SNAPSHOT:-}}"
  local body line i
  [[ -n "$pane" && -f "$snapshot" ]] || return 1
  body="$pane"
  # Compare against the viewport tail, not an arbitrary occurrence in
  # scrollback. Try each reversible chrome suffix depth independently.
  for ((i = 0; i < 8; i++)); do
    if prompt_transport_joined_body_matches_snapshot "$body" "$snapshot"; then
      return 0
    fi
    [[ "$body" == *$'\n'* ]] || break
    line="${body##*$'\n'}"
    prompt_transport_known_composer_chrome_line "$line" || break
    body="${body%$'\n'*}"
  done
  return 1
}

prompt_transport_count_fold_labels() {
  local pane="${1:-}" count
  count=$(printf '%s\n' "$pane" | grep -Eo "$PROMPT_TRANSPORT_FOLD_ANY_REGEX" | wc -l) || true
  count="${count//[[:space:]]/}"
  printf '%s\n' "${count:-0}"
}

prompt_transport_count_cc_fold_labels() {
  local pane="${1:-}" count
  count=$(printf '%s\n' "$pane" | grep -Eo "$PROMPT_TRANSPORT_CC_FOLD_ANY_REGEX" | wc -l) || true
  count="${count//[[:space:]]/}"
  printf '%s\n' "${count:-0}"
}

# Predictable lossy word-wrap guard, narrowed to the unprovable class. A wide
# line's single delimiter spaces are provable: word-wrap elides exactly one
# space per row boundary and reassembly reinstates it from the known source.
# What stays unprovable is a wide line with consecutive spaces (the renderer
# may fold the run ambiguously) or trailing spaces (indistinguishable from
# display padding); refuse those before paste so the failure stays
# residue-free. Space-free wide lines stay allowed: both TUIs hard-wrap them
# byte-preservingly (host-verified 2026-07-23).
prompt_transport_reflow_risk() {
  local snapshot="${1:?缺少 snapshot}" width="${2:-}" line chars bytes cols
  [[ "$width" =~ ^[1-9][0-9]*$ ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" == *'  '* || "$line" == *' ' ]] || continue
    chars=$(LC_ALL=C.UTF-8 printf '%s' "$line" | wc -m)
    chars="${chars//[[:space:]]/}"
    bytes=$(printf '%s' "$line" | wc -c)
    bytes="${bytes//[[:space:]]/}"
    [[ "$chars" =~ ^[0-9]+$ && "$bytes" =~ ^[0-9]+$ ]] || return 0
    cols=$((chars + (bytes - chars + 1) / 2))
    ((cols < width - 4)) || return 0
  done <"$snapshot"
  return 1
}

# 暂时态:目标现场随时间可能自行好转(模型忙、typed 草稿、choice 弹窗被
# 主人处理),调用方可在有界窗口内零按键排队重试;fatal 与内容闸类
# (line-too-wide 等)不因等待改变,必须终局。
prompt_transport_transient_state() {
  case "${1:-}" in
    busy|unknown|choice) return 0 ;;
    *) return 1 ;;
  esac
}

prompt_transport_strip_ansi() {
  LC_ALL=C sed $'s/\033\\[[0-?]*[ -\\/]*[@-~]//g'
}

prompt_transport_styled_line_for_plain() {
  local styled="${1:-}" plain="${2:-}" line stripped match=""
  [[ -n "$styled" && -n "$plain" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    stripped=$(printf '%s' "$line" | prompt_transport_strip_ansi)
    [[ "$stripped" != "$plain" ]] || match="$line"
  done <<<"$styled"
  [[ -n "$match" ]] || return 1
  printf '%s' "$match"
}

prompt_transport_sgr_dim_after() {
  local params="${1-}" dim="${2:-0}" remaining token code mode i
  local -a values=()
  remaining="$params"
  while :; do
    if [[ "$remaining" == *';'* ]]; then
      values+=("${remaining%%;*}")
      remaining="${remaining#*;}"
    else
      values+=("$remaining")
      break
    fi
  done
  for ((i = 0; i < ${#values[@]}; i++)); do
    token="${values[i]}"
    if [[ -z "$token" ]]; then
      code=0
    elif [[ "$token" =~ ^[0-9]+$ ]]; then
      code=$((10#$token))
    else
      # Colon-form extended colors (for example 38:2::R:G:B) are one SGR
      # parameter.  Their internal 2 is never the intensity DIM code.
      continue
    fi
    case "$code" in
      0|22) dim=0 ;;
      2) dim=1 ;;
      38|48|58)
        mode="${values[i + 1]-}"
        case "$mode" in
          2) i=$((i + 4)) ;; # mode + R + G + B
          5) i=$((i + 2)) ;; # mode + palette index
          *) return 1 ;;
        esac
        ;;
    esac
  done
  printf '%s' "$dim"
}

prompt_transport_has_dim_placeholder() {
  local styled_line="${1:-}" glyph="${2:-}" rest sequence params char
  local dim=0 glyph_seen=0
  local LC_ALL=C.UTF-8
  [[ -n "$styled_line" && ("$glyph" == '›' || "$glyph" == '❯') ]] || return 1
  rest="$styled_line"
  while [[ -n "$rest" ]]; do
    if [[ "$rest" =~ $PROMPT_TRANSPORT_ANSI_SGR_PREFIX_REGEX ]]; then
      sequence="${BASH_REMATCH[0]}"
      params="${BASH_REMATCH[1]}"
      dim=$(prompt_transport_sgr_dim_after "$params" "$dim") || return 1
      rest="${rest#"$sequence"}"
      continue
    fi
    # capture-pane -e should only add CSI SGR on this composer line.  Unknown
    # escape sequences are not proof of an editable empty input.
    [[ "$rest" != $'\033'* ]] || return 1
    char="${rest:0:1}"
    rest="${rest:1}"
    if ((glyph_seen == 0)); then
      if [[ "$char" == "$glyph" ]]; then
        ((dim == 0)) || return 1
        glyph_seen=1
      elif [[ ! "$char" =~ [[:space:]] ]]; then
        return 1
      fi
      continue
    fi
    # Claude Code pads its composer glyph with U+00A0, which is not
    # [[:space:]] in C.UTF-8; treat it as spacing, never as placeholder text.
    [[ "$char" == "$PROMPT_TRANSPORT_CC_NBSP" || "$char" =~ [[:space:]] ]] && continue
    ((dim == 1))
    return
  done
  return 1
}

prompt_transport_has_shallow_regex() {
  local text="${1:-}" regex="${2:?缺少 regex}" line leading unpadded
  while IFS= read -r line || [[ -n "$line" ]]; do
    leading="${line%%[! ]*}"
    # Real Codex/Claude modal and fatal chrome is flush-left (occasionally one
    # padding space).  Queued user bodies are rendered more deeply indented;
    # their hazard-looking words must remain inert data.
    ((${#leading} <= 1)) || continue
    unpadded="${line#"$leading"}"
    printf '%s\n' "$unpadded" | grep -qiE "$regex" && return 0
  done <<<"$text"
  return 1
}

prompt_transport_has_shallow_choice_ui() {
  local text="${1:-}"
  prompt_transport_has_shallow_regex "$text" "$PROMPT_TRANSPORT_CHOICE_UI_REGEX" ||
    prompt_transport_has_shallow_regex "$text" "$PROMPT_TRANSPORT_CHOICE_OPTION_REGEX"
}

prompt_transport_paste_hazard() {
  local pane="${1:-}" paste_proof="${2:-unknown}"
  local frame hazard_frame last_input below_last_input marker_line
  local queueable_busy=0
  PROMPT_TRANSPORT_STATE=unknown
  if [[ "${PROMPT_TRANSPORT_ALLOW_BUSY_COMPOSER:-0}" == 1 &&
        ( "$paste_proof" == marker || "$paste_proof" == folded ) ]]; then
    queueable_busy=1
  fi
  frame=$(printf '%s\n' "$pane" | tail -12)
  case "$paste_proof" in
    marker)
      # Literal prompt text is untrusted data, not TUI chrome.  Once its unique
      # tail proves the current input, only UI rendered after that tail can be
      # a post-paste modal/error/busy state.
      marker_line=$(printf '%s\n' "$pane" | grep -nF -- "$PROMPT_TRANSPORT_END_MARKER" | tail -1) || true
      marker_line="${marker_line%%:*}"
      if [[ "$marker_line" =~ ^[0-9]+$ ]]; then
        hazard_frame=$(printf '%s\n' "$pane" | tail -n "+$((marker_line + 1))" | tail -12)
      else
        hazard_frame=$(printf '%s\n' "$frame" | tail -6)
      fi
      ;;
    folded)
      # Codex/Claude Code represent a large current input as one exact fold
      # label.  Ignore the label itself and inspect only UI rendered below it.
      marker_line=$(printf '%s\n' "$pane" |
        grep -nE "$PROMPT_TRANSPORT_FOLD_ANY_REGEX|$PROMPT_TRANSPORT_CC_FOLD_ANY_REGEX" |
        tail -1) || true
      marker_line="${marker_line%%:*}"
      if [[ "$marker_line" =~ ^[0-9]+$ ]]; then
        hazard_frame=$(printf '%s\n' "$pane" | tail -n "+$((marker_line + 1))" | tail -12)
      else
        hazard_frame=$(printf '%s\n' "$frame" | tail -6)
      fi
      ;;
    *) hazard_frame=$(printf '%s\n' "$frame" | tail -6) ;;
  esac
  # A real fatal/permission UI outside any indented queued body always wins,
  # including when a queued header is also visible.  This check must precede
  # the queued-header fast path or marker/fold ownership could authorize Enter
  # through an active modal/error.
  if prompt_transport_has_shallow_regex \
    "$hazard_frame" "$PROMPT_TRANSPORT_FATAL_UI_REGEX"; then
    PROMPT_TRANSPORT_STATE=fatal
    return 2
  fi
  if prompt_transport_has_shallow_choice_ui "$hazard_frame"; then
    PROMPT_TRANSPORT_STATE=choice
    return 2
  fi
  # A queued block contains verbatim user input.  Its header is authoritative:
  # the target is busy, and words inside that block can never upgrade it to a
  # fatal/choice state.
  if printf '%s\n' "$hazard_frame" | grep -qE "$PROMPT_TRANSPORT_QUEUED_UI_REGEX"; then
    # tpush explicitly opts into Codex/Claude queued follow-ups.  Once the
    # current composer is proven to contain exactly this transport snapshot,
    # a busy/queued indicator is permission to submit, not a reason to strand
    # the pasted text.  With no ownership proof the old fail-closed path stays.
    ((queueable_busy == 1)) && return 1
    PROMPT_TRANSPORT_STATE=busy
    return 2
  fi
  last_input=$(printf '%s\n' "$hazard_frame" | awk '/^[[:space:]]*(›|❯)/{line=$0} END{print line}')
  below_last_input=$(printf '%s\n' "$hazard_frame" | awk '
    /^[[:space:]]*(›|❯)/{out=""; next}
    {out=out $0 ORS}
    END{printf "%s", out}
  ')
  if printf '%s\n' "$hazard_frame" | grep -qiE "$PROMPT_TRANSPORT_FATAL_UI_REGEX"; then
    PROMPT_TRANSPORT_STATE=fatal
    return 2
  fi
  if printf '%s\n' "$last_input" | grep -qE "$PROMPT_TRANSPORT_CHOICE_OPTION_REGEX" ||
     printf '%s\n' "$below_last_input" | grep -qiE "$PROMPT_TRANSPORT_CHOICE_UI_REGEX"; then
    PROMPT_TRANSPORT_STATE=choice
    return 2
  fi
  if printf '%s\n' "$hazard_frame" | grep -qiE "$PROMPT_TRANSPORT_BUSY_UI_REGEX" ||
     printf '%s\n' "$hazard_frame" | grep -qE "$PROMPT_TRANSPORT_BUSY_STRUCT_REGEX" ||
     printf '%s\n' "$hazard_frame" | grep -qE "$PROMPT_TRANSPORT_CC_SPINNER_REGEX" ||
     printf '%s\n' "$hazard_frame" | grep -qE "$PROMPT_TRANSPORT_CC_BUSY_FOOTER_REGEX"; then
    ((queueable_busy == 1)) && return 1
    PROMPT_TRANSPORT_STATE=busy
    return 2
  fi
  return 1
}

prompt_transport_discard() {
  local snapshot="${1:-${PROMPT_TRANSPORT_SNAPSHOT:-}}" tmp_dir
  [[ -n "$snapshot" ]] || return 0
  tmp_dir="${PROMPT_TRANSPORT_TMPDIR:-${TMPDIR:-/tmp}}"
  case "$snapshot" in
    "$tmp_dir"/orch-prompt.*) rm -f -- "$snapshot" ;;
    *) echo "❌ 拒绝删除非 prompt transport 快照: $snapshot" >&2; return 1 ;;
  esac
  [[ "$PROMPT_TRANSPORT_SNAPSHOT" != "$snapshot" ]] || PROMPT_TRANSPORT_SNAPSHOT=""
}

prompt_transport_exact_target() {
  local target="${1:?缺少 tmux target}" session rest
  # tmux pane id（%N）在 session 改名后保持不变；调用方（tpush P2-1 修复）
  # 解析成功后即钉住 pane id，paste→Enter 全程不再受 sentinel L/F 后缀
  # 漂移影响。pane id 直接就是精确 target，原样返回。
  if [[ "$target" =~ ^%[0-9]+$ ]]; then
    printf '%s\n' "$target"
    return 0
  fi
  session="${target%%:*}"
  [[ "$session" =~ ^[A-Za-z0-9_.-]+$ ]] || return 1
  if [[ "$target" == *:* ]]; then
    rest="${target#*:}"
    [[ -n "$rest" && "$rest" =~ ^[A-Za-z0-9_.-]+$ ]] || return 1
    printf '=%s:%s\n' "$session" "$rest"
  else
    printf '=%s:0.0\n' "$session"
  fi
}

# Resolve the caller identity only from an exact pane inherited by the calling
# process.  Never ask tmux for its default/current client: container/chroot
# callers may have no host TMUX context, and the default client can belong to an
# unrelated worker, which would forge the source label.
prompt_transport_source_identity() {
  local pane="${TMUX_PANE:-}" session="" window="" resolved_pane="" raw=""
  if [[ ! "$pane" =~ ^%[0-9]+$ ]]; then
    printf 'unknown\n'
    return 0
  fi
  session=$(tmux display-message -p -t "$pane" '#{session_name}' 2>/dev/null || true)
  window=$(tmux display-message -p -t "$pane" '#{window_name}' 2>/dev/null || true)
  resolved_pane=$(tmux display-message -p -t "$pane" '#{pane_id}' 2>/dev/null || true)
  if [[ "$resolved_pane" != "$pane" || ! "$session" =~ ^[A-Za-z0-9_.-]+$ ||
        ! "$window" =~ ^[A-Za-z0-9_.-]+$ ]]; then
    printf 'unknown\n'
    return 0
  fi
  if [[ "$ORCH_BUTLER_TARGET" == *:* &&
        "$session" == "${ORCH_BUTLER_TARGET%%:*}" ]]; then
    raw="$window"
  else
    raw="$session"
  fi
  printf '%s\n' "$raw"
}

prompt_transport_capture() {
  local exact
  exact=$(prompt_transport_exact_target "$1") || return 1
  tmux capture-pane -t "$exact" -p -S -80 2>/dev/null
}

prompt_transport_capture_styled() {
  local exact
  exact=$(prompt_transport_exact_target "$1") || return 1
  tmux capture-pane -e -t "$exact" -p -S -80 2>/dev/null
}

prompt_transport_capture_joined() {
  local exact
  exact=$(prompt_transport_exact_target "$1") || return 1
  tmux capture-pane -J -t "$exact" -p -S -80 2>/dev/null
}

prompt_transport_classify() {
  local pane="${1:-}" styled="${2:-}" frame last_input below_last_input
  local styled_last_input="" glyph="" idle_anchor=0 active_choice=0
  local cc_empty_composer=0 queueable_composer=0 queued_ui=0
  PROMPT_TRANSPORT_STATE=unknown
  [[ -n "$pane" ]] || return 1
  frame=$(printf '%s\n' "$pane" | tail -12)
  # Queued blocks render user-authored text.  Classify the UI-owned header
  # first under the default contract, so hazard-looking words in the queued
  # body remain inert data.  tpush may opt into queueing when a separate,
  # proven editable composer is also visible.
  if printf '%s\n' "$frame" | grep -qE "$PROMPT_TRANSPORT_QUEUED_UI_REGEX"; then
    if [[ "${PROMPT_TRANSPORT_ALLOW_BUSY_COMPOSER:-0}" != 1 ]]; then
      PROMPT_TRANSPORT_STATE=busy
      return 0
    fi
    queued_ui=1
  fi
  last_input=$(printf '%s\n' "$frame" | awk '/^[[:space:]]*(›|❯)/{line=$0} END{print line}')
  below_last_input=$(printf '%s\n' "$frame" | awk '
    /^[[:space:]]*(›|❯)/{out=""; next}
    {out=out $0 ORS}
    END{printf "%s", out}
  ')
  if [[ "$last_input" == *'›'* ]]; then
    glyph='›'
  elif [[ "$last_input" == *'❯'* ]]; then
    glyph='❯'
  fi
  if [[ -n "$glyph" ]]; then
    styled_last_input=$(prompt_transport_styled_line_for_plain "$styled" "$last_input" || true)
    if prompt_transport_has_dim_placeholder "$styled_last_input" "$glyph"; then
      idle_anchor=1
    fi
  fi
  # Claude Code renders a used-but-empty composer as bare "❯<NBSP>" with no
  # placeholder text at all. That is not typed input; it may still be busy or
  # in a modal, so it only becomes ready after every hazard check below.
  if ((idle_anchor == 0)) && [[ "$last_input" =~ $PROMPT_TRANSPORT_CC_EMPTY_COMPOSER_REGEX ]]; then
    cc_empty_composer=1
  fi
  if ((idle_anchor == 1)); then
    queueable_composer=1
  elif ((cc_empty_composer == 1)) &&
       printf '%s\n' "$frame" | grep -qE '^─{10,}[[:space:]]*$'; then
    queueable_composer=1
  fi
  if [[ -n "$last_input" ]] &&
     printf '%s\n' "$last_input" | grep -qE "$PROMPT_TRANSPORT_CHOICE_OPTION_REGEX"; then
    active_choice=1
  fi
  # A queued block may contain arbitrary user text, including fatal/choice
  # lookalikes.  Under queue mode, an unindented fatal line remains real UI;
  # indented queued-body text cannot match the fatal regex.  A separately
  # proven empty composer upgrades the frame to queueable.  Any other visible
  # input glyph is kept unknown/typed instead of being collapsed to busy:
  # submit verification must never mistake a lost Enter (or a mutated draft)
  # for a successfully accepted queued turn.
  if ((queued_ui == 1)); then
    if prompt_transport_has_shallow_regex \
      "$frame" "$PROMPT_TRANSPORT_FATAL_UI_REGEX"; then
      PROMPT_TRANSPORT_STATE=fatal
      return 2
    fi
    if prompt_transport_has_shallow_choice_ui "$frame"; then
      PROMPT_TRANSPORT_STATE=choice
      return 2
    fi
    if ((queueable_composer == 1)); then
      PROMPT_TRANSPORT_STATE=ready
    elif [[ -n "$last_input" ]]; then
      PROMPT_TRANSPORT_STATE=unknown
      return 1
    else
      PROMPT_TRANSPORT_STATE=busy
    fi
    return 0
  fi
  # A visible non-placeholder composer is typed user input.  Nothing in that
  # input (including wrapped continuation lines) is eligible as TUI chrome.
  if [[ -n "$last_input" ]] &&
     ((idle_anchor == 0 && active_choice == 0 && cc_empty_composer == 0)); then
    return 1
  fi
  if printf '%s\n' "$frame" | grep -qiE "$PROMPT_TRANSPORT_FATAL_UI_REGEX"; then
    PROMPT_TRANSPORT_STATE=fatal
    return 2
  fi
  if ((active_choice == 0)) &&
     printf '%s\n' "$below_last_input" | grep -qiE "$PROMPT_TRANSPORT_CHOICE_UI_REGEX"; then
    active_choice=1
  fi
  if ((active_choice == 1)); then
    PROMPT_TRANSPORT_STATE=choice
    return 2
  fi
  # tpush treats an actually editable empty composer as a queued-follow-up
  # slot even while startup/spinner/esc-to-interrupt chrome says the model is
  # working.  Typed user content is deliberately excluded above: the TUI has
  # only one composer, so appending would merge two authors into one turn.
  if [[ "${PROMPT_TRANSPORT_ALLOW_BUSY_COMPOSER:-0}" == 1 ]] &&
     ((queueable_composer == 1)); then
    PROMPT_TRANSPORT_STATE=ready
    return 0
  fi
  # A dim empty composer can be painted before model startup completes.  A
  # stable model header is therefore a readiness veto, not supporting chrome.
  if printf '%s\n' "$frame" | grep -qiE "$PROMPT_TRANSPORT_STARTUP_UI_REGEX"; then
    PROMPT_TRANSPORT_STATE=busy
    return 0
  fi
  if printf '%s\n' "$frame" | grep -qiE "$PROMPT_TRANSPORT_BUSY_UI_REGEX" ||
     printf '%s\n' "$frame" | grep -qE "$PROMPT_TRANSPORT_BUSY_STRUCT_REGEX" ||
     printf '%s\n' "$frame" | grep -qE "$PROMPT_TRANSPORT_CC_SPINNER_REGEX" ||
     printf '%s\n' "$frame" | grep -qE "$PROMPT_TRANSPORT_CC_BUSY_FOOTER_REGEX"; then
    PROMPT_TRANSPORT_STATE=busy
    return 0
  fi
  if ((idle_anchor == 1)); then
    PROMPT_TRANSPORT_STATE=ready
    return 0
  fi
  # Bare-❯ readiness is accepted only inside the verified Claude Code composer
  # box (a full-width ─ rule in frame) after every hazard veto above.
  if ((cc_empty_composer == 1)) &&
     printf '%s\n' "$frame" | grep -qE '^─{10,}[[:space:]]*$'; then
    PROMPT_TRANSPORT_STATE=ready
    return 0
  fi
  return 1
}

# Extract the command rendered by the current Codex permission dialog. Codex
# prefixes the first command line with "$ " and wraps continuation lines until
# the selected "› 1." option. UI option/status text is deliberately excluded.
prompt_transport_extract_command() {
  local pane="${1:-}"
  [[ -n "$pane" ]] || return 1
  printf '%s\n' "$pane" | awk '
    /^[[:space:]]*\$[[:space:]]+/ {
      capture=1
      command=$0
      sub(/^[[:space:]]*\$[[:space:]]+/, "", command)
      next
    }
    capture && /^[[:space:]]*(›|❯)[[:space:]]+[0-9]+\./ {
      result=command
      capture=0
      next
    }
    capture {
      line=$0
      sub(/^[[:space:]]+/, "", line)
      sub(/[[:space:]]+$/, "", line)
      if (line != "") command=command " " line
    }
    END {
      if (result != "") print result
    }
  '
}

prompt_transport_wait_ready() {
  local target="${1:?缺少 tmux target}" polls="${2:-120}" pane styled rc i
  [[ "$polls" =~ ^[1-9][0-9]*$ ]] || return 1
  PROMPT_TRANSPORT_RESULT=unready
  for ((i = 0; i < polls; i++)); do
    pane=$(prompt_transport_capture "$target" || true)
    styled=$(prompt_transport_capture_styled "$target" || true)
    rc=0
    prompt_transport_classify "$pane" "$styled" || rc=$?
    [[ "$PROMPT_TRANSPORT_STATE" != ready ]] || { PROMPT_TRANSPORT_RESULT=ready; return 0; }
    [[ "$rc" -ne 2 ]] || { PROMPT_TRANSPORT_RESULT="$PROMPT_TRANSPORT_STATE"; return 2; }
    sleep 0.5
  done
  PROMPT_TRANSPORT_RESULT=timeout
  return 1
}

prompt_transport_captured_owns_composer() {
  local pane="${1:-}" joined="${2:-}" paste_proof="${3:?缺少 paste proof}"
  local chars="${4:-}" newlines="${5:-}" last_input
  case "$paste_proof" in
    marker)
      prompt_transport_joined_current_snapshot_exact "$joined"
      ;;
    folded)
      last_input=$(printf '%s\n' "$pane" | tail -12 |
        awk '/^[[:space:]]*(›|❯)/{line=$0} END{print line}')
      if [[ "$last_input" =~ $PROMPT_TRANSPORT_FOLD_INPUT_REGEX ]]; then
        [[ "${BASH_REMATCH[2]}" == "$chars" ]]
      elif [[ "$last_input" =~ $PROMPT_TRANSPORT_CC_FOLD_INPUT_REGEX ]]; then
        [[ -n "$newlines" && "${BASH_REMATCH[1]}" == "$newlines" ]]
      else
        return 1
      fi
      ;;
    *) return 1 ;;
  esac
}

prompt_transport_verify_submission() {
  local target="${1:?缺少 tmux target}" polls="${2:-24}"
  local paste_proof="${3:-}" chars="${4:-}" newlines="${5:-}"
  local pane joined="" styled hazard_pane rc i
  [[ "$polls" =~ ^[1-9][0-9]*$ ]] || return 1
  PROMPT_TRANSPORT_RESULT=unconfirmed
  for ((i = 0; i < polls; i++)); do
    sleep 0.25
    pane=$(prompt_transport_capture "$target" || true)
    styled=$(prompt_transport_capture_styled "$target" || true)
    prompt_transport_classify "$pane" "$styled"; rc=$?
    if [[ "$PROMPT_TRANSPORT_STATE" == unknown && -n "$paste_proof" ]]; then
      joined=$(prompt_transport_capture_joined "$target" || true)
      if prompt_transport_captured_owns_composer \
        "$pane" "$joined" "$paste_proof" "$chars" "$newlines"; then
        # The exact transport bytes are still the current composer: Enter was
        # not accepted, regardless of any busy/queued chrome elsewhere in the
        # frame.  Keep polling for a real transition; never report success.
        hazard_pane="$pane"
        [[ "$paste_proof" != marker ]] || hazard_pane="$joined"
        rc=0
        prompt_transport_paste_hazard "$hazard_pane" "$paste_proof" || rc=$?
        if ((rc == 2)) &&
           [[ "$PROMPT_TRANSPORT_STATE" == choice ||
              "$PROMPT_TRANSPORT_STATE" == fatal ]]; then
          PROMPT_TRANSPORT_RESULT="$PROMPT_TRANSPORT_STATE"
          return 2
        fi
        PROMPT_TRANSPORT_STATE=unknown
        continue
      fi
    fi
    case "$PROMPT_TRANSPORT_STATE" in
      busy|ready) PROMPT_TRANSPORT_RESULT="$PROMPT_TRANSPORT_STATE"; return 0 ;;
      choice|fatal) PROMPT_TRANSPORT_RESULT="$PROMPT_TRANSPORT_STATE"; return 2 ;;
    esac
    [[ "$rc" -ne 2 ]] || return 2
  done
  return 1
}

# Prove that an unconfirmed submit still owns the current composer.  This is
# deliberately stricter than merely finding prompt text somewhere in scrollback:
# the pane must still classify as typed/unknown input and the proof must be the
# same current marker/fold established immediately after paste.
prompt_transport_still_owns_composer() {
  local target="${1:?缺少 tmux target}" paste_proof="${2:?缺少 paste proof}"
  local chars="${3:-}" newlines="${4:-}" pane joined styled hazard_pane rc
  pane=$(prompt_transport_capture "$target" || true)
  joined=$(prompt_transport_capture_joined "$target" || true)
  styled=$(prompt_transport_capture_styled "$target" || true)
  prompt_transport_classify "$pane" "$styled" || true
  [[ "$PROMPT_TRANSPORT_STATE" == unknown ]] || return 1
  prompt_transport_captured_owns_composer \
    "$pane" "$joined" "$paste_proof" "$chars" "$newlines" || return 1
  hazard_pane="$pane"
  [[ "$paste_proof" != marker ]] || hazard_pane="$joined"
  rc=0
  prompt_transport_paste_hazard "$hazard_pane" "$paste_proof" || rc=$?
  # Exact ownership plus busy/queued chrome is retryable under tpush queue
  # mode.  A real permission/fatal transition always vetoes the retry.
  if ((rc == 2)) &&
     [[ "$PROMPT_TRANSPORT_STATE" == choice ||
        "$PROMPT_TRANSPORT_STATE" == fatal ]]; then
    return 1
  fi
  return 0
}

prompt_transport_send() {
  local target="${1:?缺少 tmux target}" source="${2:?缺少 prompt 文件}"
  local snapshot exact buffer readback before_bytes before_sha before_chars after_bytes after_sha
  local pane pane_before pane_before_styled last_input label_chars fold_before fold_count fold_mentions
  local pane_joined hazard_pane paste_proof=unknown proof_candidate paste_proof_polls i rc
  local retry_owned=0 before_newlines cc_fold_before cc_fold_mentions cc_fold_count label_lines pane_width unproven_submit
  PROMPT_TRANSPORT_SUBMIT_ATTEMPTS=0
  PROMPT_TRANSPORT_PASTE_PROOF=""
  prompt_transport_prepare "$source" || return 1
  snapshot="$PROMPT_TRANSPORT_SNAPSHOT"
  before_bytes="$PROMPT_TRANSPORT_BYTES"
  before_sha="$PROMPT_TRANSPORT_SHA256"
  before_chars="$PROMPT_TRANSPORT_CHARS"
  before_newlines="$PROMPT_TRANSPORT_NEWLINES"
  exact=$(prompt_transport_exact_target "$target") || {
    prompt_transport_discard "$snapshot"; echo "❌ 非法 tmux target: $target" >&2; return 1;
  }
  pane_before=$(prompt_transport_capture "$target" || true)
  pane_before_styled=$(prompt_transport_capture_styled "$target" || true)
  prompt_transport_classify "$pane_before" "$pane_before_styled" || true
  [[ "$PROMPT_TRANSPORT_STATE" == ready ]] || {
    echo "❌ target 未处于安全空输入框（state=$PROMPT_TRANSPORT_STATE）: $target" >&2
    prompt_transport_discard "$snapshot"; return 2;
  }
  buffer="orch-prompt-${BASHPID}-${RANDOM}"
  readback=$(umask 077; mktemp "${PROMPT_TRANSPORT_TMPDIR:-${TMPDIR:-/tmp}}/orch-buffer.XXXXXX") || {
    prompt_transport_discard "$snapshot"; return 1;
  }
  if ! tmux load-buffer -b "$buffer" "$snapshot"; then
    tmux delete-buffer -b "$buffer" >/dev/null 2>&1 || true
    rm -f -- "$readback"; prompt_transport_discard "$snapshot"
    echo "❌ tmux named buffer load 失败" >&2; return 1
  fi
  if ! tmux save-buffer -b "$buffer" "$readback" ||
     ! IFS=$'\t' read -r after_bytes after_sha < <(prompt_transport_fingerprint "$readback") ||
     [[ "$before_bytes" != "$after_bytes" || "$before_sha" != "$after_sha" ]] ||
     ! cmp -s -- "$snapshot" "$readback"; then
    tmux delete-buffer -b "$buffer" >/dev/null 2>&1 || true
    rm -f -- "$readback"; prompt_transport_discard "$snapshot"
    echo "❌ tmux named buffer 回读与 prompt 快照不一致；拒绝 paste" >&2; return 1
  fi
  rm -f -- "$readback"
  pane_before=$(prompt_transport_capture "$target" || true)
  pane_before_styled=$(prompt_transport_capture_styled "$target" || true)
  prompt_transport_classify "$pane_before" "$pane_before_styled" || true
  [[ "$PROMPT_TRANSPORT_STATE" == ready ]] || {
    tmux delete-buffer -b "$buffer" >/dev/null 2>&1 || true
    prompt_transport_discard "$snapshot"
    echo "❌ target 在 paste 前离开安全空输入框（state=$PROMPT_TRANSPORT_STATE）" >&2; return 2;
  }
  fold_before=$(prompt_transport_count_literal "$pane_before" '[Pasted Content ')
  cc_fold_before=$(prompt_transport_count_literal "$pane_before" '[Pasted text #')
  ((fold_before == 0 && cc_fold_before == 0)) || {
    tmux delete-buffer -b "$buffer" >/dev/null 2>&1 || true
    prompt_transport_discard "$snapshot"
    echo "❌ paste 前 viewport 已有陈旧折叠标签；拒绝投递" >&2; return 2;
  }
  # The width gate is only sound with a proven pane width; an unreadable or
  # non-numeric width must refuse before paste so no unprovable render can
  # strand pasted-but-unsendable composer content.
  pane_width=$(tmux display-message -p -t "$exact" '#{pane_width}' 2>/dev/null || true)
  pane_width="${pane_width//[[:space:]]/}"
  if [[ ! "$pane_width" =~ ^[1-9][0-9]*$ ]]; then
    tmux delete-buffer -b "$buffer" >/dev/null 2>&1 || true
    prompt_transport_discard "$snapshot"
    echo "❌ 无法取得目标 pane 宽度（值='$pane_width'）；宽度闸不可用，拒绝 paste（state=pane-width-unknown）" >&2
    return 2
  fi
  if prompt_transport_reflow_risk "$snapshot" "$pane_width"; then
    tmux delete-buffer -b "$buffer" >/dev/null 2>&1 || true
    prompt_transport_discard "$snapshot"
    echo "❌ prompt 含超过目标 pane 宽度（$pane_width col）且带连续空格或行尾空格的行；该类折行歧义无法 byte 证明，拒绝 paste（state=line-too-wide）。请把该行的连续空格并成单个空格（或去掉行尾空格）后重发；普通单空格长行无需拆行" >&2
    return 2
  fi
  if ! tmux paste-buffer -p -b "$buffer" -d -t "$exact"; then
    tmux delete-buffer -b "$buffer" >/dev/null 2>&1 || true
    prompt_transport_discard "$snapshot"; echo "❌ bracketed paste 失败" >&2; return 1
  fi
  paste_proof_polls="${PROMPT_TRANSPORT_PASTE_PROOF_POLLS:-60}"
  [[ "$paste_proof_polls" =~ ^[1-9][0-9]*$ ]] || paste_proof_polls=60
  ((paste_proof_polls <= 60)) || paste_proof_polls=60
  # Poll for positive byte/UI evidence instead of sleeping a fixed render
  # delay. Codex may paint bracketed paste several frames after tmux accepts it;
  # no submit or cleanup key is sent anywhere in this proof-only state.
  for ((i = 0; i < paste_proof_polls; i++)); do
    sleep 0.1
    pane=$(prompt_transport_capture "$target" || true)
    pane_joined=$(prompt_transport_capture_joined "$target" || true)
    proof_candidate=unknown
    fold_mentions=$(prompt_transport_count_literal "$pane" '[Pasted Content ')
    fold_count=$(prompt_transport_count_fold_labels "$pane")
    cc_fold_mentions=$(prompt_transport_count_literal "$pane" '[Pasted text #')
    cc_fold_count=$(prompt_transport_count_cc_fold_labels "$pane")
    if prompt_transport_joined_current_snapshot_exact "$pane_joined" "$snapshot"; then
      proof_candidate=marker
    elif ((fold_mentions > 0)); then
      if ((fold_mentions != 1 || fold_count != 1 || cc_fold_mentions != 0)); then
        paste_proof=fold-duplicate-or-malformed
        break
      fi
      last_input=$(printf '%s\n' "$pane" | tail -12 | awk '/^[[:space:]]*(›|❯)/{line=$0} END{print line}')
      if [[ ! "$last_input" =~ $PROMPT_TRANSPORT_FOLD_INPUT_REGEX ]]; then
        paste_proof=fold-not-current-input
        break
      fi
      # Group 1 is the explicit composer-glyph alternation; group 2 is the
      # folded input's normalized Unicode character count.
      label_chars="${BASH_REMATCH[2]}"
      if [[ "$label_chars" != "$before_chars" ]]; then
        paste_proof=fold-count-mismatch
        break
      fi
      proof_candidate=folded
    elif ((cc_fold_mentions > 0)); then
      # Claude Code fold labels count newlines, not characters, and carry a
      # session-lifetime paste counter (#N) that must stay opaque.
      if ((cc_fold_mentions != 1 || cc_fold_count != 1)); then
        paste_proof=fold-duplicate-or-malformed
        break
      fi
      last_input=$(printf '%s\n' "$pane" | tail -12 | awk '/^[[:space:]]*(›|❯)/{line=$0} END{print line}')
      if [[ ! "$last_input" =~ $PROMPT_TRANSPORT_CC_FOLD_INPUT_REGEX ]]; then
        paste_proof=fold-not-current-input
        break
      fi
      label_lines="${BASH_REMATCH[1]}"
      if [[ "$label_lines" != "$before_newlines" ]]; then
        paste_proof=fold-count-mismatch
        break
      fi
      proof_candidate=folded
    fi
    hazard_pane="$pane"
    [[ "$proof_candidate" != marker ]] || hazard_pane="$pane_joined"
    rc=0
    prompt_transport_paste_hazard "$hazard_pane" "$proof_candidate" || rc=$?
    if ((rc == 2)); then
      # In queue mode the pre-paste frame may remain visible briefly after
      # tmux accepted bracketed paste.  A busy frame with no marker/fold yet
      # is not evidence of failure; keep the positive-proof poll running.
      # No key is sent unless a later frame proves exact ownership.
      if [[ "${PROMPT_TRANSPORT_ALLOW_BUSY_COMPOSER:-0}" == 1 &&
            "$PROMPT_TRANSPORT_STATE" == busy &&
            "$proof_candidate" == unknown ]]; then
        continue
      fi
      paste_proof="$PROMPT_TRANSPORT_STATE"
      break
    fi
    if [[ "$proof_candidate" == marker || "$proof_candidate" == folded ]]; then
      paste_proof="$proof_candidate"
      break
    fi
  done
  if [[ "$paste_proof" == busy ]]; then
    # paste 已落 composer 后目标才转 busy 的真实 race（2026-07-24 12:20
    # 一次真实事故）：旧语义立即失败会把正文滞留在对方输入框，调用方按
    # 指引重投造成重复投递。此处有界等待 busy 结束；之后仍要求连续两次
    # byte-exact ownership 证明才继续正常提交，等不到或证明不了照旧 fail
    # closed，全程不发任何键。
    local reclaim_polls own_proof="" reclaim_prev="" reclaim_static=0
    reclaim_polls="${PROMPT_TRANSPORT_BUSY_RECLAIM_POLLS:-120}"
    [[ "$reclaim_polls" =~ ^[1-9][0-9]*$ ]] || reclaim_polls=120
    ((reclaim_polls <= 240)) || reclaim_polls=240
    for ((i = 0; i < reclaim_polls; i++)); do
      sleep 0.5
      pane=$(prompt_transport_capture "$target" || true)
      pane_before_styled=$(prompt_transport_capture_styled "$target" || true)
      prompt_transport_classify "$pane" "$pane_before_styled" || true
      [[ "$PROMPT_TRANSPORT_STATE" == busy ]] || break
      # 活着的 busy TUI 每秒重绘计时器；画面连续多帧 byte 不变说明没有
      # 渲染循环在跑，继续等不会好转，提前放弃。
      if [[ "$pane" == "$reclaim_prev" ]]; then
        reclaim_static=$((reclaim_static + 1))
        ((reclaim_static < 6)) || break
      else
        reclaim_static=0
        reclaim_prev="$pane"
      fi
    done
    if [[ "$PROMPT_TRANSPORT_STATE" != busy ]]; then
      for own_proof in marker folded; do
        if prompt_transport_still_owns_composer "$target" "$own_proof" "$before_chars" "$before_newlines"; then
          sleep 0.25
          if prompt_transport_still_owns_composer "$target" "$own_proof" "$before_chars" "$before_newlines"; then
            paste_proof="$own_proof"
          fi
          break
        fi
      done
    fi
    if [[ "$paste_proof" == busy &&
          "${PROMPT_TRANSPORT_UNPROVEN_SUBMIT:-0}" != 1 ]]; then
      prompt_transport_discard "$snapshot"
      echo "❌ paste 后目标转 busy（state=busy），等待窗口内未能重新证明 composer ownership；未发送 Enter。正文可能滞留目标输入框，也可能已被目标当作排队输入消费——请 look 人工确认后再决定是否重投" >&2
      return 1
    fi
  fi
  if [[ "$paste_proof" != marker && "$paste_proof" != folded ]]; then
    # 用户拍板（2026-08-01）：投递链路断掉的危害大于一次未证明的提交。
    # 调用方 opt in（PROMPT_TRANSPORT_UNPROVEN_SUBMIT=1，tpush/talk 默认开）
    # 后，paste 已发出而回读证明拿不到的 unknown/busy 仍发送 Enter。三类
    # 保持 fail closed：choice/fatal 是真实 modal/错误 UI，Enter 会误确认；
    # fold-* 是内容被改动或重复的正面证据，不属于"未知"。
    case "$paste_proof" in
      choice|fatal|fold-*) unproven_submit=0 ;;
      *) unproven_submit="${PROMPT_TRANSPORT_UNPROVEN_SUBMIT:-0}" ;;
    esac
    if [[ "$unproven_submit" == 1 ]]; then
      echo "⚠️ paste 回读未获唯一证明（state=$paste_proof）；按 fail-open 语义仍发送 Enter，请以目标回执为准" >&2
      paste_proof=unproven
    else
      prompt_transport_discard "$snapshot"
      echo "❌ paste 回读未获唯一可靠证明（state=$paste_proof）；未发送 Enter" >&2; return 1
    fi
  fi
  PROMPT_TRANSPORT_PASTE_PROOF="$paste_proof"
  tmux send-keys -t "$exact" Enter || {
    prompt_transport_discard "$snapshot"; echo "❌ prompt submit key 发送失败" >&2; return 1;
  }
  PROMPT_TRANSPORT_SUBMIT_ATTEMPTS=1
  rc=0
  prompt_transport_verify_submission \
    "$target" 24 "$paste_proof" "$before_chars" "$before_newlines" || rc=$?
  if [[ "$rc" -ne 0 && "$PROMPT_TRANSPORT_RESULT" == unconfirmed ]]; then
    # A real Codex/tmux race can leave the exact pasted composer untouched even
    # though send-keys returned success.  Require two stable ownership proofs
    # before one bounded retry; never retry after any UI/state transition.
    if prompt_transport_still_owns_composer "$target" "$paste_proof" "$before_chars" "$before_newlines"; then
      sleep 0.25
      if prompt_transport_still_owns_composer "$target" "$paste_proof" "$before_chars" "$before_newlines"; then
        retry_owned=1
      fi
    fi
    if ((retry_owned == 1)); then
      if tmux send-keys -t "$exact" Enter; then
        PROMPT_TRANSPORT_SUBMIT_ATTEMPTS=2
        rc=0
        prompt_transport_verify_submission \
          "$target" 24 "$paste_proof" "$before_chars" "$before_newlines" || rc=$?
        if [[ "$rc" -ne 0 && "$PROMPT_TRANSPORT_RESULT" == unconfirmed ]] &&
           prompt_transport_still_owns_composer "$target" "$paste_proof" "$before_chars" "$before_newlines"; then
          PROMPT_TRANSPORT_RESULT=stuck-owned
        fi
      else
        PROMPT_TRANSPORT_RESULT=retry-key-failed
        rc=1
      fi
    fi
  fi
  prompt_transport_discard "$snapshot"
  [[ "$rc" -eq 0 ]] || {
    if [[ "$PROMPT_TRANSPORT_RESULT" == stuck-owned ]]; then
      echo "❌ transport-owned 输入仍完整保留在目标 composer；未发送清理键，需要人工确认" >&2
    fi
    echo "❌ prompt 提交未确认（state=$PROMPT_TRANSPORT_RESULT）；fail-closed，不盲补 Enter" >&2
    return 3
  }
  PROMPT_TRANSPORT_BYTES="$before_bytes"
  PROMPT_TRANSPORT_SHA256="$before_sha"
  PROMPT_TRANSPORT_CHARS="$before_chars"
  printf '✅ prompt transport: bytes=%s sha256=%s chars=%s paste=%s submit=%s attempts=%s\n' \
    "$before_bytes" "$before_sha" "$before_chars" "$paste_proof" \
    "$PROMPT_TRANSPORT_RESULT" "$PROMPT_TRANSPORT_SUBMIT_ATTEMPTS"
}
