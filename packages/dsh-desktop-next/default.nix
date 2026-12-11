{
  appimageTools,
  fetchurl,
  lib,
}:
let
  pname = "dsh-desktop-next";
  version = "2.0.25";

  src = fetchurl {
    url = "https://github.com/anywhere-labs/dsh-desktop/releases/download/v${version}-next/DSH-NEXT-${version}-next-x86_64.AppImage";
    hash = "sha256-8LKCxCNHoqkb00eUvSw2VkLAaPGwLHAKGshQB58D3lI=";
  };

  appimageContents = appimageTools.extract {
    inherit pname version src;
  };
in
appimageTools.wrapType2 {
  inherit pname version src;
  # home/gui/dsh-desktop.nix 要拿同一棵解包树做可写镜像源，经 passthru 暴露，避免两处
  # 各自 extract —— 内容寻址下不重复构建，但参数漂移会让镜像与包静默不同源。
  passthru = {
    inherit appimageContents;
  };
  extraInstallCommands = ''
    install -Dm444 ${appimageContents}/dsh-desktop-next.desktop \
      $out/share/applications/dsh-desktop-next.desktop
    substituteInPlace $out/share/applications/dsh-desktop-next.desktop \
      --replace-fail 'Exec=AppRun' 'Exec=dsh-desktop-next'

    cp -r --no-preserve=mode ${appimageContents}/usr/share/icons $out/share
  '';

  meta = {
    description = "An open-source desktop client, built on DeepSeek Harness";
    homepage = "https://github.com/anywhere-labs/dsh-desktop";
    changelog = "https://github.com/anywhere-labs/dsh-desktop/releases/tag/v${version}-next";
    license = lib.licenses.mit;
    mainProgram = "dsh-desktop-next";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
}
