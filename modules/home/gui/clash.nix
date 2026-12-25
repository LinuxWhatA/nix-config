# Clash Verge 在固定的 XDG 数据路径读取全局扩展脚本；软链指向仓库工作区而不是
# /nix/store 快照，这样既能保留声明式归属，应用里编辑脚本也会写回仓库源文件。
# 仓库固定放在 ~/nix-config（与 cli/nh.nix 的 flake 路径约定一致），因此用
# homeDirectory 拼出源文件绝对路径，而不写死用户名。
{ config, ... }:
{
  xdg.dataFile."io.github.clash-verge-rev.clash-verge-rev/profiles/Script.js" = {
    source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/nix-config/modules/home/gui/clash-script.js";
    force = true;
  };
}
