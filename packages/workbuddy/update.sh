#! /usr/bin/env nix-shell
#! nix-shell -i bash --pure -p nix curl cacert jq

# 把本包的版本号、下载文件名与固定输出哈希升到上游最新。
#
# 官网下载页 JS 调的就是这个 JSON 接口：返回 version、完整 deb URL 与 sha256hash。
# 文件名后缀不能从 version 推出，故 asset 行要随 URL 一起改写；哈希由 sha256 转成 SRI，
# 不必先下载 400 多 MB 的 deb。
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")"

readonly manifest_url="https://www.workbuddy.cn/v2/update?platform=workbuddy-linux-x64-deb"
readonly asset_prefix="https://download.codebuddy.cn/workbuddy/saas/linux-x64-deb/"
readonly pkg_file="default.nix"

manifest=$(curl -fsSL --max-time 60 -H 'Referer: https://www.workbuddy.cn/' "$manifest_url")
version=$(jq -r '.version' <<<"$manifest")
url=$(jq -r '.url' <<<"$manifest")
sha256hex=$(jq -r '.sha256hash' <<<"$manifest")
[[ $version =~ ^[0-9]+(\.[0-9]+)+$ ]] || {
  echo "接口返回的版本号不合法：${version}" >&2
  exit 1
}
[[ $url == "${asset_prefix}"* && $url == *.deb ]] || {
  echo "接口返回的 deb URL 不符合预期：${url}" >&2
  exit 1
}
asset=$(basename "$url")
[[ $asset == "WorkBuddy-linux-x64-deb-${version}-"*.deb ]] || {
  echo "deb 文件名与版本号对不上：${asset}" >&2
  exit 1
}
[[ $sha256hex =~ ^[0-9a-fA-F]{64}$ ]] || {
  echo "接口返回的 sha256 不合法：${sha256hex}" >&2
  exit 1
}

current=$(sed -nE 's/^  version = "([^"]+)";$/\1/p' "$pkg_file")
[[ -n $current ]] || {
  echo "在 ${pkg_file} 里找不到 version 行" >&2
  exit 1
}

if [[ $version == "$current" ]]; then
  echo "workbuddy 已是最新：$version"
  exit 0
fi
# 上游回滚时会给出更低的版本号，静默降级等于把能用的包换坏
if [[ $(printf '%s\n%s\n' "$version" "$current" | sort -V | tail -1) != "$version" ]]; then
  echo "上游最新版本 $version 低于当前 $current，疑似回退，确认后手改" >&2
  exit 1
fi

# 用 awk 而不是 sed：SRI 里的 + / = 在 sed 的替换串里有特殊含义，awk 的 print 不做二次解析。
# 三处计数必须各为 1，否则是脚本与包文件的格式已经对不上，此时宁可报错也不能写坏包定义。
rewrite() { # $1=version $2=asset $3=hash $4=输出文件
  awk -v v="$1" -v a="$2" -v h="$3" '
    /^  version = "[^"]*";$/ { print "  version = \"" v "\";"; vn++; next }
    /^  asset = "[^"]*";$/ { print "  asset = \"" a "\";"; an++; next }
    /^    hash = "sha256-[^"]*";$/ { print "    hash = \"" h "\";"; hn++; next }
    { print }
    END {
      if (vn != 1 || an != 1 || hn != 1) {
        printf "version 行 %d 处、asset 行 %d 处、hash 行 %d 处（应各 1 处）\n", vn, an, hn > "/dev/stderr"
        exit 1
      }
    }
  ' "$pkg_file" >"$4"
}

hash=$(nix hash convert --hash-algo sha256 --to sri "$sha256hex")
# 这个哈希要拼进 Nix 源码的字符串字面量，只认 SRI 的字符集；顺带挡住 awk -v 对反斜杠转义的解释
[[ $hash =~ ^sha256-[A-Za-z0-9+/]+={0,2}$ ]] || {
  echo "转换出的哈希不是合法 SRI：$hash" >&2
  exit 1
}

# 先空跑校验格式，格式对不上时不写坏包定义
rewrite "$version" "$asset" sha256-format-only /dev/null

# 临时文件必须与包定义同目录：跨文件系统时 mv 会先截断目标再逐块复制，中断即留下半成品包定义。
tmp=$(mktemp -- ".${pkg_file}.XXXXXX")
trap 'rm -f "$tmp"' EXIT
rewrite "$version" "$asset" "$hash" "$tmp"
# mktemp 建的是 0600，mv 会把权限一并带过去；权限位不在 git 里，丢了不会有任何提示
chmod --reference="$pkg_file" "$tmp"
mv "$tmp" "$pkg_file"

echo "workbuddy：$current → $version"
echo "url：$url"
echo "hash：$hash"
echo "接着跑 nix build .#workbuddy 验证 deb 布局未变"
