# fcitx5 输入法：桌面会话与 WSLg 共用。
#
# 放在 desktop/ 而不是 base/：输入法只服务图形会话，base 只留 defaultLocale/timeZone；
# 没有图形会话的主机（test）不必背上 fcitx5 与整套词库。主机按需导入
# （profiles/desktop-host、hosts/wsl）。
#
# waylandFrontend = true 时 nixpkgs 刻意只导出 XMODIFIERS/QT_PLUGIN_PATH，不导出
# GTK_IM_MODULE/QT_IM_MODULE——原生 Wayland 客户端经 text-input 协议输入，用不到这两个
# 变量；需要它们的仅剩 XWayland 传统客户端，由各桌面会话按需注入（见 labwc/niri 模块），
# 故不在此做全局声明，以免污染 tty/SSH 等非图形登录环境。
{ pkgs, ... }:

{
  i18n.inputMethod = {
    enable = true;
    type = "fcitx5";
    fcitx5 = {
      waylandFrontend = true;
      addons = with pkgs; [
        fcitx5-gtk
        fcitx5-pinyin-zhwiki
        fcitx5-pinyin-moegirl
        fcitx5-pinyin-custom-pinyin-dictionary
        fcitx5-material-color
        qt6Packages.fcitx5-chinese-addons
        vtype-linux
      ];
      settings.addons = {
        pinyin.globalSection.CloudPinyinEnabled = "True";
        # 云拼音会把输入内容发给百度；要完全本地化就关掉 CloudPinyinEnabled 并换本地词库
        cloudpinyin.globalSection.Backend = "Baidu";
        classicui.globalSection = {
          UseDarkTheme = "True";
          Theme = "Material-Color-blue";
          DarkTheme = "Material-Color-blue";
        };
      };
    };
  };

  # addons 把包的 share 与 lib/fcitx5 接进 fcitx5-with-addons；wetype-setup/check/cloud、
  # xclip 这些命令还需要包本身进 PATH。
  environment.systemPackages = [ pkgs.vtype-linux ];
}
