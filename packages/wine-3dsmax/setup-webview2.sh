#!/usr/bin/env bash
# 3ds Max 的几个面板（资产浏览器等）靠 WebView2 渲染，缺 Runtime 时表现为空白窗口而不是报错。
# 上游这一阶段只写 wine 侧的兼容覆盖，前提是 setup-prefix 已从安装介质装好 Runtime；这里补上
# "没有就装"：按 安装介质 → XDG cache → 联网 取微软的 standalone 安装包，装完再把写覆盖的
# 正文交还给上游脚本（打包时改名为 setup-webview2-upstream.sh）。
#
# "没有就装"只服务于**已有 prefix 的修复**：setup-prefix 装 VC++/.NET 仍硬依赖安装介质，
# 没有介质的机器连 prefix 都建不出来，这里根本走不到，别指望它能让新机器零介质起步。
#
# 安装包不在 Nix 里锁 hash，是因为官方 fwlink 指向的 evergreen 内容随版本滚动，
# fetchurl 的定值 hash 会在微软发新版当天炸掉整个 flake 求值；改为运行时取、验签、缓存复用。
# 两个调试开关：WEBVIEW2_URL 换下载地址（给了它就跳过介质与旧缓存，见 resolve_installer），
# WEBVIEW2_INSTALLER 直接指定本地安装包（仍要过验签）。
set -euo pipefail
here=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
source "$here/env.sh"
# 收干会话前要确认没有 3ds Max 在跑（wineserver -k 会连带结束同 prefix 的所有实例）。
source "$here/procscan.sh"
# 解析 reg 输出时只关心 ASCII 值行：C locale 下 wine 的错误信息不会变成 GBK 字节灌进管道。
export LC_ALL=C

# Microsoft 的检测口径（Learn「Distribute your app…」）：64 位系统读 WOW6432Node 下的 HKLM（整机装）
# 与 HKCU（当前用户装），32 位系统读 HKLM\Software。三个都查，命中即可。
CLIENT_GUID='{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
KEYS=(
  "HKLM\\Software\\WOW6432Node\\Microsoft\\EdgeUpdate\\Clients\\$CLIENT_GUID"
  "HKLM\\Software\\Microsoft\\EdgeUpdate\\Clients\\$CLIENT_GUID"
  "HKCU\\Software\\Microsoft\\EdgeUpdate\\Clients\\$CLIENT_GUID"
)
INSTALLER_NAME='MicrosoftEdgeWebView2RuntimeInstallerX64.exe'
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/wine-3dsmax"
# 固定 fwlink：p/?LinkId=2124701 = Evergreen Standalone Installer (x64)。
DEFAULT_URL='https://go.microsoft.com/fwlink/p/?LinkId=2124701'
URL="${WEBVIEW2_URL:-$DEFAULT_URL}"
# 缓存名带 URL 的短哈希：显式换 URL 时不能复用上一次的缓存，否则"换了地址、装的还是旧包"。
# 默认地址沿用原文件名，免得已经下好的那份（约 300 MB）作废。
if [ "$URL" = "$DEFAULT_URL" ]; then
  CACHE_FILE="$INSTALLER_NAME"
else
  CACHE_FILE="${INSTALLER_NAME%.exe}-$(printf '%s' "$URL" | sha256sum | cut -c1-8).exe"
fi
LOG="$LOGS/webview2.log"

reg_val() { # reg_val <key> <value name>：值不存在时输出空串（reg 自身退非零，故吞掉）
  # 值本身可能带空格（location 就是 "C:\Program Files (x86)\…"），所以剥掉行首缩进与
  # "name REG_TYPE" 两段后整行原样输出，不能按字段取 $3。
  # 值名按**整词**、不区分大小写比较：注册表名本身大小写不敏感、输出保留写入时的写法，
  # 逐字前缀比较会把 `Location` 判成不存在，也能把 `pvfoo` 误当成 `pv`。
  # 失败一律收敛成"值不存在"（键/值缺席时 reg 退非零）：兜在函数里而不是调用点，
  # 以后新增调用忘写 `|| true` 也不会被 set -e 整段掐掉。
  wine reg query "$1" /v "$2" 2>/dev/null | tr -d '\r' | awk -v n="$2" '
    {
      line = $0
      sub(/^[ \t]+/, "", line)
      if (!match(line, /^[^ \t]+/)) next
      if (tolower(substr(line, RSTART, RLENGTH)) != tolower(n)) next
      line = substr(line, RSTART + RLENGTH)
      sub(/^[ \t]+/, "", line)
      sub(/^REG_[A-Za-z_]+[ \t]+/, "", line)
      print line
      exit
    }' || true
}

# 注册表里的 C:\... 换成 prefix 内的真实路径，用来识别"登记了但目录不在"的脏状态。
unix_path() {
  local p=${1//\\//}
  case $p in
    [Cc]:*) printf '%s\n' "$WINEPREFIX/drive_c${p:2}" ;;
    [Zz]:*) printf '%s\n' "${p:2}" ;;
    *) printf '%s\n' "$p" ;;
  esac
}

# 只认"注册表有版本 + 该版本目录里真有 msedgewebview2.exe"：残留键若只查注册表判成已装，
# 后面 3ds Max 打开面板会白屏，比直接重装更费事。
installed_version() {
  local key pv loc dir stale=()
  for key in "${KEYS[@]}"; do
    pv=$(reg_val "$key" pv)
    [[ -n $pv && $pv != 0.0.0.0 ]] || continue
    loc=$(reg_val "$key" location)
    # 少数装法不写 location，退回微软默认安装路径再验一次，避免"每跑一次都判未装、反复重装"。
    [ -n "$loc" ] || loc='C:\Program Files (x86)\Microsoft\EdgeWebView\Application'
    # 微软只把 pv 定为检测项，location 的写法没有定义：它可能指到 Application（要拼 $pv），也可能
    # 直接指到版本目录。两种都试——写死一种，另一种就会被判成"未装"进而每次重装。
    base=$(unix_path "$loc")
    for dir in "$base/$pv" "$base"; do
      [ -f "$dir/msedgewebview2.exe" ] && {
        printf '%s\n' "$pv"
        return 0
      }
    done
    # 两个候选都试过、都没命中，告警里就把这两条都写出来：只记"拼版本"那条时，
    # location 本身带版本的机器会被引去一个双重版本、其实没参与判定的目录。
    stale+=("$pv（试过 $base/$pv 与 $base）")
  done
  # 三个候选键都没验过才吭声：只要有一个键健康，残留键的告警就别和后面的"已安装"并排出现
  # （否则两行连读会被当成装了两份）。
  if [ ${#stale[@]} -gt 0 ]; then
    # 三个候选键常指向同一份失效安装：同一路径只留一条，别把同一条重复念三遍。
    local summary
    summary=$(printf '%s\n' "${stale[@]}" | sort -u | paste -sd ' ' -)
    echo "注册表登记了 WebView2，但目录里没有 msedgewebview2.exe，按未安装处理：$summary" >&2
  fi
  return 1
}

# 取安装包：显式文件 > 安装介质（只有没设 WEBVIEW2_URL 时）> 已有缓存 > 联网。
# 前几处都在本地，离线时不必等网络超时；缓存按 URL 分名，换地址不会命中旧包。
resolve_installer() {
  local media="$MAXSRC/3rdParty/x64/WebView2/$INSTALLER_NAME"
  local cached="$CACHE_DIR/$CACHE_FILE"
  local rc

  if [ -n "${WEBVIEW2_INSTALLER:-}" ]; then
    [ -f "$WEBVIEW2_INSTALLER" ] || {
      echo "WEBVIEW2_INSTALLER 指向的文件不存在：$WEBVIEW2_INSTALLER" >&2
      return 1
    }
    printf '%s\n' "$WEBVIEW2_INSTALLER"
    return 0
  fi
  # 显式给了 WEBVIEW2_URL 就只认它：介质那份是随安装光盘来的，继续拿会让人以为"换了地址却没生效"。
  if [ -z "${WEBVIEW2_URL:-}" ] && [ -f "$media" ]; then
    printf '%s\n' "$media"
    return 0
  fi
  [ -f "$cached" ] && { printf '%s\n' "$cached"; return 0; }

  # 这条提示必须走 stderr：函数被 $( ) 捕获，stdout 只能有安装包路径。
  mkdir -p "$CACHE_DIR"
  echo "本地没有 WebView2 安装包，下载：$URL" >&2
  # 先落 .part 再改名：半截文件不会被下次运行当成有效安装包拿去验签；下载失败就地清掉，
  # 否则一次中断会在 cache 里留 300 MB 没人认领的残片（下次走到这里也会直接重下，残片永远用不上）。
  # 不设 `--max-time`：294MB 在慢链路上本来就要几十分钟，硬上限会把正常下载掐断。
  # `--speed-limit/--speed-time` 只治"连上了但不再发数据"（低于 1KB/s 持续 60s 判停滞）；
  # `--proto` 连初始 URL 一起锁死（否则 WEBVIEW2_URL 设成 http:// 就是明文拉包），
  # `--proto-redir` 另行收紧重定向，两条都只放行 https。
  curl --fail --location --silent --show-error --retry 3 \
    --proto '=https' --proto-redir '=https' \
    --connect-timeout 30 \
    --speed-limit 1024 --speed-time 60 \
    -o "$cached.part" "$URL" || {
    rc=$?
    rm -f "$cached.part"
    echo "下载 WebView2 安装包失败（curl exit $rc）：$URL" >&2
    echo "  检查网络，或用 WEBVIEW2_URL 换地址、WEBVIEW2_INSTALLER 指定本地安装包。" >&2
    return 1
  }
  mv "$cached.part" "$cached"
  printf '%s\n' "$cached"
}

# 下载物的完整性只靠微软签名背书（URL 与 CDN 都不可控）；验不过就当文件被换过，不许装。
# 判据是 sigcheck.exe 的 WinVerifyTrust 结果（信任链 + 摘要，离线可判）。它是本仓 tools/sigcheck.c
# 编出来的小工具，**不是** Sysinternals 的同名程序：下面两处解析（`OK ` 前缀、`signer: … (issuer: …)`）
# 只认自家输出，换工具就得同步改解析。它还会打印签名者名称，
# 但新 prefix 上 wine 的 CryptQueryObject 常取不到（返回 <none: …>），故名称只作加强校验：
# 取到就必须是 Microsoft Corporation，取不到不拦（信任链那一关已经过了）。
verify_installer() {
  local out signer
  [ -f "$REPO/tools/sigcheck.exe" ] || {
    echo "缺 $REPO/tools/sigcheck.exe，无法验签（包不完整）" >&2
    return 1
  }
  out=$(wine "$REPO/tools/sigcheck.exe" "$(winepath -w "$1")" 2>&1) || true
  grep -q '^OK ' <<<"$out" || {
    echo "安装包签名校验未通过：$out" >&2
    return 1
  }
  signer=$(sed -n 's/^ *signer: \(.*\)  (issuer:.*/\1/p' <<<"$out" | head -1)
  if [ -n "$signer" ] && [ "$signer" != 'Microsoft Corporation' ]; then
    echo "安装包签名者不是 Microsoft Corporation：$signer" >&2
    return 1
  fi
  [ -n "$signer" ] || echo "（wine 读不到签名者名称，按信任链校验结果处理）" >&2
}

# 收干本 prefix 的 wine 会话，让注册表确定落盘。wineserver -w 等的是"所有 wine 进程退出"：
# WebView2 安装器装完会留下常驻的 MicrosoftEdgeUpdate.exe（/c、/handoff），这一趟等它等于等不到，
# 所以只给 15s 宽限；超时且机器上没有 3ds Max 在跑时直接收干（SIGINT → 服务器在 close_socket_timeout
# 里 flush_registry() 后退出，写入因此落盘）。
# 两个例外都不静默：锁被占住约 10s 不退时 wineserver 会升级 SIGKILL，那条路径不落盘——随后起的
# 新 server 从 .reg 读版本会读空，脚本响亮退出；有 3ds Max 在跑时不动手，那一趟读版本走的是活着的
# server（内存态），照常报"已安装"，落盘交给用户随后的 kill，或 wineserver 每 30s 的周期保存
# （server/registry.c 的 save_period，只写改动过的分支）。
# 爆炸半径：wineserver -k 会连带结束同 prefix 的其它 wine 实例。本仓约定 ~/.wine-3dsmax 是单用途
# 前缀，且 procscan 按进程名扫全机、判不了归属，所以这只是"没看到 3ds Max 就当作安全"的启发式。
settle_prefix() {
  # 3ds Max 在跑时会话本来就不会退：先判再等，省掉 15s 空等，也让告警尽早出现。
  if [[ -n $(procscan_pids 3dsmax.exe) ]]; then
    echo "警告：机器上有 3ds Max 在跑，不自动收干 $WINEPREFIX 的会话；注册表可能尚未落盘。" >&2
    echo "      关掉实例后执行 wine-3dsmax kill 收干，再重跑 wine-3dsmax setup-webview2。" >&2
    return 0
  fi
  timeout 15 wineserver -w && return 0
  echo "收干 $WINEPREFIX 的 wine 会话（安装器留下的 EdgeUpdate 常驻进程不会自己退）" >&2
  local status=0
  wineserver -k 2>/dev/null || status=$?
  # 1 = 本来就没有会话（kill_lock_owner 无锁可杀 → wineserver exit 1）：超时那一瞬它自己退了正是
  # 这个分支，不是失败；让它冒出去，set -e 会把整步变成无消息的 exit 1。口径同 wine-3dsmax.sh 的 cleanup。
  ((status == 0 || status == 1)) || echo "wineserver -k 返回 $status：$WINEPREFIX 可能没收干" >&2
}

# 安装器自己的退出码在 wine 下不可信（同名版本已装、WOW64 与组件注册失败都可能是 0），
# 装完一律以注册表探测为准。
install_runtime() {
  echo "安装 WebView2：$1（日志 $LOG）"
  wine "$1" /silent /install 2>&1 | tee -a "$LOG" || true
  settle_prefix
}

[ -f "$WINEPREFIX/system.reg" ] || {
  echo "prefix 不存在：$WINEPREFIX（先跑 wine-3dsmax setup-prefix）" >&2
  exit 1
}
mkdir -p "$LOGS" "$CACHE_DIR"

if pv=$(installed_version); then
  echo "WebView2 已安装：$pv"
else
  # 安装器会替换 msedgewebview2.exe：3ds Max 开着时换运行时文件，会把半装状态留给活着的实例，
  # 而安装器退出码又不可信（见 install_runtime 的注释）。判据与 settle_prefix 同源——按进程名扫
  # 全机、判不了归属，宁可让人先关窗口，也别在活的 prefix 里换文件。
  if [[ -n $(procscan_pids 3dsmax.exe) ]]; then
    echo "3ds Max 正在运行：先关掉窗口再跑 setup-webview2（安装器会替换 WebView2 运行时文件）。" >&2
    exit 1
  fi
  installer=$(resolve_installer)
  # 缓存那份是唯一"我们能重取"的来源：验签失败说明文件坏了或被换过，删掉重下一次即可自愈，
  # 否则每次运行都死在同一处。介质与 WEBVIEW2_INSTALLER 是人给的输入，验不过就地失败，不替人删。
  if ! verify_installer "$installer"; then
    if [ "$installer" != "$CACHE_DIR/$CACHE_FILE" ]; then
      exit 1 # 原因已由 verify_installer 打印
    fi
    echo "缓存的安装包验签失败，删除后重新下载：$installer" >&2
    rm -f "$installer"
    installer=$(resolve_installer)
    verify_installer "$installer" # 再失败就照旧响亮退出
  fi
  install_runtime "$installer"
  pv=$(installed_version) || {
    echo "安装后仍读不到 WebView2 版本，细节见 $LOG" >&2
    echo "  注册表可能还没落盘（收干被升级成 SIGKILL，或上面有未收干的警告）：wine-3dsmax kill 后重跑本命令。" >&2
    exit 1
  }
  echo "WebView2 已安装：$pv"
fi

# 写覆盖的正文交给上游同名脚本（打包时改名保留为 setup-webview2-upstream.sh）：内容是
# HKCU\Environment 的启动参数与 msedgewebview2.exe 的 DllOverrides，属于上游要维护的兼容知识，
# 复制一份到自己脚本里只会让两处慢慢漂开。
# 它末尾那句 `wineserver -w` 在残留服务不退时会一直等（实测挂过 40 分钟），而覆盖多半早已写入；
# 但上游也可能卡在更早的 wine 调用上（prefix 被别的实例锁住），那时一步都没写。两种情形从外面
# 分不开，所以超时只提示、不判失败，提示里两种可能都说到并给出重跑办法；真失败（非 124）照常响亮退出。
# 上限 120s 而不是贴着 wineserver 给的 30s：这里的计时把上游的两次 `wine` 调用也一起算了，
# 冷 prefix 上首次启动就要十几秒，压太紧会把"覆盖还没写完"误报成"只是没落盘"。
upstream="$REPO/scripts/setup-webview2-upstream.sh"
if timeout 120 "$upstream" "$@"; then
  echo "WebView2 参数与 DLL 覆盖已写入 $WINEPREFIX"
else
  status=$?
  if [ "$status" -eq 124 ]; then
    echo "警告：120s 内没等到上游收尾。两种可能：写覆盖早已写入、只是 $WINEPREFIX 的注册表没落盘；" >&2
    echo "      或者一步都没写——上游卡在它自己的 wine 调用上（prefix 被别的实例锁住时会出现）。" >&2
    echo "      确认该 prefix 里没有 3ds Max 在跑后执行 wine-3dsmax kill 收干，再重跑 wine-3dsmax setup-webview2。" >&2
  else
    echo "上游脚本 $upstream 失败（exit $status）" >&2
    exit "$status"
  fi
fi
