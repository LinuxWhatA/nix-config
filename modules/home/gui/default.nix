# bundle 是「桌面主机共享的 GUI 应用」清单：新文件默认不进 bundle，需要按主机接线
# 的模块（noctalia、winapps）留在外面由主机各自 import。反向写法（列 exclude）
# 在漏登记时会把模块静默收进不需要它的主机，故取白名单。
{
  # bundle 里 firefox 只设 defaultApplications，不设 enable；由 bundle 统一打开，
  # 避免依赖 winc/nomacs/tracedraw 顺带 enable——否则移出任一模块就静默失效
  xdg.mimeApps.enable = true;

  imports = map (fn: ./${fn}) [
    "clash.nix"
    "dsh-desktop.nix"
    "firefox.nix"
    "heroic.nix"
    "img-compress.nix"
    "kitty.nix"
    "mangohud.nix"
    "max-thumbnailer.nix"
    "nomacs.nix"
    "packages.nix"
    "png-trim.nix"
    "tracedraw.nix"
    "vscode.nix"
    "winc.nix"
  ];
}
