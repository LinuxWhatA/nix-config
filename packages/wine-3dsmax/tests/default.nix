# 纯 Python 单测，不构建 wine/3ds Max：锁住 .mse 算法与编码判定的已知向量。
{ pkgs, ... }:
pkgs.runCommand "wine-3dsmax-tools-test"
  {
    nativeBuildInputs = [ pkgs.python3 ];
  }
  ''
    ${pkgs.coreutils}/bin/cp ${../mse2ms.py} mse2ms.py
    ${pkgs.coreutils}/bin/cp ${../ms-encoding.py} ms-encoding.py
    ${pkgs.coreutils}/bin/cp ${./test_tools.py} test_tools.py
    python3 test_tools.py
    ${pkgs.coreutils}/bin/touch $out
  ''
