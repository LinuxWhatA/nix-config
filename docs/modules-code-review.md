# modules 目录代码审查（2026-12）

审查对象：`modules/` 全部 84 个 `.nix`（flake 7、nixos 61〔含新增 inputmethod.nix〕、home 16），以及作为边界参照的
`hosts/`、`flake.nix`、`config.nix`。方法：逐文件通读 + 以 nixpkgs 官方模块文档和社区共识为基线
比对，再用求值/构建/静态检查做实证（命令见末节）。所有结论都来自实读或实测。

**状态标记**：`✅ 已修`、`◐ 部分修`、`↩️ 已回退`、`⏳ 未修`。已修条目保留的行号是
**修改前**的位置（供追溯）；未修条目的行号已按当前工作区核对。

## 一、实证结果

| 检查 | 结果 |
| --- | --- |
| 四台主机 `toplevel.drvPath` 求值 | naix / redmi / test / wsl 全部通过 |
| `checks.host-baseline` | 实际构建通过（0 缺口） |
| `checks.substituters-in-sync` | 通过 |
| `checks.treefmt` | 通过（nixfmt + statix + deadnix） |
| `nixfmt --check` 全仓 | 无差异 |
| `deadnix --edit`（仓库参数） | 无发现 |
| `statix check modules` | 修改前 2 处 `repeated_keys`；**已合并清零**。但 `statix check` 仍未进门禁（P1-3 未完成） |
| `nix flake show` | 4 hosts / 32 packages / 3 checks / 1 overlay |
| 模块引用图统计 | **16 个 NixOS 模块零引用**（见 P1-2） |
| `wsl.services.displayManager.sessionPackages` | `[]`，但 `greetd.enable = true`、`pipewire/keyring = true`、`bluetooth = false` |
| `redmi` 的 `services.openssh.hostKeys` | 修改前只剩 1 项；现为 3 项（rsa/ed25519/mldsa44） |
| `/dev/disk/by-diskseq/1` | 修改前实测指向 `nvme0n1`（loop 占 2..9）；现已换 by-id |

技术底子很硬：四台主机都能求值、三个 check 全绿、格式与死代码零问题，注释密度和理解深度明显
高于社区平均水平。问题集中在**门禁覆盖不到的盲区**、**少数覆盖上游默认值的地方**和**几处硬编码**，
不是架构问题。

## 二、社区最佳实践基线

从 nixpkgs 官方文档与社区共识提炼，作为下文的评判依据：

1. **模块 = options + config**，一个文件只管一个逻辑切面；声明与实现分离（[Writing NixOS Modules](https://nixos.org/manual/nixos/stable/#sec-writing-modules)）。
2. **选项必带 type/description**；开关用 `mkEnableOption`，包用 `mkPackageOption`（[Option Declarations](https://nixos.org/manual/nixos/stable/#sec-option-declarations)）。
3. **依赖配置树的条件用 `lib.mkIf`**，不要 `if/then/else` 读 `config`——前者延迟求值，后者易递归（[Wiki: Nix Language vs Module System](https://wiki.nixos.org/wiki/The_Nix_Language_versus_the_NixOS_Module_System)）。
4. **优先级数字越小越优先**：`mkVMOverride 10 < mkForce 50 < 普通赋值 100 < mkDefault 1000 < mkOptionDefault 1500`。
   默认值用 `mkDefault`、覆盖用普通赋值、`mkForce` 只作最后手段（[Discourse: mkDefault](https://discourse.nixos.org/t/what-does-mkdefault-do-exactly/9028)、[NixOS & Flakes Book](https://nixos-and-flakes.thiscute.world/zh/nixos-with-flakes/modularize-the-configuration)）。
5. **结构化配置用 `settings` + `pkgs.formats.*`**，不要拼字符串（[Options for Program Settings](https://nixos.org/manual/nixos/stable/#sec-settings-options)）。
6. **能检测的问题写 assertions/warnings**，别让配置静默失效（[Warnings and Assertions](https://nixos.org/manual/nixos/stable/#sec-assertions)）。
7. **上游优先**：nixpkgs/HM 有选项就用，不重造；overlay 只作包修补入口。
8. **模块不硬编码主机事实**（用户名、磁盘、GPU、UID），差异下沉到 host 或模块 option。
9. **每个模块至少要有一个求值入口**（host 或 test），否则不进入任何 CI 面（[NixOS Tests](https://nixos.org/manual/nixos/stable/#sec-writing-nixos-tests)）。
10. **接线机制要有显式契约**。dendritic/import-tree 是社区趋势，但代价是隐式接线与全局命名空间，
    采用与否必须写清权衡（[Dendritic](https://dendrix.denful.dev/Dendritic.html)、[import-tree](https://github.com/denful/import-tree)、[结构讨论](https://discourse.nixos.org/t/how-do-you-structure-your-nixos-configs/65851)）。
11. **格式化与 lint 必须在 CI 可失败**，否则 lint 只是装饰。

## 三、总体结论

| 维度 | 评价 |
| --- | --- |
| 目录分层（base/desktop/gui/services/hardware/virtualization/profiles） | A，切面清晰 |
| 接线机制（autowire + profiles + config 键） | A-，结构与 AGENTS 一致，缺冲突检测 |
| mkIf/mkDefault/mkForce 使用 | A，几乎每处都有优先级理由；`fonts.nix` 的推理已修正 |
| 选项声明与模块形态 | B+，`hardware.btrfsRoot`、`desktop.labwc` 是范本；多数叶子模块无 option（可接受） |
| 门禁覆盖 | **C**，checks 只覆盖 4 台主机与 7 条不变量，16 个模块零求值，lint 不卡 |
| 硬编码与安全面 | B，UID/磁盘标识已收口；网段与 home 共享保留原意 |
| 对上游默认值的覆盖 | A-，openssh hostKeys 已补齐三项 |
| 注释质量 | A，绝大多数写"为什么"，与仓库约定一致 |

## 四、P1：会导致错误或静默失效

### P1-1 图形会话承诺在 greetd 直拉主机上恒不校验 {⏳ 未修}

`modules/flake/checks.nix:66`

```nix
graphical = (read [ ] c.services.displayManager.sessionPackages) != [ ];
```

`sessionPackages` 只有走 displayManager（sddm/gdm/cosmic-greeter）时才有值。`wsl` 是 greetd 直拉
labwc 模型，实测 `sessionPackages = []`、`greetd.enable = true`，于是"图形会话必备栈"整条承诺
**跳过**——现在全绿有一部分正是靠这个跳过。`niri.nix`、`denial.nix`、`labwc.nix` 同为 greetd 模型，
将来照抄它们的主机都会落进盲区。`read []` 还会把"选项被上游改名"折成"没有图形会话"，永远不红。

- 实测 wsl：`greetd=true`、`pipewire=true`、`keyring=true`、portal 的
  `org.freedesktop.impl.portal.Secret` 已指派 gnome-keyring，只有 `bluetooth=false`（WSL 无蓝牙硬件）。
- 建议：判据补 greetd，并把"蓝牙"从"图形栈必备"里拆出来按硬件存在与否分别断言：
  ```nix
  graphical = (read [ ] c.services.displayManager.sessionPackages) != [ ]
    || (c.services.greetd.enable or false);
  ```
  同时用 `cfg.options.<path>.isDefined` 区分"判据坏了"与"确实不是图形会话"，
  别让 `tryEval` 把判据自身的错误吞成 `false`。

### P1-2 16 个 NixOS 模块零引用，从不进入 `nix flake check` {⏳ 未修}

零引用清单（无 host 导入、无 profile 引用、无相对 import）：

```
services/{nfs-server,rustdesk,sunloginclient,sunshine,todesk,xrdp,nix-server}
virtualization/{docker,virtualbox,droidloom}
desktop/{cosmic,denial,gnome,niri,xfce,labwc-scale}
```

`nix flake check` 只求值 4 台主机，所以这些文件里选项名写错、模块互相冲突、systemd 单元拼错，
都不会有任何告警。其中 `droidloom.nix`（447 行）、`rdp-windows.nix`（242 行）是全仓最复杂的
两个模块，恰好零覆盖。`labwc-scale.nix` 尤其可疑：它给 labwc 加 1.75 缩放与光标，但唯一用
labwc 的 wsl 主机没有导入它，与 `wslg.nix` 文件头"须与 desktop.labwc 同时导入"的契约不对称。

- 建议（成本从低到高）：
  1. `checks.nix` 加一条 `module-eval`：对零引用模块逐个 `lib.evalModules`（只求值不构建）；
  2. 把它们挂到 `hosts/test`（它已是测试箱），每台"可选"主机一行；
  3. 或在 README 模块表里区分"在用/备用"，并注明备用模块不参与门禁。

### P1-3 statix 警告不进门禁 {◐ 部分修：警告已清零，门禁仍缺}

`modules/flake/treefmt.nix:12` 启用了 statix，但 treefmt-nix 的 statix 集成执行 `statix fix`，
只修可自动修复项；`repeated_keys` 既不修也不报。修改前实测稳定报 2 处，现已合并清零：

- `modules/nixos/desktop/gnome.nix:10,13`（`services.displayManager` 分三处写）
- `modules/nixos/desktop/cosmic.nix:16,20`（`environment` 分三处写）

- 建议：两处合并成一个 attrset（顺手清零），并把 `statix check` 加进 checks：
  ```nix
  flake.checks.x86_64-linux.statix = pkgs.runCommand "statix.check" { } ''
    ${lib.getExe pkgs.statix} check ${self}/modules && touch $out
  '';
  ```

### P1-4 重定义 `hostKeys` 丢掉上游默认的 RSA 与 ML-DSA 主机密钥 {✅ 已修}

`modules/nixos/base/openssh.nix`（修改前 37-42；现 hostKeys 在 40-58）

```nix
hostKeys = [ { path = "${...}/etc/ssh/ssh_host_ed25519_key"; type = "ed25519"; } ];
```

本机 nixpkgs 的默认值是三项：`rsa/4096`、`ed25519`、`mldsa44-ed25519`（`sshd.nix:371-387`）。
这里用单元素列表整体覆盖，修改前 redmi 实测只剩 ed25519——静默丢掉 RSA 兼容与后量子混合密钥，
且这是"只发生一次、事后看不出来"的行为改变。

- 依据：`listOf` 选项应合并或完整重写，不该只写自己关心的那一项。
- 建议：只在持久化场景重写，并保留同形三项：
  ```nix
  services.openssh.hostKeys = lib.mkIf hasOptinPersistence [
    { type = "rsa"; bits = 4096; path = "/persist/etc/ssh/ssh_host_rsa_key"; }
    { type = "ed25519"; path = "/persist/etc/ssh/ssh_host_ed25519_key"; }
    { type = "mldsa44-ed25519"; path = "/persist/etc/ssh/ssh_host_mldsa44_ed25519_key"; }
  ];
  ```

### P1-5 disko 根盘用 `by-diskseq`，不是稳定标识 {✅ 已修}

`hosts/naix/hardware-configuration.nix`（修改前 8 行）：`device = "/dev/disk/by-diskseq/1"`。

`diskseq` 是内核按设备**创建顺序**分配的编号。本机实测 `/dev/disk/by-diskseq/1 -> nvme0n1`，
`loop0..7` 占 2..9；一旦引导时多挂一块盘、模块加载顺序变化或热插拔，`1` 可能指向别的设备，
disko 会照它分区。redmi 用的 `/dev/nvme0n1` 至少是确定的设备节点，但仍不如 by-id。

- 建议：换 `/dev/disk/by-id/nvme-<MODEL>_<SERIAL>`（`ls -l /dev/disk/by-id/` 取本机那一条）。

### P1-6 同名键静默丢文件，且被丢的总是文件而不是目录 {✅ 已修}

`modules/flake/autowire.nix`（修改前 49、69-70；现 assert 在 54、88）

`lib.listToAttrs`/`lib.mapAttrs'` 对重复键**保留首项、不报错**。实测同构目录：
`foo/default.nix` + `foo.nix` 共存 → 结果是 `{ foo = { default = ".../foo/default.nix"; }; }`，
`foo.nix` 消失。`attrNames` 排序让 `"foo"` 先于 `"foo.nix"`，所以**被丢的总是那个文件**。
AGENTS 宣称"任意深度、无同名冲突"——这条承诺目前无人校验。

- 建议：扫描入口加冲突断言，不改结构：
  ```nix
  clashes = dir:
    let e = builtins.readDir dir; in
    lib.filter (n: lib.hasSuffix ".nix" n && e ? lib.removeSuffix ".nix" n) (lib.attrNames e);
  ```

## 五、P2：反模式与可维护性

1. ✅ **`readDir` 三处三种标准，其中两处不过滤 `.nix`**
   `modules/nixos/base/default.nix:2-6`、`modules/home/cli/default.nix:2-6`（`flake.nix:119` 同）：
   只排除 `default.nix`，任何非 `.nix` 文件（README、`.bak`、编辑器 swap、目录）都会进 `imports`，
   以"import 语法错误"炸在离原因很远的地方。`autowire.nix:50,78` 是有 `hasSuffix ".nix"` 过滤的，
   同一仓库对同名文件的存在性判断不一致。建议统一过滤后缀。

2. ⏳ **`home/gui/default.nix` 用黑名单 exclude**
   `modules/home/gui/default.nix:2-5`：新增纯 HM 模块若需显式接线（如 noctalia），忘记加进
   `exclude` 就会被 bundle 静默收走。建议改白名单，或在文件头写死"新增文件默认自动导入"的契约。

3. ⏳ **root 执行用户可写的 `.zshrc`，家目录还是字符串拼的**
   `modules/nixos/base/zsh.nix:5-7`：`[ "$UID" -eq 0 ] && source /home/${me}/.zshrc`。
   root 登录执行普通用户可写文件（当前用户在 wheel，风险有限；将来加非 wheel 用户即成为提权面），
   `.zshrc` 的 `export PATH=...` 还会在同一会话重复追加；`/home/<name>` 是重建事实，
   `config.users.users.<me>.home` 才是权威。且它覆盖了 nixpkgs 默认 `promptInit`（`prompt suse`）
   却没说为什么。建议删掉 source，共用配置写 `/etc/zshrc` 或 `interactiveShellInit`。

4. ⏳ **明文口令哈希入库**
   `modules/nixos/base/users.nix:19`：`initialHashedPassword` 是 SHA-512 crypt 串，落在公开的
   gitee 仓库，可离线爆破，改了密码旧散列仍在历史里。建议 `hashedPasswordFile =
   "/persist/passwd/${me}"`，或 `initialPassword`，至少注释说明是一次性初值。

5. ⏳ **注释与行为相反：缩短 systemd 启动超时**
   `modules/nixos/hardware/boot.nix:38-42`：注释写"缩短默认超时（默认 90s），避免慢盘服务被误杀"，
   但缩短 `DefaultTimeoutStartSec` 只会让慢服务**更早**判失败。要么改注释说明真实动机，
   要么把值放回 90s 以上；防误杀应给单个服务加 `TimeoutStartSec`，不是改全局。

6. ✅ **`fonts.nix` 的 `mkForce` 理由把优先级说反了（已修正注释，保留 mkForce）**
   `modules/nixos/base/fonts.nix:5-10`：注释写"优先级 500 > 普通赋值 100，会把字体关掉"，
   实际数字越小越优先：普通赋值 100 **已经压过** `mkOverride 500 false`，`mkForce` 对 500 这档无必要，
   还会让任何主机都无法用普通赋值关闭 `fonts.fontconfig.enable`。最终**保留 `mkForce`**（防御原意），只把注释改为实测事实：全树唯一的 fontconfig
   覆盖是 `mkOverride 500`，普通赋值(100) 也能压住它，但 `mkForce` 能压更低优先级。

7. ✅ **fcitx5 全套写死在 base，缺"是否要输入法"的开关（已拆出 inputmethod.nix）**
   （修改前 12-36，现已在 `desktop/inputmethod.nix`）：`i18n.inputMethod.enable = true` 曾无条件打开，连
   `settings.addons` 都写死；`hosts/wsl/configuration.nix` 只能靠 `fcitx5Args` 打补丁（现由 `hosts/wsl/default.nix` 导入 inputmethod），
   `hosts/test` 干脆不导入 base 来躲开。建议 base 只留 `defaultLocale`/`timeZone`，整段挪进
   桌面 profile。顺带：`cloudpinyin.globalSection.Backend = "Baidu"` 会把输入内容发给第三方，
   值得一句注释或换本地词库。

8. ✅ **base 里默认开 sshd，且 wsl 的注释前提已失效（enable 已下沉）**
   `modules/nixos/base/openssh.nix`（修改前 21-22）：实测 `wsl`/`test` 的 `services.openssh.enable` 曾均为
   `true`，而 `hosts/wsl/configuration.nix:44-48` 曾写"WSL 默认无 SSH，故接受全局 IM 变量的取舍"（注释已同步更新）。
   建议 base 不 enable，改在 `profiles/desktop-host.nix` 打开；wsl/test 需要就各写一行，
   并同步更正那段注释。

9. ✅ **`GatewayPorts = "clientspecified"` 放松了远端转发绑定，注释还把选项语义说错**
   `modules/nixos/base/openssh.nix`（修改前 31 行）：默认是 `"no"`（`sshd.nix:580`），改成 `clientspecified`
   允许客户端把远端转发绑到任意地址（含 `0.0.0.0`）；注释写的"允许端口转发到任意目标"其实是
   `AllowTcpForwarding`/`PermitOpen` 的语义。建议删掉这行（默认足够），确需时在 host 里开并写理由。

10. ✅ **`openssh.nix` 的"为什么"引用了一个仓库里不存在的模块**
    `modules/nixos/base/openssh.nix`（修改前 9-13）：注释曾说"须在 persist 挂载前拿到密钥"是为了 **Sops**，
    但仓库里没有 sops（`grep -rn sops --include=*.nix .` 为空）；真实约束是 tmpfs 根 + impermanence。
    另外 `(config.environment ? persistence)` 让"主机哪天加了 impermanence"静默改变主机密钥位置。
    建议改注释，并把探测换成显式 option 或由 `hardware/persist.nix` 统一提供。

11. ✅ **UID/GID 硬编码，用户 UID 未固定；naix 数据盘 `umask=000`**
    `hosts/naix/hardware-configuration.nix`、`hosts/redmi/hardware-configuration.nix`（修改前 41-43、37-38）：
    ntfs 挂载写死 `uid=1000`、`gid=100`，但 `users.nix` 没固定 `uid`。naix 的 `/mnt/Files` 还用
    `umask=000`（所有人可写），redmi 同类挂载用的是 `dmask=022/fmask=133`。
    建议 `base/users.nix` 显式 `uid = 1000;`，挂载选项引用同一常量，naix 改用 dmask/fmask。

12. ✅ **世界可写日志目录 + root 跑第三方远控**
    `modules/nixos/services/sunloginclient.nix:12`：`d /var/log/awesun 0755 root root -`（修改前为 0777）。
    向日葵 daemon 以 root 运行，日志目录任何本地用户可写（符号链接攻击面）。建议 `0755`/`0700`。

13. ◐ **NFS 导出整个 /16（root_squash 已加，网段未收窄）**
    `modules/nixos/services/nfs-server.nix:7`：
    `/mnt/Data 192.168.0.0/16(rw,sync,no_subtree_check)`。建议收窄到实际网段，
    显式 `root_squash`（默认即是，但写明意图），按需 `all_squash`。

14. ↩️ **virtiofs 把整个 `$HOME` 共享给 Windows 客机（已回退，保留原意）**
    `modules/nixos/virtualization/rdp-windows.nix`（修改前 204-222）：`source.dir = "/home/${me}"` 与
    `/mnt/Data` 以 `passthrough` 挂进 guest，等于把 `~/.ssh`、gitee 凭据、浏览器配置暴露给
    Windows 侧。建议只共享专用目录（如 `~/Shared`）；最终按原意回退为共享整个 `$HOME`，
   风险记录在此备查。

15. ↩️ **VSCode 设置走 activation 字符串拼接（已回退）**
    `modules/home/gui/vscode.nix`（修改前 20-53）：`home.activation.vscodeSettings = mergeJson(...) + mergeJson(...)`。
    拼接能跑（`mergeJson` 返回脚本），但每次 switch 都执行、失败不回滚，且绕开了 HM 的
    `programs.vscode.profiles.default.userSettings` 与 `home.file`。建议 settings 走选项、
   argv.json 走 `home.file`；最终**保留 mergeJson**：argv.json 运行时可能被应用改写，
   需要可写且用户值优先，`home.file` 的只读软链不合适。

16. ✅ **裸 attrset HM 块依赖跨层 `config` 解析**
    `modules/nixos/desktop/plasma6.nix`、`labwc.nix`、`niri.nix`（修改前 50-108、112-281、53-183；现 let 捕获在 11、11、9 行）：`home-manager.users.<me> = { ... }` 是裸 attrset，
    内部 `config` 按词法作用域落到 NixOS 侧（AGENTS 已记录），`plasma6.nix:100` 的 kwinrc
    `InputMethod` 正靠这一点拿到 NixOS 的 `fcitx5-with-addons`。这是**能用但脆弱**的约定：
    有人改成 `{ config, ... }:` 函数模块，值就静默取到 HM 侧的 null。建议在模块顶层
    `let fcitx = config.i18n.inputMethod.package;` 捕获后传入，或加"勿改函数模块"的警告注释。

17. ⏳ **`check` 的 `safe` 吞掉所有求值异常并丢弃原因**
    `modules/flake/checks.nix:139-147`：`ok = r.success && r.value` 会把选项名拼错、类型不符、
    递归都变成一条只带承诺名的缺口（`tryEval` 拿不到错误文本是语言限制）。
    建议对每条承诺先查 `cfg.options.<path>.isDefined`，缺失时产出"判据失效"的独立 gap，
    只对已知会未赋值的入口（`greetd.settings.default_session`）保留 tryEval。

18. ⏳ **test 手挑 5 个 base 单文件，与 `base.default` 并存**
    `hosts/test/default.nix:9-13`：现在 test 没有 fonts/journald/locale/nix-ld/nvim/packages/
    security/swap；将来往 `base/` 加文件，wsl 自动拿到、test 自动拿不到，两者都不报错。
    建议给 test 一个显式 `base.minimal` bundle，或让 test 用 `base.default` + 逐项关闭。

19. ⏳ **`packages.nix` 把内部 helper 漏进 flake packages**
    `modules/flake/packages.nix:7-9`：packages 面 = overlay 的 attrNames ∩ pkgs，实测
    `.#cgroupRun` 存在，而它只是 `overlays/default.nix:63,155` 里给 `withCgroupRun` 用的内部
    wrapper，不是 `packages/` 里的包。与 AGENTS"packages/ 是 flake packages 唯一来源"不一致。
    建议以 `builtins.readDir ../packages` 的目录名为白名单，或把 helper 放在 `let` 不 `inherit` 出去。

20. ✅ **`ca-derivations` 无对应需求，`warn-dirty = false` 关掉了唯一的坑提示**
    `modules/nixos/base/nix.nix:27,34`：仓库没有任何 CA 推导，开这个实验特性只带来行为差异；
    `warn-dirty = false` 则关掉了"flake 只取 git 索引里文件"这一坑的提示（AGENTS 专门用一节解释）。
    建议删 `ca-derivations`，`warn-dirty` 保留默认。

21. ✅ **`config.nix` 的子模块选项缺 `description`，`pkgsArgs` 无 schema（description 已补；pkgsArgs 保留 raw 属取舍）**
    `modules/flake/config.nix:10-56`：`username`/`fullname`/`email` 三个选项没有
    `description`（nixpkgs 规范要求）；`pkgsArgs` 是 `attrsOf raw`，把 `allowUnfree` 写到顶层
    而不是 `config` 下要到 `import nixpkgs` 才炸。建议补中文 description，`pkgsArgs` 用 submodule。

## 六、P3：风格与微优化

- `modules/flake/checks.nix:177`：`stop` 的谓词在 `start == null` 时比较 `null`（`i > null` 会抛），
  目前只靠 `rows` 先判 `start == null` 才没触发。建议在谓词里加 `start != null`。
- `modules/flake/checks.nix:162-206`：解析器在全文找第一个顶格 `substituters = [`，未限定在
  `nixConfig` 块内。建议先定位 `nixConfig = {` 再找块，并断言 `canonical` 只出现一次。
- `modules/flake/checks.nix:241-242`：用 `flake.checks.x86_64-linux.*` 与 `withSystem "x86_64-linux"`
  写死平台，绕过 perSystem 惯例；加 aarch64 主机时 checks 会静默不存在。
- `modules/flake/autowire.nix`（修改前 100）：`scan` 会把 `hosts/` 下任意顶层 `.nix` 当成主机
  （写个 `hosts/common.nix` 就多出一台求值必败的 host）。建议只收目录。
- ❌ `modules/flake/autowire.nix:96-101`：真 path 方案实测不可行——store 路径字符串不能与 path 拼接
  （`a string that refers to a store path cannot be appended to a path`），保持字符串路径。
- `modules/flake/autowire.nix`（修改前 20）：`/home/${config.home.username}` 字符串拼接家目录；
  可改 `osConfig.users.users.<name>.home`。
- `modules/flake/autowire.nix`（修改前 83、89）：`attrsOf lib.types.raw` 是 `mergeOneOption`，别处再赋值会
  "conflicting definition"；拼错的键只得到 `attribute 'nvmi' missing`。建议注释写明独占语义。
- `modules/nixos/base/host.nix:7`：`source = flake.inputs.self` 依赖 attrset→path 隐式强转，
  建议写 `.outPath`。
- ✅ `modules/nixos/base/locale.nix`（修改前 10、39）：两处现已统一为 `mkDefault`。
- `modules/nixos/base/nvim.nix:189`：`termguicolors = lib.mkForce pkgs.stdenv.hostPlatform.isLinux`，
  平台恒为 linux，条件与 mkForce 都多余。
- `modules/nixos/base/security.nix`：用 `sudo-rs` 而非 `sudo` 是刻意选择（实测无冲突），但没写为什么。
- `modules/nixos/desktop/console.nix:4`：`getty.autologinUser` 用 `mkForce` 缺理由注释。
- `modules/nixos/gui/uudeck.nix:6`：`rec` 仅为复用端口列表，`let` 更清晰；16363 全接口监听需一句注释。
- `modules/nixos/gui/thunar.nix:28` 与 `home/gui/nomacs.nix:6`：系统层 `xdg.mime.defaultApplications`
  与用户层 `xdg.mimeApps` 并存（用户级覆盖系统级），值得在注释里点明边界。
- `modules/nixos/services/xrdp.nix:10,21`：`config.services.*` 前缀与全仓风格不一致。
- `modules/nixos/virtualization/waydroid.nix:8-26`：`/** */` 注释里塞了一整套安装命令，与
  "注释只写为什么"冲突；其中 `pip install`/`venv` 也与仓库 uv 策略冲突。
- `modules/nixos/virtualization/qemu.nix:27-30`：`virtiofsd` 已在 `vhostUserPackages`，`systemPackages` 重复。
- `modules/nixos/services/fwupd.nix:6`：`mkForce []` 关定时器是当前唯一手段，注释里可记下"上游若加选项即迁移"。
- `modules/home/cli/nh.nix:8`：`flake = "/home/${username}/nix-config"` 可用 `config.home.homeDirectory` 拼接。
- `modules/home/cli/packages.nix:33`：裸装 `python3` 与仓库 uv 约定不一致（作系统解释器可接受，加注释）。
- ✅ `modules/flake/config.nix`：description 已改中文并补 example（`me` 选项也补了）。
- `modules/flake/per-system.nix:21-26`：devShell 里的 `python-registry` 全仓无消费者，也没注释。
- `hosts/wsl/configuration.nix:27`：`services.envfs.enable = lib.mkForce false` 冗余
  （`base/nix-ld.nix:18` 是 `mkDefault true`，普通 `false` 就够）；对照 `:68` 的
  `NIXOS_OZONE_WL = lib.mkForce ""`（现 69 行）才是必要用法。
- `hosts/redmi/configuration.nix:7`：`bin = pkgs.coreutils + "/bin"` 是字符串拼接，建议 `"${...}/bin"`。
- ✅ `hosts/naix/hardware-configuration.nix`（修改前 3、45、52）：`rec` 已换 `let`，死注释已删。
- `hosts/naix/configuration.nix:19,23`：GRUB 里同一 VHD 写成 `/OS/Windows.vhd` 与 `/OS/windows.vhd`，
  vfat 不敏感通常无碍，但出问题极难定位，建议统一。
- ✅ `statix` 两处 `repeated_keys` 已合并清零。

## 七、做得对的地方（不要改）

- `autowire.nix` 的 `scanTree` 保留目录结构、`default.nix` 映射为 `.default`、主机从
  `flake.config.nixosModules.*` 引用——这是本仓的架构选择，且 AGENTS 写清了"已否决 Dendritic"的
  理由，比盲目跟随社区趋势更稳（P1-6 的冲突断言已补）。
- `checks.nix` 的"条件式不变量"与 `tryEval` 处理未赋值 option 的写法，是正确的断言工程；
  `substituters-in-sync` 这种"同一数据两处必须一致"的门禁在社区配置里很少见，还能报"同项不同序"。
- `hardware/btrfs-root.nix:17-31`：`options` + `config` 分离、`mkEnableOption`/`mkOption` 带
  default+description，且 `imports = [ disko.nixosModules.disko ]` 放在 `mkIf` **外**并写了原因
  （"disko 的 option 必须随模块合并"）。全仓最规范的模块，应作模板。
- `base/swap.nix:12` + `hosts/wsl/configuration.nix:31`：base 用 `mkDefault`、wsl 用普通 `false`
  覆盖，优先级完全正确；注释里"zstd + zsmalloc + 25% 池"与上游 `boot/zswap.nix` 默认逐项对得上。
- `hosts/wsl/configuration.nix:68`：`NIXOS_OZONE_WL = lib.mkForce ""` 是 mkForce 的正当用法
  （base 是普通赋值），与 `:27` 的冗余用法形成对照。
- `steam.nix`、`fonts.nix`（注释已修正）、`nix.nix` 对三种优先级的注释是教科书级说明。
- `labwc.nix` 把 WSLg 差异开成 `fcitx5Args`/`extraEnvironment` 两个 option，而不是让主机 `mkForce`
  整表重写——模块化的正解；`hosts/wsl/default.nix:20-21` 的注释也把这个原则写清了。
- `flatpak.nix`、`dsh-desktop.nix`、`droidloom.nix` 对上游缺失能力的封装，全部 `set -euo pipefail`、
  显式 `exit 1`、失败路径写清楚，符合"宁要响亮失败"。
- `base/security.nix`：只开 `sudo-rs`，不必手写 `security.sudo.enable = false`（nixpkgs 自己
  `mkDefault false`），实测无冲突。
- `base/journald.nix`：8 行、无参数、注释只写为什么，没有为了"对称"硬加 options。

## 八、建议落地顺序（含执行状态）

1. `statix` 两处合并 + 把 `statix check` 加进 checks（P1-3）→ ✅ 合并完成；⏳ 门禁未加。
2. `checks.nix` 的 `graphical` 判据补 greetd、拆出蓝牙（P1-1）→ ⏳ 未做（用户暂缓 checks）。
3. `openssh.nix` 的 hostKeys 补回三项、`GatewayPorts` 回默认、`enable` 下沉（P1-4、P2-8/9）→ ✅ 完成。
4. `autowire.nix` 加同名键断言（P1-6）、`readDir` 统一后缀过滤（P2-1）→ ✅ 完成。
5. `hosts/naix` 的根盘换 by-id（P1-5）→ ✅ 完成。
6. 零引用模块的求值覆盖（P1-2）→ ⏳ 未做。
7. 硬编码 UID 与 NFS/virtiofs/sunlogin 安全面（P2-11/12/13/14）→ ✅ UID/sunlogin/NFS 完成；↩️ rdp 共享回退。
8. VSCode 与 HM 裸 attrset 的写法收敛（P2-15/16）→ ✅ 裸 attrset 完成；↩️ VSCode argv 回退。

## 九、复现命令

```bash
nix eval --raw .#nixosConfigurations.naix.config.system.build.toplevel.drvPath
nix build --no-link .#checks.x86_64-linux.host-baseline .#checks.x86_64-linux.substituters-in-sync
nix build --no-link .#checks.x86_64-linux.treefmt
nixfmt --check $(find modules -name '*.nix')
statix check modules            # 0 处（修改前 2 处）
nix run nixpkgs#deadnix -- --no-lambda-arg --no-lambda-pattern-names modules
nix eval --json .#nixosConfigurations.wsl.config.services.displayManager.sessionPackages   # []
nix eval --json .#nixosConfigurations.redmi.config.services.openssh.hostKeys              # 3 项
ls -l /dev/disk/by-id/                                                                   # 配置已改 by-id
nix build --no-link .#nixosConfigurations.test.config.system.build.toplevel               # 冒烟：完整系统
nix flake show --json | jq '.checks, .packages | keys'
```

## 十、本轮已落地（2026-12-09）

按第八节顺序执行，跳过 checks 相关项与零引用模块（用户明确暂缓）。

| 原条目 | 改动 | 验证 |
| --- | --- | --- |
| P1-3 statix | `gnome.nix`/`cosmic.nix` 的 `displayManager`、`environment` 合并为单 attrset | `statix check modules` 0 警告 |
| P1-4 hostKeys | `base/openssh.nix` 改为与上游同形的三项（rsa/ed25519/mldsa44），仅持久化主机挪到 `/persist` | 四台 `hostKeys` 均为 3 项 |
| P2-8/9/10 sshd | 删 `GatewayPorts`；`enable` 下沉：base 只留策略，`desktop-host` 打开，`test` 显式打开，`wsl` 保持关闭；注释从 Sops 改为 impermanence/tmpfs | `wsl=false`、`test=true`、naix/redmi=true |
| P1-6 autowire | `scan`/`scanTree` 增加同名键判重断言；`scan` 保持原 `concatMap` 结构不变（只插入 assert） | 四台求值通过 + `test` 系统完整构建通过 |
| P2-1 readDir | `base/default.nix`、`home/cli/default.nix`、`flake.nix` 统一按 `.nix` 后缀过滤 | 求值通过 |
| P1-5 根盘 | `hosts/naix` 改 `/dev/disk/by-id/nvme-ZHITAI_TiPlus5000_1TB_ZTA21T0KA2244301M0` | 求值通过 |
| P2-11 UID | `base/users.nix` 固定 `uid = 1000`；naix/redmi 的 ntfs `uid=`/`gid=` 改为引用 `config.users`；naix 数据盘 `umask=000` 换 `dmask=022/fmask=133` | naix 选项实测为 `uid=1000,gid=100,dmask=022,fmask=133` |
| P2-12 sunlogin | 日志目录 `0777` → `0755` | 求值通过 |
| P2-13 NFS | exports 显式 `root_squash` 并注明网段建议 | 求值通过 |
| P2-14 rdp | **已回退**：保留共享整个 `$HOME`（原意）；风险仍在，收窄方案记录在此备查 | domainXML 实测 `/home/lwa` |
| P2-15 vscode | **已回退**：`argv.json` 与 `settings.json` 都走 mergeJson（应用可能改写、需可写且用户值优先） | activation 脚本含两段 mergeJson |
| P2-16 裸 attrset | `plasma6`/`labwc`/`niri` 在模块顶层 `let` 捕获 `i18n.inputMethod.package`，不再依赖 HM 裸 attrset 的跨层解析 | 求值通过 |
| P2-6 fonts | **仅修正注释**：保留 `mkForce`（防御原意不变），把"优先级 500 > 普通赋值 100"的错误方向改正；实测普通赋值也能压 500，全树无更低优先级的 fontconfig 覆盖 | `fonts.fontconfig.enable = true` |
| P2-7 输入法 | 新增 `modules/nixos/desktop/inputmethod.nix`；`base/locale.nix` 只留 locale/timeZone；profile 与 `hosts/wsl` 导入 | wsl 的 `i18n.inputMethod.package` 非 null |
| P2-20 nix | 删 `ca-derivations` 与 `warn-dirty = false` | 求值通过 |
| NTFS 数据盘（社区建议落地） | 两盘统一为 `rw,noatime,nofail,x-systemd.device-timeout=10s,nodev,nosuid,uid/gid,dmask/fmask,windows_names,nocase,x-gvfs-show`；`defaults` 换显式 `rw`；SSD TRIM 交给 fstrim | fstab 实测、host-baseline 绿 |
| P2-21 config | `config.nix` 的四个 me.* 选项与 `nixSubstituters`/`pkgsArgs` 补中文 description/example | 求值通过 |

验证结果：四台主机 `toplevel.drvPath` 全部通过；`host-baseline`、`substituters-in-sync`、`treefmt`
三个 check 全绿；`nixfmt --check` 无差异；`deadnix` 无发现；`statix check` 0 警告。

## 十一、评审反馈修正（第二轮，2026-12-10）

| 评审项 | 判定 | 处理 |
| --- | --- | --- |
| P1 fonts 注释引用不存在的 image-media 依据 | 成立：全树只有 `installation-cd-minimal.nix:18` 的 `mkOverride 500`，`mkImageMediaOverride` 机制存在但无模块用它覆盖 fontconfig | 删掉该句，注释只陈述实测事实；`mkForce` 按原意保留 |
| P1 inputmethod 隐藏依赖 | 依赖成立，但"静默插值为 /bin/fcitx5、构建期零报错"不成立：`"${null}/bin/x"` 求值即报 `cannot coerce null to a string` | 断言仍采纳（把错误原因说清），加在 labwc/niri/plasma6 |
| P2 `me` 选项无 description | 成立 | 已补 |
| P2 `pkgsArgs` 仍是 `attrsOf raw` | 事实成立，但属取舍：raw 允许任意 import nixpkgs 参数，submodule 会限制 crossSystem 等 | 保留，description 已写明用途 |
| P2 过滤写法两套 | 成立 | 统一为 `lib.hasSuffix`（flake.nix / base / cli） |
| P2 plasma6 `user` 字符串插值 | 成立 | 改裸值，与 gnome/cosmic 一致 |

留待后续（截至 2026-12-10）：

- **未修**：P1-1（checks 判据）、P1-2（零引用模块求值覆盖）、P1-3 的 statix check 门禁、
  P2-2（gui 黑名单）、P2-3（root source 用户 zshrc）、P2-4（口令哈希）、P2-5（boot.nix 超时注释）、
  P2-17（checks.safe）、P2-18（test 手挑 base）、P2-19（packages helper 泄漏），以及 P3 中除
  locale/config description/statix/naix rec 之外的条目。
- **暂存区里仍是行为变化的项**（用户只要求回退 vscode 与 rdp）：openssh `enable` 下沉（wsl 关 sshd）、
  `ca-derivations`/`warn-dirty` 删除、`i18n.defaultLocale` 改 `mkDefault`、输入法拆到
  `desktop/inputmethod.nix`。

以上为报告的全部状态；更早的"本轮未动"清单已被本节取代。