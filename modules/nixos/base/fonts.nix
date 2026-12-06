{ pkgs, lib, ... }:

{
  fonts = {
    # mkForce 保持开启（防御性）：
    # nixpkgs build-image 变体 iso/iso-installer 分别来自 iso-image.nix /
    # installation-cd-base.nix，实测均不含 fontconfig 覆盖，ISO 中本就是 true。
    # 但若有人显式合并官方安装盘配置（installation-cd-minimal.nix，其内部为
    #   fonts.fontconfig.enable = lib.mkOverride 500 false;
    # 优先级 500 > 普通赋值 100，会把字体关掉），mkForce(50) 是唯一能顶住的手段。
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
