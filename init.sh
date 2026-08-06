#!/bin/bash
# init.sh — claude-orchestra 一次性配置（runtime 参数化版，2026-07）
#
# 干四件事：
#   1. 交互问参数 → 生成仓根 orchestra.local.conf（scripts/ 运行时经 scripts/orchestra-env.sh 读取，
#      不再 sed scripts/ —— 脚本文本永远不改，升级 = git pull 即可）
#   2. sed 实例化「文档层」（*.md.template / sop/*.md / .claude/commands/*.md / docs/**/*.md /
#      README.md / scripts/.prompts-templates/*.md / .orchestra/*.conf 注释）——这些是给
#      Claude / 人读的文本，占位符替换成具体值可读性最好
#   3. 装 launcher（scripts/install.sh）
#   4. 生成最小 .claude/settings.local.json
#
# 用法：
#   bash init.sh          交互问一遍（每问都有默认值，一路回车即可）
#   bash init.sh -y       零提问，全默认直接装（推荐）
#
# ⚠️ 别在这儿纠结参数。这些值全都能事后改：
#   - 部署参数：编辑仓根 orchestra.local.conf，脚本运行时生效，不用重跑本脚本
#   - 项目事实：编辑 PROJECT.md
#   而且你多半是让 AI 在用这套东西——把项目情况告诉它，它自己会调。
#   先 `-y` 装上跑起来，比在这儿逐项想清楚划算得多。
#
# 可重入：
#   - 参数层：重跑会把已有 orchestra.local.conf 的值当默认答案重新问一遍，写前备份 .bak
#   - 文档层：sed 首跑替换后占位符消失，重跑自然 no-op
#   - 改参数不必重跑本脚本：直接编辑仓根 orchestra.local.conf 即可（scripts/ 运行时生效）
# 不会动 .git。

set -euo pipefail

# ANSI
B='\033[1m' GREEN='\033[32m' YELLOW='\033[33m' BLUE='\033[34m' R='\033[0m'

# -y / --yes / --defaults：零提问，全部取默认值
ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
    -y|--yes|--defaults) ASSUME_YES=1 ;;
    -h|--help)
      sed -n '/^# 用法：/,/^# 可重入：/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
      exit 0 ;;
    *) echo "未知参数: $arg（可用：-y / --help）" >&2; exit 1 ;;
  esac
done

echo -e "${B}${BLUE}=== claude-orchestra — init ===${R}"
if [[ "$ASSUME_YES" = "1" ]]; then
  echo -e "${YELLOW}零提问模式：全部取默认值。${R}"
  echo "参数事后随时改：部署参数改 orchestra.local.conf（运行时生效），项目事实改 PROJECT.md。"
else
  echo "每问都有默认值，直接回车即可；想跳过全部提问用 ${B}bash init.sh -y${R}。"
  echo "这些值事后都能改，不用在这儿纠结——你的 AI 拿到项目情况后自己会调。"
fi
echo ""

# sed 原地编辑的可移植写法：GNU sed 是 `-i`，BSD/macOS sed 要求 `-i ''`（空后缀）。
# 写死任一种都会在另一个平台上炸——BSD 上 `sed -i -e ...` 会把 `-e` 当成备份后缀，
# 然后报 `sed: -e: No such file or directory`，而且是在跑了一半之后才炸。
if sed --version >/dev/null 2>&1; then
  SED_INPLACE=(-i)          # GNU
else
  SED_INPLACE=(-i '')       # BSD / macOS
fi

# 自定位仓根 + 读入参数现值（orchestra-env.sh 会吃已有 orchestra.local.conf，
# 所以重跑 init 时旧配置自动成为各问题的默认答案 —— 可重入的关键）
INIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$INIT_DIR/scripts/orchestra-env.sh"

# 1. 交互式收集配置
ask() {
  local var="$1" prompt="$2" default="$3" val
  if [[ "$ASSUME_YES" = "1" ]]; then
    echo "$default"
    return
  fi
  read -p "$(echo -e "${B}$prompt${R} [${YELLOW}$default${R}]: ")" val
  echo "${val:-$default}"
}

PROJECT_NAME=$(ask PROJECT_NAME "项目名（kebab-case）" "$ORCH_PROJECT_NAME")

# 工作区根（原 PROJECT_ROOT，语义 = 被管项目工作区：docs/ai-workflow 状态层 / .prompts /
# worker cwd 在哪）。单仓形态 = 本仓根（默认，零配置）；把工具链装成独立「编队仓」管
# 别的项目仓时才填别的路径（两根分离，见 scripts/orchestra-env.sh 头注释）。
WORKSPACE=$(ask ORCH_WORKSPACE "工作区根绝对路径（单仓形态 = 本仓根）" "$ORCH_WORKSPACE")
WORKSPACE="${WORKSPACE%/}"

BUTLER_SESSION=$(ask BUTLER_SESSION "管家 tmux session 名" "$ORCH_BUTLER_SESSION")
CLI_CMD=$(ask CLI_CMD "Claude Code CLI 命令名" "$ORCH_CLI_CMD")
GIT_WRAPPER=$(ask GIT_WRAPPER "git 命令名（可填 wrapper）" "$ORCH_GIT_WRAPPER")

# git author —— 静默从 git config 派生（不额外加 init 交互）。仅文档层 sed 用：给
# 「自由定制」段那种自写 git wrapper（强制 commit author）的 pattern 备用，模板自身
# 不回流凭据缠绕的 wrapper，文档里 ${GIT_AUTHOR_NAME}/${GIT_AUTHOR_EMAIL} 占位符
# 替换成你的 git config 值，自写 wrapper 时直接照抄。
GIT_AUTHOR_NAME=$(git config user.name 2>/dev/null || echo "Your Name")
GIT_AUTHOR_EMAIL=$(git config user.email 2>/dev/null || echo "you@example.com")

# 共享 tmux server 卫生：所有本项目 session 加统一前缀，peek / sentinel 按 ^<prefix> 过滤
# 只管自己的 session（root 账户上可能跑着别人的 tmux）。默认 <project>-。
# 重跑时：conf 里是定制值就沿用，否则跟随本次输入的 PROJECT_NAME 重新派生。
if [[ "$ORCH_SESSION_PREFIX" != "${ORCH_PROJECT_NAME}-" ]]; then
  _prefix_default="$ORCH_SESSION_PREFIX"
else
  _prefix_default="${PROJECT_NAME}-"
fi
SESSION_PREFIX=$(ask SESSION_PREFIX "本项目 session 名前缀（peek/sentinel 按此过滤）" "$_prefix_default")

# 服务容器 session：butler + chore-runner + chore-monitor 作为它的 window 常驻。
# 单 session 部署可填成跟管家 session 同名。默认 <prefix>services。
if [[ "$ORCH_SERVICE_SESSION" != "${ORCH_SESSION_PREFIX}services" ]]; then
  _service_default="$ORCH_SERVICE_SESSION"
else
  _service_default="${SESSION_PREFIX}services"
fi
SERVICE_SESSION=$(ask SERVICE_SESSION "服务容器 tmux session 名（含 service worker windows）" "$_service_default")

# 项目子目录前缀（git root 下若代码在子目录，如 Flutter app 在 app/）。
# 扁平 repo 留空即可（work_log 等按可选 env ORCH_PROJECT_SUBDIR 消费）。
PROJECT_SUBDIR=$(ask PROJECT_SUBDIR "代码子目录前缀（扁平 repo 留空）" "${ORCH_PROJECT_SUBDIR:-}")

# 时区：状态/board/decisions 的时间戳必须现场取真时间，且取时姿势要能自检。
# 用 POSIX 固定偏移写法（不查 zoneinfo，宿主与缺 tzdata 的容器里恒定输出同一偏移）：
#   TZ=LOC-8 → +0800（符号与偏移相反，这是 POSIX 规定）
#   TZ=LOC+5 → -0500
# 地区名写法（TZ=Asia/Shanghai）在缺对应 zoneinfo 的镜像里会**静默回退 UTC**，
# 不报错、只给错时间，因此不作为 canonical。默认值从本机当前偏移反推。
_sys_offset=$(date '+%z')                       # 如 +0800 / -0500
_off_h=$((10#${_sys_offset:1:2}))               # 小时数（去前导零）
_off_m=$((10#${_sys_offset:3:2}))               # 分钟数
if [[ "${_sys_offset:0:1}" == "+" ]]; then _posix_sign="-"; else _posix_sign="+"; fi
if [[ "$_off_m" -eq 0 ]]; then
  _tz_default="LOC${_posix_sign}${_off_h}"
else
  _tz_default="LOC${_posix_sign}${_off_h}:$(printf '%02d' "$_off_m")"
fi
TZ_SPEC=$(ask TZ_SPEC "取时用的 POSIX 时区串（符号与偏移相反）" "$_tz_default")
TZ_OFFSET=$(TZ="$TZ_SPEC" date '+%z')
echo -e "  ${YELLOW}↳ 自检：TZ=$TZ_SPEC date '+%z' → $TZ_OFFSET$([ "$TZ_OFFSET" = "$_sys_offset" ] && echo "  ✅ 与本机一致" || echo "  ⚠️ 与本机 $_sys_offset 不一致，确认这是你要的")${R}"

# 协调语言：管家/PB/AGENT 新生成的协调文本（派单 brief、纠偏、handoff、验收说明）
# 统一用哪种语言。命令/路径/代码标识等 literal token 不受此约束。
COORD_LANG=$(ask COORD_LANG "团队协调文本统一语言（如 中文 / English）" "${ORCH_COORD_LANG:-中文}")

# JSONL_DIR：runtime 已由 orchestra-env.sh 从 ORCH_WORKSPACE 派生（cc 键编码规则：
# cwd 非字母数字字符全部替换为 -），init 不再问、不再往 conf 写；下面这个值只喂给
# 文档层 sed（文档里引用 ${JSONL_DIR} 的示例命令要可直接复制粘贴）。
# 特殊布局要覆盖的话，手工在 orchestra.local.conf 写 ORCH_JSONL_DIR=... 即可。
JSONL_DIR="$HOME/.claude/projects/${WORKSPACE//[^a-zA-Z0-9]/-}"

# orchapi opt-in（仅做 REST API 项目时才用）
echo ""
if [[ -n "$ORCH_API_HOST" ]]; then _orchapi_default="y"; else _orchapi_default="n"; fi
if [[ "$ASSUME_YES" = "1" ]]; then
  enable_orchapi="$_orchapi_default"
else
  read -p "$(echo -e "${B}是否启用 orchapi REST API curl wrapper？${R} [${YELLOW}$_orchapi_default${R}]: ")" enable_orchapi
fi
enable_orchapi="${enable_orchapi:-$_orchapi_default}"
if [[ "$enable_orchapi" =~ ^[Yy]$ ]]; then
  INSTALL_ORCHAPI=1
  API_HOST=$(ask API_HOST "API host（如 https://api.example.com）" "${ORCH_API_HOST:-https://api.example.com}")
  API_PREFIX=$(ask API_PREFIX "API 版本前缀（示例 path 用，如 /v3）" "$ORCH_API_PREFIX")
  TEST_ACCOUNT=$(ask TEST_ACCOUNT "默认测试账号短名（token 文件 scripts/.tokens/<acct>.txt）" "${ORCH_TEST_ACCOUNT:-test_user}")
else
  INSTALL_ORCHAPI=0
  # 不启用时这三个值只喂文档层 sed（示例可读），不写 conf
  API_HOST="https://api.example.com"
  API_PREFIX="/v3"
  TEST_ACCOUNT="test_user"
fi

echo ""
echo -e "${B}${GREEN}配置确认：${R}"
cat <<EOF
  PROJECT_NAME     = $PROJECT_NAME
  ORCH_WORKSPACE   = $WORKSPACE$([ "$WORKSPACE" = "$INIT_DIR" ] && echo "  (= 仓根，单仓形态)")
  BUTLER_SESSION   = $BUTLER_SESSION
  SESSION_PREFIX   = $SESSION_PREFIX
  SERVICE_SESSION  = $SERVICE_SESSION
  PROJECT_SUBDIR   = ${PROJECT_SUBDIR:-(空)}
  CLI_CMD          = $CLI_CMD
  GIT_WRAPPER      = $GIT_WRAPPER
  GIT_AUTHOR_NAME  = $GIT_AUTHOR_NAME
  GIT_AUTHOR_EMAIL = $GIT_AUTHOR_EMAIL
  JSONL_DIR        = $JSONL_DIR  (runtime 由 orchestra-env.sh 派生，仅文档示例用)
  TZ_SPEC          = $TZ_SPEC  →  $TZ_OFFSET
  COORD_LANG       = $COORD_LANG
  INSTALL_ORCHAPI   = $INSTALL_ORCHAPI
  API_HOST         = $API_HOST
  API_PREFIX       = $API_PREFIX
  TEST_ACCOUNT     = $TEST_ACCOUNT
EOF
if [[ "$ASSUME_YES" = "1" ]]; then
  confirm=Y
else
  read -p "继续？[Y/n]: " confirm
fi
[[ "${confirm:-Y}" =~ ^[Yy]$ ]] || { echo "已取消"; exit 0; }

# 2. 生成 orchestra.local.conf（scripts/ 的唯一参数来源；只写与默认值不同的行）
echo ""
echo -e "${B}${BLUE}[1/4] 生成 orchestra.local.conf...${R}"

CONF="$INIT_DIR/orchestra.local.conf"
if [[ -f "$CONF" ]]; then
  cp "$CONF" "$CONF.bak"
  echo -e "  ${YELLOW}✓ 已有 $CONF → 备份为 orchestra.local.conf.bak${R}"
fi

conf_lines=""
add_conf() { conf_lines+="$1"$'\n'; }

if [[ "$PROJECT_NAME" != "my-project" ]];            then add_conf "ORCH_PROJECT_NAME=\"$PROJECT_NAME\""; fi
if [[ "$WORKSPACE" != "$INIT_DIR" ]];                then add_conf "ORCH_WORKSPACE=\"$WORKSPACE\""; fi
if [[ "$BUTLER_SESSION" != "manager" ]];             then add_conf "ORCH_BUTLER_SESSION=\"$BUTLER_SESSION\""; fi
if [[ "$SESSION_PREFIX" != "${PROJECT_NAME}-" ]];    then add_conf "ORCH_SESSION_PREFIX=\"$SESSION_PREFIX\""; fi
if [[ "$SERVICE_SESSION" != "${SESSION_PREFIX}services" ]]; then add_conf "ORCH_SERVICE_SESSION=\"$SERVICE_SESSION\""; fi
if [[ "$CLI_CMD" != "claude" ]];                     then add_conf "ORCH_CLI_CMD=\"$CLI_CMD\""; fi
if [[ "$GIT_WRAPPER" != "git" ]];                    then add_conf "ORCH_GIT_WRAPPER=\"$GIT_WRAPPER\""; fi
if [[ -n "$PROJECT_SUBDIR" ]];                       then add_conf "ORCH_PROJECT_SUBDIR=\"$PROJECT_SUBDIR\""; fi
add_conf "ORCH_TZ_SPEC=\"$TZ_SPEC\""
add_conf "ORCH_TZ_OFFSET=\"$TZ_OFFSET\""
if [[ "$COORD_LANG" != "中文" ]];                    then add_conf "ORCH_COORD_LANG=\"$COORD_LANG\""; fi
if [[ "$INSTALL_ORCHAPI" = "1" ]]; then
  add_conf "ORCH_API_HOST=\"$API_HOST\""
  if [[ "$API_PREFIX" != "/v3" ]]; then add_conf "ORCH_API_PREFIX=\"$API_PREFIX\""; fi
  add_conf "ORCH_TEST_ACCOUNT=\"$TEST_ACCOUNT\""
fi

{
  echo "# orchestra.local.conf — 本机部署参数 override（init.sh 生成，可手工编辑）"
  echo "#"
  echo "# 本文件不入 git：每台机器 / 每个实例的差异只写这里，脚本文本永远不改，"
  echo "# 升级 = git pull 即可。改完立即生效（scripts/ 每次运行经 orchestra-env.sh 读取），"
  echo "# 不用重跑 init.sh。"
  echo "#"
  echo "# 只写与默认值不同的参数；全参数清单与说明见 orchestra.local.conf.example"
  echo "# 与 scripts/orchestra-env.sh 头注释。"
  echo "# 生成时间：$(date '+%Y-%m-%d %H:%M')"
  echo ""
  if [[ -n "$conf_lines" ]]; then
    printf '%s' "$conf_lines"
  else
    echo "# （本次回答全部等于默认值 —— 单仓形态零配置，无需任何 override）"
  fi
} > "$CONF"
echo "  ✅ 已写 ${CONF}（$(grep -c '^ORCH_' "$CONF" || true) 个 override）"

# 3. sed 实例化文档层（只动给人 / Claude 读的文本；scripts/ 已迁 runtime 取参，不再 sed）
echo ""
echo -e "${B}${BLUE}[2/4] 替换文档层 placeholder...${R}"

# 收集范围：*.md（docs / .claude/commands / README）+ CLAUDE.md.template +
# .orchestra/*.conf（注释里的示例）+ settings.json + scripts/.prompts-templates/*.md
# （prompt 模板是喂给 cc 的文本，属文档层）。
# 排除 scripts/ 其余全部（脚本运行时经 orchestra-env.sh 取参，已无 init 占位符）。
FILES=$(find . -type f \( \
    -name "*.md" -o \
    -name "*.template" -o \
    -path "./.orchestra/*" -o \
    -name "settings.json" \
  \) \
  \( -not -path "./scripts/*" -o -path "./scripts/.prompts-templates/*" \) \
  -not -path "./.git/*" \
  -not -path "./node_modules/*" \
  -not -name ".gitignore" \
  -not -name "init.sh" \
  -not -name "LICENSE")

# 关键 placeholder 全文替换。${PROJECT_ROOT} 在文档语境统一替换为工作区根
# （文档里描述的路径都是状态层 / worker 工作面；工具链自身路径文档会直接写仓相对路径）。
for f in $FILES; do
  sed "${SED_INPLACE[@]}" \
    -e "s|\${PROJECT_NAME}|$PROJECT_NAME|g" \
    -e "s|\${PROJECT_ROOT}|$WORKSPACE|g" \
    -e "s|\${BUTLER_SESSION}|$BUTLER_SESSION|g" \
    -e "s|\${SESSION_PREFIX}|$SESSION_PREFIX|g" \
    -e "s|\${SERVICE_SESSION}|$SERVICE_SESSION|g" \
    -e "s|\${PROJECT_SUBDIR}|$PROJECT_SUBDIR|g" \
    -e "s|\${CLI_CMD}|$CLI_CMD|g" \
    -e "s|\${GIT_WRAPPER}|$GIT_WRAPPER|g" \
    -e "s|\${GIT_AUTHOR_NAME}|$GIT_AUTHOR_NAME|g" \
    -e "s|\${GIT_AUTHOR_EMAIL}|$GIT_AUTHOR_EMAIL|g" \
    -e "s|\${JSONL_DIR}|$JSONL_DIR|g" \
    -e "s|\${API_HOST}|$API_HOST|g" \
    -e "s|\${API_PREFIX}|$API_PREFIX|g" \
    -e "s|\${TEST_ACCOUNT}|$TEST_ACCOUNT|g" \
    -e "s|\${TZ_SPEC}|$TZ_SPEC|g" \
    -e "s|\${TZ_OFFSET}|$TZ_OFFSET|g" \
    -e "s|\${COORD_LANG}|$COORD_LANG|g" \
    "$f"
done
echo "  ✅ 替换完成（处理 $(echo "$FILES" | wc -w) 个文件；scripts/ 未动）"

# 3.5 三个模板落位（真相层级：CLAUDE.md 薄入口 → ORCHESTRA.md 制度 + PROJECT.md 项目事实）
#     已存在的不覆盖 —— 重跑 init 不会冲掉你填过的 PROJECT.md。
echo ""
echo -e "${B}${BLUE}[2.5/4] 模板落位（CLAUDE.md / ORCHESTRA.md / PROJECT.md）...${R}"
NEED_FILL_PROJECT=0
for pair in "CLAUDE.md.template:CLAUDE.md" "ORCHESTRA.md.template:ORCHESTRA.md" "PROJECT.md.template:PROJECT.md"; do
  src="${pair%%:*}"; dst="${pair##*:}"
  if [[ ! -f "$src" ]]; then
    echo -e "  ${YELLOW}⚠️  缺 ${src}，跳过${R}"
  elif [[ -f "$dst" ]]; then
    echo -e "  ${YELLOW}✓ $dst 已存在，跳过${R}（要重置删了再跑）"
  else
    cp "$src" "$dst"
    echo "  ✅ $src → $dst"
    [[ "$dst" = "PROJECT.md" ]] && NEED_FILL_PROJECT=1
  fi
done

# 4. 装 launcher（install.sh 自己 source orchestra-env.sh 取参，上面 conf 已就位）
echo ""
echo -e "${B}${BLUE}[3/4] 装 launcher 到 $ORCH_BIN_DIR/...${R}"
if [[ -w "$ORCH_BIN_DIR" ]]; then
  INSTALL_ORCHAPI=$INSTALL_ORCHAPI bash "$INIT_DIR/scripts/install.sh"
else
  echo -e "  ${YELLOW}⚠️  $ORCH_BIN_DIR 不可写${R}"
  echo "     要么 sudo INSTALL_ORCHAPI=$INSTALL_ORCHAPI bash scripts/install.sh；要么自己 PATH 加 $INIT_DIR/scripts/"
fi

# 5. 生成最小 settings.local.json
echo ""
echo -e "${B}${BLUE}[4/4] 生成 .claude/settings.local.json...${R}"
mkdir -p .claude
if [[ -f .claude/settings.local.json ]]; then
  echo -e "  ${YELLOW}✓ 已存在，跳过${R}（要重置删了再跑）"
else
  cat > .claude/settings.local.json <<EOF
{
  "permissions": {
    "allow": [
      "Bash(tmux ls)",
      "Bash(tmux list-panes:*)",
      "Bash(tmux list-windows:*)",
      "Bash(tmux list-sessions:*)",
      "Bash(tmux display-message:*)",
      "Bash(tmux has-session:*)",
      "Bash(tmux capture-pane:*)",
      "Bash(tmux new-session:*)",
      "Bash(tmux new-window:*)",
      "Bash(tmux send-keys:*)",
      "Bash(tmux rename-window:*)",
      "Bash(tmux load-buffer:*)",
      "Bash(tmux paste-buffer:*)",
      "Bash(tmux show-options:*)",
      "Bash(tspawn:*)",
      "Bash(tpush:*)",
      "Bash(myjsonl)",
      "Bash(myjsonl:*)",
      "Bash(revive:*)",
      "Bash(jsonl-status)",
      "Bash(jsonl-status:*)",
      "Bash(work_log:*)",
      "Bash(butler_commit)",
      "Bash(board:*)",
      "Bash(classify-cmd:*)",
      "Bash(mcp-detect:*)",
      "Bash(jsonl-tail-probe:*)",
      "Bash(stamp-append:*)",
      "Bash(changes-append:*)",
      "Bash(gen-pb-handoff:*)",
      "Bash(kill-worker:*)",
      "Bash(sshfs-check)",
      "Bash(sshfs-check:*)",
      "Bash(peek)",
      "Bash(peek:*)",
      "Bash(look:*)",
      "Bash(talk:*)",
      "Bash(approve:*)",
      "Bash(mcp-reconnect:*)",
      "Bash(worker-finalize-board:*)",
      "Bash(worker-closeout-scan:*)",
      "Bash(dispatch-prep-scout:*)",
      "Bash(date:*)",
      "Bash(wc -l:*)",
      "Edit(docs/ai-workflow/session_board.md)",
      "Edit(docs/ai-workflow/notifications.md)",
      "Edit(docs/ai-workflow/butler_decisions.md)",
      "Edit(docs/ai-workflow/resume_here.md)",
      "Edit(docs/ai-workflow/pending_tests.md)",
      "Edit(docs/ai-workflow/pending_questions.md)",
      "Edit(docs/ai-workflow/claude_changes.md)"
    ]
  }
}
EOF
  echo "  ✅ 已生成（含 generic allow rules；自己加业务命令）"
fi

# 6. 完工
echo ""
echo -e "${B}${GREEN}=== 完成 ===${R}"
cat <<EOF

参数都在仓根 orchestra.local.conf（不入 git）：
  以后要改任何参数（项目名 / session 前缀 / CLI 命令 / API host …）直接编辑它，
  scripts/ 运行时生效，**不用重跑 init.sh**。全参数清单见 orchestra.local.conf.example。

下一步：

  1. 起管家 tmux session：
       tmux new -s $BUTLER_SESSION -d
       tmux send-keys -t $BUTLER_SESSION '$CLI_CMD' Enter
       tmux attach -t $BUTLER_SESSION

  2. 在管家对话里跑 /butler 看现状（首次 board / resume / notifications 都空）

  3. 派第一个 worker：/dispatch <任务描述>

  4. 验证工具链：
       which tspawn tpush revive jsonl-status myjsonl
       which butler_commit board
       which sshfs-check
       jsonl-status          # 全部 session（除管家）
       myjsonl               # 当前 cc jsonl UUID
       sshfs-check           # 检 $WORKSPACE 挂载健康（若在 sshfs 环境）
EOF
if [[ "$INSTALL_ORCHAPI" = "1" ]]; then
cat <<EOF
       which orchapi orchapi-token-load
       orchapi-token-load --list   # 当前已存 token

  5. orchapi 用法（REST API curl wrapper）：
       orchapi-token-load $TEST_ACCOUNT --paste  # 粘贴 token 入库
       orchapi GET /some/path                    # 调接口
       host / 账号配置在 orchestra.local.conf（ORCH_API_HOST / ORCH_TEST_ACCOUNT）
EOF
fi
cat <<EOF

  $([ "$INSTALL_ORCHAPI" = "1" ] && echo "6." || echo "5.") 想了解每个命令的详细 SOP（真身在 sop/，.claude/commands/ 只是薄壳）：
       cat sop/butler.md
       cat sop/dispatch.md
       ls  sop/

  规则真相层级：
       CLAUDE.md      薄加载入口（只 include，不定义规则）
       ORCHESTRA.md   公共制度 canonical（模板自带，升级 git pull）
       PROJECT.md     你这个项目自己的事实（需要你填）
       sop/*.md       各命令 canonical 语义
       docs/reference/ 工具全表与机制细节（按需 grep，不默认读）

  README.md 详细介绍工作流哲学 + 卖点 + 自由定制。
EOF
if [[ "$NEED_FILL_PROJECT" = "1" ]]; then
  # 用 echo -e 而非 heredoc —— heredoc 不解释 \033，颜色会以字面量印出来
  echo -e "  ${YELLOW}📝 下一件事：填 PROJECT.md${R}（技术栈 / 目录 / 部署铁律 / 项目坑）——"
  echo    "     没填的话，规则层不知道你这是啥项目。ORCHESTRA.md 不用动。"
  echo    "     不想手填就把项目情况讲给你的 AI，让它替你写。"
fi
