# 通用字体家族名派生器：给字体重命名出一批「另一个家族名」的副本。
#
# 动机：CorelDRAW 系文件（.cdr/.cmx）存的是**精确家族名**，nixpkgs 却常只给合集版
#       （`Noto Sans CJK SC` vs 文件点名的 `Noto Sans SC`）。只加 fontconfig 的
#       `<alias>` 不够：Rust 的 fontdb（TraceDraw/resvg/Typst 都用）作者明确不实现
#       alias/match（RazrFalcon/fontdb#59），它只读 name 表建索引。故唯一可靠的解法
#       是让系统里真的有那个家族名——Fedora 的 google-noto-sans-cjk-subset-fonts、
#       openSUSE/FreeBSD 的独立 SC 包做的正是这件事。
#
# 做法：调用 rewrite-face.py 只改 name 表，不动轮廓/cmap/fvar。派生字体与源字体字形
#       完全一致，不存在子集化裁字导致生僻字缺失的风险（比发行版的 subset 更保守）。
#
# 用法（本仓接线在 modules/nixos/base/fonts.nix 的 fontAliasSources 里）：
#   font-alias-derive {
#     src = pkgs.noto-fonts-cjk-sans;
#     aliases = {
#       "Noto Sans SC" = "Noto Sans CJK SC";
#     };
#   }
#
# 每次调用只针对一个源包：不同家族名指向不同源包（如 Sans 与 Serif 分属两个包）时
# 必须分开调用。源文件由 rewrite-face.py 按 `--from` 家族名在包内递归查找，而不是
# 按文件名排序取第一个——noto-fonts-cjk-sans 里同时有 NotoSansCJK 与 NotoSansMonoCJK
# 两个 TTC，靠字典序挑会静默派生到错误的那套字形上。
#
# 输出的 $out 直接交给 fonts.packages 即可。
#
# 命名：带 derive 后缀是必须的——nixpkgs 已有同名的 `font-alias`（X11 的 fonts.alias
# 数据包，被 nixos/modules/config/fonts/fontdir.nix 直接引用），占用该名字会把它覆盖成
# 本文件返回的函数，报 "cannot coerce a set to a string"。
{
  lib,
  stdenvNoCC,
  python3,
}:

{
  # 源字体包（derivation）。源文件由 --from 家族名在包内自动定位。
  src,
  # 新家族名 → 原家族名，例如 { "Noto Sans SC" = "Noto Sans CJK SC"; }
  aliases,
}:

let
  # 去空格做文件名：同一源派生多个别名时，含空格的家族名不会互相撞名。
  # 扩展名固定 .otf：fontconfig/fontdb 按内容识别格式，扩展名只影响观感，
  # 而当前派生的都是 CFF 轮廓字体，.otf 名副其实。
  outNames = lib.mapAttrs (newFamily: _: lib.replaceStrings [ " " ] [ "" ] newFamily) aliases;
  outNameList = lib.attrValues outNames;
in
assert lib.assertMsg (aliases != { }) "font-alias-derive: aliases 不能为空";
assert lib.assertMsg (aliases != null) "font-alias-derive: aliases 必须是 attrset（新家族名 → 原家族名）";
# 去空格不保证唯一：只差空格位置的两个别名会得到同一个文件名，两条命令写同一个文件，
# 后一条静默覆写前一条，构建照常成功却少一个家族名，故在求值期就拦下。
assert lib.assertMsg (
  lib.length (lib.unique outNameList) == lib.length outNameList
) "font-alias-derive: 去空格后的输出文件名重复，多个别名会互相覆盖：${lib.concatStringsSep "、" outNameList}";

stdenvNoCC.mkDerivation {
  pname = "font-alias-derive";
  # 继承源的版本：同一个源派生自不同版本时应产生不同的 store 路径，
  # 否则升级源字体后旧派生会被缓存命中（内容其实已经该变）。
  inherit (src) version;

  dontUnpack = true;
  dontBuild = true;

  # fonttools 只改 name 表，不重编译轮廓。用 withPackages 而非手拼 PYTHONPATH：
  # 版本不匹配会在这里以构建失败暴露，而不是产出名字改了、别的字段坏掉的字体。
  nativeBuildInputs = [
    (python3.withPackages (ps: [ ps.fonttools ]))
  ];

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/share/fonts/truetype/font-alias-derive"

    ${lib.concatLines (
      lib.mapAttrsToList (
        newFamily: oldFamily:
        let
          # 目录部分要展开 $out，文件名部分走 escapeShellArg：家族名里的 $ 与反引号
          # 在双引号里仍会被 shell 解释。
          outFile =
            "$out/share/fonts/truetype/font-alias-derive/" + lib.escapeShellArg "${outNames.${newFamily}}.otf";
        in
        ''
          python3 ${./rewrite-face.py} \
            ${outFile} \
            --search-dir ${src} \
            --from ${lib.escapeShellArg oldFamily} \
            --to ${lib.escapeShellArg newFamily}
        ''
      ) aliases
    )}

    runHook postInstall
  '';

  meta = {
    description = "字体家族名派生器：把既有字体改名成文件里点名、但系统缺失的家族，供 fontdb 系应用识别";
    homepage = "https://github.com/RazrFalcon/fontdb/issues/59";
    # 许可证随源字体：Noto 是 OFL，但 DejaVu 是 Bitstream Vera、Windows 字体是 unfree，
    # 硬编码 OFL 会给出错误声明
    license = src.meta.license or lib.licenses.unfree;
    # 能派生哪些平台取决于源字体：源不支持 ARM 时这里写 unix 会让 nix 以为支持
    platforms = src.meta.platforms or lib.platforms.unix;
  };
}
