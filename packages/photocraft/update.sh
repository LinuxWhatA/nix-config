#! /usr/bin/env nix-shell
#! nix-shell -i bash --pure -p nix curl cacert jq

# 把本包的版本号与固定输出哈希升到上游最新。
#
# 版本取自 GitHub Releases 的 latest 接口（非 prerelease）。fetchzip 锁的是解包后 NAR 的
# 哈希，接口资产的 digest 是压缩包的 sha256，两者不能互转，只能把 tar.gz 下载解包后现算；
# prefetch-file --unpack 顺带把结果留在 store，随后的 nix build 不再重下。
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")"

readonly pname="photocraft"
readonly repo="storytold/photocraft"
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

asset="${pname}-${version}-linux-x86_64.tar.gz"
count=$(jq --arg name "$asset" '[.assets[] | select(.name == $name)] | length' <<<"$release")
[[ $count == 1 ]] || {
  echo "资产 ${asset} 有 ${count} 个（应为 1 个）" >&2
  exit 1
}
url=$(jq -r --arg name "$asset" '.assets[] | select(.name == $name) | .browser_download_url' <<<"$release")
[[ $url == "https://github.com/${repo}/releases/download/${tag}/${asset}" ]] || {
  echo "资产 URL 不符合预期：${url}" >&2
  exit 1
}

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

# 先空跑校验格式：prefetch 要下上百 MB 的 tar.gz，格式对不上时不该先付这笔钱
rewrite "$version" sha256-format-only /dev/null

hash=$(nix store prefetch-file --json --unpack --hash-type sha256 "$url" | jq -r .hash)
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

echo "${pname}：$current → $version"
echo "url：$url"
echo "hash：$hash"
echo "接着跑 nix build .#${pname} 验证 tar 布局未变"
