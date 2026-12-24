# Winc 编辑器：用户级 GUI 应用，随 home-manager 装用户 profile，不进系统 environment.systemPackages；
# 包内 desktop/MIME/文件管理器动作经 XDG_DATA_DIRS 对 KDE 可见（与 tracedraw 同法）。
# 不占通用类型（text/plain 等）：只登记 winc 自己的项目类型与 URL 协议，避免抢走别家默认应用。
{ pkgs, lib, ... }:

{
  # mxs-format 是 MaxScript 插件声明的格式化器，Winc 按 PATH 查找它。
  home.packages = [
    pkgs.winc
    pkgs.mxs-format
  ];

  # Winc 只从配置目录加载插件，且要求 plugin.json 是普通文件；Home Manager 的文件选项只会
  # 建软链，因此由激活脚本从包目录复制出真实文件；首次切换前需移走旧脚本创建的同名目录。
  home.activation.wincMaxscriptPlugin = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    dest="$HOME/.config/winc/plugins/atelierbump.language-maxscript"
    src="${pkgs.winc-maxscript-plugin}/share/winc/plugins/atelierbump.language-maxscript"
    (
      marker=.home-manager-winc-maxscript
      if [[ -L "$dest" || ( -e "$dest" && ( ! -f "$dest/$marker" || -L "$dest/$marker" ) ) ]]; then
        echo "拒绝覆盖非受管插件，请先备份并移走 $dest" >&2
        exit 1
      fi
      if [[ -z "$DRY_RUN_CMD" ]]; then
        parent=$(dirname "$dest")
        mkdir -p "$parent"
        tmp=$(mktemp -d "$parent/.maxscript.XXXXXXXX")
        trap 'rm -rf -- "''${tmp:?}"' EXIT
        cp -r --no-preserve=mode "$src/." "$tmp/"
        touch "$tmp/$marker"
        if [[ -d "$dest" ]]; then
          mv -T --exchange --no-copy "$tmp" "$dest"
        else
          mv -T --no-clobber "$tmp" "$dest"
        fi
      fi
    )
  '';

  # mimeApps 模块默认 enable=false，只设 defaultApplications 不会生成 ~/.config/mimeapps.list，
  # 双击 .winc-project 与点击 winc:// 链接就不会落到 winc 上。
  xdg.mimeApps.enable = true;
  xdg.mimeApps.defaultApplications = {
    # 类型由包内 share/mime/packages/winc.xml 注册（见 packages/winc）
    "application/x-winc-project" = [ "winc.desktop" ];
    "x-scheme-handler/winc" = [ "winc-url-handler.desktop" ];
  };
}
