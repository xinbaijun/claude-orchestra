#!/bin/bash
# lib/board/lib.sh — board 家族函数层（原 butler-helpers.sh + board-name.sh + board-route.sh 三库合一）
#
# 顶层唯一入口是 `board <子命令>`；本文件只被它与 upsert/sweep/drift-fix source，
# 不再单独装 launcher。写入一律经 _board_safe_write 四道闸，不用裸 `awk > tmp && mv`。
#
# 替代「派 chore-runner 写 .prompts/*.md → tpush 触发 → chore-runner cc 解读 → Edit 落地 → commit」
# 这条 4-5 跳的链路里 4 类**纯机械**活，把它们压成管家 Bash tool 一行调用：
#
#   butler_commit                                    把 butler_decisions.md dirty 状态 commit 掉
#   board_register <session> <task> [jsonl-prefix]   activeboard 顶部追加新一行 + commit
#   board_refresh_timestamp <session>                刷该 session 的「最后活跃」时间戳 + commit
#   board_move_to_history <session> <summary>        从活跃段删 + 追加历史段顶部 + commit
#
# 智能活（capture-pane 解读 / 撞框路由 / SOP refactor / 元模式识别）**不**在范围内，
# 继续由 chore-runner / chore-monitor 当 cc 干。
#
# 每个函数都有：
#   - race 防护（grep board 看有无重复 / dirty 状态检查）
#   - board 写入一律 Edit-only（工作流元数据不单独 commit，等业务 commit sweep 携带）；
#     只有 butler_commit 是显式 commit 动词
#   - 错误返回非 0，stderr 输出可读理由
#
# 设计约定：
#   - 时间戳一律 `date '+%Y-%m-%d %H:%M'` 取真时间，禁脑补
#   - board 写入用 awk + tmp + mv 原子，避免 race 半写入
#   - summary 含 backticks / 中文 / 引号 → awk -v 传字符串，不走 shell 二次解析
#
# 入口脚本（/usr/local/bin/butler_commit 等）通过 source 本文件 + 调函数实现。

# 运行时参数（ORCH_WORKSPACE / ORCH_GIT_WRAPPER 等）——同目录 env 单点求值
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/../../orchestra-env.sh"

# 状态层路径统一绝对路径（不再隐含「cwd 在仓根」假设）
BOARD="$ORCH_WORKSPACE/docs/ai-workflow/session_board.md"
BUTLER="$ORCH_WORKSPACE/docs/ai-workflow/butler_decisions.md"

# 依赖：board_basename（基名 normalize）+ board_route（H2 收工历史分层）——同目录兄弟库
# shellcheck source=/dev/null
# （board-name.sh 内容已并入本文件，无需再 source）
: || \
  board_basename() { printf '%s' "${1:-}" | sed -E 's/-watched$//; s/-L[0-9]+-F[0-9]+$//'; }
# shellcheck source=/dev/null
# （board-route.sh 内容已并入本文件，无需再 source）
: || \
  board_route() { echo "$BOARD"; }

# ========== 1. butler_commit ==========
# 把 butler_decisions.md dirty 改动单文件 commit；clean 时跳过。
# 用法：butler_commit
# ── 安全写闸口（回流自源项目：裸 `awk > tmp && mv` 在网络文件系统上会静默留下
#    半写入或 0 字节的板）──────────────────────────────────────────────────
#
# 四道闸，任一不过就**保持原板不变**并返回非 0：
#   1. awk 退出码非 0
#   2. tmp 是 0 字节（awk 静默 exit 0 但输出空 —— 网络 FS 读 EIO 的典型表现）
#   3. 行数突缩超过阈值（race / partial read 嫌疑；单行操作默认容差 5）
#   4. cp + sync + 大小核对再 mv（跨网络挂载 mv 不原子；O_TRUNC 后写失败会留 0 字节）
#
# 用法：awk ... > "$tmp"; _board_safe_write "$tmp" "<调用方>" "$?" "<目标文件>" || return 1
_board_safe_write() {
  local tmp="$1"
  local fn="${2:-board_*}"
  local awk_rc="${3:-0}"
  local target="${4:-$BOARD}"
  local max_shrink="${5:-5}"   # 批量迁移（一次删几百行）传大值 opt-out

  if [ "$awk_rc" -ne 0 ]; then
    echo "❌ $fn: awk 失败 (rc=$awk_rc)，板不变" >&2
    rm -f "$tmp"; return 1
  fi
  if [ ! -s "$tmp" ]; then
    echo "❌ $fn: tmp 0 字节（awk 输出空），板不变" >&2
    rm -f "$tmp"; return 1
  fi

  local old_lines new_lines delta
  old_lines=$(wc -l < "$target" 2>/dev/null || echo 0)
  new_lines=$(wc -l < "$tmp" 2>/dev/null || echo 0)
  delta=$((old_lines - new_lines))
  if [ "$delta" -gt "$max_shrink" ]; then
    echo "❌ $fn: tmp 行数突缩 $old_lines → ${new_lines}（差 $delta > ${max_shrink}），race 嫌疑，板不变" >&2
    rm -f "$tmp"; return 1
  fi

  local new_dst expected_size actual_size
  new_dst="${target}.new.$$"
  if ! cp "$tmp" "$new_dst" 2>/dev/null; then
    echo "❌ $fn: cp tmp → ${new_dst##*/} 失败（写盘异常）" >&2
    rm -f "$new_dst" "$tmp"; return 1
  fi
  sync 2>/dev/null || true
  expected_size=$(wc -c < "$tmp" 2>/dev/null || echo 0)
  actual_size=$(wc -c < "$new_dst" 2>/dev/null || echo 0)
  if [ "$actual_size" != "$expected_size" ] || [ "$actual_size" = "0" ]; then
    echo "❌ $fn: cp 后大小不符 $expected_size → ${actual_size}，板不变" >&2
    rm -f "$new_dst" "$tmp"; return 1
  fi
  if ! mv "$new_dst" "$target" 2>/dev/null; then
    echo "❌ $fn: mv ${new_dst##*/} → ${target##*/} 失败" >&2
    rm -f "$new_dst" "$tmp"; return 1
  fi
  rm -f "$tmp"
  return 0
}

# 项目板不存在时按 H2 分层约定自动建（只收「收工历史」，活跃态永远在根板）
_ensure_project_board() {
  local f="$1"
  [ -f "$f" ] && return 0
  local dir proj
  dir=$(dirname "$f")
  mkdir -p "$dir" 2>/dev/null || { echo "❌ 建项目板目录失败: $dir" >&2; return 1; }
  proj=$(basename "$(dirname "$dir")")
  cat > "$f" <<PROJBOARD
# $proj Session Board（项目历史 · H2 分层）

> 本项目 PB 子 worker 的**收工历史**从根板路由到此，避免根板历史被单个项目灌满。
> **活跃态仍在根板** \`docs/ai-workflow/session_board.md\` —— 本文件只收收工历史。
> 监督层（daemon 撞框 / scan）不受影响。

## 历史活跃
PROJBOARD
  echo "ℹ️  自动建项目板: ${f#$ORCH_ROOT/}" >&2
  return 0
}

butler_commit() {
  local now
  now=$(date '+%H:%M')
  if ! "$ORCH_GIT_WRAPPER" -C "$ORCH_WORKSPACE" status --porcelain "$BUTLER" 2>/dev/null | grep -qE '^.M|^M '; then
    echo "ℹ️  butler_decisions.md clean，跳过 commit"
    return 0
  fi
  # 自写 wrapper 常提供 add-commit 原子动词（锁罩着 stage+commit）；裸 git 没有，降级两步走。
  if "$ORCH_GIT_WRAPPER" -C "$ORCH_WORKSPACE" add-commit --help >/dev/null 2>&1; then
    "$ORCH_GIT_WRAPPER" -C "$ORCH_WORKSPACE" add-commit "$BUTLER" -m "chore(butler): batch commit 决策（${now}）"
  else
    "$ORCH_GIT_WRAPPER" -C "$ORCH_WORKSPACE" add "$BUTLER" &&
    "$ORCH_GIT_WRAPPER" -C "$ORCH_WORKSPACE" commit -q -m "chore(butler): batch commit 决策（${now}）"
  fi
}

# ========== 2. board_register ==========
# 在活跃对话段顶部追加新一行 + commit。
# 用法：board_register <session> <task> [jsonl-prefix]（jsonl 缺省自动 myjsonl）
board_register() {
  local session="$1"
  local task="$2"
  local jsonl="${3:-待补}"
  if [ -z "$session" ] || [ -z "$task" ]; then
    echo "❌ 用法: board_register <session> <task> [jsonl-prefix]" >&2
    return 1
  fi
  session=$(board_basename "$session")   # normalize 到基名（board 逻辑主键，避免后缀漂移变体行）
  # jsonl 缺省时自动取 myjsonl —— worker 自注册的固定咒语 `$(myjsonl | cut -c1-8)` 省掉。
  # 保守闸：仅当前 tmux session 基名 == 注册目标基名才自动取（防 butler 上下文裸调时
  # 错拿 butler 自己的 jsonl）；myjsonl 不可用/失败保持"待补"（优雅降级，行为同旧）。
  if [ "$jsonl" = "待补" ] && [ -n "${TMUX:-}" ] && command -v myjsonl >/dev/null 2>&1; then
    local _cur
    _cur=$(board_basename "$(tmux display-message -p '#{session_name}' 2>/dev/null)")
    if [ "$_cur" = "$session" ]; then
      local _mj
      _mj=$(myjsonl 2>/dev/null | head -1)
      [ -n "$_mj" ] && jsonl="${_mj:0:8}"
    fi
  fi
  local now hhmm row
  now=$(date '+%Y-%m-%d %H:%M')
  hhmm="${now##* }"
  row="| \`$session\` | $task | $now | 🟢 active | 管家派单 ${hhmm}；jsonl=$jsonl |"

  # race 防护：活跃段已有同 session → 跳过（worker 自注册过了 / 或老行没清）
  # 注：保留 grep -F session 名（而非 exact match），活跃段每次 register row 含 `now` 时间戳，
  # exact match 永远不重复 → race 防护失效。session 名匹配是正确语义。
  # 如果活跃段有"老行没清"（worker 没 /done + tmux 已 kill），调用方应先跑：
  #   board_move_to_history <session> "<old summary>"  把老行搬历史段
  # 然后再 board_register 注册新行。或者直接 board_refresh_timestamp 复用老行。
  local existing
  existing=$(awk '/^## 活跃对话/,/^## 历史活跃/' "$BOARD" 2>/dev/null | grep -m1 -F "\`$session\`" || true)
  if [ -n "$existing" ]; then
    echo "ℹ️  $session 已在活跃段，跳过 register（worker 自注册过了 / 或老行没清）"
    echo "   命中行：$existing"
    echo "   如果要复用老行 → board_refresh_timestamp $session"
    echo "   如果要替换老行 → 先 board_move_to_history $session \"<old summary>\" 再 board_register"
    return 0
  fi

  # 找「## 活跃对话」段下方表格表头分隔行（|---|...|）之后插入新行
  local tmp
  tmp=$(mktemp)
  awk -v row="$row" '
    /^## 活跃对话/ { in_active = 1 }
    /^## 历史活跃/ { in_active = 0 }
    { print }
    in_active && !inserted && /^\|---/ {
      print row
      inserted = 1
    }
  ' "$BOARD" > "$tmp"; _board_safe_write "$tmp" "board_register" "$?" "$BOARD" || return 1

  # Edit-only：board 是工作流元数据，不单独 commit，等下次业务 commit 由
  # 元数据 sweep 自动携带（附 Workflow-Sweep trailer）。
  echo "ℹ️  board 已更新（Edit-only，等下次业务 commit piggyback）"
}

# ========== 3. board_refresh_timestamp ==========
# 把 session 那一行的第 3 列（最后活跃）刷成当前时间 + commit。
# 用法：board_refresh_timestamp <session>
board_refresh_timestamp() {
  local session="$1"
  if [ -z "$session" ]; then
    echo "❌ 用法: board_refresh_timestamp <session>" >&2
    return 1
  fi
  session=$(board_basename "$session")   # normalize 到基名（board 逻辑主键）
  local now
  now=$(date '+%Y-%m-%d %H:%M')

  # race 防护：活跃段无此 session → 错误
  local existing
  existing=$(awk '/^## 活跃对话/,/^## 历史活跃/' "$BOARD" 2>/dev/null | grep -m1 -F "\`$session\`" || true)
  if [ -z "$existing" ]; then
    echo "❌ $session 不在活跃对话段，无法刷时间戳（先用 board_register 注册）" >&2
    return 1
  fi

  # awk 分割 "| " 找该 session 那行 + 替换第 3 字段（基于 1-index FS）
  local tmp
  tmp=$(mktemp)
  awk -v session="$session" -v now="$now" '
    BEGIN { FS = " \\| "; OFS = " | " }
    $0 ~ "^\\| `" session "` \\|" {
      # 字段：1=| `name`  2=task  3=time  4=status  5=remark|
      $3 = now
      print
      next
    }
    { print }
  ' "$BOARD" > "$tmp"; _board_safe_write "$tmp" "board_refresh_timestamp" "$?" "$BOARD" || return 1

  # Edit-only，同 board_register
}

# ========== 4. board_move_to_history ==========
# 从活跃段删 <session> 那行 + 追加 summary 到「历史活跃」段顶部 + commit。
# 用法：board_move_to_history <session> <summary>
board_move_to_history() {
  local session="$1"
  local summary="$2"
  if [ -z "$session" ] || [ -z "$summary" ]; then
    echo "❌ 用法: board_move_to_history <session> <summary line>" >&2
    return 1
  fi

  # H2 分层：活跃段始终在根板（$BOARD）删行；收工历史按 board_route 路由到目标板
  # （projects.conf 默认空 → board_route 恒返根板 = 零行为变化）。
  local hist; hist=$(board_route "$session" 2>/dev/null || echo "$BOARD")
  [[ -z "$hist" ]] && hist="$BOARD"

  # race 防护 v2：用完整 summary line 做 exact match，避免跨日同 session 误判
  # 旧版 `grep -F "$session"` 只看 session 名，跨日多次完工撞历史段老条目就跳过 → 新条目永远插不进
  # 修：grep -F -x exact-line 匹配，只防御"同一行 summary 重复调用"的真正 race（worker 自搬 + 管家又调）
  local exact_match
  exact_match=$(awk '/^## 历史活跃/,0' "$hist" 2>/dev/null | grep -F -x -- "$summary" || true)
  if [ -n "$exact_match" ]; then
    echo "ℹ️  完全相同的 summary 行已在「历史活跃」段（重复调用），跳过"
    echo "   命中行：$exact_match"
    return 0
  fi

  # H2 分层：① 删活跃行始终在根板 $BOARD；② 追加历史到路由板 $hist。
  # 默认 hist == BOARD（projects.conf 空）→ 顺序两 pass 落同一文件，等价旧单 pass 行为。
  # 注意：summary 含 backticks 等特殊字符，用 -v 传字符串而非 shell substitution。
  local tmp
  # ① 删根板活跃段中 | `<session>` | 行
  tmp=$(mktemp)
  awk -v session="$session" '
    $0 ~ "^\\| `" session "` \\|" { next }
    { print }
  ' "$BOARD" > "$tmp"; _board_safe_write "$tmp" "board_move_to_history(del-active)" "$?" "$BOARD" || return 1

  # ② 追加 summary 到路由板 ## 历史活跃 段顶部紧贴首个 `- ` 条目前
  tmp=$(mktemp)
  awk -v summary="$summary" '
    /^## 历史活跃/ && !done_insert {
      print
      done_insert = 1
      print_summary = 1
      next
    }
    done_insert && print_summary && /^- / {
      print summary
      print_summary = 0
      print
      next
    }
    { print }
    END {
      # 兜底：如果历史段全空（没 - 条目），summary 还没打印 → 末尾追加
      if (print_summary) {
        print summary
      }
    }
  ' "$hist" > "$tmp"; _board_safe_write "$tmp" "board_move_to_history(hist-insert)" "$?" "$hist" || return 1

  # Edit-only：根板与（H2 路由时的）项目板都不在这里 commit，等业务 commit sweep 携带
  echo "ℹ️  $session 已搬历史（Edit-only，等下次业务 commit piggyback）"
}

# ========== 5. board_set_summary ==========
# worker 刷新自己在 board 上 auto 栏「总结:"..."」字段（board-field-autofill）。
# 替代 daemon 每 tick LLM 提炼：总结字段改由 worker 在初始化（目标）/ 收工（成果）自填。
# 复用 board upsert summary=（sanitize 截 60 字 + auto 栏 merge 保其它字段）。
# 用法：board_set_summary <session> "<一句话总结>"
board_set_summary() {
  local session="$1"
  local summary="$2"
  if [ -z "$session" ] || [ -z "$summary" ]; then
    echo "❌ 用法: board_set_summary <session> \"<一句话总结>\"" >&2
    return 1
  fi
  session=$(board_basename "$session")   # normalize 到基名（board 逻辑主键）
  if ! command -v board >/dev/null 2>&1; then
    echo "❌ board_set_summary: board upsert 不可用" >&2
    return 1
  fi
  # board upsert 自带 NOROW 兜底（不在活跃段 → 打印 NOROW exit 0，不报错）
  board upsert "$session" summary="$summary"
}

# ── 以下并入自原 scripts/board-name.sh（board 稳定逻辑主键）───────────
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
#   source "$ORCH_ROOT/scripts/lib/board/lib.sh"   # 同目录兄弟库亦可 dirname ${BASH_SOURCE[0]} 姿势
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
source "$(dirname "${BASH_SOURCE[0]}")/../../orchestra-env.sh"

# pipeline 形式复用的同一 regex（sed -E 语法）；函数与管道共用此唯一定义
BOARD_BASENAME_SED='s/-watched$//; s/-L[0-9]+-F[0-9]+$//'

# board_basename <name> → stdout 基名
board_basename() {
  printf '%s' "${1:-}" | sed -E "$BOARD_BASENAME_SED"
}

# ── 以下并入自原 scripts/board-route.sh（项目历史路由）─────────────────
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
#   source "$ORCH_ROOT/scripts/lib/board/lib.sh"   # 同目录兄弟库亦可 dirname ${BASH_SOURCE[0]} 姿势
#   hist=$(board_route "$session")   # → 目标历史板绝对路径

# 防重复 source
[[ -n "${_BOARD_ROUTE_LIB_LOADED:-}" ]] && return 0 2>/dev/null
_BOARD_ROUTE_LIB_LOADED=1

# 运行时参数（ORCH_WORKSPACE 等）单点求值
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/../../orchestra-env.sh"

# 依赖 board_basename（剥 -L<n>-F<n> / -watched 后缀）——同目录兄弟库
# shellcheck source=/dev/null
# （board-name.sh 内容已并入本文件，无需再 source）
: || \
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
