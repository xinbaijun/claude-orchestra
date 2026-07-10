#!/bin/bash
# sshfs_healthy.sh — 共享 sshfs 健康检测库（5-28 落地）
#
# 由其它脚本 source 后调函数，避免每个脚本手写一份（去重 sentinel-daemon +
# chore-monitor Step 0 等多处手写实现）。
#
# 用法（source 后）：
#   sshfs_healthy [path]           检测，返 0=健康 / 1=挂了；默认 $ORCH_WORKSPACE
#   sshfs_check_abort [path]       不健康 stderr 报错 + 返 1（脚本前置，配合调用方 exit）
#   sshfs_check_warn  [path]       不健康 stderr 警告 + 返 1，不 exit（chore-monitor 用）
#
# 核心检测：timeout 2 ls $path/. > /dev/null
# - timeout 2s 防 hang（sshfs stale 时 ls 会无限阻塞）
# - 用 ls 而不是 stat（stat 在 sshfs stale 时表现不一致）
# - $path/. 加点强制 dentry revalidate，命中真实 FUSE 调用（普通 ls $path 可能命中缓存）
# - mountpoint -q 先快速过一道（没 mount 直接返 1，省 2s timeout）
#
# ⚠️ inline_launcher 兼容（见 install.sh）：本库会被 inline 进 /usr/local/bin 的自包含
#    launcher（救活类工具挂载死时也要能跑）。env 求值走双保险：消费方已 source
#    orchestra-env.sh（ORCH_WORKSPACE 已有）则跳过；否则先试 ORCH_ROOT export，再试
#    BASH_SOURCE 同目录自定位（inline 后 BASH_SOURCE 指 launcher，此路会 miss，
#    最终兜底 $PWD——函数仍可显式传 path，不依赖缺省值）。

if [ -z "${ORCH_WORKSPACE:-}" ]; then
  if [ -n "${ORCH_ROOT:-}" ] && [ -r "${ORCH_ROOT}/scripts/orchestra-env.sh" ]; then
    # shellcheck disable=SC1091
    . "${ORCH_ROOT}/scripts/orchestra-env.sh"
  elif [ -r "$(dirname "${BASH_SOURCE[0]}")/orchestra-env.sh" ]; then
    # shellcheck disable=SC1091
    . "$(dirname "${BASH_SOURCE[0]}")/orchestra-env.sh"
  fi
fi
: "${ORCH_WORKSPACE:=${ORCH_ROOT:-$PWD}}"

sshfs_healthy() {
  local path="${1:-${ORCH_WORKSPACE}}"
  mountpoint -q "$path" 2>/dev/null || return 1
  timeout 2 ls "${path}/." > /dev/null 2>&1
}

sshfs_check_abort() {
  local path="${1:-${ORCH_WORKSPACE}}"
  if ! sshfs_healthy "$path"; then
    echo "❌ sshfs ${path} unhealthy（timeout 2s 没回应）— 反向隧道可能挂了" >&2
    echo "   修：检查反向隧道，详见你的 server-ops/ 文档" >&2
    return 1
  fi
  return 0
}

sshfs_check_warn() {
  local path="${1:-${ORCH_WORKSPACE}}"
  if ! sshfs_healthy "$path"; then
    echo "⚠️  sshfs ${path} unhealthy（continuing without abort）" >&2
    return 1
  fi
  return 0
}
