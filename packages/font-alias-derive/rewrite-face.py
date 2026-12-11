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
家族名的那个文件（多字体包里挑对源，替代「取排序第一个」）。

PostScript 前缀不按家族名推导：家族名 `Noto Sans CJK SC` 的 SC 是大写，PS 名却是
`NotoSansCJKsc`（sc 小写），推导出来的值对不上会导致替换变成空操作。因此旧前缀一律
从字体的 nameID 6 读取，新前缀才按 `--to` 去空格生成。
"""

from __future__ import annotations

import argparse
import struct
import sys
from pathlib import Path

from fontTools.ttLib import TTCollection, TTFont, TTLibError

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


def find_source(directory: str, family: str) -> str:
    """在目录里递归找持有 family 家族名的字体文件。

    多字体包（如 noto-fonts-cjk-sans 同时含 NotoSansCJK 与 NotoSansMonoCJK 两个 TTC）
    不能按排序取第一个：上游改个文件名就会静默派生到另一套字形上。这里逐个打开比对，
    命中多个同样报错——那说明包结构变了，应当人工确认而不是随便选。
    """
    hits: list[str] = []
    for path in sorted(Path(directory).rglob("*")):
        if path.suffix.lower() not in ALL_SUFFIXES or not path.is_file():
            continue
        try:
            faces = open_faces(str(path))
        except FONT_READ_ERRORS:
            # 损坏或非字体文件：扫描阶段跳过即可，真正用到时 load_face 会响亮报错
            continue
        if any(family in read_families(face) for face in faces):
            hits.append(str(path))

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
        if record.nameID == 6 and record.platformID == 3:
            return record.toUnicode().split("-")[0]
    sys.exit(f"{font}: 读不到 PostScript 名（nameID 6），无法确定替换前缀")


def rewrite(font: TTFont, old_family: str, new_family: str) -> None:
    table = font["name"]
    old_ps = read_ps_prefix(font)
    new_ps = new_family.replace(" ", "")

    def set_name(name_id: int, value: str) -> None:
        # 英/简中两个语言槽都写：只写前者会让中文界面的字体选择器出现空白条目
        table.setName(value, name_id, 3, 1, 0x409)
        table.setName(value, name_id, 3, 1, 0x804)

    # 顺序不能反：这三个 ID 改完后，下面循环对它们就是空操作，循环只负责其余记录。
    # nameID 6（PS 名）刻意不在这里写——它和实例链 267/269/… 是同一套 PS 名，
    # 统一交给循环按前缀替换，避免两处各写一半。
    set_name(1, new_family)
    set_name(4, new_family)
    set_name(16, new_family)

    # 字重实例链（nameID 256+，可变字体的 Thin..Black）里 PS 名与家族名都各有一份。
    # 这些记录不重命名的话，fontdb 按字重查询时仍会落到旧名上而匹配失败；
    # 必须遍历全部 ID 而不是只挑固定的几个，实例数量随字体版本变化。
    #
    # 两条替换必须都执行（不是 if/elif）：nameID 3 的版本串里既含 PS 名也含家族名，
    # 写成 elif 会让家族名那半永远不生效。
    for record in list(table.names):
        text = record.toUnicode()
        if not text:
            continue
        replaced = text.replace(old_ps, new_ps).replace(old_family, new_family)
        if replaced != text:
            # 必须带这条记录自己的三元组回写：固定写 (3,1,0x409) 会让 pid=1 的 Mac
            # 记录另起一条新记录，原来那条 pid=3 反而没动，留下同 ID 双份的脏数据。
            table.setName(
                replaced,
                record.nameID,
                record.platformID,
                record.platEncID,
                record.langID,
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
        help="在目录里按 --from 家族名自动挑源文件（多字体包场景），与 src 位置参数二选一",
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
        else find_source(args.search_dir, args.old_family)
    )

    font, siblings = load_face(src, args.old_family)

    # 目标家族名若已被集合内另一个 face 占用，改名会造出重名家族，应用取哪个取决于
    # 扫描顺序——这种情况应当响亮失败，让人去检查是不是挑错了源
    for other in siblings:
        if other is not font and args.new_family in read_families(other):
            sys.exit(f"目标家族 {args.new_family!r} 已被 {src} 里的另一个 face 占用")

    rewrite(font, args.old_family, args.new_family)

    # 独立运行时输出目录可能不存在；让 fontTools 去撞 FileNotFoundError 只会给一条
    # 无从下手的 traceback
    Path(args.dst).parent.mkdir(parents=True, exist_ok=True)
    font.save(args.dst)
    print(f"{args.dst}: {src}: {args.old_family} -> {args.new_family}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
