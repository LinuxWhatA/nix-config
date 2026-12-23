{
  security.rtkit.enable = true;
  services.pulseaudio.enable = false;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    # 未启用 jack：开启后会把 libjack 注入全局 LD_LIBRARY_PATH，而本机无 JACK 客户端；
    # 需要时用 pkgs.pipewire.jack 的 pw-jack 单独包装对应程序。
  };
}
