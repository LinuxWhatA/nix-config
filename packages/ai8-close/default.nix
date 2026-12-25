# 动机：把 packages/ai8-close/ai8-close.py 装成一个命令；为什么要补那几行闭合线、AI 算子
#       语义如何，全在脚本 docstring 里，这里不重复。
# 取舍：脚本原样装进 libexec，bin/ai8-close 由 makeWrapper 包一层：指定 python3 解释器，并把
#       libnotify 放进 PATH（Dolphin 启动的环境不保证有 notify-send）；脚本本身不含任何构建期
#       替换。Dolphin 右键动作见 modules/home/gui/tracedraw.nix。
{
  lib,
  libnotify,
  makeWrapper,
  python3,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "ai8-close";
  version = "1.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = ./ai8-close.py;
  };
  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    install -D -m 0644 ai8-close.py $out/libexec/ai8-close.py
    makeWrapper ${python3}/bin/python3 $out/bin/ai8-close \
      --add-flags $out/libexec/ai8-close.py \
      --prefix PATH : ${libnotify}/bin
  '';

  meta = {
    description = "Close every subpath of a classic Illustrator (AI8) file written by TraceDraw";
    homepage = "https://gitee.com/linuxwhata/nix-config";
    mainProgram = "ai8-close";
    platforms = lib.platforms.linux;
    license = lib.licenses.mit;
  };
}
