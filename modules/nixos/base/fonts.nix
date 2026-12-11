{ pkgs, lib, ... }:

let
  # 待补的家族名 → 各自所在的源包。文件里点名、但 nixpkgs 只有合集版的单语种名，
  # 派生逻辑与取舍见 packages/font-alias-derive。
  #
  # 显式列出源，不用 hasInfix "Sans" 之类的字符串约定猜：加"思源黑体"这类不含
  # Sans 的名字时不会静默落空，也不会有 Noto Sans Mono CJK SC 被误归到 Sans 源。
  # 每个源一次 invocation；同一个源要补多个别名时，在同一项的 aliases 里加即可。
  fontAliasSources = [
    {
      src = pkgs.noto-fonts-cjk-sans;
      aliases = {
        "Noto Sans SC" = "Noto Sans CJK SC";
      };
    }
    {
      src = pkgs.noto-fonts-cjk-serif;
      aliases = {
        "Noto Serif SC" = "Noto Serif CJK SC";
      };
    }
  ];

  # 派生器走 overlay：packages/ 下每个目录都由 overlays/default.nix callPackage 注入，
  # 补参只在 overlay 的 packageArgs 一处生效；按路径自己 callPackage 会多出一条不看
  # packageArgs 的接线，补参后两份会静默分叉。
  fontAlias = pkgs.font-alias-derive;
in
{
  fonts = {
    enableDefaultPackages = true;
    packages =
      with pkgs;
      [
        # 桌面主机上 Plasma 的 notoPackage 默认也是它，会被再加一次；留着是因为
        # wsl 没有桌面环境，那边的 Unicode 覆盖只能靠这一行。
        noto-fonts
        # 西文日常字体：winfonts 只收 Windows 界面那几款，网页/文档里点名的
        # Times New Roman、Courier New、Verdana、Georgia、Trebuchet、Comic Sans、
        # Calibri、Cambria、Consolas 都没有，缺了会被 fontconfig 兜底成微软雅黑或宋体
        # （等宽还会失效）。家族名精确命中优先于 30-metric-aliases 的替换，
        # 所以真字体装上就会生效，不必再去改 alias 顺序。
        corefonts
        vista-fonts
        meslo-lgs-nf
        nerd-fonts.fira-code
        winfonts

        # CorelDRAW 系文件（.cdr/.cmx）在 FontsUsed 与样式里存精确家族名，
        # 而 fontdb 系应用（TraceDraw/resvg/Typst）不认 fontconfig 别名、只认 name 表
        # 里的真实家族名，故必须让系统里真的存在这些名字。
      ]
      ++ (map fontAlias fontAliasSources);

    fontconfig = {
      # 所有主机都要 fontconfig，故用 mkForce 保持开启（防御性）。优先级数字越小越强：
      # mkForce(50) 能压过 installation-cd-minimal.nix 的 `mkOverride 500 false`。
      # 全树实测只有这一处覆盖，普通赋值(100) 也足以压住它；保留 mkForce 只为将来
      # 合并更低优先级的镜像配置时不被静默关掉（ISO 变体实测本无覆盖）。
      # 来源：nixpkgs nixos/modules/installer/cd-dvd/installation-cd-minimal.nix
      enable = lib.mkForce true;
      # defaultFonts 是 listOf，多个模块的定义按顺序拼成一张表：本段之后会接上
      # Plasma 6 模块追加的 Noto Serif / Noto Sans / Hack / Noto Sans Mono
      # （wsl 没有桌面，就没有那一段）。enableDefaultPackages 只决定装哪些字体包，
      # 不参与这张表，所以 CJK 兜底必须在这里显式写全：衬线配宋体、无衬线配雅黑
      # （与 Windows 的 serif/sans-serif 一致），等宽配 CJK 等宽——否则中文会落到
      # 新宋体这类老字体上，和 FiraCode 的字重、基线都对不齐。
      defaultFonts = {
        serif = [
          "DejaVu Serif"
          "SimSun"
          "Noto Serif CJK SC"
        ];
        sansSerif = [
          "DejaVu Sans"
          "Microsoft YaHei"
          "Noto Sans CJK SC"
        ];
        monospace = [
          "FiraCode Nerd Font Mono"
          "DejaVu Sans Mono"
          "Noto Sans Mono CJK SC"
        ];
      };
    };
  };
}
