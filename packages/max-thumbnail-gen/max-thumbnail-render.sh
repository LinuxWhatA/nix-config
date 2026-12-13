#!/usr/bin/env bash
set -u

die() { printf 'max-thumbnail-render: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'USAGE'
用法: max-thumbnail-render show <源 .max> <输出 .png> [边长]

从 .max 内嵌属性提取原生尺寸的缩略图（忽略请求边长）；缓存由文件管理器管理。
USAGE
}

case "${1:-}" in
  -h | --help)
    usage
    exit 0
    ;;
  show)
    shift
    if (( $# < 2 || $# > 3 )) || [[ -z "$1" || -z "$2" ]]; then
      usage >&2
      exit 2
    fi
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac

src="$1"
dst="$2"
[[ -f "$src" ]] || die "源文件不存在或不是普通文件: $src"
[[ ! "$src" -ef "$dst" ]] || die "源文件和输出不能是同一文件: $dst"
[[ "$dst" != */ && ! -d "$dst" ]] || die "输出路径不能是目录: $dst"

script_dir="$(dirname -- "${BASH_SOURCE[0]}")"
# 不经命令替换取父目录，保留文件名中的尾随换行。
[[ "$dst" = /* ]] || dst="./$dst"
out_dir="${dst%/*}"
out_dir="${out_dir:-/}"
mkdir -p -- "$out_dir" || die "无法创建输出目录: $out_dir"

# 在同一目录暂存，避免调用方读到半成品；SIGKILL 无法运行 EXIT trap。
tmp="$(mktemp --suffix=.png -- "$out_dir/.render-XXXXXXXX")" || die "无法创建临时文件: $out_dir"
trap 'rm -f -- "$tmp"' EXIT
python3 "$script_dir/extract.py" "$src" "$tmp" || die "提取失败: $src"
[[ -s "$tmp" ]] || die "提取器未生成图像: $src"
# 替换目标目录项，不跟随末级符号链接，也不允许 mv 把文件移入同名目录。
mv -fT -- "$tmp" "$dst" || die "写入输出失败: $dst"
