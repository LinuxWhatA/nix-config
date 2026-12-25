# 端到端验证 KIO 调用契约（Exec=max-thumbnail-render show %i %o %s、忽略 %s、原生尺寸 RGB PNG）
# 与同目录原子替换（失败不破坏已有 %o、不跟随末级符号链接、不留暂存文件）。
# 由 modules/flake/checks.nix 挂进 `nix flake check`；夹具与期望 PNG 已与旧 Python（olefile+Pillow）交叉核对。
{ runCommand, max-thumbnail-gen }:
runCommand "max-thumbnail-gen.check" { nativeBuildInputs = [ max-thumbnail-gen ]; } ''
  set -eu
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  cd "$work"

  pkg=${max-thumbnail-gen}
  fixtures=${./fixtures}

  expect_code() {
    want=$1
    shift
    set +e
    "$@" > stdout.txt 2> stderr.txt
    got=$?
    set -e
    if [ "$got" -ne "$want" ]; then
      echo "期望退出码 $want，实际 $got：$*" >&2
      cat stderr.txt >&2
      exit 1
    fi
  }

  no_tmp_left() {
    for leftover in "$1"/.render-*; do
      if [ -e "$leftover" ] || [ -L "$leftover" ]; then
        echo "目录残留 .render-* 暂存文件: $leftover" >&2
        exit 1
      fi
    done
  }

  # 包布局与 KIO .thumbnailer 契约
  grep -qF 'TryExec=max-thumbnail-render' "$pkg/share/thumbnailers/max.thumbnailer"
  grep -qF 'Exec=max-thumbnail-render show %i %o %s' "$pkg/share/thumbnailers/max.thumbnailer"
  grep -qF 'MimeType=application/x-wine-extension-max;' "$pkg/share/thumbnailers/max.thumbnailer"
  printf '\177ELF' > elf.magic
  head -c 4 "$pkg/bin/max-thumbnail-render" | cmp - elf.magic

  # 帮助与参数错误（退出码 2）
  expect_code 0 max-thumbnail-render --help
  test -s stdout.txt
  expect_code 0 max-thumbnail-render -h
  expect_code 2 max-thumbnail-render
  expect_code 2 max-thumbnail-render bogus
  expect_code 2 max-thumbnail-render show
  expect_code 2 max-thumbnail-render show onlyone
  expect_code 2 max-thumbnail-render show a b c d
  expect_code 2 max-thumbnail-render show "" dst.png
  expect_code 2 max-thumbnail-render show "$fixtures/mini.max" ""

  # 正常提取：忽略 %s 请求边长，输出原生尺寸 RGB PNG
  expect_code 0 max-thumbnail-render show "$fixtures/mini.max" mini.out
  cmp mini.out "$fixtures/mini.expected.png"
  expect_code 0 max-thumbnail-render show "$fixtures/mini.max" mini.size-ignored.png 4096
  cmp mini.size-ignored.png "$fixtures/mini.expected.png"
  printf '\000\000\000\005\000\000\000\003' > dims.mini
  dd if=mini.out bs=1 skip=16 count=8 2>/dev/null | cmp - dims.mini

  expect_code 0 max-thumbnail-render show "$fixtures/quirks.max" quirks.out
  cmp quirks.out "$fixtures/quirks.expected.png"
  printf '\000\000\000\006\000\000\000\004' > dims.quirks
  dd if=quirks.out bs=1 skip=16 count=8 2>/dev/null | cmp - dims.quirks

  # 相对路径（无目录部分）、自动创建多级父目录、特殊文件名（空格/换行/前导连字符/非 UTF-8）
  mkdir -p "rel dir/nested"
  (
    cd "rel dir"
    expect_code 0 max-thumbnail-render show "$fixtures/mini.max" plain.png
    cmp plain.png "$fixtures/mini.expected.png"
    expect_code 0 max-thumbnail-render show "$fixtures/mini.max" ./dot.png 128
    cmp dot.png "$fixtures/mini.expected.png"
    expect_code 0 max-thumbnail-render show "$fixtures/mini.max" nested/deep/new.png
    cmp nested/deep/new.png "$fixtures/mini.expected.png"
  )
  weird_src=$(printf 'with space-\344\270\255\nline.max')
  cp "$fixtures/mini.max" "$weird_src"
  expect_code 0 max-thumbnail-render show "$weird_src" "out space.png"
  cmp "out space.png" "$fixtures/mini.expected.png"
  expect_code 0 max-thumbnail-render show "$weird_src" "-leading-dash.png"
  cmp -- "-leading-dash.png" "$fixtures/mini.expected.png"
  nonutf8=$(printf 'non-utf8-\377.max')
  cp "$fixtures/mini.max" "$nonutf8"
  expect_code 0 max-thumbnail-render show "$nonutf8" out-nonutf8.png
  cmp out-nonutf8.png "$fixtures/mini.expected.png"
  no_tmp_left .
  no_tmp_left "rel dir"
  no_tmp_left "rel dir/nested"
  no_tmp_left "rel dir/nested/deep"

  # 源/目标同一文件（含硬链接、./ 别名、目标指向源的符号链接）拒绝且不动源文件
  cp "$fixtures/mini.max" src-copy.max
  chmod u+w src-copy.max
  cp src-copy.max src.before
  expect_code 1 max-thumbnail-render show src-copy.max src-copy.max
  cmp src-copy.max src.before
  ln src-copy.max hardlink.max
  expect_code 1 max-thumbnail-render show src-copy.max ./hardlink.max
  cmp src-copy.max src.before
  ln -s src-copy.max src-link.max
  expect_code 1 max-thumbnail-render show src-copy.max src-link.max
  cmp src-copy.max src.before

  # 目录类目标拒绝
  mkdir -p outdir
  expect_code 1 max-thumbnail-render show "$fixtures/mini.max" outdir
  expect_code 1 max-thumbnail-render show "$fixtures/mini.max" outdir/
  ln -s outdir dir-link
  expect_code 1 max-thumbnail-render show "$fixtures/mini.max" dir-link

  # 目标为指向普通文件的符号链接：只替换目录项，不改写链接目标（对应 mv -fT）
  printf 'VICTIM-KEEP' > victim.png
  ln -s victim.png link.png
  expect_code 0 max-thumbnail-render show "$fixtures/mini.max" link.png
  test ! -L link.png
  cmp link.png "$fixtures/mini.expected.png"
  test "$(cat victim.png)" = 'VICTIM-KEEP'

  # 预建空目标（KIO StandardThumbnailJob 会预建 %o）与已有非空目标都原子替换
  mkdir -p faildir
  : > faildir/precreated.png
  expect_code 0 max-thumbnail-render show "$fixtures/mini.max" faildir/precreated.png
  cmp faildir/precreated.png "$fixtures/mini.expected.png"
  printf 'ORIGINAL-DST' > faildir/out.png
  cp faildir/out.png faildir/expected.png
  for bad in "$fixtures/no-thumb.max" "$fixtures/bad-dib.max" "$fixtures/no-summary.max"; do
    expect_code 1 max-thumbnail-render show "$bad" faildir/out.png
    cmp faildir/out.png faildir/expected.png
    rm -f faildir/absent.png
    expect_code 1 max-thumbnail-render show "$bad" faildir/absent.png
    test ! -e faildir/absent.png
    no_tmp_left faildir
  done

  head -c 2000 "$fixtures/mini.max" > faildir/truncated.max
  expect_code 1 max-thumbnail-render show faildir/truncated.max faildir/out.png
  cmp faildir/out.png faildir/expected.png
  printf 'not ole' > faildir/plain.max
  expect_code 1 max-thumbnail-render show faildir/plain.max faildir/out.png
  cmp faildir/out.png faildir/expected.png
  expect_code 1 max-thumbnail-render show does-not-exist.max faildir/out.png
  expect_code 1 max-thumbnail-render show . faildir/out.png
  expect_code 1 max-thumbnail-render show "$fixtures/mini.max" faildir/plain.max/blocked/out.png
  cmp faildir/out.png faildir/expected.png
  no_tmp_left faildir

  touch $out
''
