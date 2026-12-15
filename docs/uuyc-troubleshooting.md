# UU 远程（uuyc）Linux 客户端在 NixOS 上的登录失败排查

记录 `uuyc 4.50.0.7156` 在 NixOS（KDE Plasma Wayland）上「无法连接至服务器 / -100 / 登录
二维码加载失败」的定位结果，供以后重新接入或向上游反馈时使用。

## 现象

- GUI 主界面横幅：**无法连接至服务器 / 错误码：-100，请检查网络配置**（带重连倒计时）。
- 点「立即登录」：二维码加载失败，提示无法连接服务器。
- `uuyc-cli status`：

  ```text
  serviceStatus: running
  networkStatus: disconnected
  lastError: {"code":-100,"message":"Signal server connection failed",...}
  ```

- `journalctl -u uuyc.service` 每次启动都有：

  ```text
  Server.Core: machine_storage_start result=failed code=13 (@ svr_application.cpp:43)
  [log] init encrypted log sink failed, dropping logs: std_exception
  ```

## 环境

- 客户端：官方 deb `nrd-uuyc_4.50.0.7156-1_amd64.deb`，root 服务 + 用户 GUI。
- 桌面：KDE Plasma 6 Wayland；GUI 是包内 Qt 5.15 的 XWayland（未打包 wayland 插件）。
- 网络：Clash Verge（TUN + fake-ip `198.18.0.0/16`，`ipv6: false`）。
- 系统无全局 IPv6（只有 link-local）。

## 接入现场（仅作记录，架构可能变化）

这部分只记当时能让客户端跑起来的接线，细节随版本可能失效，重接时以二进制实际路径为准：

- 把 deb 重打包进 store，root 的 `uuyc_service` 由 systemd socket（`/run/uuyc-control.sock`）
  拉起，再按 logind 会话拉起 `uuyc_server`；GUI 经 `/usr/lib/uuyc/uuyc-gui-session-start`
  用 `systemd-run --user` 启动。
- 二进制写死 `/opt/uuyc/...` 等 FHS 路径，接入时用 tmpfiles 逐项链到 store；日志用
  `NRD_LOG_ROOT` 重定向到可写目录。
- 这次接入方案已撤销（见文末「现状」），下文只保留排查结论。

## 已排除项（含证据）

### 服务、套接字与兼容层正常

`uuyc.socket`/`uuyc.service` active，`uuyc_service`/`uuyc_server`/`uuyc_healthd` 常驻，
`/run/uuyc-control.sock` 存在，GUI 能通过桌面入口链路启动并渲染完整界面，`uuyc-cli` 可用。

### 不是网络 / TCP / TLS 不可达

用 LD_PRELOAD 钩 `SSL_write`/`SSL_read` 抓到明文 HTTP（方法见文末）：

- `POST /api/v1/device/linux/init` → **200**，返回 `{"code":0,...,"device_id":"aeawwikod..."}`；
- `POST /api/v1/tool/configures_with_version` → **200**；
- `GET /api/v1/release/fetch/update` → 400，但 body 是 `{"code":1151,"msg":"当前已是最新版本"}`；
- `POST /sdk/project_config` → **200**。

从 shell 直接对 `123.58.184.232:443`（`api.nrd.nie.163.com` 的真实 IP，证书
`*.nrd.nie.163.com`）握手也正常。传输层与 API 都能通。

### 不是 CA（但 CA 是当时发现的打包缺陷）

修复前 strace 能看到客户端 TLS 握手后发 `fatal alert unknown_ca`：包内 OpenSSL 1.1 的默认 CA
路径是 `/etc/ssl/cert.pem`（文件）+ `/etc/ssl/certs`（`.0` 哈希目录），NixOS 只生成
`/etc/ssl/certs/ca-certificates.crt`，两者都不可用。当时在模块里补了
`environment.etc."ssl/cert.pem"` 指向 `security.pki.caBundle`，alert 消失、API 恢复正常。
**但 -100 与二维码 400 依旧存在**，所以 CA 不是本次问题的根因；该修复已随接入一起撤销。

### 不是官方 FAQ 说的 IPv6 优先级

FAQ 把 -100 归因于「系统优先 IPv6 但没有 IPv6 出口」，建议 `/etc/gai.conf` 配
`precedence ::ffff:0:0/96 100`。本机不适用：`getaddrinfo` 观测显示服务端只解析出 IPv4
（`n6=0`，如 `api.nrd.nie.163.com` → `198.18.0.67`），没有任何 IPv6 `connect` 尝试。

### 不是启动顺序或会话类型

`nixos-rebuild` 触发、整机重启（服务在图形会话前由 `multi-user.target` 启动）、socket 激活
（登录后 GUI 连接才拉起服务）三种方式均复现；`XDG_SESSION_TYPE=x11` 也无效。

### 不是社区已解决的问题

- AUR `uu-remote-official-bin` 评论只有两条已知限制：采集后端仅 XShm/Mutter（Hyprland 等
  wlroots 不可被控）、「启动卡在 logo 就检查 `uuyc.service`/`uuyc.socket`」。
- KDE 修复类社区包（`mlfc666/uuyc-kde-native`、`springtwr/uuyc-kde`）修的是指针缩放、输出查询、
  Portal 会话撤销等取屏问题，并记录了「已在 KDE Wayland 验证 UU 登录」。
- AUR 的 `.install` 与我们的接线等价（同目录布局、同 socket/service 启用方式）。

## 已定位的两处异常

### 1. `machine_storage_start` 返回 code=13（不是文件权限）

反汇编 `LinuxMachineStorageRuntime::start` 可见开头：

```asm
call geteuid
mov  $0xd,%ebp          ; 13 = EACCES/permission_denied
test %eax,%eax
jne  fail               ; euid != 0 直接失败
```

`0xd` 是硬编码返回值，说明它要求**调用线程的 euid 为 0**。用 LD_PRELOAD 记录
`geteuid`/`setuid` 的 tid 与返回值：进程内同时存在 uid 0 与 uid 1000（桌面用户）的线程，失败调用
发生在一个 `geteuid()` 先返回 0、随后变成 1000 的会话线程上。状态目录属主/模式与 deb postinst
一致，因此不是目录权限问题。

后果：加密日志 sink 初始化失败（服务端日志整体丢弃）；也可能是 GUI 侧拿不到设备身份
（`X-Param-client-id/device-id/system-id` 为空）的原因。

### 2. 登录二维码请求被服务端拒绝

点「立即登录」时客户端发出的请求：

```http
POST /api/v1/qrcode/gen/login HTTP/1.1
Host: api.nrd.nie.163.com
X-Param-client-id:
X-Param-device-id:
X-Param-system-id:
Content-Type: application/json
Content-Length: 0

```

稳定返回：

```http
HTTP/1.1 400 Bad Request

{"code":1001,"msg":"无效的请求参数","data":{}}
```

`POST /api/v1/guest/create`（空 body，同样是官方请求格式）也是 400/1001。对照开源协议复刻实现
（`VallierDev/uu-remote-linux`）：这两个接口本身**不带 body 是正确的**，但要求设备已注册
（先 `device/*/init` 拿到 device_id，并在请求头带 `device-id/system-id`）。我们的请求里这几个头
为空，因此更像「设备身份没有传到 GUI」而不是请求格式错误。

## 对照验证（下一步）

目标是判定属于 **NixOS 侧差异**还是 **上游 bug**。在 Ubuntu VM 里复现同一版本客户端：

- 环境：Ubuntu 24.04 Desktop（GNOME，官方支持矩阵内），4 vCPU / 4–8 GB，libvirt NAT 即可。
  更省资源可用 Ubuntu minimal + Xorg + openbox（二维码只需要 X11 显示）。
- 步骤：`sudo dpkg -i nrd-uuyc_*.deb`（缺依赖 `sudo apt-get -f install`）→ 启动客户端点登录。
- 要回传：

  ```sh
  systemctl status uuyc.socket uuyc.service --no-pager
  journalctl -u uuyc.service -n 30 --no-pager
  uuyc-cli status
  ```

  外加：二维码是否出现；若能登录，登录后 10 秒再跑一次 `uuyc-cli status`。

判定：Ubuntu 正常 → 继续查 NixOS 侧（AppArmor、`/opt/uuyc/log` 是否存在、日志根、会话降权）；
Ubuntu 同样失败 → 按下面模板报上游。

## 附：给 UU 客服的报告模板

```text
环境：NixOS 27.05 x86_64，KDE Plasma 6 Wayland，客户端 4.50.0.7156（官方 deb 重打包）。
root 服务 + 用户 GUI 均能启动。

现象：
1) 主界面「无法连接至服务器，错误码 -100」，uuyc-cli status:
   networkStatus=disconnected, lastError={"code":-100,"message":"Signal server connection failed"}
2) 点「立即登录」二维码加载失败，同样提示无法连接服务器。
3) 每次服务启动 journal 有：
   machine_storage_start result=failed code=13 (@ svr_application.cpp:43)
   [log] init encrypted log sink failed, dropping logs: std_exception

已排除：TLS/网络正常（api.nrd.nie.163.com 的 init/configures 接口均 200）；无 IPv6 地址，
也没有 IPv6 连接尝试（gai.conf 方案不适用）；重启、socket 激活、XDG_SESSION_TYPE=x11 均无效。

抓到的失败请求：POST /api/v1/qrcode/gen/login（空 body，与官方格式一致）返回
400 {"code":1001,"msg":"无效的请求参数"}；请求头 X-Param-client-id/device-id/system-id 为空。
同进程的 /api/v1/device/linux/init 能成功注册并返回 device_id。

请问：machine_storage_start 的 code=13 是否与「非 root 线程/非 Ubuntu GNOME 会话」有关？
二维码接口 400 是否因为 device-id/system-id 为空？Linux 端是否只支持 Ubuntu GNOME？
```

## 附：抓明文 HTTPS 的方法（仅诊断用）

包内程序使用 OpenSSL 1.1，可用 LD_PRELOAD 钩 `SSL_write`/`SSL_read` 把加密前的 HTTP 落盘，
再配合钩 `execve`/`posix_spawn` 把 `LD_PRELOAD` 注入被 supervisor 清理过环境的子进程。只应在
临时排查时使用，不要进仓库、不要长期挂在服务上。

## 现状

- 该接入方案已撤销，仓库换回 `uur`（Wine 兼容层）；本文保留作问题记录。
- 重接时先看「已排除项」与「对照验证」，不必重做已排除的部分。