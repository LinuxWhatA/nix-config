{
  stdenvNoCC,
  lib,
  makeWrapper,
  bash,
  coreutils,
  curl,
  util-linux,
  gnutar,
}:

stdenvNoCC.mkDerivation {
  pname = "uudeck";
  version = "1.0";

  src = ./uuplugin_monitor.sh;
  dontUnpack = true;
  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    runHook preInstall
    install -Dm755 $src $out/bin/uudeck
    patchShebangs $out/bin/uudeck
    runHook postInstall
  '';

  # 脚本以 root 运行且脱离桌面 envfs，所需命令必须随闭包封闭
  postFixup = ''
    wrapProgram $out/bin/uudeck \
      --prefix PATH : ${
        lib.makeBinPath [
          bash
          coreutils
          curl
          util-linux
          gnutar
        ]
      }
  '';

  meta = {
    description = "网易UU加速器插件监控脚本，自动下载、校验并启动 uuplugin";
    homepage = "https://uu.163.com";
    license = lib.licenses.mit;
    mainProgram = "uudeck";
    platforms = lib.platforms.linux;
  };
}
