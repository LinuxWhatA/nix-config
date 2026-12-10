{ pkgs, lib, ... }:

{
  fonts = {
    # 所有主机都要 fontconfig，故用 mkForce 保持开启（防御性）。优先级数字越小越强：
    # mkForce(50) 能压过 installation-cd-minimal.nix 的 `mkOverride 500 false`。
    # 全树实测只有这一处覆盖，普通赋值(100) 也足以压住它；保留 mkForce 只为将来
    # 合并更低优先级的镜像配置时不被静默关掉（ISO 变体实测本无覆盖）。
    # 来源：nixpkgs nixos/modules/installer/cd-dvd/installation-cd-minimal.nix
    fontconfig.enable = lib.mkForce true;
    enableDefaultPackages = true;
    packages = with pkgs; [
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
    ];

    # defaultFonts 是 listOf，多个模块的定义按顺序拼成一张表：本段之后会接上
    # Plasma 6 模块追加的 Noto Serif / Noto Sans / Hack / Noto Sans Mono
    # （wsl 没有桌面，就没有那一段）。enableDefaultPackages 只决定装哪些字体包，
    # 不参与这张表，所以 CJK 兜底必须在这里显式写全：衬线配宋体、无衬线配雅黑
    # （与 Windows 的 serif/sans-serif 一致），等宽配 CJK 等宽——否则中文会落到
    # 新宋体这类老字体上，和 FiraCode 的字重、基线都对不齐。
    fontconfig.defaultFonts = {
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
}
