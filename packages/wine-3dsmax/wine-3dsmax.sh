#!/usr/bin/env bash
set -euo pipefail

# 后台跑（`wine-3dsmax run &` 或 Ctrl+Z 后 bg）时写 tty 会吃内核 SIGTTOU 被停成 T，退出路径
# cleanup 的 echo 就会把这层壳自己挂住。忽略该信号后写 tty 直接成功、不再触发停止（EIO 属于
# 孤儿进程组/终端挂断那条路，与此无关）；SIGTSTP 不动，Ctrl+Z 仍可挂起。
# SIG_IGN 会跨 fork+exec 继承，所以子脚本与 wine 也都不再因写 tty 被停。
# 上面 default.nix 还给 run-3dsmax.sh 单独注了一句同样的 trap：那条只对"绕过本入口、直接执行
# store 里的 run 脚本"有效，是兜底而非重复——经本入口起的进程早已从这儿继承了 SIG_IGN。
# SIGTTIN 一并忽略：本包自己不读 tty，但 wine 里的应用可能读 stdin，后台读 tty 会被停住，
# 忽略后变成 EIO（读写失败而非挂起），对 GUI 应用更可接受。
trap "" SIGTTOU SIGTTIN

: "${MAX_REPO:?请通过 wine-3dsmax 包装入口运行}"
# 包根由 wrapProgram 显式传入：从 MAX_REPO 反推要剥后缀，剥不掉时 % 会静默原样返回、后续全错。
: "${MAX_ROOT:?请通过 wine-3dsmax 包装入口运行}"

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
  kill                             收干本 prefix 的 wine 会话（会一并结束同 prefix 的所有实例）；
                                   同时清掉被 Ctrl+Z / 后台挂起、wineserver 管不到的启动壳。
                                   只认当前这版构建的路径：nixos-rebuild 换代后，旧版构建留下的
                                   挂起壳要由旧版自己的 kill 收（旧 store 未 GC 时才会遇到）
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
  set-privacy-consent [0|1] [0|1]  记录隐私选项并关闭欢迎页/启动扩展屏（ShowAtStartupExt=0）
  install-url-handler              单独注册 URL 回调
  adsk-url-handler <url>           浏览器回调转发
  patch-qtwebengine [--rva <hex>]  把 Qt6WebEngineCore.dll 里那条 VirtualProtect 旧保护检查的
                                   INT3 改成 NOP（先备份，已打过则跳过）
  ms-encoding <路径…>              检测 .ms/.mse 编码；GBK 的 .ms 须转 UTF-8 BOM
  mse2ms [--force] <file.mse> [out.ms]
                                   解密；默认拒绝覆盖已有输出
  mse2ms -d <目录> [--force]       批量解密；默认拒绝覆盖已有 .ms
  mse2ms -e <file.ms> [out.mse] [--force]
                                   重加密（版本 1/MODE 3）
  --help                           显示本帮助

  MAXSRC 默认 ~/3dsmax-setup，WINEPREFIX 默认 ~/.wine-3dsmax；
  安装目录按 "3ds Max 2026" 取，换版本要改 default.nix 里那几处替换。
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
    echo "3ds Max 在跑：${pids//$'\n'/ }"
    exit 0
    ;;
  kill)
    # wineserver 的锁按 prefix 目录命名（server.c 的 init_server_dir），-k 天生只作用于本 prefix。
    status=0
    wineserver -k 2>/dev/null || status=$?
    case $status in
      0) echo "已收干 $WINEPREFIX" ;;
      1) echo "$WINEPREFIX 没有运行中的 wine 会话" ;;
      *) echo "wineserver -k 返回 $status：$WINEPREFIX 可能没收干" >&2 ;;
    esac
    # wineserver 只管 wine 进程。启动壳不在它的名单里——入口 bin/wine-3dsmax 被 makeWrapper 用
    # exec 换成 .wine-3dsmax-wrapped（同一 pid，不新增进程），再由它起 run-3dsmax.sh：实际是
    # 2 个进程、3 个名字。前台按过 Ctrl+Z、或后台作业写 tty 撞上 SIGTTOU 时它们停在 T 状态，
    # 收干之后 ps 里照样留着几行 bash，而且停止态对 SIGTERM 只挂起。所以这里补收一次，
    # 口径按包路径。这一层单独用 `|| reap_status=$?` 接住，是为了别让 set -e 在收不掉时直接
    # 退出、把更完整的信息吞掉。
    reap_status=0
    reaped=$(procscan_reap_launchers "$MAX_ROOT") || reap_status=$?
    if [[ -n $reaped ]]; then
      printf '已结束残留的启动壳：%s\n' "${reaped//$'\n'/ }"
    fi
    ((status == 0 || status == 1)) || exit "$status"
    # 收不掉是独立于 wineserver 的另一条失败通道：不能写成 status=$reap_status 再走上面那行，
    # 那样 reap 的 1 会和"本来就没有会话"的 1 混在一起被放行；也不能盖掉 wineserver 更具体的
    # 非 0 码（它已经在这之前 exit 了）。所以放在 wineserver 判定之后单独退。
    ((reap_status == 0)) || exit "$reap_status"
    exit 0
    ;;
  patch-qtwebengine)
    shift
    exec "$MAX_REPO/scripts/patch-qtwebengine.py" "$@"
    ;;
  ms-encoding)
    shift
    exec "$MAX_REPO/scripts/ms-encoding.py" "$@"
    ;;
  mse2ms)
    shift
    exec "$MAX_REPO/scripts/mse2ms.py" "$@"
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

exe="$prefix/drive_c/Program Files/Autodesk/3ds Max 2026/3dsmax.exe"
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
    echo "机器上还有 3ds Max 在跑（${others//$'\n'/ }），跳过收干（可能属于别的 prefix）" >&2
    return 0
  fi
  local status=0
  wineserver -k 2>/dev/null || status=$?
  # 1 = 本来就没有 server（正常分支）；其余非 0 才是真失败，别吞。
  ((status == 0 || status == 1)) || echo "wineserver -k 返回 $status：本 prefix 可能没收干" >&2
}
trap 'cleanup >/dev/null || true' EXIT

"$MAX_REPO/scripts/run-3dsmax.sh" "$@"
