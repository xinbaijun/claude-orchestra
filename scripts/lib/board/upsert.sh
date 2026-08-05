#!/bin/bash
# board upsert — upsert session_board 单行 备注列 + 状态列
#
# 替代 chore-monitor SOP Step 4 默认行为段（~107 行 inline bash + Edit 姿势 7 步）
#
# 用法：board upsert <session> [field=value]...
#
# 支持字段（key=value 形式）：
#   commit=<hash>@<HH:MM>         — 滚动窗口 commits 列表（最近 3 条）
#   user_age=<N>m|<N>h|<N>d        — 覆盖式
#   scan_freq=<N>s                 — 覆盖式
#   token=<N>k[⚠️|🔴]              — 覆盖式（含阈值标识）
#   rss=<N>mb[🟠|🔴]              — 覆盖式
#   frame=<HH:MM>(已批|push管家)   — 滚动窗口 撞框 列表（最近 2 条）
#   task_q=<task短串>              — 滚动窗口 recent5 任务队列（JSON 数组，最近 5 条，
#                                    head 去重 = task 没变不入队；每项截 20 字 + 去 |[]" 字符）
#   summary=<一句话>               — 覆盖式 总结:"..."（LLM 全程工作历程总结，截 60 字）
#   status=<状态值>                — 状态列；(auto, ...) 由调用方拼好传入
#                                    e.g. status=🟡 (auto, idle 35min)
#                                    特殊值 KEEP = 不动状态列
#
# 行为：
#   1. 读 board.md 活跃段
#   2. 找该 session 行
#   3. 解析备注列 `; 📋 ...` 字段
#   4. 按字段策略合并 / 覆盖
#   5. 状态列双源协调（含 (auto) 标识 → 可覆盖；不含 → 只在异常时覆盖）
#   6. 不变 → skip Edit；有变 → 写回
#
# 输出：
#   UPSERT   <session>   <fields-changed>
#   SKIP     <session>   no-change
#   NOROW    <session>   not-in-active-section
#
# **不 commit**（chore-monitor 永不 commit；piggyback 由下次业务 commit sweep）

# 运行时参数（ORCH_*）——scripts/orchestra-env.sh 单点求值（本文件在 scripts/lib/board/ 下，回溯两级）
# shellcheck source=/dev/null
source "$(dirname "$(readlink -f "$0")")/../../orchestra-env.sh"

set -uo pipefail

BOARD_FILE="${BOARD_FILE:-${ORCH_WORKSPACE}/docs/ai-workflow/session_board.md}"

if [[ $# -lt 1 ]]; then
  echo "用法: board upsert <session> [field=value]..." >&2
  exit 1
fi

SESSION="$1"
shift

# 解析 key=value 参数
declare -A KV
declare -a ORDER
while [[ $# -gt 0 ]]; do
  arg="$1"; shift
  k="${arg%%=*}"
  v="${arg#*=}"
  KV[$k]="$v"
  ORDER+=("$k")
done

if [[ ! -f "$BOARD_FILE" ]]; then
  echo "NOROW	${SESSION}	board-file-missing"
  exit 0
fi

# 找该 session 行号（活跃段范围内）
LINE_INFO=$(awk -v s="$SESSION" '
  /^## 活跃对话/{in_active=1; next}
  /^## 历史活跃/{in_active=0}
  in_active && $0 ~ "^\\| `" s "`" {
    print NR "\t" $0
    exit
  }
' "$BOARD_FILE")

if [[ -z "$LINE_INFO" ]]; then
  echo "NOROW	${SESSION}	not-in-active"
  exit 0
fi

ROW_NR=$(echo "$LINE_INFO" | cut -f1)
LINE=$(echo "$LINE_INFO" | cut -f2-)

# 切列（| 分隔，外两个空）
# | `session` | task | last_active | status | remark |
IFS='|' read -r -a COLS <<< "$LINE"
# COLS[0]="" COLS[1]=" `session` " COLS[2]=" task " COLS[3]=" last_active " COLS[4]=" status " COLS[5]=" remark " COLS[6]=""

OLD_REMARK="${COLS[5]:-}"
OLD_STATUS="${COLS[4]:-}"

# 拆 remark `; 📋 ...` 段
HUMAN_REMARK="$OLD_REMARK"
AUTO_FIELDS=""
if [[ "$OLD_REMARK" =~ (.*)\;\ 📋[[:space:]](.*)$ ]]; then
  HUMAN_REMARK="${BASH_REMATCH[1]}"
  AUTO_FIELDS="${BASH_REMATCH[2]}"
fi

# 解析现有 AUTO_FIELDS 各子段
extract_subfield() {
  local field="$1"
  echo "$AUTO_FIELDS" | grep -oE "${field}[^/]*" | head -1 \
    | sed -E 's|^[[:space:]]+||; s|[[:space:]]+$||'
}

OLD_COMMITS=$(extract_subfield "commits:")
OLD_USER_AGE=$(extract_subfield "user_age")
OLD_SCAN_FREQ=$(extract_subfield "scan_freq=")
OLD_TOKEN=$(extract_subfield "token=")
OLD_RSS=$(extract_subfield "rss=")
OLD_FRAMES=$(extract_subfield "撞框:")
# recent5 / 总结 内容含 `/`（路径、日期），不能走 extract_subfield 的 [^/]*，用专属定界 regex
OLD_RECENT5=$(echo "$AUTO_FIELDS" | grep -oE 'recent5=\[[^]]*\]' | head -1)
OLD_SUMMARY=$(echo "$AUTO_FIELDS" | grep -oE '总结:"[^"]*"' | head -1)

# ── 应用 KV 更新 ──────────────────────────────────────────────
NEW_COMMITS="$OLD_COMMITS"
NEW_USER_AGE="$OLD_USER_AGE"
NEW_SCAN_FREQ="$OLD_SCAN_FREQ"
NEW_TOKEN="$OLD_TOKEN"
NEW_RSS="$OLD_RSS"
NEW_FRAMES="$OLD_FRAMES"
NEW_RECENT5="$OLD_RECENT5"
NEW_SUMMARY="$OLD_SUMMARY"
NEW_STATUS="$OLD_STATUS"

# commits: 滚动 prepend，保留前 3
if [[ -n "${KV[commit]:-}" ]]; then
  new_commit="${KV[commit]}"
  current_list="${OLD_COMMITS#commits: }"
  current_list="${current_list#commits:}"
  # 节流：head 已是该 hash → skip
  if [[ "$current_list" =~ ^${new_commit%@*} ]]; then
    :
  else
    if [[ -z "$current_list" ]]; then
      NEW_COMMITS="commits: $new_commit"
    else
      # prepend + 截前 3
      combined="$new_commit, $current_list"
      truncated=$(echo "$combined" | awk -F', ' '{out=$1; for(i=2;i<=NF && i<=3;i++) out=out", "$i; print out}')
      NEW_COMMITS="commits: $truncated"
    fi
  fi
fi

[[ -n "${KV[user_age]:-}" ]] && NEW_USER_AGE="user_age ${KV[user_age]}"
[[ -n "${KV[scan_freq]:-}" ]] && NEW_SCAN_FREQ="scan_freq=${KV[scan_freq]}"
[[ -n "${KV[token]:-}" ]] && NEW_TOKEN="token=${KV[token]}"
[[ -n "${KV[rss]:-}" ]] && NEW_RSS="rss=${KV[rss]}"

# 撞框：滚动 prepend，保留前 2，dedup head
if [[ -n "${KV[frame]:-}" ]]; then
  new_frame="${KV[frame]}"
  current_list="${OLD_FRAMES#撞框: }"
  current_list="${current_list#撞框:}"
  if [[ -z "$current_list" ]]; then
    NEW_FRAMES="撞框: $new_frame"
  elif [[ "$current_list" == "$new_frame"* ]]; then
    : # head 已是该 frame，skip
  else
    combined="$new_frame / $current_list"
    truncated=$(echo "$combined" | awk -F' / ' '{out=$1; for(i=2;i<=NF && i<=2;i++) out=out" / "$i; print out}')
    NEW_FRAMES="撞框: $truncated"
  fi
fi

# task_q：sanitize（去 |[]" 防表格/JSON/regex 撞）+ 截 20 字 → head 去重 → prepend 滚 5
# ⚠️ sanitize+截断规则必须跟 chore-monitor-drift-check 保持一致（drift 对比依赖严格相等）
if [[ -n "${KV[task_q]:-}" ]]; then
  t=$(echo "${KV[task_q]}" | tr -d '|[]"' | tr '\n' ' ' | sed 's/^ *//;s/ *$//')
  t="${t:0:20}"
  cur_json="${OLD_RECENT5#recent5=}"
  [[ -z "$cur_json" ]] && cur_json='[]'
  head_item=$(echo "$cur_json" | jq -r '.[0] // ""' 2>/dev/null || echo "")
  if [[ -n "$t" && "$t" != "$head_item" ]]; then
    new_json=$(echo "$cur_json" | jq -c --arg t "$t" '[$t] + . | .[0:5]' 2>/dev/null)
    [[ -n "$new_json" ]] && NEW_RECENT5="recent5=$new_json"
  fi
fi

# summary：覆盖式，sanitize + 截 60 字，引号定界（内容含 / 不撞子段分隔符）
if [[ -n "${KV[summary]:-}" ]]; then
  s=$(echo "${KV[summary]}" | tr -d '|"' | tr '\n' ' ' | sed 's/^ *//;s/ *$//')
  s="${s:0:60}"
  [[ -n "$s" ]] && NEW_SUMMARY="总结:\"$s\""
fi

# 状态列：(auto) 标识协议
if [[ -n "${KV[status]:-}" && "${KV[status]}" != "KEEP" ]]; then
  proposed_status="${KV[status]}"
  proposed_trimmed="$(echo "$proposed_status" | sed 's/^ *//;s/ *$//')"
  old_trimmed="$(echo "$OLD_STATUS" | sed 's/^ *//;s/ *$//')"
  if [[ "$old_trimmed" == *"(auto"* ]] || [[ "$proposed_trimmed" == *"🔴 待批"* ]] || [[ "$proposed_trimmed" == *"⚪"* ]]; then
    NEW_STATUS=" $proposed_trimmed "
  fi
fi

# ── 拼回 AUTO_FIELDS ──────────────────────────────────────────
declare -a NEW_PARTS
[[ -n "$NEW_COMMITS" ]]   && NEW_PARTS+=("$NEW_COMMITS")
[[ -n "$NEW_USER_AGE" ]]  && NEW_PARTS+=("$NEW_USER_AGE")
[[ -n "$NEW_SCAN_FREQ" ]] && NEW_PARTS+=("$NEW_SCAN_FREQ")
[[ -n "$NEW_TOKEN" ]]     && NEW_PARTS+=("$NEW_TOKEN")
[[ -n "$NEW_RSS" ]]       && NEW_PARTS+=("$NEW_RSS")
[[ -n "$NEW_FRAMES" ]]    && NEW_PARTS+=("$NEW_FRAMES")
# recent5 / 总结 放末尾：内容含 / ，放前面会污染 extract_subfield 对后续字段的 [^/]* 抓取
[[ -n "$NEW_RECENT5" ]]   && NEW_PARTS+=("$NEW_RECENT5")
[[ -n "$NEW_SUMMARY" ]]   && NEW_PARTS+=("$NEW_SUMMARY")

NEW_AUTO=""
if [[ ${#NEW_PARTS[@]} -gt 0 ]]; then
  NEW_AUTO=$(IFS=$'\n'; echo "${NEW_PARTS[*]}" | paste -sd '/' - | sed 's| / | / |g; s|/|  / |g; s| *| |g' )
  # 简化：直接用 / 拼
  NEW_AUTO=$(printf '%s / ' "${NEW_PARTS[@]}")
  NEW_AUTO="${NEW_AUTO% / }"
fi

# 拼回新 remark
HUMAN_TRIM=$(echo "$HUMAN_REMARK" | sed 's/[[:space:]]*$//')
if [[ -n "$NEW_AUTO" ]]; then
  if [[ -n "$HUMAN_TRIM" ]]; then
    NEW_REMARK="${HUMAN_TRIM}; 📋 ${NEW_AUTO} "
  else
    NEW_REMARK=" 📋 ${NEW_AUTO} "
  fi
else
  NEW_REMARK="$HUMAN_REMARK"
fi

# ── 比对 + Edit ────────────────────────────────────────────────
if [[ "$NEW_REMARK" == "$OLD_REMARK" ]] && [[ "$NEW_STATUS" == "$OLD_STATUS" ]]; then
  echo "SKIP	${SESSION}	no-change"
  exit 0
fi

# 重建行
NEW_LINE="|${COLS[1]}|${COLS[2]}|${COLS[3]}|${NEW_STATUS}|${NEW_REMARK}|"

# 用 awk 替换该行（sed 处理特殊字符容易翻车，用 awk 按行号）
TMP=$(mktemp)
awk -v ln="$ROW_NR" -v newline="$NEW_LINE" 'NR == ln {print newline; next} {print}' "$BOARD_FILE" > "$TMP"
mv "$TMP" "$BOARD_FILE"

CHANGED_FIELDS=$(IFS=','; echo "${ORDER[*]}")
echo "UPSERT	${SESSION}	${CHANGED_FIELDS}"
