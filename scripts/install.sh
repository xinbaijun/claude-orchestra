#!/bin/bash
# install.sh — 可选便利脚本（copy-and-go **不强依赖**它）
#
# 旧版本（sshfs/方案 D 之前）往 /usr/local/bin 装一堆薄壳 launcher，因为项目根挂在
# sshfs/NTFS 上 chmod +x 不生效、PATH 找到了也跑不起来。本地化（真目录 + 本地 fs）后
# exec bit 可用，改用运行时探测（scripts/orchestra-env.sh）—— 工具不再需要 launcher，
# 每个脚本顶部 source orchestra-env.sh 即在运行时拿到 PROJECT_ROOT/CLI_CMD/... + 把
# scripts/ 入 PATH（脚本间互调）。
#
# 所以本脚本只剩 4 件**可选的便利事**，全部幂等：
#   1. chmod +x scripts/*       —— zip 下载 / cp -r 可能丢 exec bit（git clone 不丢）
#   2. scripts/ 加进 shell rc 的 PATH —— 这样你能在任意目录裸名敲 peek/tspawn（只此一次）
#   3. tmux bell / history-limit / 关右键 —— 多 worker 体验，可选
#   4. 从 .example 生成 .claude/settings.local.json（若不存在）
#
# **完全不跑本脚本也行**：手动把 <repo>/scripts 加进 PATH 即可（见 README「copy-and-go」段）。
#
# 用法：bash scripts/install.sh      （在仓库任意位置都能跑）
# 幂等：重复跑只覆盖/跳过，不重复污染。

set -euo pipefail

# --- orchestra-env: 运行时配置探测（PROJECT_ROOT/CLI_CMD/... + scripts/ 入 PATH）---
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]:-$0}")")/orchestra-env.sh"

SCRIPTS_DIR="$ORCHESTRA_SCRIPTS_DIR"
GREEN='\033[32m' YELLOW='\033[33m' B='\033[1m' R='\033[0m'

echo -e "${B}=== claude-orchestra setup（可选便利脚本）===${R}"
echo "PROJECT_ROOT = $PROJECT_ROOT"
echo ""

# ===== 1. chmod +x scripts/* =====
chmod +x "$SCRIPTS_DIR"/* 2>/dev/null || true
# 非脚本（.json / .example / .md）别标可执行
find "$SCRIPTS_DIR" -maxdepth 1 -type f \( -name "*.json" -o -name "*.example" -o -name "*.md" \) \
  -exec chmod -x {} + 2>/dev/null || true
echo "✅ [1/4] chmod +x scripts/*"

# ===== 2. PATH 加进 shell rc（幂等）=====
case "${SHELL##*/}" in
  zsh) rc="$HOME/.zshrc" ;;
  *)   rc="$HOME/.bashrc" ;;
esac
if [ -f "$rc" ] && grep -qF "$SCRIPTS_DIR" "$rc"; then
  echo "✓ [2/4] $rc 已含 scripts/ PATH，跳过"
else
  printf '\n# claude-orchestra：工具裸名可调（peek / tspawn / board_register ...）\nexport PATH="%s:$PATH"\n' "$SCRIPTS_DIR" >> "$rc"
  echo -e "✅ [2/4] PATH 已追加到 $rc ${YELLOW}（重开 shell 或 source $rc 生效）${R}"
fi

# ===== 3. tmux bell / history-limit / 关右键（幂等追加到 ~/.tmux.conf）=====
tmux_conf="$HOME/.tmux.conf"

# 3a. bell 透传到外层终端（Tabby / iTerm / Windows Terminal 标签页红点提示）
#   cc 的 Notification hook 发 BEL（\a），tmux 默认 bell-action none 会吞掉。
tmux_marker="# bell 透传到外层终端（Tabby / iTerm / Windows Terminal 标签页红点提示）"
if [ ! -f "$tmux_conf" ] || ! grep -qF "$tmux_marker" "$tmux_conf"; then
  cat >> "$tmux_conf" <<EOF

$tmux_marker
# 由 claude-orchestra scripts/install.sh 维护，幂等
set -g bell-action any
set -g visual-bell off
EOF
  echo "✅ [3/4] 追加 tmux bell 配置"
  [ -n "${TMUX:-}" ] && tmux source "$tmux_conf" 2>/dev/null || true
else
  echo "✓ [3/4] tmux bell 配置已存在，跳过"
fi

# 3b. history-limit 调大（cc 长跑 + capture-pane 调试回看）
tmux_history_marker="# history-limit 调大（cc 长跑 + capture-pane 调试回看）"
if [ ! -f "$tmux_conf" ] || ! grep -qF "$tmux_history_marker" "$tmux_conf"; then
  cat >> "$tmux_conf" <<EOF

$tmux_history_marker
# 由 claude-orchestra scripts/install.sh 维护，幂等
set -g history-limit 50000
EOF
  echo "    ✅ 追加 tmux history-limit 配置（现存 pane 仍旧值，新开 pane 起用）"
  [ -n "${TMUX:-}" ] && tmux source "$tmux_conf" 2>/dev/null || true
fi

# 3c. 关右键 display-menu 防误触 Kill pane / Kill window
tmux_rightclick_marker="# 关右键 display-menu 防误触 Kill pane / Kill window"
if [ ! -f "$tmux_conf" ] || ! grep -qF "$tmux_rightclick_marker" "$tmux_conf"; then
  cat >> "$tmux_conf" <<TMUX_RCEOF

$tmux_rightclick_marker
# 由 claude-orchestra scripts/install.sh 维护，幂等
unbind -T root MouseDown3Pane
unbind -T root MouseDown3Status
unbind -T root MouseDown3StatusLeft
unbind -T root M-MouseDown3Pane
unbind -T root M-MouseDown3Status
unbind -T root M-MouseDown3StatusLeft
TMUX_RCEOF
  echo "    ✅ 追加 tmux 关右键菜单配置"
  [ -n "${TMUX:-}" ] && tmux source "$tmux_conf" 2>/dev/null || true
fi

# ===== 4. settings.local.json from .example（若不存在）=====
sl="$PROJECT_ROOT/.claude/settings.local.json"
sle="$PROJECT_ROOT/.claude/settings.local.json.example"
if [ -f "$sl" ]; then
  echo "✓ [4/4] .claude/settings.local.json 已存在，跳过（要重置删了再跑）"
elif [ -f "$sle" ]; then
  cp "$sle" "$sl"
  echo "✅ [4/4] 生成 .claude/settings.local.json（从 .example；自己加业务命令）"
else
  echo "⚠️  [4/4] 没找到 .example，跳过 settings.local.json 生成"
fi

# ===== 完工 =====
echo ""
echo -e "${B}${GREEN}=== 就绪 ===${R}"
cat <<EOF

要覆盖默认配置（CLI 命令 / 管家 session 名 / git wrapper 等）：
    cp scripts/orchestra.conf.example scripts/orchestra.conf
    \$EDITOR scripts/orchestra.conf      # 取消注释你要改的项

验证（重开 shell 或 source $rc 后）：
    which peek tspawn board_register
    work_log                     # 跑 git log 抽今日 commit（试个只读工具）

起管家 + 派单见 README「想直接试」段。
EOF
