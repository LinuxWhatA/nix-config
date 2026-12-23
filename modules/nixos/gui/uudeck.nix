{ pkgs, ... }:

let
  # UU 远程同时走 TCP/UDP 16363
  ports = [ 16363 ];
in
{
  environment.systemPackages = [ pkgs.uudeck ];

  networking.firewall = {
    allowedTCPPorts = ports;
    allowedUDPPorts = ports;
  };
}
