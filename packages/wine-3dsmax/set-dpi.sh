#!/usr/bin/env bash
# Windows 侧的 UI 缩放只认一个口径：HKCU\Control Panel\Desktop\LogPixels（winecfg「显示」页的
# DPI 滑杆写的就是它）。Wine 用它当整机 DPI——GetDeviceCaps(LOGPIXELSX) 与 GetDpiForSystem 都来自
# 这个值，显示器源也按它上报。默认 96，在 1.75 缩放的桌面上 Max 的界面会显得很小，故取 168。
#
# 只有声明了 DPI 感知的程序才拿得到非 96 的值：不感知的进程按 Windows 语义固定 96（由系统拉伸），
# 所以这里设了不等于所有窗口都会变大——3ds Max 是感知的，会跟着走。
#
# 新值对新起的进程立刻生效（每个进程启动时从注册表读），已经在跑的应用要重启才看到变化。
#
# 用法：set-dpi.sh [96..480]（默认 168）
set -euo pipefail
here=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
source "$here/env.sh"

dpi=${1:-168}
if [[ ! $dpi =~ ^[0-9]+$ ]] || ((10#$dpi < 96 || 10#$dpi > 480)); then
  echo "用法: wine-3dsmax set-dpi [96..480]（默认 168）" >&2
  exit 2
fi
# 归一成十进制：wine reg 的 /d 按十进制解析（只有 0x 前缀才当十六进制），所以 0168 写进去就是 168；
# 这里把提示与写入统一成同一个规范值，免得日志里显示 0168、注册表里是 0xa8。
dpi=$((10#$dpi))

[ -f "$WINEPREFIX/system.reg" ] || {
  echo "prefix 不存在：$WINEPREFIX（先跑 wine-3dsmax setup-prefix）" >&2
  exit 1
}

wine reg add 'HKCU\Control Panel\Desktop' /v LogPixels /t REG_DWORD /d "$dpi" /f >/dev/null

# 注册表改动要等 wineserver 退出才落盘。-w 等的是"所有 wine 进程退出"，Max 开着就等不到；
# 值本身已在会话内存里（下次启动照样读到），所以超时只提示、不当失败。
timeout 15 wineserver -w ||
  echo "警告：$WINEPREFIX 的 wine 会话 15s 内没退干净（wineserver -w 退出码 $?），DPI 值可能尚未落盘（本会话内仍已生效）。" >&2
echo "Windows DPI 已设为 $dpi（已运行的 3ds Max 需重启才生效）"
