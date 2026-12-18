# AGENTS.md

NixOS 配置仓库（flake-parts）。验证用 `nix flake check`；接线机制与目录约定见代码注释与 README。

## 不可机械化的约定

- 注释与文档用中文；注释只写“为什么”（动机、约束、取舍），不写变更历史。
- 宁可响亮失败，不对黑箱应用内部作猜测；结论明确时直接拒绝错误方案并给出合法路径。
- 上游优先：先查 nixpkgs / Home-manager / NixOS Wiki（ArchWiki 仅参考）；读上游源码优先用 `/nix/store` 已 fetch 的路径。
- 用户级 `nix-env` 装的包落在 `~/.nix-profile/bin`；工具报“找不到”时先查这里。
- agent 不动用户暂存区：只在新建且 flake 需要可见的文件上 `git add`；已有文件的改动留在工作区；已暂存的新文件后续改动（AM）也留在工作区；不对任何条目反暂存。flake 只由索引决定文件是否存在，文件内容始终取工作区。
- 小工具放 `overlays/default.nix`，不要另增顶层 `lib/`。
- 临时 Python 测试用 `~/.nix-profile/bin/uv` 在临时目录建项目，不向仓库或系统配置加入一次性依赖。
- 身份取 `flake.config.me.*`；NixOS/Home Manager 模块通过 `specialArgs.flake` 拿到 `{ self, inputs, config }`（`modules/flake/*` 的 flake-parts 模块直接接收同名参数），不要写死用户名/家目录。
- Home Manager 的裸 attrset 块（`home-manager.users.<me> = { ... }`）里 `config` 按词法作用域落到 NixOS 侧；不要改成 `{ config, ... }:` 函数模块，否则值会静默取 HM 侧 null。
- 架构是 config 模块树 + autowire（dendritic 风格），已否决 Dendritic 单 class 方案（迁移是架构级重写）。
- 提交用约定式提交，主题用中文。
- 会话启动链（greetd/DM、合成器、环境导入、守护自启、portal）改动需重新登录或整机重启验证。
- `hosts/{naix,redmi}/hardware-configuration.nix` 手写并配合 disko；`hosts/test` 是 tmpfs 最小测试箱，不用 disko。两者都不用 `nixos-generate-config` 重生成。
- 禁止重引入：登录墙、注销自愈、labwc 主题、labwcSession 改道、原生菜单、推迟 plymouth-start、quit 清屏、`--retain-splash`。
- flake inputs 优先国内镜像；仅上游无镜像的 input 保留 GitHub URL。
