#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""检测 3ds Max 插件 .ms / .mse 的编码。

MAXScript 只把带 UTF-8 BOM 的 .ms 按 UTF-8 解读；GBK 文件无 BOM 会被误读成乱码，
所以导入前按本工具结论决定是否转换。.mse 是加密产物，字符串编码已固化，须先解密。
"""

import os
import sys


def detect(data: bytes) -> tuple[str, str]:
    if not data:
        return "空文件", "没有内容"
    if data[:3] == b"\xef\xbb\xbf":
        return "UTF-8 (BOM)", "MAXScript 最可靠：任何系统都按 UTF-8 正确解读"
    if data[:4] in (b"\xff\xfe\x00\x00", b"\x00\x00\xfe\xff"):
        return "UTF-32", "建议转 UTF-8 BOM"
    if data[:2] in (b"\xff\xfe", b"\xfe\xff"):
        return "UTF-16", "建议转 UTF-8 BOM"
    try:
        data.decode("utf-8")
    except UnicodeDecodeError:
        pass
    else:
        if all(b < 128 for b in data):
            return "ASCII (纯英文)", "无中文，无编码问题"
        return "UTF-8 (无 BOM)", "建议加 BOM 保持一致"
    for enc, name in (("gbk", "GBK/GB2312 (ANSI 中文)"), ("gb18030", "GB18030")):
        try:
            data.decode(enc)
        except UnicodeDecodeError:
            continue
        return name, "MAXScript 会按 UTF-8 误读 → 乱码。导入前请转成 UTF-8 BOM。"
    return "未知/混合编码", "可能含二进制数据或损坏"


def scan(path: str) -> list[str]:
    if os.path.isdir(path):
        out: list[str] = []
        for root, _dirs, names in os.walk(path):
            for name in sorted(names):
                if name.lower().endswith((".ms", ".mse")):
                    out.append(os.path.join(root, name))
        return out
    return [path] if os.path.isfile(path) else []


def main(argv: list[str]) -> int:
    if not argv:
        print(__doc__)
        return 2
    missing = False
    for path in argv:
        files = scan(path)
        if not files:
            print(f"!! 未找到: {path}", file=sys.stderr)
            missing = True
            continue
        print(f"=== {path} ===")
        for file in files:
            try:
                raw = open(file, "rb").read()
            except OSError as exc:
                print(f"  !! {file}: {exc}", file=sys.stderr)
                missing = True
                continue
            if file.lower().endswith(".mse"):
                print(f"  {os.path.basename(file):<38} -> 加密脚本 (.mse)")
                print("      编码已固化；需解密→转 UTF-8 BOM→重加密")
                continue
            enc, note = detect(raw)
            print(f"  {os.path.basename(file):<38} -> {enc}")
            print(f"      {note}")
        print()
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
