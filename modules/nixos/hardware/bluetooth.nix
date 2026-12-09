{
  hardware.bluetooth = {
    enable = true;

    # 显式走上游专用选项 powerOnBoot（其默认值已把 Policy.AutoEnable 绑为 true），
    # 不在 settings 里旁路重复写 AutoEnable
    powerOnBoot = true;

    # BlueZ 重连按 profile 白名单走，默认仅音频类；加入 HID 使任意已配对 HID 设备断链后自动回连
    settings.Policy = {
      ReconnectUUIDs = "00001812-0000-1000-8000-00805f9b34fb,00001124-0000-1000-8000-00805f9b34fb";
      ReconnectAttempts = 10;
      ReconnectIntervals = "1,2,4,8,16,32,64,64,64,64";
    };

    # 避免主机侧因空闲超时主动断开 HID（BlueZ main.conf [General] 段的 IdleTimeout）
    settings.General.IdleTimeout = 0;
  };

  # USB 蓝牙控制器（btusb）运行时自动挂起会让配对设备连接缓慢/挂起后失联；
  # 此参数与具体芯片无关，故放在共享的蓝牙模块而非各主机
  boot.extraModprobeConfig = ''
    options btusb enable_autosuspend=N
  '';
}
