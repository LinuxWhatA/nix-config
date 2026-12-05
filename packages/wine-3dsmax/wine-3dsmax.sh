#!/usr/bin/env bash
set -euo pipefail

: "${MAX_REPO:?请通过 wine-3dsmax 包装入口运行}"

source "$MAX_REPO/scripts/procscan.sh"
# env.sh 给出 WINEPREFIX/LOGS/WINEARCH/WINEDLLOVERRIDES/WINEDEBUG——子脚本都靠它取这些值，
# 少了自己再拼一遍容易和它漂开。prefix 用 ${WINEPREFIX:-默认} 取值，
# 先 source 不会盖掉外部传入的 WINEPREFIX。
source "$MAX_REPO/scripts/env.sh"

usage() {
  cat <<'EOF'
用法: wine-3dsmax [子命令] [参数…]

运行
  run [file.max…]                  启动 3ds Max；退出时收干本 prefix（应用还活着就只提示）
  kill                             收干本 prefix 的 wine 会话（会一并结束同 prefix 的所有实例）
  running                          列出在跑的 3dsmax.exe（没在跑时退出码 1）

安装（按此顺序；setup-runtimes 先跑，prefix 由它建）
  setup-runtimes                   离线装随包的 DXVK 与 wine-mono
  setup-prefix                     往已有 prefix 装 VC++/.NET 8/10/WebView2（要 MAXSRC 指向解开的介质）
  install-licensing                装 Autodesk Desktop Licensing
  install-max-msi                  装 3dsMax.msi
  install-identity-manager         装 ODIS + Identity Manager 与 adskidmgr:// 回调
  set-named-user                   设为 Autodesk 账号授权
  setup-webview2                   写 WebView2 的参数与 DLL 覆盖（运行时由 setup-prefix 从介质装）；
                                   脚本末尾 wineserver -w 会等所有 wine 进程退出，先关掉 3ds Max
  install-launcher                 生成桌面图标与 .max 文件关联

设置与调试
  set-dpi [96..480]                Windows DPI（默认 168，对齐桌面 1.75 缩放）
  set-ui-language [chs|enu]        UI 语言（默认 chs）
  set-privacy-consent [0|1] [0|1]  记录隐私选项，避开首次启动对话框
  install-url-handler              单独注册 URL 回调
  adsk-url-handler <url>           浏览器回调转发
  --help                           显示本帮助

  MAXSRC 默认 ~/3dsmax-setup，WINEPREFIX 默认 ~/.wine-3dsmax；装的是别的版本时，
  run 会自动把 "3ds Max 2027" 软链到实际装的那个目录（如 2026）。
EOF
}

stages=(
  setup-runtimes setup-prefix install-licensing install-max-msi install-identity-manager
  set-named-user setup-webview2 set-privacy-consent set-ui-language set-dpi install-launcher
  install-url-handler adsk-url-handler
)

case "${1:-}" in
  "" | -h | --help)
    usage
    exit 0
    ;;
  run)
    shift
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

# 上游脚本与桌面项都按 …/Autodesk/3ds Max 2027 找程序，而 2026 的介质装出来是
# …/3ds Max 2026。启动前桥一次：只有 2026 在、2027 连链接都没有时才建（相对软链，prefix
# 可以整体搬走）；2027 已存在（真的装了 2027，或之前建过链接）就原样走。
autodesk="$prefix/drive_c/Program Files/Autodesk"
if [[ -d "$autodesk/3ds Max 2026" && ! -e "$autodesk/3ds Max 2027" && ! -L "$autodesk/3ds Max 2027" ]]; then
  ln -s "3ds Max 2026" "$autodesk/3ds Max 2027"
fi

exe="$prefix/drive_c/Program Files/Autodesk/3ds Max 2027/3dsmax.exe"
if [[ ! -f "$exe" ]]; then
  echo "未找到 $exe" >&2
  echo "请先按 wine-3dsmax --help 里的顺序完成安装" >&2
  exit 1
fi

# 退出时收干这个单用途 prefix。判据是"机器上还有没有 3dsmax.exe"（procscan_pids 按名字扫全机，
# 归属判不了，理由见 procscan.sh）：应用还活着就只提示、不动手，这样关掉终端不会误杀另一份
# 未保存的实例。代价是另一个 prefix 里开着 3ds Max 时本 prefix 也会跳过收干（wineserver 会多留
# 一会儿，直到对方退出）。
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

"$MAX_REPO/scripts/run-3dsmax.sh" "$@"
