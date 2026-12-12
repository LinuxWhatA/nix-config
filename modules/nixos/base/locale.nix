{ config, lib, ... }:

{
  # 同理不设 LC_ALL：它会盖掉 LANG 与各 LC_* 分项，使 defaultLocale 形同虚设。
  # 输入法（i18n.inputMethod）不在这里：它只服务图形会话，按主机导入 desktop/inputmethod.nix。
  i18n.defaultLocale = lib.mkDefault "zh_CN.UTF-8";

  # LANG 只作兜底：纸张/度量/货币/时间这些分项不显式给出时，部分应用按 en_US 处理
  # （纸张落到 Letter）；取值跟随 defaultLocale，主机改 locale 时不必两处同步。
  i18n.extraLocaleSettings = lib.mkDefault {
    LC_ADDRESS = config.i18n.defaultLocale;
    LC_MEASUREMENT = config.i18n.defaultLocale;
    LC_MONETARY = config.i18n.defaultLocale;
    LC_PAPER = config.i18n.defaultLocale;
    LC_TIME = config.i18n.defaultLocale;
  };

  time.timeZone = lib.mkDefault "Asia/Shanghai";
}
