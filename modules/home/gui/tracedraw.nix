# 动机：tracedraw 是用户级 GUI 应用（Dolphin 里 .cdr 缩略图 + 双击打开），随 home-manager 装用户
#       profile（~/.nix-profile），不进系统 environment.systemPackages；包内 share/thumbnailers 与
#       share/applications 经 XDG_DATA_DIRS 对 KDE 可见。
# 取舍：双击 .cdr 经 home-manager 的 xdg.mimeApps 写 ~/.config/mimeapps.list（用户级，优先于系统
#       /etc/xdg/mimeapps.list，故不占系统层）。
{ pkgs, lib, ... }:

{
  home.packages = [
    pkgs.tracedraw
    pkgs.ai8-close
  ];

  # Dolphin 右键动作：对导出的经典 AI 跑 ai8-close（为什么只能在导出后处理、补的是什么，
  # 见 packages/ai8-close/ai8-close.py 的 docstring）。
  #
  # MIME 只能写 application/illustrator：.ai 在本机一律判成它，连 PDF 兼容的 .ai 也一样（实测
  # xdg-mime 与 file(1) 结论不同，KDE 认前者），所以靠 MIME 区分不出「经典 AI」——菜单会出现在
  # 两种 .ai 上，由脚本内的 DSC 文件头校验把 PDF 版与别家 .ai 挡在外面。
  #
  # 两个动作：补线（就地，--no-backup：经典 AI 是导出产物，重导一次就有，素材目录里不必堆
  # .bak）与只检查（不写文件，先看要补几条）。--notify：Dolphin 里没有 stdout，结果靠桌面
  # 气泡报；管道里跑不带它就不会弹。
  xdg = {
    dataFile."kio/servicemenus/ai8-close.desktop" = {
      # KDE 只直接运行已授权的本地动作；Store 文件不能在点击时再补执行位。
      executable = true;
      text = ''
        [Desktop Entry]
        Type=Service
        MimeType=application/illustrator;
        Actions=ai8Close;ai8Check;
        X-KDE-ServiceTypes=KonqPopupMenu/Plugin
        X-KDE-Priority=TopLevel

        [Desktop Action ai8Close]
        Name=补齐 Illustrator 8 闭合线
        Icon=tracedraw
        Exec=${pkgs.ai8-close}/bin/ai8-close --notify --no-backup -- %F

        [Desktop Action ai8Check]
        Name=检查 Illustrator 8 闭合线（不写文件）
        Icon=tracedraw
        Exec=${pkgs.ai8-close}/bin/ai8-close --check --notify -- %F
      '';
    };

    # mimeApps 模块默认 enable=false，只设 defaultApplications 不会生成 ~/.config/mimeapps.list；
    # 显式打开，下面这些关联才真正写入。
    mimeApps.enable = true;
    mimeApps.defaultApplications = {
      # .cdr 的真实 MIME 是 application/vnd.corel-draw；包内 desktop 条目已含 canonical 类型，
      # 见 packages/tracedraw
      "application/vnd.corel-draw" = [ "tracedraw.desktop" ];
    };
  };

  # KDE6 的缩略图机制（FilePreviewJob）原生支持 freedesktop .thumbnailer，插件 Id 就是文件名
  # （tracedraw.thumbnailer → "tracedraw"）；但 PreviewJob 只请求 enabledPluginIds 白名单里的插件，
  # 白名单来自 Dolphin 的 ~/.config/dolphinrc [PreviewSettings] Plugins，新装插件不在其中就不会出图。
  # 故激活时把它追加进去（幂等：已在则跳过）。用 kread/kwriteconfig6 只改这一个键，不动 Dolphin 其它
  # 设置；注意激活脚本 PATH 只含 coreutils/grep 等，不含 kconfig，必须用绝对路径调用。
  #
  # 只在用户已有显式白名单时追加：键缺失时 Dolphin 用 KIO::PreviewJob::defaultPlugins()（全部可用
  # 插件，自动包含 tracedraw），写成 ",tracedraw" 会让键存在并顶掉默认列表，反而禁用其它预览。
  home.activation.tracedrawDolphinThumbnailer = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    kreadconfig6=${pkgs.kdePackages.kconfig}/bin/kreadconfig6
    kwriteconfig6=${pkgs.kdePackages.kconfig}/bin/kwriteconfig6
    if $kreadconfig6 --file dolphinrc --group PreviewSettings --dump 2>/dev/null | grep -qE '^[[:space:]]*Plugins:'; then
      plugins=$($kreadconfig6 --file dolphinrc --group PreviewSettings --key Plugins 2>/dev/null || true)
      if [ -n "$plugins" ] && ! printf '%s' "$plugins" | tr ',' '\n' | grep -qx tracedraw; then
        $DRY_RUN_CMD $kwriteconfig6 --file dolphinrc --group PreviewSettings --key Plugins "''${plugins},tracedraw"
      fi
    fi
  '';
}
