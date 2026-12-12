#!/usr/bin/env python3
"""把 3ds Max 的 Qt6WebEngineCore.dll 里那条 INT3 改成 NOP。

为什么：Chromium 在 VirtualProtect 之后检查"旧保护属性必须是 PAGE_READWRITE"，而 Wine 对该区域
返回 PAGE_WRITECOPY，检查失败就执行 INT3（0x80000003），QtWebEngine 的 renderer 起不来、面板
全白。Wine 侧没有修法，升基线到 12.0 也照崩，只能跳过这条检查。
背景与实测见 docs/wine-3dsmax-qtwebengine.md。
"""

import argparse
import mmap
import os
import re
import shutil
import struct
import sys
import time

# test eax,eax / jne +1 / int3 / cmp dword [rsp+0x40],4 / je +1，紧随其后就是被跳过的那条 int3
CORE = bytes.fromhex("85c07501cc837c2440047401")
# 前面必须是 call [rip+disp32]（经导入表调 VirtualProtect），否则不一定是这条检查
CALL_THUNK = b"\xff\x15"
INT3 = 0xCC
NOP = 0x90
IMAGE_SCN_MEM_EXECUTE = 0x20000000
RVA_RE = re.compile(r"(?:0[xX])?[0-9a-fA-F]+")


def fail(message):
    print(message, file=sys.stderr)
    sys.exit(1)


def executable_sections(fh, size):
    """返回可执行节的 (名字, VirtualAddress, PointerToRawData, 文件内结束偏移)。"""
    dos = fh.read(0x40)
    if dos[:2] != b"MZ":
        fail("不是 PE 文件")
    e_lfanew = struct.unpack_from("<I", dos, 0x3C)[0]
    fh.seek(e_lfanew)
    coff = fh.read(24)
    if coff[:4] != b"PE\0\0":
        fail("PE 头损坏")
    nsections = struct.unpack_from("<H", coff, 6)[0]
    optsize = struct.unpack_from("<H", coff, 20)[0]
    fh.seek(e_lfanew + 24 + optsize)
    sections = []
    for _ in range(nsections):
        raw = fh.read(40)
        name = raw[:8].rstrip(b"\0").decode("ascii", "replace")
        _vsize, vaddr, rawsize, rawptr = struct.unpack_from("<IIII", raw, 8)
        characteristics = struct.unpack_from("<I", raw, 36)[0]
        if characteristics & IMAGE_SCN_MEM_EXECUTE and rawsize:
            sections.append((name, vaddr, rawptr, min(rawptr + rawsize, size)))
    return sections


def find_candidates(mm, sections):
    """找出所有"旧保护检查"的位置：(节名, RVA, 文件偏移, 当前字节)。"""
    hits = []
    for name, vaddr, rawptr, end in sections:
        pos = mm.find(CORE, rawptr, end)
        while pos != -1:
            if pos - 6 >= rawptr and mm[pos - 6 : pos - 4] == CALL_THUNK:
                target = pos + len(CORE)
                hits.append((name, vaddr + (target - rawptr), target, mm[target]))
            pos = mm.find(CORE, pos + 1, end)
    return hits


def listing(hits):
    return "\n".join(
        f"  RVA {rva:#010x}  文件偏移 {off:#x}  当前 {byte:#04x}"
        for _name, rva, off, byte in hits
    )


def main():
    parser = argparse.ArgumentParser(
        description="把 Qt6WebEngineCore.dll 里 VirtualProtect 旧保护检查的 INT3 改成 NOP（先备份）"
    )
    parser.add_argument(
        "--rva",
        help="崩溃日志里的 Qt6WebEngineCore.dll+<RVA>；有多处候选时用它指定",
    )
    args = parser.parse_args()

    # 与同包 set-dpi.sh / set-ui-language.sh 的口径一致：非法取值打印用法并以 2 退出。
    want = None
    if args.rva is not None:
        if not RVA_RE.fullmatch(args.rva):
            parser.error(f"--rva 需要十六进制 RVA（如 03cd2c21），收到 {args.rva!r}")
        want = int(args.rva, 16)

    prefix = os.environ.get("WINEPREFIX") or os.path.expanduser("~/.wine-3dsmax")
    dll = os.path.join(
        prefix,
        "drive_c",
        "Program Files",
        "Autodesk",
        "3ds Max 2026",
        "Qt6WebEngineCore.dll",
    )
    if not os.path.isfile(dll):
        fail(f"未找到 {dll}")

    size = os.path.getsize(dll)
    with (
        open(dll, "rb") as fh,
        mmap.mmap(fh.fileno(), 0, access=mmap.ACCESS_READ) as mm,
    ):
        hits = find_candidates(mm, executable_sections(fh, size))

    if not hits:
        fail(
            "没找到那条检查（call [rip+…] / test eax,eax / jne +1 / int3 / "
            "cmp dword [rsp+0x40],4 / je +1 / int3）；Qt 版本变了的话，按 "
            "docs/wine-3dsmax-qtwebengine.md 用崩溃日志里的 RVA 核对"
        )

    if want is not None:
        picked = [hit for hit in hits if hit[1] == want]
        if not picked:
            fail(f"--rva {want:#x} 不在候选里，现有候选：\n{listing(hits)}")
        _name, rva, off, byte = picked[0]
    elif len(hits) > 1:
        fail(
            f"找到 {len(hits)} 处候选，无法判断该改哪一处，请用 --rva 指定：\n{listing(hits)}"
        )
    else:
        _name, rva, off, byte = hits[0]

    if byte == NOP:
        print(f"已是 NOP，无需改动（RVA {rva:#x}，文件偏移 {off:#x}）")
        return
    if byte != INT3:
        fail(f"RVA {rva:#x} 处是 {byte:#04x}，既不是 INT3 也不是 NOP，中止")

    backup = f"{dll}.bak-nop-{time.strftime('%Y%m%d-%H%M%S')}"
    shutil.copy2(dll, backup)
    with open(dll, "r+b") as fh:
        fh.seek(off)
        fh.write(bytes([NOP]))
        fh.flush()
        os.fsync(fh.fileno())
    with open(dll, "rb") as fh:
        fh.seek(off)
        if fh.read(1) != bytes([NOP]):
            fail(f"写入后校验失败，原文件备份在 {backup}")

    print(f"已把 RVA {rva:#x}（文件偏移 {off:#x}）的 INT3 改成 NOP")
    print(f"备份：{backup}")


if __name__ == "__main__":
    main()
