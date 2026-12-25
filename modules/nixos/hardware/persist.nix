# 与具体硬件无关的 opt-in persistence 部分。
#
# 引入 impermanence，并声明系统级需要持久化的路径；持久化存储的挂载
# （/ 为 tmpfs、/persist 为 btrfs subvol 等）属硬件配置，由各主机的 hardware-configuration 决定。
{
  flake,
  ...
}:

{
  imports = [ flake.inputs.impermanence.nixosModules.impermanence ];

  environment.persistence."/persist" = {
    files = [
      "/etc/machine-id"
    ];
    hideMounts = true;
    directories = [
      "/etc/NetworkManager/system-connections"
      "/srv"
    ];
  };
}
