# expected 是本端口的格式化契约；相较旧 CLI，保留注释、前缀紧贴，并拒绝未知字符及未闭合字符串/注释。
# persistent x、global persistent x 与数组尾逗号仍受 vendored grammar 限制。
# 编辑器会用 stdout 替换源码，因此错误时不能输出部分结果，成功时必须能再次格式化。
{ runCommand, mxs-format }:
runCommand "mxs-format.check" { nativeBuildInputs = [ mxs-format ]; } ''
  set -eu
  mkdir work
  cp -r ${./fixtures}/. work/

  for name in realistic comments prefixes; do
    mxs-format "work/$name.ms" > "work/$name.out"
    cmp "work/$name.out" "work/$name.expected"
  done

  : > work/empty.ms
  printf '  \r\n\t\n' > work/space.ms
  for name in empty space; do
    mxs-format "work/$name.ms" > "work/$name.out"
    cmp "work/$name.ms" "work/$name.out"
  done
  printf 'global a=1\n' | mxs-format > work/stdin.out
  cmp work/stdin.out work/stdin.expected
  printf '\357\273\277-- header\nglobal a=1\n' | mxs-format > work/bom.out
  printf '\357\273\277-- header\nglobal a = 1\n' | cmp - work/bom.out
  mxs-format work/bom.out > work/bom.once
  cmp work/bom.out work/bom.once
  printf '\357\273\277\r\n' | mxs-format > work/bom-space.out
  printf '\357\273\277\r\n' | cmp - work/bom-space.out
  printf 'x=1 /* 中 */ +2 -- end\r\ny="-- /*"\r\n' | mxs-format - > work/mixed.out
  printf 'x = 1 /* 中 */ + 2 -- end\r\ny = "-- /*"\r\n' | cmp - work/mixed.out
  for file in work/*.out; do
    mxs-format "$file" > work/again
    cmp "$file" work/again
  done

  check_reject() {
    if mxs-format > work/rejected 2> work/error; then
      echo "mxs-format 应拒绝 $1" >&2
      exit 1
    fi
    test ! -s work/rejected
    test "$(cat work/error)" = 'mxs-format: 无法解析或重排 MaxScript 代码'
  }
  check_reject invalid < work/invalid.ms
  check_reject range <<< 'x = 1..10'
  check_reject comment-only <<< '-- only a comment'
  check_reject unknown <<< 'global a=1`'
  check_reject string <<< 'x = "abc'
  check_reject block <<< 'x = 1 /* unfinished'
  touch $out
''
