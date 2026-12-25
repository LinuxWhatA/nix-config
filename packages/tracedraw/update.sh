#! /usr/bin/env nix-shell
#! nix-shell -i bash --pure -p nix curl cacert jq

# 把本包的版本号与三处固定输出哈希（release tarball、desktop、图标）升到上游最新。
#
# 版本取自 GitHub Releases 的 latest 接口（非 prerelease）。tarball 用 fetchurl 锁定
# 压缩包本身的 sha256，接口资产的 digest 可直接转成 SRI，不必先下载 65MB 的 tar.gz
# 去算解包后的 NAR 哈希；desktop 与图标按 tag 从源码 raw URL 取，没有 digest 字段，
# 仍下载这两个小文件现算。
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")"

readonly repo="tracedraw/tracedraw"
readonly api_url="https://api.github.com/repos/${repo}/releases/latest"
readonly pkg_file="default.nix"

release=$(curl -fsSL --max-time 60 "$api_url")
[[ $(jq -r '.prerelease' <<<"$release") == "false" ]] || {
  echo "latest 接口返回的是预发布版本，与其预期不符" >&2
  exit 1
}
tag=$(jq -r '.tag_name' <<<"$release")
version=${tag#v}
[[ $tag == v"$version" && $version =~ ^[0-9]+(\.[0-9]+)+$ ]] || {
  echo "接口返回的 tag 不合法：${tag}" >&2
  exit 1
}

asset="tracedraw-${version}-linux-x86_64.tar.gz"
url=$(jq -r --arg name "$asset" '.assets[] | select(.name == $name) | .browser_download_url' <<<"$release")
count=$(jq --arg name "$asset" '[.assets[] | select(.name == $name)] | length' <<<"$release")
[[ $count == 1 ]] || {
  echo "资产 ${asset} 有 ${count} 个（应为 1 个）" >&2
  exit 1
}
[[ $url == "https://github.com/${repo}/releases/download/${tag}/${asset}" ]] || {
  echo "资产 URL 不符合预期：${url}" >&2
  exit 1
}
digest=$(jq -r --arg name "$asset" '.assets[] | select(.name == $name) | .digest' <<<"$release")
sha256hex=${digest#sha256:}
[[ $digest == sha256:* && $sha256hex =~ ^[0-9a-f]{64}$ ]] || {
  echo "接口返回的资产 digest 不合法：${digest}" >&2
  exit 1
}
desktop_url="https://raw.githubusercontent.com/${repo}/${tag}/packaging/linux/tracedraw.desktop"
icon_url="https://raw.githubusercontent.com/${repo}/${tag}/assets/icon/tracedraw-256.png"

current=$(sed -nE 's/^  version = "([^"]+)";$/\1/p' "$pkg_file")
[[ -n $current ]] || {
  echo "在 ${pkg_file} 里找不到 version 行" >&2
  exit 1
}

if [[ $version == "$current" ]]; then
  echo "tracedraw 已是最新：$version"
  exit 0
fi
# 上游回滚时会给出更低的版本号，静默降级等于把能用的包换坏
if [[ $(printf '%s\n%s\n' "$version" "$current" | sort -V | tail -1) != "$version" ]]; then
  echo "上游最新版本 $version 低于当前 $current，疑似回退，确认后手改" >&2
  exit 1
fi

# 用 awk 而不是 sed：SRI 里的 + / = 在 sed 的替换串里有特殊含义，awk 的 print 不做二次解析。
# 三处 fetch 块各自认领自己的 hash，不按出现顺序盲替换；计数必须各为 1，否则是脚本与包文件
# 的格式已经对不上，此时宁可报错也不能写坏包定义。
rewrite() { # $1=version $2=tarball hash $3=desktop hash $4=icon hash $5=输出文件
  awk -v v="$1" -v th="$2" -v dh="$3" -v ih="$4" '
    /^  version = "[^"]*";$/ { print "  version = \"" v "\";"; vn++; next }
    /^  tarball = fetchurl \{$/ { sec = "tarball" }
    /^  desktopFile = fetchurl \{$/ { sec = "desktop" }
    /^  icon = fetchurl \{$/ { sec = "icon" }
    /^    hash = "sha256-[^"]*";$/ {
      if (sec == "tarball") { print "    hash = \"" th "\";"; tn++; next }
      if (sec == "desktop") { print "    hash = \"" dh "\";"; dn++; next }
      if (sec == "icon") { print "    hash = \"" ih "\";"; inn++; next }
      printf "第 %d 行 hash 不在已知的 fetch 块里，包定义格式已变\n", NR > "/dev/stderr"
      exit 1
    }
    { print }
    END {
      if (vn != 1 || tn != 1 || dn != 1 || inn != 1) {
        printf "version 行 %d 处、tarball hash %d 处、desktop hash %d 处、icon hash %d 处（应各 1 处）\n", vn, tn, dn, inn > "/dev/stderr"
        exit 1
      }
    }
  ' "$pkg_file" >"$5"
}

# 先空跑校验格式：prefetch 要下载两个小文件，格式对不上时不该先付这笔钱
rewrite "$version" sha256-format-only sha256-format-only sha256-format-only /dev/null

hash=$(nix hash convert --hash-algo sha256 --to sri "$sha256hex")
desktop_hash=$(nix store prefetch-file --json --hash-type sha256 "$desktop_url" | jq -r .hash)
icon_hash=$(nix store prefetch-file --json --hash-type sha256 "$icon_url" | jq -r .hash)

# 这些哈希要拼进 Nix 源码的字符串字面量，只认 SRI 的字符集；顺带挡住 awk -v 对反斜杠转义的解释
for h in "$hash" "$desktop_hash" "$icon_hash"; do
  [[ $h =~ ^sha256-[A-Za-z0-9+/]+={0,2}$ ]] || {
    echo "预取到的哈希不是合法 SRI：${h}" >&2
    exit 1
  }
done

# 临时文件必须与包定义同目录：跨文件系统时 mv 会先截断目标再逐块复制，中断即留下半成品包定义。
tmp=$(mktemp -- ".${pkg_file}.XXXXXX")
trap 'rm -f "$tmp"' EXIT
rewrite "$version" "$hash" "$desktop_hash" "$icon_hash" "$tmp"
# mktemp 建的是 0600，mv 会把权限一并带过去；权限位不在 git 里，丢了不会有任何提示
chmod --reference="$pkg_file" "$tmp"
mv "$tmp" "$pkg_file"

echo "tracedraw：$current → $version"
echo "tarball：$url"
echo "tarball hash：$hash"
echo "desktop hash：$desktop_hash"
echo "icon hash：$icon_hash"
echo "接着跑 nix build .#tracedraw 验证 tar 布局未变"
