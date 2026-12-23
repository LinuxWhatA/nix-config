[![MIT License](https://img.shields.io/badge/license-MIT-blue)](https://mit-license.org)
[![Ask DeepWiki](https://deepwiki.com/badge.svg)](https://deepwiki.com/LinuxWhatA/nix-config)
[![NixOS Disko](https://img.shields.io/badge/NixOS-Disko-blue?logo=NixOS)](https://github.com/nix-community/disko)
[![NixOS Home Manager](https://img.shields.io/badge/NixOS-Home_Manager-blue?logo=NixOS)](https://github.com/nix-community/home-manager)
[![NixOS Plasma Manager](https://img.shields.io/badge/NixOS-Plasma_Manager-blue?logo=kdeplasma)](https://github.com/nix-community/plasma-manager)
[![NixOS WSL](https://img.shields.io/badge/NixOS-WSL-blue?logo=Linux)](https://github.com/nix-community/NixOS-WSL)
# 我的 NixOS 配置

## 介绍

一个基于 flake-parts 的 NixOS 配置项目，通过 `modules/flake/autowire.nix` 自动装配 outputs，并把低层模块收集到顶层 config（dendritic 风格的 config 模块树：主机从 config 引用模块组合；已否决 Dendritic 单 class 方案），Home Manager 用户环境由系统内嵌托管。

项目结构清晰，包含以下主要功能模块：

- **系统配置**：支持不同硬件设备（naix、redmi）的 NixOS 系统配置、WSL（Windows Subsystem for Linux）配置，以及 `test`（模块求值测试箱，只接线不装桌面）。
- **通用模块**：提供适用于 NixOS 和 Home Manager 的通用配置模块，如字体、SSH、包管理、GUI 支持等。
- **可选功能**：包括 Docker、QEMU、VirtualBox、Waydroid、RDP-Windows、NFS/Nix-Server、RustDesk、ToDesk、Sunshine、XRDP、向日葵、linyaps、fwupd 等可选模块。
- **自定义包**：包含自定义 Nix 包，如 ntloader、a1ive-grub、grub-cyberre-theme、winfonts、fsearch 等。

## 目录结构说明

### 核心配置文件
- `flake.nix` 和 `flake.lock`：Flake 项目配置。
- `config.nix`：主配置文件。
- `README.md` 和 `.envrc`：项目说明和开发环境配置。

### 系统配置
- `hosts/`：按设备（naix、redmi、wsl、test）组织的 NixOS 配置，每台设备由 `default.nix` 组合清单 + 分类模块构成，Home Manager 用户环境内嵌于系统配置中。

### 模块
- `modules/nixos/`：NixOS 系统模块，包括：
  - `base/`：基础模块（字体、Locale、Nix、OpenSSH、用户等，所有主机共享）
  - `desktop/`：桌面环境（Console、COSMIC、Denial、GNOME、labwc、niri、Plasma6、WSLg 适配、XFCE）
  - `profiles/`：主机组合层（`desktop-host` 把桌面共享特性装成一个模块，主机一行引用）
  - `gui/`：桌面应用（Clash、Steam、Thunar、UU 远程）
  - `hardware/`：硬件（蓝牙、图形驱动、persist、boot〔含 plymouth〕等）
  - `services/`：服务（网络、NFS、Nix-Server、Pipewire、RustDesk、SunloginClient、Sunshine、ToDesk、Xrdp、fwupd、linyaps 等）
  - `virtualization/`：虚拟化（Docker、Droidloom、QEMU、RDP-Windows、VirtualBox、Waydroid）
- `modules/home/`：Home Manager 用户模块，由系统托管注入：
  - `cli/`：命令行工具（direnv、fd、git、nh、packages、xdg、zsh）
  - `gui/`：图形应用（Firefox、Heroic、Kitty、MangoHud、max-thumbnailer、Noctalia、nomacs、tracedraw、VSCode、winapps〔仅 redmi 接线，见 hosts/redmi〕、winc、dsh-desktop、通用 GUI 包〔含 wine-3dsmax 等自定义包〕）
- `modules/flake/`：flake-parts 模块（`autowire.nix` 扫描装配并声明模块树选项，`checks.nix` 交付断言，`packages.nix` 按 `packages/` 目录暴露包）。
- 引用约定：主机引用走 `flake.config.nixosModules.*` / `homeModules.*`（字符串键，一行一个模块）；模块之间互相引用走相对路径，nixd/statix 可直接解析。
- `overlays/`：仓库 overlay（唯一入口，`default.nix` 里也放小工具）。
- `docs/`：设计与审查文档。

### 自定义包
- `packages/`：自定义 Nix 包。

## 使用说明

### 依赖
- Nix 包管理器（推荐使用 NixOS）
- 启用 Nix Flakes 支持

### 快速开始

1. 克隆本仓库：
   ```bash
   git clone https://gitee.com/linuxwhata/nix-config.git
   cd nix-config
   ```

2. 使用 direnv 自动加载开发环境（如果已配置）：
   ```bash
   direnv allow
   ```

3. 构建并切换指定配置（Home Manager 用户环境随系统一并部署）：
   ```bash
   sudo nixos-rebuild switch --flake .#主机名
   ```

### 验证

- `nix flake check`：主机求值 + checks（含 `repo-policy`、`statix` 等不变量）。
- `nix fmt`：nixfmt + statix + deadnix + ruff。
- `nix build .#<包名>`：单独构建某个包。

### 自定义

- 修改 `hosts/<设备>/` 下的设备配置以适配您的硬件（`default.nix` 为组合清单，一行一个模块）。
- 通过 `modules/` 中的模块扩展功能，按需启用。

## 许可证

本项目基于 MIT 许可证，详细信息请参阅 `LICENSE` 文件。
