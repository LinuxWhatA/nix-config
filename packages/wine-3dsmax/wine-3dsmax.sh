#!/usr/bin/env bash
set -euo pipefail

: "${MAX_REPO:?请通过 wine-3dsmax 包装入口运行}"

source "$MAX_REPO/scripts/procscan.sh"
# env.sh 给出 WINEPREFIX/LOGS/WINEARCH/WINEDLLOVERRIDES/WINEDEBUG——看门狗也在 prefix 里跑，
# 少了这些它会吃默认的调试输出、也挡不住 winemenubuilder。prefix 用 ${WINEPREFIX:-默认} 取值，
# 先 source 不会盖掉外部传入的 WINEPREFIX。
source "$MAX_REPO/scripts/env.sh"

usage() {
  cat <<'EOF'
用法: wine-3dsmax [子命令] [参数…]

  run [file.max…]                  启动 3ds Max 2027（默认子命令）；顺带在 prefix 里起窗口看门狗：
                                   本 prefix 连续 10s 没有可见的 3ds Max 窗口，就结束该 prefix 的
                                   所有 3dsmax.exe（并行实例按 prefix 一起算，不是按份）
                                   退出时收干本 prefix——前提是机器上已无 3dsmax.exe；
                                   应用还活着就只提示一句、不动手
                                   （MAXWATCH=0 关看门狗，MAXWATCH_TIMEOUT=3..3600 改收尾秒数）
  kill                             收干本 prefix 的 wine 会话：会一并结束同 prefix 里的所有实例
  running                          列出正在跑的 3dsmax.exe（没在跑时退出码 1）
  maxwatch [参数…]                 直接跑 prefix 内的窗口看门狗（`maxwatch --dump` 看它眼里的窗口，
                                   用来标定"辅助窗口到底算不算可见"）
                                   标定用；run 那边的 MAXWATCH* 开关只管 run
  setup-runtimes                   离线装随包的 DXVK 与 wine-mono（新建 prefix 用）
  setup-prefix                     建 prefix，装 VC++/.NET 8/10/WebView2 + 随包运行时
  install-licensing                装 Autodesk Desktop Licensing
  install-max-msi                  装 3dsMax.msi
  install-identity-manager         装 ODIS + Identity Manager 与 adskidmgr:// 回调
  set-named-user                   设为 Autodesk 账号授权
  setup-webview2                   装 WebView2 Runtime（缺时按 介质 → cache → 联网 取）并写参数与 DLL 覆盖；
                                   3ds Max 在跑时拒绝执行（安装会替换运行时文件）
  set-privacy-consent [0|1] [0|1]  记录隐私选项，避开首次启动对话框
  set-ui-language [chs|enu]        补全 LanguagesInstalled 并切换 UI 语言（默认 chs）
  set-dpi [96..480]                设置 Windows DPI（默认 168，对齐桌面 1.75 缩放；setup-runtimes 已自动设一次）
  install-launcher                 生成桌面图标与 .max 文件关联
  install-url-handler              单独注册 URL 回调
  adsk-url-handler <url>           浏览器回调转发（通常由桌面 handler 调用）
  --help                           显示本帮助

  安装介质目录由 MAXSRC 指定（默认 ~/3dsmax-setup），prefix 由 WINEPREFIX 指定
  （默认 ~/.wine-3dsmax）；补丁版 Wine 已由 Nix 构建，无需 build-wine.sh 等步骤；
  DXVK 与 wine-mono 随包自带，新建 prefix 时执行 setup-runtimes 即可离线装配。
  首次安装按 setup-prefix → install-licensing → install-max-msi →
  install-identity-manager → set-named-user → setup-webview2 → install-launcher 顺序执行。
  补丁 Wine 也可单独用：wine-3dsmax-wine，同目录还有 wine-3dsmax-wineserver 等配套工具。
  kill 只作用于 WINEPREFIX 指向的 prefix；关窗不退由 prefix 里的 maxwatch.exe 兜底——
  它判的是"有没有用户能看见的窗口"，不经 X、也不按进程名扫全机（见 packages/wine-3dsmax/maxwatch.c）。
  安装目录按 "3ds Max 2027" 取路径；实际装的是别的版本时，让该目录指向真实安装目录
  （drive_c 内软链），否则这里会报找不到 exe，补丁 wine 的 cd 也会失败。
EOF
}

stages=(
  setup-runtimes setup-prefix install-licensing install-max-msi install-identity-manager
  set-named-user setup-webview2 set-privacy-consent set-ui-language set-dpi install-launcher
  install-url-handler adsk-url-handler
)

case "${1:-run}" in
  -h | --help)
    usage
    exit 0
    ;;
  run)
    [[ $# -eq 0 ]] || shift
    ;;
  running)
    # 给别的脚本与人工排障用：有正在跑的实例则列出 pid 并退 0，否则退 1。
    pids=$(procscan_pids 3dsmax.exe)
    if [[ -z $pids ]]; then
      echo "3ds Max 没在跑"
      exit 1
    fi
    echo "3ds Max 在跑：$(tr '\n' ' ' <<<"$pids")"
    exit 0
    ;;
  kill)
    # wineserver 的锁按 prefix 目录命名（server.c 的 init_server_dir），-k 天生只作用于本 prefix。
    export WINEPREFIX="${WINEPREFIX:-$HOME/.wine-3dsmax}"
    status=0
    wineserver -k 2>/dev/null || status=$?
    case $status in
      0) echo "已收干 $WINEPREFIX" ;;
      1) echo "$WINEPREFIX 没有运行中的 wine 会话" ;;
      *)
        echo "wineserver -k 返回 $status：$WINEPREFIX 可能没收干" >&2
        exit "$status"
        ;;
    esac
    exit 0
    ;;
  maxwatch)
    shift
    export WINEPREFIX="${WINEPREFIX:-$HOME/.wine-3dsmax}"
    exec wine "$MAX_REPO/tools/maxwatch.exe" "$@"
    ;;
  *)
    for stage in "${stages[@]}"; do
      if [[ "$1" == "$stage" ]]; then
        shift
        exec "$MAX_REPO/scripts/$stage.sh" "$@"
      fi
    done
    echo "未知子命令: $1" >&2
    usage >&2
    exit 2
    ;;
esac

prefix="${WINEPREFIX:-$HOME/.wine-3dsmax}"
export WINEPREFIX="$prefix"
exe="$prefix/drive_c/Program Files/Autodesk/3ds Max 2027/3dsmax.exe"
if [[ ! -f "$exe" ]]; then
  echo "未找到 $exe" >&2
  echo "请先按 wine-3dsmax --help 里的顺序完成安装" >&2
  exit 1
fi

# 退出时收干这个单用途 prefix。判据是"机器上还有没有 3dsmax.exe"（procscan_pids 按名字扫全机，
# 归属判不了，理由见 procscan.sh）：应用还活着就只提示、不动手，这样关掉终端不会误杀另一份
# 未保存的实例。代价是另一个 prefix 里开着 3ds Max 时本 prefix 也会跳过收干（wineserver 会多留
# 一会儿，直到对方退出）——"关掉窗口但进程没退"那半段交给 prefix 内的看门狗。
cleanup() {
  local others
  others=$(procscan_pids 3dsmax.exe)
  if [[ -n $others ]]; then
    echo "机器上还有 3ds Max 在跑（$(tr '\n' ' ' <<<"$others")），跳过收干（可能属于别的 prefix）" >&2
    return 0
  fi
  local status=0
  wineserver -k 2>/dev/null || status=$?
  # 1 = 本来就没有 server（正常分支）；其余非 0 才是真失败，别吞。
  ((status == 0 || status == 1)) || echo "wineserver -k 返回 $status：本 prefix 可能没收干" >&2
}
trap 'cleanup >/dev/null || true' EXIT

# 窗口看门狗跑在 prefix 里（Windows 进程），与 Linux 侧这套进程管理无关：它只看本 prefix 的
# 窗口与进程表。MAXWATCH=0 可关掉（判据是启发式，误判代价是硬杀，得留个后门）。
case ${MAXWATCH:-1} in
  0 | false | no | off)
    echo "MAXWATCH=$MAXWATCH：不启动窗口看门狗" >&2
    ;;
  *)
    # 原样透传会被 maxwatch 的 _wtoi 静默吞掉（abc→0→夹到 1s，写成毫秒→上万秒），两个方向都是
    # "误判即硬杀"，所以在 shell 侧先校验。
    timeout_s=${MAXWATCH_TIMEOUT:-10}
    if [[ ! $timeout_s =~ ^[0-9]+$ ]] || ((10#$timeout_s < 3 || 10#$timeout_s > 3600)); then
      echo "MAXWATCH_TIMEOUT 需要 3..3600 的整数秒（收到 '$timeout_s'），按 10 秒处理" >&2
      timeout_s=10
    fi
    mkdir -p "$LOGS"
    wine "$MAX_REPO/tools/maxwatch.exe" --timeout "$timeout_s" --interval 1000 \
      >>"$LOGS/maxwatch.log" 2>&1 &
    watchdog=$!
    # 启动探针：只在"应用已经起来、看门狗却没了"时才吭声。不能用一个固定 sleep——3ds Max 冷启动
    # 要 35~40s（文档 §5 的 READY 时间），固定 15s 时应用往往还没出现，告警永远打不出来。
    # 所以等应用出现（最多 120s），再判看门狗；启动器先退出则整条告警失去意义，直接收摊。
    (
      for ((i = 0; i < 60; i++)); do
        sleep 2
        kill -0 "$$" 2>/dev/null || exit 0
        [[ -n $(procscan_pids 3dsmax.exe) ]] && break
      done
      kill -0 "$$" 2>/dev/null || exit 0                                  # 启动器已退出
      [[ -n $(procscan_pids 3dsmax.exe) ]] || exit 0                      # 应用始终没出现
      kill -0 "$watchdog" 2>/dev/null && exit 0                           # 看门狗还活着
      echo "看门狗没能起来（细节见 $LOGS/maxwatch.log）：关窗不退将不会被自动收尾" >&2
    ) &
    ;;
esac

"$MAX_REPO/scripts/run-3dsmax.sh" "$@"
