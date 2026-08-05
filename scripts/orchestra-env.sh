#!/usr/bin/env bash
# orchestra-env.sh — 工具链统一参数点（runtime 参数化，2026-07 从装机 sed 体系迁入）
#
# 设计（源项目同款三层求值）：
# - ORCH_ROOT 自定位：本文件住 $ORCH_ROOT/scripts/，父目录即根（基建在哪）——clone 到哪都对，零配置
# - ORCH_WORKSPACE：被管项目工作区根（docs/ai-workflow 状态层 / .prompts / worker cwd 在哪）。
#   缺省 = $ORCH_ROOT（单仓形态同根零配置）；把工具链装在独立"编队仓"管别的项目仓时，
#   在 local.conf 里把 WORKSPACE 指过去——两根分离
# - 求值顺序：ORCH_ROOT 自定位 → orchestra.local.conf override → 其余全部 ${VAR:-默认}。
#   派生变量（JSONL_DIR / SERVICE_SESSION）必须在 override 之后算，否则 conf 改了
#   WORKSPACE/PREFIX 派生值还是旧的
# - 所有参数 env 先行（外部 export 优先于默认值）；orchestra.local.conf 不入 git（.gitignore 已排），
#   每台机器/每个实例差异只写它，脚本文本永远不改——升级 = git pull 即可
# - ⚠️ 尾部条件一律 if 形式不能 `&&` 短路（set -e 的消费方 source 本文件会当场死，源项目实证回归）
#
# 分类速记：基建态挂 ORCH_ROOT（scripts/var/pidfile/audit log）；
#           工作区态挂 ORCH_WORKSPACE（docs/ai-workflow 状态层/.prompts/WORKDIR/jsonl）

# ── 根路径（自定位，唯一不吃 local.conf override 的参数）──────────
_ORCH_ENV_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ORCH_ROOT="${ORCH_ROOT:-$(dirname "$_ORCH_ENV_DIR")}"

# ── 每台部署 override（不入 git；新机/多实例/实验在此改参数）──────
# shellcheck disable=SC1091
if [ -f "$ORCH_ROOT/orchestra.local.conf" ]; then
  . "$ORCH_ROOT/orchestra.local.conf"
fi

# ── 被管工作区根（两根分离核心参数；单仓形态 = 同根）───────────────
ORCH_WORKSPACE="${ORCH_WORKSPACE:-$ORCH_ROOT}"

# 基建运行态（sentinel pidfile/state/log、audit log、tmp）
ORCH_VAR="${ORCH_VAR:-$ORCH_ROOT/var}"

# ── 项目身份 / namespace（同宿主多实例共存的隔离面）────────────────
ORCH_PROJECT_NAME="${ORCH_PROJECT_NAME:-my-project}"
ORCH_SESSION_PREFIX="${ORCH_SESSION_PREFIX:-${ORCH_PROJECT_NAME}-}"
ORCH_BUTLER_SESSION="${ORCH_BUTLER_SESSION:-manager}"
ORCH_SERVICE_SESSION="${ORCH_SERVICE_SESSION:-${ORCH_SESSION_PREFIX}services}"

# 管家的精确投递目标：独立 session 就是它本身；管家作为服务容器的一个 window
# 常驻时写成 `<服务 session>:<window>`。transport 层用它做「发给管家」的锚点，
# 也用它判定 source 身份（防止别的 worker 冒充管家标签）。
ORCH_BUTLER_TARGET="${ORCH_BUTLER_TARGET:-$ORCH_BUTLER_SESSION}"

# ── CLI / git ──────────────────────────────────────────────────────
ORCH_CLI_CMD="${ORCH_CLI_CMD:-claude}"
ORCH_GIT_WRAPPER="${ORCH_GIT_WRAPPER:-git}"

# ── cc jsonl 项目目录（cc 键编码规则：cwd 非字母数字字符全部替换为 -；
#    worker cwd = 工作区 → 从 WORKSPACE 派生）────────────────────────
ORCH_JSONL_DIR="${ORCH_JSONL_DIR:-$HOME/.claude/projects/${ORCH_WORKSPACE//[^a-zA-Z0-9]/-}}"

# ── REST API 测试 wrapper（opt-in，不用不配）──────────────────────
ORCH_API_HOST="${ORCH_API_HOST:-}"
ORCH_API_PREFIX="${ORCH_API_PREFIX:-/v3}"
ORCH_TEST_ACCOUNT="${ORCH_TEST_ACCOUNT:-}"

# ── launcher 安装目录 ──────────────────────────────────────────────
ORCH_BIN_DIR="${ORCH_BIN_DIR:-/usr/local/bin}"

# ── 协调文本统一语言（管家/PB/AGENT 新生成的 brief/纠偏/handoff/验收说明）──
ORCH_COORD_LANG="${ORCH_COORD_LANG:-中文}"

# ── 时间戳取值：现场取时 + 偏移自检 ────────────────────────────────
# 所有带时间的 state/board/decision 写入必须现场取真时间，禁止从聊天记录脑补。
#
# ORCH_TZ_SPEC 用 POSIX 固定偏移写法：`TZ=LOC-8` → `+0800`（符号与偏移相反，
# 这是 POSIX 规定）。它**不查 zoneinfo 文件**，所以在宿主和缺 tzdata 的容器
# profile 里都恒定输出同一偏移。
#
# ⚠️ 不要用地区名写法（`TZ=Asia/Shanghai`）：缺对应 zoneinfo 的镜像里它
#    **不报错、只静默回退 UTC**，于是错误时间被安静地写进 state 文件，
#    而这类错误事后极难发现。留空 = 用系统本地时区。
ORCH_TZ_SPEC="${ORCH_TZ_SPEC:-}"
# 期望偏移（如 +0800）。设了就在每次取时自检，不匹配即 fail closed。
ORCH_TZ_OFFSET="${ORCH_TZ_OFFSET:-}"

# orch_now [fmt] — 统一取时入口，默认 '+%Y-%m-%d %H:%M'。
# 自检失败时只报错不输出时间并返回 1：调用方必须停止写入并上报，
# 不得把可疑值写进任何 state/board/decision。
orch_now() {
  local fmt="${1:-+%Y-%m-%d %H:%M}"
  local got_off
  if [ -n "$ORCH_TZ_SPEC" ]; then
    got_off=$(TZ="$ORCH_TZ_SPEC" date '+%z' 2>/dev/null)
    if [ -n "$ORCH_TZ_OFFSET" ] && [ "$got_off" != "$ORCH_TZ_OFFSET" ]; then
      echo "❌ 取时自检失败：TZ=$ORCH_TZ_SPEC 实得 ${got_off}，期望 ${ORCH_TZ_OFFSET}。" >&2
      echo "   这通常意味着时区数据缺失导致静默回退。停止写入，不要把该时间写进任何 state。" >&2
      return 1
    fi
    TZ="$ORCH_TZ_SPEC" date "$fmt"
  else
    date "$fmt"
  fi
}
