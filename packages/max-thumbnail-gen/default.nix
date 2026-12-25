# 单二进制内完成 OLE 属性读取、WMF/DIB 解码与同目录原子替换：省掉 Python/Pillow 的解释器冷启动
# 与运行时闭包，也不再经 shell 二次 fork。二进制名与 max.thumbnailer 的 Exec 契约保持不变。
{
  lib,
  rustPlatform,
}:
rustPlatform.buildRustPackage {
  pname = "max-thumbnail-gen";
  version = "0.1.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./Cargo.toml
      ./Cargo.lock
      ./src
    ];
  };

  cargoLock.lockFile = ./Cargo.lock;

  # 默认 installPhase 只安装 bin/；KIO 从 share/thumbnailers 发现插件条目。
  postInstall = ''
    install -Dm444 ${./max.thumbnailer} $out/share/thumbnailers/max.thumbnailer
  '';

  meta = {
    description = "3ds Max .max 缩略图：从内嵌 SummaryInformation 属性集提取（KDE 缓存）";
    license = lib.licenses.gpl3Plus;
    mainProgram = "max-thumbnail-render";
    platforms = [ "x86_64-linux" ];
  };
}
