# 交换策略：zswap 作为压缩缓存，落在磁盘 swapfile（disko 建，见 hardware/btrfs-root.nix）之前。
# 2026 年社区共识（内核 mm 维护者 Chris Down 等）是「有磁盘 swap 时优先 zswap；zram 只适合
# 无磁盘 swap、或想彻底免磁盘 swap 写入的场合」；NixOS 的 boot.zswap 已为 Nix 编译场景调好默认
# （zstd + zsmalloc + 25% 池），这里只翻开关、其余走默认。
{
  lib,
  ...
}:

{
  # mkDefault 留出主机侧关掉 zswap 的余地（内存与磁盘 swap 都交给宿主的主机，如 wsl）
  boot.zswap.enable = lib.mkDefault true;

  # 用户态 OOM 按 cgroup 杀内存压力最大的那个，免得内核 OOM killer 砍到合成器；
  # 与 Fedora 默认一致的 slice 选择：管 root slice（-.slice，PSI 聚合覆盖重编译/容器/VM）
  # 与用户 slice，不开 system.slice 以免误杀系统级服务。systemd.oomd.enable 本身默认已启，无需声明
  systemd.oomd = {
    enableRootSlice = true;
    enableUserSlices = true;
  };
}
