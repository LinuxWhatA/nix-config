#!/usr/bin/env bash
# 3ds Max 的 UI 语言由注册表判定：CurrentLanguage/DefaultLanguage 只是结论，真正让应用认可某语言
# 「已安装」的是 LanguagesInstalled 下的语言子键（LangSubDir/LCID/UIName 三项齐全）。缺它时应用
# 每次都判定 ENU 并把 CurrentLanguage 写回 ENU：原生资源（顶部菜单、渲染设置）走英文，.NET/WPF
# 面板跟随系统区域走中文，于是中英混杂。这里按已安装的版本键补齐 CHS/ENU 两条条目再指定当前语言，
# 两种语言都留活口，切回来不用重跑安装。
#
# 用法：set-ui-language.sh [chs|enu]（默认 chs）
set -euo pipefail
here=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
source "$here/env.sh"
source "$here/procscan.sh"

case "${1:-chs}" in
  chs | CHS | zh-CN) want=CHS ;;
  enu | ENU | en-US) want=ENU ;;
  *)
    echo "用法: wine-3dsmax set-ui-language [chs|enu]" >&2
    exit 2
    ;;
esac

# prefix 缺失时 wine 会顺手建一个空 prefix，这里宁可响亮失败。
[ -f "$WINEPREFIX/system.reg" ] || {
  echo "prefix 不存在：$WINEPREFIX（先 wine-3dsmax setup-prefix）" >&2
  exit 1
}

# 应用退出时会按内存里的判定重写 CurrentLanguage，运行中写入等于白改，故有实例在跑就拒绝。
if [[ -n $(procscan_pids 3dsmax.exe) ]]; then
  echo "3ds Max 正在运行：关掉窗口后重跑（它会用内存里的语言判定覆盖这里的写入）" >&2
  exit 1
fi

mapfile -t versions < <(
  wine reg query 'HKLM\Software\Autodesk\3dsMax' |
    sed -n 's/^HKEY_LOCAL_MACHINE\\Software\\Autodesk\\3dsMax\\\([0-9][0-9.]*\)[[:space:]]*$/\1/p'
)
[ "${#versions[@]}" -gt 0 ] || {
  echo "注册表里没有 3ds Max 版本键（HKLM\\Software\\Autodesk\\3dsMax\\<版本>）：先装 3ds Max" >&2
  exit 1
}

put() { wine reg add "$1" /v "$2" /t "$3" /d "$4" /f >/dev/null; }

# 语言子键与 LCID 一一对应；两个语言都写，切回去时 LanguagesInstalled 不会缺条目。
for v in "${versions[@]}"; do
  root="Software\\Autodesk\\3dsMax\\$v"
  for entry in 'CHS|zh-CN|0x804|Simplified Chinese' 'ENU|en-US|0x409|English (United States)'; do
    IFS='|' read -r tag dir lcid name <<<"$entry"
    for hive in HKLM HKCU; do
      put "$hive\\$root\\LanguagesInstalled\\$tag" LangSubDir REG_SZ "$dir"
      put "$hive\\$root\\LanguagesInstalled\\$tag" LCID REG_DWORD "$lcid"
      put "$hive\\$root\\LanguagesInstalled\\$tag" UIName REG_SZ "$name"
    done
  done
  put "HKCU\\$root" CurrentLanguage REG_SZ "$want"
  put "HKCU\\$root" DefaultLanguage REG_SZ "$want"
  echo "$v -> $want"
done

# 回读而不是回显参数：确认应用下次启动读到的就是这个值。
for v in "${versions[@]}"; do
  wine reg query "HKCU\\Software\\Autodesk\\3dsMax\\$v" /v CurrentLanguage |
    sed -n 's/^[[:space:]]*CurrentLanguage[[:space:]]*REG_SZ[[:space:]]*/当前语言：/p'
done
