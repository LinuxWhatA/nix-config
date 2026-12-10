{ lib, ... }:

{
  # 同理不设 LC_ALL：它会盖掉 LANG 与各 LC_* 分项，使 defaultLocale 形同虚设。
  # 输入法（i18n.inputMethod）不在这里：它只服务图形会话，按主机导入 desktop/inputmethod.nix。
  i18n.defaultLocale = lib.mkDefault "zh_CN.UTF-8";

  time.timeZone = lib.mkDefault "Asia/Shanghai";
}
