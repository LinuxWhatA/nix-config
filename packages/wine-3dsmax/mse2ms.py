#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""解密/重加密 3ds Max 加密脚本 (.mse)。

算法来自 QuickBMS 的 3ds Max mse scripts decrypter（版本 0/1）。版本 1 的 MODE 3 里有
两个易错点：RAND 的取负不是按位取反；4 位 nibble 交换不是循环移位。
"""

import os
import struct
import sys

MASK32 = 0xFFFFFFFF


def _rand3(key: int) -> tuple[int, int]:
    key = (key * 0x4FAC51FB) & MASK32
    key = (-key) & MASK32
    key = (key + 0x269EC3) & MASK32
    return key, (key >> 16) & 0x7FFF


def decrypt(data: bytes) -> bytes:
    if not data:
        return b""
    if data[0] != 0x43:
        key = 0xECD6D157
        out = bytearray()
        for byte in data:
            key = (key * 0x343FD) & MASK32
            key = (key + 0x269EC3) & MASK32
            ret = (key >> 16) & 0x7FFF
            plain = (byte ^ ret) & 0xFF
            if plain == 0xFF:
                break
            out.append(plain)
        return bytes(out)
    if len(data) < 13:
        raise ValueError("版本 1 头被截断")
    mode, key, tmp = struct.unpack_from("<III", data, 1)
    key = (key + tmp) & MASK32
    key ^= tmp
    pos = 1 + 12

    def rand(m: int) -> tuple[int, int]:
        nonlocal key
        if m == 3:
            key, ret = _rand3(key)
            return key, ret
        key = (key * 0x343FD) & MASK32
        key = (key + 0x269EC3) & MASK32
        return key, (key >> 16) & 0x7FFF

    _key, ret = rand(mode)
    skip = ret & 0x7F
    for _ in range(skip):
        pos += 1
        _key, _ret = rand(mode)
    if mode in (0, 2):
        return data[pos:]
    out = bytearray()
    for byte in data[pos:]:
        _key, ret = rand(mode)
        if mode == 3:
            if key & 1:
                byte = ((byte << 4) | (byte >> 4)) & 0xFF
            byte ^= ret
            byte &= 0xFF
            if byte == 0xFF:
                break
            out.append(byte)
            signed = byte | (-0x100) if byte & 0x80 else byte
            key = (key + signed) & MASK32
        else:
            byte ^= ret
            byte &= 0xFF
            if byte == 0xFF:
                break
            out.append(byte)
    return bytes(out)


def encrypt_mse(
    source: bytes,
    mode: int = 3,
    key_field: int | None = None,
    tmp: int | None = None,
) -> bytes:
    if mode != 3:
        raise ValueError("encrypt_mse 当前只实现版本 1 / MODE 3")
    if key_field is None:
        key_field = int.from_bytes(os.urandom(4), "little")
    if tmp is None:
        tmp = int.from_bytes(os.urandom(4), "little")
    start = ((key_field + tmp) & MASK32) ^ tmp
    key, ret = _rand3(start)
    skip = ret & 0x7F
    skip_bytes = bytes(int.from_bytes(os.urandom(1), "little") for _ in range(skip))
    for _ in range(skip):
        key, _ret = _rand3(key)
    out = bytearray()
    for plain in source:
        key, ret = _rand3(key)
        cipher = (plain ^ ret) & 0xFF
        if key & 1:
            cipher = ((cipher << 4) | (cipher >> 4)) & 0xFF
        out.append(cipher)
        signed = plain | (-0x100) if plain & 0x80 else plain
        key = (key + signed) & MASK32
    key, ret = _rand3(key)
    cipher = (0xFF ^ ret) & 0xFF
    if key & 1:
        cipher = ((cipher << 4) | (cipher >> 4)) & 0xFF
    out.append(cipher)
    return b"\x43" + struct.pack("<III", mode, key_field, tmp) + skip_bytes + bytes(out)


def _write_output(src: str, dst: str, out: bytes, force: bool) -> bytes:
    if os.path.exists(dst) and not force:
        raise FileExistsError(f"目标已存在：{dst}（源 {src}，使用 --force 覆盖）")
    try:
        with open(dst, "wb") as fh:
            fh.write(out)
    except OSError as exc:
        raise OSError(f"写入 {dst}（源 {src}）失败: {exc}") from exc
    return out


def decrypt_file(src: str, dst: str, force: bool = False) -> bytes:
    try:
        with open(src, "rb") as fh:
            raw = fh.read()
    except OSError as exc:
        raise OSError(f"读取 {src} 失败: {exc}") from exc
    try:
        out = decrypt(raw)
    except ValueError as exc:
        raise ValueError(f"{src}: {exc}") from exc
    return _write_output(src, dst, out, force)


def encrypt_file(src: str, dst: str, force: bool = False) -> bytes:
    try:
        with open(src, "rb") as fh:
            raw = fh.read()
    except OSError as exc:
        raise OSError(f"读取 {src} 失败: {exc}") from exc
    return _write_output(src, dst, encrypt_mse(raw), force)


def main(argv: list[str]) -> int:
    args = list(argv)
    force = "--force" in args
    args = [arg for arg in args if arg != "--force"]
    if args and args[0] == "-d":
        if len(args) != 2:
            print("用法: python3 mse2ms.py -d <目录> [--force]", file=sys.stderr)
            return 2
        root = args[1]
        if not os.path.isdir(root):
            print(f"目录不存在: {root}", file=sys.stderr)
            return 1
        count = failed = 0
        for base, _dirs, names in os.walk(root):
            for name in sorted(names):
                if not name.lower().endswith(".mse"):
                    continue
                src = os.path.join(base, name)
                dst = os.path.join(base, name[:-4] + ".ms")
                try:
                    decrypt_file(src, dst, force=force)
                except (OSError, ValueError) as exc:
                    print(f"  !! {exc}", file=sys.stderr)
                    failed += 1
                    continue
                count += 1
                print(f"  {src} -> {dst}")
        if failed:
            print(f"完成: 解密 {count} 个 .mse，失败 {failed} 个", file=sys.stderr)
            return 1
        print(f"完成: 解密 {count} 个 .mse")
        return 0
    if args and args[0] == "-e":
        if len(args) not in (2, 3):
            print(
                "用法: python3 mse2ms.py -e <文件.ms> [输出.mse] [--force]",
                file=sys.stderr,
            )
            return 2
        src = args[1]
        if not os.path.isfile(src):
            print(f"文件不存在: {src}", file=sys.stderr)
            return 1
        dst = args[2] if len(args) == 3 else os.path.splitext(src)[0] + ".mse"
        try:
            out = encrypt_file(src, dst, force=force)
        except (OSError, ValueError) as exc:
            print(f"重加密失败: {exc}", file=sys.stderr)
            return 1
        print(f"已重加密: {src} -> {dst} ({len(out)} 字节)")
        return 0
    if not args:
        print(__doc__)
        return 2
    if len(args) > 2:
        print("用法: python3 mse2ms.py [--force] <文件.mse> [输出.ms]", file=sys.stderr)
        return 2
    src = args[0]
    if not os.path.isfile(src):
        print(f"文件不存在: {src}", file=sys.stderr)
        return 1
    dst = args[1] if len(args) > 1 else os.path.splitext(src)[0] + ".ms"
    try:
        out = decrypt_file(src, dst, force=force)
    except (OSError, ValueError) as exc:
        print(f"解密失败: {exc}", file=sys.stderr)
        return 1
    print(f"已解密: {src} -> {dst} ({len(out)} 字节)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
