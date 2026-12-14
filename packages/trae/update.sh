#! /usr/bin/env nix-shell
#! nix-shell -i bash --pure -p nix curl cacert jq

# 把本包的版本号与固定输出哈希升到上游最新。
#
# 版本只能问官网的 native manifest：CDN 上是纯版本号路径，没有任何 latest 别名
# （stable/latest 直接 404），而 trae.cn 下载页是 SPA，HTML 里也没有版本号。
# 这个接口就是下载页 JS 自己调的，返回各平台安装包的完整 URL。
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")"

readonly manifest_url="https://api.trae.cn/icube/api/v1/native/version/trae/cn/latest"
readonly pkg_file="default.nix"
# 只有 cn 区落在国内 CDN；sg/va/usttp 给的是 trae.ai 域名，跨境下载不稳
readonly region="cn"

url=$(curl -fsSL --max-time 60 "$manifest_url" \
  | jq -r --arg region "$region" '.data.manifest.linux.download[] | select(.region == $region) | .["x64.deb"]')
[[ -n $url && $url != null ]] || {
  echo "manifest 里没有 ${region} 区的 x64.deb（拿到：${url}）" >&2
  exit 1
}

# 包内 version 取 URL 里的构建号：manifest 的 version 字段（3.4.36）与 deb 的 control
# Version（1.107.1）都是另一套号，只有构建号既出现在 URL 里、又随 URL 变。
version=$(sed -E 's#.*/stable/([^/]+)/linux/.*#\1#' <<<"$url")
[[ $version =~ ^[0-9]+(\.[0-9]+)+$ ]] || {
  echo "从 URL 里解析不出构建号：${url}" >&2
  exit 1
}
current=$(sed -nE 's/^  version = "([^"]+)";$/\1/p' "$pkg_file")
[[ -n $current ]] || {
  echo "在 ${pkg_file} 里找不到 version 行" >&2
  exit 1
}

if [[ $version == "$current" ]]; then
  echo "trae 已是最新：$version"
  exit 0
fi
# 上游换 stable 分支或回滚时会给出更低的构建号，静默降级等于把能用的包换坏
if [[ $(printf '%s\n%s\n' "$version" "$current" | sort -V | tail -1) != "$version" ]]; then
  echo "上游最新构建 $version 低于当前 $current，疑似回退，确认后手改" >&2
  exit 1
fi

# 用 awk 而不是 sed：SRI 里的 + / = 在 sed 的替换串里有特殊含义，awk 的 print 不做二次解析。
# 两处计数必须各为 1，否则是脚本与包文件的格式已经对不上，此时宁可报错也不能写坏包定义。
rewrite() { # $1=version $2=hash $3=输出文件
  awk -v v="$1" -v h="$2" '
    /^  version = "[^"]*";$/ { print "  version = \"" v "\";"; vn++; next }
    /^    hash = "sha256-[^"]*";$/ { print "    hash = \"" h "\";"; hn++; next }
    { print }
    END {
      if (vn != 1 || hn != 1) {
        printf "version 行 %d 处、hash 行 %d 处（应各 1 处）\n", vn, hn > "/dev/stderr"
        exit 1
      }
    }
  ' "$pkg_file" >"$3"
}

# 先空跑校验格式：prefetch 要下 400MB 的 deb，格式对不上时不该先付这笔钱
rewrite "$version" sha256-format-only /dev/null

# prefetch-file 顺带把 deb 落到 store：名字与 fetchurl 的 name 相同，随后的 nix build 不再重下
hash=$(nix store prefetch-file --json --hash-type sha256 "$url" | jq -r .hash)
# 这个哈希要拼进 Nix 源码的字符串字面量，只认 SRI 的字符集；顺带挡住 awk -v 对反斜杠转义的解释
[[ $hash =~ ^sha256-[A-Za-z0-9+/]+={0,2}$ ]] || {
  echo "预取到的哈希不是合法 SRI：${hash}（url：${url}）" >&2
  exit 1
}

# 临时文件必须与包定义同目录：跨文件系统时 mv 会先截断目标再逐块复制，中断即留下半成品包定义。
tmp=$(mktemp -- ".${pkg_file}.XXXXXX")
trap 'rm -f "$tmp"' EXIT
rewrite "$version" "$hash" "$tmp"
# mktemp 建的是 0600，mv 会把权限一并带过去；权限位不在 git 里，丢了不会有任何提示
chmod --reference="$pkg_file" "$tmp"
mv "$tmp" "$pkg_file"

echo "trae：$current → $version"
echo "url：$url"
echo "hash：$hash"
echo "接着跑 nix build .#trae 验证 deb 布局未变"
