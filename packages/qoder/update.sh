#! /usr/bin/env nix-shell
#! nix-shell -i bash --pure -p nix curl cacert jq yq-go

# 把本包的版本号与固定输出哈希升到上游最新。
#
# 版本只能问官网的 electron-builder generic manifest：CDN 上是纯版本号路径，没有
# latest 别名；latest-linux.yml 里同时列着 x64 deb 的完整 URL 与 sha256。
# 哈希直接由 manifest 的 sha256 转成 SRI，不必先下载 300 多 MB 的 deb。
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")"

readonly manifest_url="https://static.qoder.com.cn/qoder-app/releases/latest-linux.yml"
readonly asset_name="Qoder-CN-linux-amd64.deb"
readonly pkg_file="default.nix"

manifest=$(curl -fsSL --max-time 60 "$manifest_url")
# manifest 是 YAML，先转 JSON 再交给 jq 取字段；yq-go 从 stdin 读需要显式给 -。
manifest_json=$(printf '%s\n' "$manifest" | yq -o=json '.' -)
version=$(jq -r '.version' <<<"$manifest_json")
[[ $version =~ ^[0-9]+(\.[0-9]+)+$ ]] || {
  echo "manifest 里的版本号不合法：${version}" >&2
  exit 1
}

count=$(jq --arg name "$asset_name" '[.files[] | select(.url | endswith("/" + $name))] | length' <<<"$manifest_json")
[[ $count == 1 ]] || {
  echo "manifest 里匹配 ${asset_name} 的条目有 ${count} 个（应为 1 个）" >&2
  exit 1
}
url=$(jq -r --arg name "$asset_name" '.files[] | select(.url | endswith("/" + $name)) | .url' <<<"$manifest_json")
sha256=$(jq -r --arg name "$asset_name" '.files[] | select(.url | endswith("/" + $name)) | .sha256' <<<"$manifest_json")
[[ $url == "https://static.qoder.com.cn/qoder-app/releases/${version}/${asset_name}" ]] || {
  echo "manifest 里的资产 URL 不符合预期：${url}" >&2
  exit 1
}
[[ $sha256 =~ ^[0-9a-fA-F]{64}$ ]] || {
  echo "manifest 里的 sha256 不合法：${sha256}" >&2
  exit 1
}

current=$(sed -nE 's/^  version = "([^"]+)";$/\1/p' "$pkg_file")
[[ -n $current ]] || {
  echo "在 ${pkg_file} 里找不到 version 行" >&2
  exit 1
}

if [[ $version == "$current" ]]; then
  echo "qoder 已是最新：$version"
  exit 0
fi
# 上游换分支或回滚时会给出更低的版本号，静默降级等于把能用的包换坏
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

hash=$(nix hash convert --hash-algo sha256 --to sri "$sha256")
# 这个哈希要拼进 Nix 源码的字符串字面量，只认 SRI 的字符集；顺带挡住 awk -v 对反斜杠转义的解释
[[ $hash =~ ^sha256-[A-Za-z0-9+/]+={0,2}$ ]] || {
  echo "转换出的哈希不是合法 SRI：$hash" >&2
  exit 1
}

# 先空跑校验格式，格式对不上时不写坏包定义
rewrite "$version" sha256-format-only /dev/null

# 临时文件必须与包定义同目录：跨文件系统时 mv 会先截断目标再逐块复制，中断即留下半成品包定义。
tmp=$(mktemp -- ".${pkg_file}.XXXXXX")
trap 'rm -f "$tmp"' EXIT
rewrite "$version" "$hash" "$tmp"
# mktemp 建的是 0600，mv 会把权限一并带过去；权限位不在 git 里，丢了不会有任何提示
chmod --reference="$pkg_file" "$tmp"
mv "$tmp" "$pkg_file"

echo "qoder：$current → $version"
echo "url：$url"
echo "hash：$hash"
echo "接着跑 nix build .#qoder 验证 deb 布局未变"
