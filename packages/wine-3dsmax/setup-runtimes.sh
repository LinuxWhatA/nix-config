#!/usr/bin/env bash
# 用包内资源离线装配 prefix：DXVK 走 Vulkan，避开 wined3d 的 GL 路径（长方体不可见）。
# wine-mono 一并装好，新 prefix 不必再联网下载。
set -euo pipefail
source "$(dirname "$(readlink -f "$0")")/env.sh"

# 建 prefix 时 wine 按 wine.inf 的 RegisterDlls 注册 mscoree；它找不到 mono 就拉起
# `control.exe appwiz.cpl install_mono`，也就是那个"Wine Mono 安装器"对话框（wineboot 阶段触发，
# 交互式会一直等点击、无人值守就是挂死）。这一趟先钉住 mscoree，紧接着的 msiexec 会把 mono 装上，
# 此后正常运行时 mscoree 能找到它，不再弹也不再刷 err:mscoree。
if [ ! -f "$WINEPREFIX/system.reg" ]; then
  WINEDLLOVERRIDES="${WINEDLLOVERRIDES:+$WINEDLLOVERRIDES;}mscoree=d" wineboot -i
fi

for dll in d3d8 d3d9 d3d10core d3d11 dxgi; do
  for arch in x64 x86; do
    src="$REPO/dxvk/$arch/$dll.dll"
    [ -f "$src" ] || { echo "缺 $src" >&2; exit 1; }
    if [ "$arch" = x64 ]; then
      dst="$WINEPREFIX/drive_c/windows/system32"
    else
      dst="$WINEPREFIX/drive_c/windows/syswow64"
    fi
    install -m644 "$src" "$dst/$dll.dll"
  done
  wine reg add 'HKCU\Software\Wine\DllOverrides' /v "$dll" /t REG_SZ /d native /f >/dev/null
done

mono="$REPO/wine-mono-11.3.0-x86.msi"
[ -f "$mono" ] || { echo "缺 $mono" >&2; exit 1; }
if [ ! -d "$WINEPREFIX/drive_c/windows/mono/mono-2.0" ]; then
  wine msiexec /i "$(winepath -w "$mono")" /q
fi
# 前面 wineboot/msiexec 的写入都还在 wineserver 内存里，system.reg 要等会话收尾才落盘；
# 而 set-dpi 按这个文件判断 prefix 是否存在，所以先收尾一次（有上限，起不来也不挂死）。
timeout 30 wineserver -w ||
  echo "警告：$WINEPREFIX 的 wine 会话 30s 内没退干净（wineserver -w 退出码 $?），注册表可能尚未落盘" >&2

# DPI 也是逐 prefix 的注册表状态（LogPixels）。放在这里而不是 setup-prefix：setup-runtimes 才是
# "离线装配 prefix"的入口，单独跑也生效；默认 168 对齐桌面 1.75 缩放。
"$REPO/scripts/set-dpi.sh"
echo "DXVK 与 wine-mono 已装到 $WINEPREFIX"
