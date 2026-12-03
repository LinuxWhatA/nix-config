# shellcheck shell=bash
# 被 source：按 exe 名字找本机跑着的 3dsmax.exe（wine-3dsmax.sh 的 cleanup/running 与
# set-ui-language.sh 共用这一份实现）。
#
# 为什么只按名字、不判 WINEPREFIX 归属：归属要看 /proc/<pid>/environ，而 yama ptrace_scope=1
# 下非子孙进程的 environ 一律 EACCES（实测），从终端或桌面项起的实例根本读不到，按归属判只会把
# 真实例漏掉。多算不会误伤——调用方唯一的动作是按本 prefix 的 `wineserver -k`（锁按 prefix 目录
# 命名，见 dlls/ntdll/unix/server.c 的 init_server_dir），它天生只作用于 WINEPREFIX 那一个。
#
# 契约：无论有没有命中都返回 0。调用方（wine-3dsmax.sh 的 running/cleanup）在 set -e 下直接
# `pids=$(procscan_pids …)`，返回值一旦变成"没找到就非 0"，两处控制流会静默改变。
procscan_pids() {
  local want=$1 dir a
  for dir in /proc/[0-9]*; do
    a=
    { IFS= read -r -d '' a <"$dir/cmdline"; } 2>/dev/null || continue
    [[ ${a##*[\\/]} == "$want" ]] && printf '%s\n' "${dir#/proc/}"
  done
  return 0
}
