{
  services.nfs.server = {
    enable = true;
    # root_squash 本是默认行为，写明是为了别让"忘了写"被误读成"关了"；
    # 网段按私网 /16 放行，实际部署建议收窄到本机网段。
    exports = ''
      /mnt/Data 192.168.0.0/16(rw,sync,no_subtree_check,root_squash)
    '';
  };
  # NFSv4 只需 TCP 2049；若引入 NFSv3 客户端，还需放行 rpcbind(111) 与 mountd
  networking.firewall.allowedTCPPorts = [ 2049 ];
}
