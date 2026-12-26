{ pkgs, ... }:

{
  home.packages = with pkgs; [
    vlc # 视频播放器
    scrcpy # 手机投屏
    wechat
    fsearch # 文件搜索
    rayburst # 下载器
    xunlei-uos
    moonlight-qt # 游戏流媒体
    wpsoffice-cn
    winetricks
    wine-3dsmax
    deepin-wine10-stable
    wineWow64Packages.staging
    proton-run
    dwproton-run
    umu-launcher
    pdfcraft
    photocraft
    trae
    qoder
    workbuddy
    zcode
  ];
}
