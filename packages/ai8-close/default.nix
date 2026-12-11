# 动机：把 packages/ai8-close/ai8-close.py 装成一个命令；为什么要补那几行闭合线、AI 算子
#       语义如何，全在脚本 docstring 里，这里不重复。
# 取舍：产物就是那个脚本（writeTextFile + 三处路径替换），不必动用 stdenv；两个通知程序的
#       store 路径被写进脚本，故 platforms 收窄到 linux。Dolphin 右键动作见
#       modules/home/gui/tracedraw.nix。
{
  kdePackages,
  lib,
  libnotify,
  python3,
  writeTextFile,
}:
let
  # 正文放 ai8-close.py：单独成文件才能直接 python3 跑，也能被编辑器与 lint 工具认出来；
  # 构建时只换三处硬编码（解释器与两个通知程序的 store 路径），其余字节与 .py 一致。
  script = builtins.readFile ./ai8-close.py;
in
# 产物可执行全靠下面替换表命中 .py 的 shebang；shebang 一改就会静默产出不可执行的文件，
# 故在求值期就把契约钉住（构建期再跑一次 --check 见 modules/flake/checks.nix）。
assert lib.assertMsg (
  lib.head (lib.splitString "\n" script) == "#!/usr/bin/env python3"
) "ai8-close.py 的首行不再是 #!/usr/bin/env python3（带版本后缀也不行）：default.nix 的替换表要跟着改";
writeTextFile {
  name = "ai8-close";
  destination = "/bin/ai8-close";
  executable = true;
  text =
    lib.replaceStrings
      [
        "#!/usr/bin/env python3"
        "@KDIALOG@"
        "@NOTIFY_SEND@"
      ]
      [
        "#!${python3}/bin/python3"
        "${kdePackages.kdialog}/bin/kdialog"
        "${libnotify}/bin/notify-send"
      ]
      script;

  meta = {
    description = "Close every subpath of a classic Illustrator (AI8) file written by TraceDraw";
    homepage = "https://gitee.com/linuxwhata/nix-config";
    mainProgram = "ai8-close";
    # 通知走 kdialog/libnotify 的 store 路径，只有 Unix 桌面才有意义。
    platforms = lib.platforms.linux;
    license = lib.licenses.mit;
  };
}
