{ flake, pkgs, ... }:

{
  services = {
    # 启用 COSMIC 桌面环境
    desktopManager.cosmic.enable = true;
    system76-scheduler.enable = true;
    displayManager = {
      # 启用 COSMIC 登录管理器
      cosmic-greeter.enable = true;
      autoLogin = {
        enable = true;
        user = flake.config.me.username;
      };
    };
  };

  environment = {
    cosmic.excludePackages = with pkgs; [
      cosmic-edit
    ];
    systemPackages = [
      pkgs.cosmic-ext-applet-minimon
    ];
    # 允许全局访问剪贴板（不安全）
    sessionVariables.COSMIC_DATA_CONTROL_ENABLED = 1;
  };
}
