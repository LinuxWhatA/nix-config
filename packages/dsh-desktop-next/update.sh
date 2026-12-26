#! /usr/bin/env nix-shell
#! nix-shell -i bash --pure -p nix curl cacert jq

# 把本包的版本号与两处固定输出哈希（release tar.gz、图标）升到上游最新。
#
# 本包跟的是 NEXT 通道：仓库同时发 stable/beta/next，latest 接口随通道切换会指错，
# 故列出 releases 按 tag 的 -next 后缀筛出该通道的最新版本。
# tar.gz 用 fetchzip 锁解包后 NAR 的哈希，接口资产的 digest 是压缩包的 sha256，两者不能
# 互转，只能下载解包后现算；图标是 fetchurl 的普通文件哈希，直接 prefetch 现算。
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")"

readonly pname="dsh-desktop-next"
readonly repo="anywhere-labs/dsh-desktop"
readonly api_url="https://api.github.com/repos/${repo}/releases?per_page=100"
readonly pkg_file="default.nix"

releases=$(curl -fsSL --max-time 60 "$api_url")
mapfile -t next_tags < <(
  jq -r '.[] | select(.draft == false) | .tag_name | select(endswith("-next"))' <<<"$releases"
)
[[ ${#next_tags[@]} -gt 0 ]] || {
  echo "releases 里找不到 -next 通道的发布" >&2
  exit 1
}
for t in "${next_tags[@]}"; do
  [[ $t =~ ^v[0-9]+(\.[0-9]+)+-next$ ]] || {
    echo "接口返回的 -next tag 不合法：${t}" >&2
    exit 1
  }
done
version=$(printf '%s\n' "${next_tags[@]}" | sed -E 's/^v(.*)-next$/\1/' | sort -V | tail -1)
tag="v${version}-next"

asset="DSH-NEXT-${version}-next-linux-x64.tar.gz"
count=$(jq --arg tag "$tag" --arg name "$asset" \
  '[.[] | select(.tag_name == $tag) | .assets[] | select(.name == $name)] | length' <<<"$releases")
[[ $count == 1 ]] || {
  echo "资产 ${asset} 在 ${tag} 下有 ${count} 个（应为 1 个）" >&2
  exit 1
}
url=$(jq -r --arg tag "$tag" --arg name "$asset" \
  '.[] | select(.tag_name == $tag) | .assets[] | select(.name == $name) | .browser_download_url' <<<"$releases")
[[ $url == "https://github.com/${repo}/releases/download/${tag}/${asset}" ]] || {
  echo "资产 URL 不符合预期：${url}" >&2
  exit 1
}
icon_url="https://raw.githubusercontent.com/${repo}/${tag}/dsh-desktop-next/build/icons/512x512.png"

current=$(sed -nE 's/^  version = "([^"]+)";$/\1/p' "$pkg_file")
[[ -n $current ]] || {
  echo "在 ${pkg_file} 里找不到 version 行" >&2
  exit 1
}

if [[ $version == "$current" ]]; then
  echo "${pname} 已是最新：$version"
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
rewrite() { # $1=version $2=contents hash $3=icon hash $4=输出文件
  awk -v v="$1" -v th="$2" -v ih="$3" '
    /^  version = "[^"]*";$/ { print "  version = \"" v "\";"; vn++; next }
    /^  contents = fetchzip \{$/ { sec = "contents" }
    /^  icon = fetchurl \{$/ { sec = "icon" }
    /^    hash = "sha256-[^"]*";$/ {
      if (sec == "contents") { print "    hash = \"" th "\";"; tn++; next }
      if (sec == "icon") { print "    hash = \"" ih "\";"; ihn++; next }
      printf "第 %d 行 hash 不在已知的 fetch 块里，包定义格式已变\n", NR > "/dev/stderr"
      exit 1
    }
    { print }
    END {
      if (vn != 1 || tn != 1 || ihn != 1) {
        printf "version 行 %d 处、contents hash %d 处、icon hash %d 处（应各 1 处）\n", vn, tn, ihn > "/dev/stderr"
        exit 1
      }
    }
  ' "$pkg_file" >"$4"
}

# 先空跑校验格式：prefetch 要下上百 MB 的 tar.gz，格式对不上时不该先付这笔钱
rewrite "$version" sha256-format-only sha256-format-only /dev/null

contents_hash=$(nix store prefetch-file --json --unpack --hash-type sha256 "$url" | jq -r .hash)
icon_hash=$(nix store prefetch-file --json --hash-type sha256 "$icon_url" | jq -r .hash)

# 这些哈希要拼进 Nix 源码的字符串字面量，只认 SRI 的字符集；顺带挡住 awk -v 对反斜杠转义的解释
for h in "$contents_hash" "$icon_hash"; do
  [[ $h =~ ^sha256-[A-Za-z0-9+/]+={0,2}$ ]] || {
    echo "预取到的哈希不是合法 SRI：${h}" >&2
    exit 1
  }
done

# 临时文件必须与包定义同目录：跨文件系统时 mv 会先截断目标再逐块复制，中断即留下半成品包定义。
tmp=$(mktemp -- ".${pkg_file}.XXXXXX")
trap 'rm -f "$tmp"' EXIT
rewrite "$version" "$contents_hash" "$icon_hash" "$tmp"
# mktemp 建的是 0600，mv 会把权限一并带过去；权限位不在 git 里，丢了不会有任何提示
chmod --reference="$pkg_file" "$tmp"
mv "$tmp" "$pkg_file"

echo "${pname}：$current → $version"
echo "url：$url"
echo "contents hash：$contents_hash"
echo "icon hash：$icon_hash"
echo "接着跑 nix build .#${pname} 验证 tar 布局未变"
