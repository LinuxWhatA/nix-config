#!/usr/bin/env python3
"""把字体里指定的 face 复制出来，只改写 name 表，供只认字体内部家族名的应用使用。

背景：CorelDRAW 系文件（.cdr/.cmx）在 FontsUsed 与样式里存精确家族名，例如
`Noto Sans SC`。Rust 生态的 fontdb（TraceDraw、resvg、Typst 都用它）作者明确
表示不支持 fontconfig 的 alias/match（RazrFalcon/fontdb#59），它只扫字体文件、
读 name 表建索引。因此 `<alias prefer>` 能让 fc-match 命中，却让应用继续报
`font "<名字>" is not installed` 并静默回退到别的字形。

唯一可靠的办法是让系统里真的存在那个家族名：从同源的字体派生出目标家族名的变体。
发行版也是这么做的（Fedora 的 google-noto-sans-cjk-subset-fonts 等）。

本脚本刻意只动 name 表、不动轮廓/cmap/fvar，因此派生字体的字形与源字体完全一致，
不存在子集化裁字导致生僻字缺失的风险。

用法：
    rewrite-face.py <目标路径> --src 源字体 --from "旧家族名" --to "新家族名"
    rewrite-face.py <目标路径> --search-dir 字体目录 --from "旧家族名" --to "新家族名"

源字体可以是 .ttf / .otf / .ttc / .otc：只含单个 face 的格式直接校验家族名，
集合格式按家族名挑出对应 face。--search-dir 则改为在该目录里递归找持有 --from
家族名的那个文件，并检查整个源目录内是否已存在目标家族。

PostScript 前缀不按家族名推导：家族名 `Noto Sans CJK SC` 的 SC 是大写，PS 名却是
`NotoSansCJKsc`（sc 小写），推导出来的值对不上会导致替换变成空操作。因此旧前缀一律
从字体的 nameID 6 读取。新前缀与显示名分开：常见英文名去空格，其余用稳定的 ASCII 前缀。
"""

from __future__ import annotations

import argparse
import hashlib
import re
import struct
import sys
from pathlib import Path

from fontTools.ttLib import TTCollection, TTFont, TTLibError, newTable

# 扫描目录时视为「这个文件不是可用字体」的异常。刻意只收窄到这几种：
# 宽泛的 except Exception 会把 fontTools 内部 bug、MemoryError 等一并吞掉，
# 最后报出「没有任何字体文件提供家族 X」——错误信息指向错误的根因。
FONT_READ_ERRORS = (TTLibError, struct.error, AssertionError, OSError)

# fontTools 能读的容器格式。ttf/otf 单 face，ttc/otc 是集合。
COLLECTION_SUFFIXES = (".ttc", ".otc")
SINGLE_SUFFIXES = (".ttf", ".otf")
ALL_SUFFIXES = COLLECTION_SUFFIXES + SINGLE_SUFFIXES


def _is_unicode(record) -> bool:
    """fontdb 认作 Unicode 的 name 记录：Unicode 平台，或 Windows 的 symbol / BMP 编码。"""
    return record.platformID == 0 or (
        record.platformID == 3 and record.platEncID in (0, 1)
    )


def _is_mac_roman(record) -> bool:
    return record.platformID == 1 and record.platEncID == 0


def _decode(record) -> str | None:
    """按 fontdb 的口径解码：Unicode 记录走 UTF-16BE，MacRoman 记录走 mac_roman。

    fontdb 把解不出来的记录直接丢出索引，这里同样跳过，不让它把脚本打挂。
    """
    encoding = "utf-16-be" if _is_unicode(record) else "mac_roman"
    try:
        return record.string.decode(encoding)
    except UnicodeDecodeError:
        return None


def read_families(font: TTFont) -> list[str]:
    """按 fontdb 的 parse_names 规则，返回这个 face 会被索引成的全部家族名。

    fontdb 先取 nameID 16（typographic family），一条都没有才回退 nameID 1；该 nameID 的
    全部 Unicode 记录都进索引（不只英文槽），其中没有英文时再补第一条 MacRoman。源定位与
    「目标家族是否已被占用」都按这个口径判定，否则在 nameID 16 与 1 不一致的字体上会漏判。
    """
    table = font.get("name")
    if table is None:
        return []
    for name_id in (16, 1):
        families: list[str] = []
        has_english = False
        for record in table.names:
            if record.nameID != name_id or not _is_unicode(record):
                continue
            text = _decode(record)
            if text is None:
                continue
            families.append(text)
            if record.platformID == 3 and record.langID == 0x409:
                has_english = True
        if not has_english:
            for record in table.names:
                if record.nameID != name_id or not _is_mac_roman(record):
                    continue
                text = _decode(record)
                if text is not None:
                    families.append(text)
                    break
        if families:
            return families
    return []


def open_faces(path: str) -> list[TTFont]:
    """打开字体文件，返回其中全部 face（单 face 格式返回长度为 1 的列表）。

    容器类型按后缀判断：ttc/otc 是集合，ttf/otf 单 face。
    """
    suffix = Path(path).suffix.lower()
    if suffix not in ALL_SUFFIXES:
        sys.exit(f"{path}: 不支持的字体格式 {suffix!r}，只认 {', '.join(ALL_SUFFIXES)}")
    if suffix in COLLECTION_SUFFIXES:
        return TTCollection(path, lazy=False).fonts
    return [TTFont(path, lazy=False)]


def load_face(path: str, family: str) -> tuple[TTFont, list[TTFont]]:
    """在 open_faces 的结果里按 family 找 face。

    不写死下标：上游重排 OTC 成员顺序时会在这里响亮失败，而不是静默改错目标。多个 face
    都声明同一个家族时同样报错——typographic family 常被同族多个字重共用，挑第一个等于
    静默选错字形。
    返回 (目标 face, 同容器内的全部 face)，后者用于检测目标家族名是否已被占用。
    """
    faces = open_faces(path)
    matches = [face for face in faces if family in read_families(face)]
    if len(matches) > 1:
        sys.exit(f"{path}: 家族 {family!r} 在该文件的多个 face 里都成立，无法确定源")
    if not matches:
        available = [read_families(face) for face in faces]
        sys.exit(f"{path}: 找不到家族 {family!r}，该文件内有：{available}")
    return matches[0], faces


def find_source(directory: str, family: str, target_family: str) -> str:
    """在目录里递归找持有 family 家族名的字体文件。

    多字体包（如 noto-fonts-cjk-sans 同时含 NotoSansCJK 与 NotoSansMonoCJK 两个 TTC）
    不能按排序取第一个：上游改个文件名就会静默派生到另一套字形上。这里逐个打开比对，
    命中多个同样报错——那说明包结构变了，应当人工确认而不是随便选。
    """
    hits: list[str] = []
    conflicts: list[str] = []
    for path in sorted(Path(directory).rglob("*")):
        if path.suffix.lower() not in ALL_SUFFIXES or not path.is_file():
            continue
        try:
            families = {
                name for face in open_faces(str(path)) for name in read_families(face)
            }
        except FONT_READ_ERRORS:
            # 损坏或非字体文件：扫描阶段跳过即可，真正用到时 load_face 会响亮报错
            continue
        if family in families:
            hits.append(str(path))
        if target_family in families:
            conflicts.append(str(path))

    if conflicts:
        sys.exit(f"{directory}: 目标家族 {target_family!r} 已存在：{conflicts}")
    if not hits:
        sys.exit(f"{directory}: 没有任何字体文件提供家族 {family!r}")
    if len(hits) > 1:
        sys.exit(f"{directory}: 家族 {family!r} 出现在多个文件里，无法确定源：{hits}")
    return hits[0]


def read_ps_prefix(font: TTFont) -> str:
    """从字体自己读出 PostScript 名前缀，而不是从家族名推导。

    PostScript 名的后缀大小写不跟随家族名：家族名是 `Noto Sans CJK SC`（SC 大写），
    但 PS 名是 `NotoSansCJKsc-Thin`（sc 小写）。按家族名去空格推导会得到
    `NotoSansCJKSC`，与文件里的实际值对不上，替换就成了空操作——踩过这个坑，
    所以这里改为读取真实值，失败才报错。
    """
    if font.get("name") is None:
        sys.exit(f"{font}: 没有 name 表，无法确定替换前缀")
    for record in font["name"].names:
        if record.nameID == 6 and (_is_unicode(record) or _is_mac_roman(record)):
            if prefix := (_decode(record) or "").split("-", 1)[0]:
                return prefix
            break
    sys.exit(f"{font}: 读不到 PostScript 名（nameID 6），无法确定替换前缀")


def ps_name_ids(font: TTFont) -> set[int]:
    ids = {6, 25}
    if "fvar" in font:
        # 单独解析实例引用，避免把 fvar 装进 TTFont 的表缓存而触发重编译。
        fvar = newTable("fvar")
        fvar.decompile(font.getTableData("fvar"), font)
        ids.update(
            i.postscriptNameID for i in fvar.instances if i.postscriptNameID != 0xFFFF
        )
    return ids


def rewrite(font: TTFont, old_family: str, new_family: str) -> None:
    table = font["name"]
    old_ps = read_ps_prefix(font)
    new_ps = new_family.replace(" ", "")
    if new_ps == old_ps or not re.fullmatch(r"[A-Za-z0-9]{1,48}", new_ps):
        # PS 前缀必须是 ASCII，且要为字重后缀留空间；哈希避免与源共用同一个 PS 名。
        new_ps = (
            "FontAlias" + hashlib.sha256(new_family.encode("utf-8")).hexdigest()[:24]
        )

    ps_ids = ps_name_ids(font)
    # 在原文上同时匹配两个词，避免替换产生的新名称又被下一轮命中。
    tokens = sorted({old_family, old_ps}, key=len, reverse=True)
    pattern = re.compile("|".join(map(re.escape, tokens)))
    kept = []
    unicode_fallbacks: dict[int, str] = {}
    for record in table.names:
        text = record.toUnicode()
        if record.nameID in ps_ids or (old_family == old_ps and record.nameID == 3):
            replaced = text.replace(old_ps, new_ps)
        else:
            replaced = pattern.sub(
                lambda m: new_family if m[0] == old_family else new_ps, text
            )
        if replaced != text:
            try:
                replaced.encode(record.getEncoding())
            except UnicodeEncodeError:
                # 不留下会被读取器误认的旧名；若该 ID 没有 Unicode 记录，则补一条，
                # 避免可变字体的实例名等引用丢失。
                unicode_fallbacks.setdefault(record.nameID, replaced)
                continue
            record.string = replaced
        kept.append(record)
    table.names = kept

    # 这几个槽写入精确的家族名；放在替换之后，避免新名包含旧名时被二次改写。
    for name_id in (1, 4, 16):
        for lang_id in (0x409, 0x804):
            table.setName(new_family, name_id, 3, 1, lang_id)

    if "fvar" in font:
        # 实例名缺省时，FreeType 用 ID 25 合成 PS 名，而不能从 Unicode 家族名推导。
        table.setName(new_ps, 25, 3, 1, 0x409)

    unicode_ids = {record.nameID for record in table.names if _is_unicode(record)}
    for name_id, text in unicode_fallbacks.items():
        if name_id not in unicode_ids:
            table.setName(text, name_id, 0, 4, 0)


def validate_output(path: str, family: str) -> None:
    with TTFont(path, lazy=True) as font:
        if family not in read_families(font):
            sys.exit(f"{path}: 派生结果未声明家族 {family!r}")
        ps_ids = ps_name_ids(font)
        for name_id in sorted(ps_ids):
            records = [
                record for record in font["name"].names if record.nameID == name_id
            ]
            if not records and name_id != 25:  # 可变字体的 PS 前缀记录不是必填项。
                sys.exit(f"{path}: 派生结果缺少 PostScript 名（nameID {name_id}）")
            for record in records:
                text = record.toUnicode()
                if not re.fullmatch(r"[!-~]{1,63}", text) or any(
                    c in "[](){}<>/%" for c in text
                ):
                    sys.exit(
                        f"{path}: 无效的 PostScript 名（nameID {name_id}）：{text!r}"
                    )


def main() -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    # dst 是唯一位置参数，源一律走 --src / --search-dir：若把 src 也做成位置参数，
    # 只给一个参数时 argparse 会把它解析成 src，--search-dir 检查却看不出冲突，
    # 两种用法互相干扰。
    parser.add_argument("dst", help="输出路径")
    parser.add_argument(
        "--src", help="源字体（.ttf/.otf/.ttc/.otc）；与 --search-dir 二选一"
    )
    parser.add_argument(
        "--from",
        dest="old_family",
        required=True,
        help="源家族名，例如 'Noto Sans CJK SC'",
    )
    parser.add_argument(
        "--to", dest="new_family", required=True, help="目标家族名，例如 'Noto Sans SC'"
    )
    parser.add_argument(
        "--search-dir",
        help="在目录里按 --from 家族名自动挑源文件（多字体包场景），与 --src 二选一",
    )
    args = parser.parse_args()

    if (args.src is None) == (args.search_dir is None):
        sys.exit("必须且只能给 --src 或 --search-dir 其中之一")

    # 同名派生会产出一个与源家族完全相同的字体，装进 fonts.packages 后系统里就有
    # 两个同名 face，应用取哪个取决于扫描顺序。这属于配置手误（改了左边忘了右边），
    # 静默成功比报错危险得多。
    if args.old_family == args.new_family:
        sys.exit(f"--from 与 --to 相同（{args.old_family!r}），无需派生")

    src = (
        args.src
        if args.src is not None
        else find_source(args.search_dir, args.old_family, args.new_family)
    )

    font, siblings = load_face(src, args.old_family)

    # 显式指定文件时也检查已有目标名；它可能是同一个 face 的另一条家族名记录。
    for face in siblings:
        if args.new_family in read_families(face):
            sys.exit(f"目标家族 {args.new_family!r} 已存在于 {src}")

    rewrite(font, args.old_family, args.new_family)

    # 独立运行时输出目录可能不存在；让 fontTools 去撞 FileNotFoundError 只会给一条
    # 无从下手的 traceback
    Path(args.dst).parent.mkdir(parents=True, exist_ok=True)
    # 保留源字体时间戳，避免同一输入在沙箱和独立运行时产出不同文件。
    font.recalcTimestamp = False
    font.save(args.dst)
    validate_output(args.dst, args.new_family)
    print(f"{args.dst}: {src}: {args.old_family} -> {args.new_family}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
