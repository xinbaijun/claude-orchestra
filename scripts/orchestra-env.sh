#!/bin/bash
# orchestra-env.sh — 运行时配置探测（copy-and-go 的核心）
#
# 取代旧 init.sh 把 ${PROJECT_ROOT}/${CLI_CMD}/... 用 sed 烤死进 60+ 个文件的做法。
# 每个工具脚本顶部 source 本文件后，脚本里原样保留的 `${PROJECT_ROOT}` 等引用就在
# **运行时**自动解析 —— 不再需要 sed 替换，文件保持通用，复制到任何工作目录即可用。
#
# 探测优先级（高 → 低）：
#   1. 调用方已 export 的环境变量（最高，临时 override）
#   2. scripts/orchestra.conf（用户可选覆盖文件，gitignored，KEY=VALUE bash 语法）
#   3. 本文件内置的智能默认值（零配置也能跑常见场景）
#
# 用法：
#   - 工具脚本顶部加一行（紧跟 shebang 后）：
#       source "$(dirname "$(readlink -f "${BASH_SOURCE[0]:-$0}")")/orchestra-env.sh"
#   - 被 source 的库（如 butler-helpers.sh）也加同一行，幂等 guard 防重复/递归
#
# 设计：零外部依赖（仅 git / coreutils），幂等，可被 source 也可被 . 引入。

# --- 幂等 guard（防重复 source / 递归）---
[ -n "${ORCHESTRA_ENV_LOADED:-}" ] && return 0 2>/dev/null
ORCHESTRA_ENV_LOADED=1

# --- 定位 scripts/ 目录 + 项目根 ---
# BASH_SOURCE[0] 恒为本文件路径（不管是哪个脚本 source 的）。readlink -f 解符号链接
# （万一通过 symlink/launcher 调用）。
_oe_self="$(readlink -f "${BASH_SOURCE[0]:-$0}" 2>/dev/null || echo "${BASH_SOURCE[0]:-$0}")"
_oe_scripts_dir="$(cd "$(dirname "$_oe_self")" && pwd)"
ORCHESTRA_SCRIPTS_DIR="$_oe_scripts_dir"

# PROJECT_ROOT：优先 git toplevel（从 scripts/ 算起），探测不到则取 scripts/ 的上一级。
if [ -z "${PROJECT_ROOT:-}" ]; then
  PROJECT_ROOT="$(cd "$_oe_scripts_dir" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null)"
  [ -z "$PROJECT_ROOT" ] && PROJECT_ROOT="$(cd "$_oe_scripts_dir/.." && pwd)"
fi

# --- 加载用户可选覆盖文件 ---
# orchestra.conf 是纯 KEY=VALUE bash；gitignored，所以用户的本地配置不会污染 git / 冲突。
if [ -f "$_oe_scripts_dir/orchestra.conf" ]; then
  # shellcheck disable=SC1090
  source "$_oe_scripts_dir/orchestra.conf"
fi

# --- 智能默认（只填 conf/env 没给的）---
: "${PROJECT_NAME:=$(basename "$PROJECT_ROOT")}"
# CLI_CMD 默认 claude。注意：不自动探测 `cc`——多数系统 `cc` 是 C 编译器，会误判。
# 用自定义 wrapper（如本项目的 cc）的用户在 orchestra.conf 里写 CLI_CMD=cc。
: "${CLI_CMD:=claude}"
: "${GIT_WRAPPER:=git}"
: "${SESSION_PREFIX:=${PROJECT_NAME}-}"
: "${BUTLER_SESSION:=manager}"
: "${SERVICE_SESSION:=${SESSION_PREFIX}services}"
: "${PROJECT_SUBDIR:=}"
# JSONL_DIR：Claude Code 约定 ~/.claude/projects/-<根路径斜杠转横线>
: "${JSONL_DIR:=$HOME/.claude/projects/-$(echo "$PROJECT_ROOT" | sed 's|^/||; s|/|-|g')}"
# xhmapi opt-in 默认（不做 REST API 项目永远用不到）
: "${API_HOST:=https://api.example.com}"
: "${TEST_ACCOUNT:=test_user}"

# 共享 root 隔离闸（默认关，保向后兼容）。=1 时 sentinel-daemon 只管 ${SESSION_PREFIX}
# 前缀的独立 session —— 防共享 root 下别人碰巧带 -L<n>-F<n> 后缀的 session 被误监督。
: "${STRICT_SESSION_PREFIX:=0}"

export PROJECT_ROOT PROJECT_NAME CLI_CMD GIT_WRAPPER SESSION_PREFIX \
       BUTLER_SESSION SERVICE_SESSION PROJECT_SUBDIR JSONL_DIR \
       API_HOST TEST_ACCOUNT STRICT_SESSION_PREFIX ORCHESTRA_SCRIPTS_DIR

# --- copy-and-go PATH：让裸工具名可解析（脚本间互调 + Claude 非交互 Bash）---
# 把 scripts/ 前置进 PATH（幂等）。配合 chmod +x（本地 fs 上有效，方案 D 本地化后不再受
# sshfs/NTFS 不存 exec bit 之苦），裸名 `peek` / `tspawn` / `board_register` 直接可调，
# 不再需要往 /usr/local/bin 装 launcher。
case ":$PATH:" in
  *":$_oe_scripts_dir:"*) ;;
  *) PATH="$_oe_scripts_dir:$PATH"; export PATH ;;
esac

unset _oe_self _oe_scripts_dir
