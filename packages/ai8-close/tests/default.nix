# 端到端测试：ai8-close 是纯 Python、只被 Dolphin 右键调用，没有测试框架会碰它；这里用一份
# 夹具把「--check 发现 → 补线位置正确 → 幂等 → 别家 .ai 不碰 → 权限保留」串成一次构建，
# 由 modules/flake/checks.nix 挂进 `nix flake check`。夹具模仿 TraceDraw 的真实输出：两段
# 子路径共用一个绘制算子、都没有回到起点。
{
  runCommand,
  ai8-close,
  libnotify,
}:
runCommand "ai8-close.check" { nativeBuildInputs = [ ai8-close ]; } ''
  set -eu
  work=$(mktemp -d)
  cd "$work"

  # 退出码是脚本对外的契约：1 有待补、2 参数错、3 有文件被跳过或读写失败。
  expect() {
    want=$1
    shift
    set +e
    "$@" > /dev/null 2>&1
    got=$?
    set -e
    [ "$got" -eq "$want" ] || { echo "退出码 $got，应为 $want：$*" >&2; exit 1; }
  }

  printf '%%!PS-Adobe-3.0\n%%%%Creator: TraceDraw\n%%%%AI8_CreatorVersion: 8.0\n0 0 m\n10 10 L\n20 20 m\n30 30 L\nf\n' > a.ai
  set +e
  ai8-close --check a.ai > check.txt
  code=$?
  set -e
  [ "$code" -eq 1 ] || { echo "--check 有待补时应退出 1，实际 $code" >&2; exit 1; }
  grep -q '缺闭合段 2' check.txt

  expect 0 ai8-close --no-backup a.ai
  grep -qx '0 0 L' a.ai
  grep -qx '20 20 L' a.ai
  [ "$(grep -c ' L$' a.ai)" -eq 4 ]

  cp a.ai before.ai
  expect 0 ai8-close --no-backup a.ai
  cmp before.ai a.ai

  printf '%%!PS-Adobe-3.0\n0 0 m\n10 10 L\nf\n' > b.ai
  expect 3 ai8-close --no-backup b.ai
  # 别家 .ai 原样不动：一行 lineto 都没多
  [ "$(grep -c ' L$' b.ai)" -eq 1 ]

  expect 2 ai8-close --check
  expect 2 ai8-close -o out.ai a.ai b.ai
  expect 3 ai8-close --check missing.ai

  # wrapper 必须把 libnotify 放进 PATH：Dolphin 启动的环境不保证有 notify-send。
  grep -Fq ${libnotify}/bin "$(command -v ai8-close)"

  # --notify 没有 D-Bus 时要立刻返回，退出码与输出不因弹通知而改变（GUI 动作会带它）。
  cp b.ai e.ai
  set +e
  env -u DBUS_SESSION_BUS_ADDRESS ai8-close --notify --check e.ai > notify.txt
  code=$?
  set -e
  [ "$code" -eq 3 ] || { echo "--notify 缺 D-Bus 时应保持退出码 3，实际 $code" >&2; exit 1; }
  grep -q '跳过' notify.txt

  printf '%%!PS-Adobe-3.0\n%%%%Creator: TraceDraw\n%%%%AI8_CreatorVersion: 8.0\n0 0 m\n10 10 L\nf\n' > c.ai
  chmod 640 c.ai
  expect 0 ai8-close --no-backup c.ai
  [ "$(stat -c %a c.ai)" = 640 ]

  (umask 077 && ai8-close -o d.ai c.ai > /dev/null)
  [ "$(stat -c %a d.ai)" = 600 ]

  # -o 是写到另一文件；直接引用、符号链接和硬链接都不能绕过就地备份。
  printf '%%!PS-Adobe-3.0\n%%%%Creator: TraceDraw\n%%%%AI8_CreatorVersion: 8.0\n0 0 m\n10 10 L\nf\n' > inplace.ai
  cp inplace.ai inplace.before
  ln -s inplace.ai link.ai
  ln inplace.ai hard.ai
  for alias in ./inplace.ai link.ai hard.ai; do
    expect 2 ai8-close -o "$alias" inplace.ai
    cmp inplace.before inplace.ai
    cmp inplace.before "$alias"
  done
  expect 0 ai8-close inplace.ai
  cmp inplace.before inplace.ai.bak
  grep -qx '0 0 L' inplace.ai

  # 同名子串、正文里的 Creator 和不同版本都不是 TraceDraw AI8 的 DSC 元数据。
  for header in '%%Creator: TraceDraw-Other\n%%AI8_CreatorVersion: 8.0' \
                '%%Creator: TraceDraw\n%%AI8_CreatorVersion: 9.0' \
                '%%Creator: TraceDraw\n%%Creator: Other\n%%AI8_CreatorVersion: 8.0' \
                '%%AI8_CreatorVersion: 8.0\n%%EndComments\n%%Creator: TraceDraw'; do
    printf '%%!PS-Adobe-3.0\n%b\n0 0 m\n10 10 L\nf\n' "$header" > foreign.ai
    cp foreign.ai foreign.before
    expect 3 ai8-close --no-backup foreign.ai
    cmp foreign.before foreign.ai
  done

  # 识别到路径算子却缺参数、起点或终止算子时，不得报告「无需修复」。
  for body in '0 0 m\n10 L\nf' '0 0 m\n1 2 x 4 5 6 C\nf' \
              '10 10 L\nf' '0 0 m\n10 10 L' '0 0 m 10 10 L\nf'; do
    printf '%%!PS-Adobe-3.0\n%%%%Creator: TraceDraw\n%%%%AI8_CreatorVersion: 8.0\n' > invalid.ai
    printf '%b\n' "$body" >> invalid.ai
    cp invalid.ai invalid.before
    expect 3 ai8-close --check invalid.ai
    expect 3 ai8-close --no-backup invalid.ai
    cmp invalid.before invalid.ai
  done

  # 真实形状的夹具：按 crates/io/src/ai.rs（tracedraw v0.59.0）的写出顺序拼出四类对象
  # ——填充+描边的矩形、圆环复合路径（曲线回到起点，不该补）、开放折线（大写 S，不该补）、
  # 裁剪组（帧是 W + n，不绘制也不补；内容是矩形，该补）。它挡的是"解析器只对自己的假设
  # 自洽"：算子种类、*u/*U 复合路径、q/W/n/Q 裁剪组、闭合与开口的大小写都在里面。
  cp ${./sample.ai} sample.ai
  set +e
  ai8-close --check sample.ai > sample.txt
  code=$?
  set -e
  [ "$code" -eq 1 ] || { echo "夹具应报告待补，实际退出 $code" >&2; exit 1; }
  grep -q '子路径 6，缺闭合段 2' sample.txt
  expect 0 ai8-close --no-backup sample.ai
  grep -Fqx '(Export f v % \(draft\)) Ln' sample.ai
  grep -qx '10 20 L' sample.ai
  grep -qx '320 320 L' sample.ai
  [ "$(grep -c ' L$' sample.ai)" -eq 12 ]
  [ "$(grep -c ' C$' sample.ai)" -eq 8 ]
  cp sample.ai sample.before
  expect 0 ai8-close --no-backup sample.ai
  cmp sample.before sample.ai

  touch $out
''
