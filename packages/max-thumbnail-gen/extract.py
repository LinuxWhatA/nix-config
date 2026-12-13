#!/usr/bin/env python3
"""从 .max 内嵌缩略图提取 PNG。

格式已对 MaxThumbnailSaver.dll（写）与 MaxThumbnailProvider.dll（读）静态核实：
OLE 属性集 \\x05SummaryInformation 的 PIDSI_THUMBNAIL（属性 id=0x11）值是 VT_CF（0x47）
剪贴板数据，按 CLIPDATA 布局：

    0x00  WORD  vt=0x47, WORD pad
    0x04  DWORD cbSize        （通常为 WMF 字节数 + 16）
    0x08  DWORD ulClipFmt     （-1 = 自定义格式）
    0x0C  DWORD cfFormat      （3）
    0x10  WORD 1, WORD width, WORD height, WORD 0   （Max 宽高头）
    0x18  WMF（标准头 + META_STRETCHDIB 记录）

META_STRETCHDIB 的参数区之后是标准 BITMAPINFOHEADER + DIB 像素。这里按结构解析：先校验
VT_CF/CLIPDATA 头，再在 WMF 里找 STRETCHDIB 记录，最后取它后面的 BITMAPINFOHEADER，不依赖
固定偏移，也不把未识别的字节猜成 DIB。

用法：extract.py <源 .max> <输出 .png> [请求边长]
  请求边长忽略：输出内嵌图原生尺寸（512 宽是 Max 的默认缩略图尺寸，不是格式常量）。
"""

import struct
import sys

import olefile  # type: ignore[import-untyped]  # 无类型桩
from PIL import Image  # type: ignore[import-not-found]  # 无类型桩

VT_CF = 0x47
CF_METAFILEPICT = 3
META_STRETCHDIB = 0x0F43
_SUMMARY_INFORMATION = "\x05SummaryInformation"
_MAX_DIB_EDGE = 4096
# 为最大 32 位 DIB 外的属性与各层头部留余量，且在 olefile 物化流前检查。
_MAX_SUMMARY_BYTES = _MAX_DIB_EDGE**2 * 4 + 1024**2
_PROPERTY_ENTRY = struct.Struct("<II")
_WMF_HEADER_SIZE = 18
_WMF_RECORD_HEADER = struct.Struct("<IH")
# ROP(4) + usage(2) + 8 个 int16(16)
_STRETCHDIB_PARAMS_SIZE = 22
_DIB_HEADER = struct.Struct("<IiiHHIIiiII")


def _thumbnail_property(data: memoryview) -> memoryview:
    """从 SummaryInformation 的第一个属性段切出缩略图属性。"""
    if len(data) < 0x30:
        raise ValueError("属性集头被截断")
    section_count = struct.unpack_from("<I", data, 0x18)[0]
    section_offset = struct.unpack_from("<I", data, 0x2C)[0]
    if (
        not section_count
        or not 0x1C + 20 * section_count <= section_offset <= len(data) - 8
    ):
        raise ValueError("属性段偏移异常")

    section_size, count = struct.unpack_from("<II", data, section_offset)
    section_end = section_offset + section_size
    # 部分 Max 文件省略了最后的 DWORD 对齐填充；解析仍以实际字节为界。
    aligned_end = (len(data) + 3) & ~3
    if section_end > len(data) and section_end != aligned_end:
        raise ValueError("属性段被截断")
    section = data[section_offset:section_end]
    table_end = 8 + count * _PROPERTY_ENTRY.size
    if table_end > len(section):
        raise ValueError("属性表被截断")

    table = section[8:table_end]
    thumbnail_offset = None
    for pid, offset in _PROPERTY_ENTRY.iter_unpack(table):
        if not table_end <= offset < len(section):
            raise ValueError("属性值偏移越界")
        if pid == 0x11:
            if thumbnail_offset is not None:
                raise ValueError("重复的 PIDSI_THUMBNAIL(0x11)")
            thumbnail_offset = offset
    if thumbnail_offset is None:
        raise ValueError("无 PIDSI_THUMBNAIL(0x11)")

    end = min(
        (
            offset
            for _, offset in _PROPERTY_ENTRY.iter_unpack(table)
            if offset > thumbnail_offset
        ),
        default=len(section),
    )
    return section[thumbnail_offset:end]


def _read_clipdata(value: memoryview) -> tuple[memoryview, int, int, int]:
    """返回 (属性内的 WMF 字节, 声明的 WMF 长度, Max 宽, Max 高)。"""
    if len(value) < 0x18:
        raise ValueError("缩略图属性值被截断")
    vt = struct.unpack_from("<H", value)[0]
    if vt != VT_CF:
        raise ValueError(f"缩略图属性不是 VT_CF: 0x{vt:04x}")
    cb_size, clip_fmt, cf_format = struct.unpack_from("<III", value, 4)
    if clip_fmt != 0xFFFFFFFF:
        raise ValueError(f"CLIPDATA.ulClipFmt 异常: 0x{clip_fmt:08x}")
    if cf_format != CF_METAFILEPICT:
        raise ValueError(f"不支持的剪贴板格式: 0x{cf_format:x}")
    if cb_size < 16:
        raise ValueError(f"CLIPDATA.cbSize 异常: {cb_size}")
    max_w, max_h = struct.unpack_from("<HH", value, 0x12)
    wmf_size = cb_size - 16
    return value[0x18 : 0x18 + wmf_size], wmf_size, max_w, max_h


def _find_stretchdib(wmf: memoryview, clip_wmf_size: int) -> memoryview:
    """返回 STRETCHDIB 记录内从 BITMAPINFOHEADER 开始的字节。"""
    # placeable 头不计入 WMF 的 mtSize；Max 的普通 WMF 没有此头。
    start = 22 if wmf[:4] == b"\xd7\xcd\xc6\x9a" else 0
    wmf = wmf[start:]
    if len(wmf) < _WMF_HEADER_SIZE:
        raise ValueError("WMF 头被截断")
    wmf_type, hdr_words, _, size_words = struct.unpack_from("<HHHI", wmf)
    pos = hdr_words * 2
    end = size_words * 2
    if wmf_type != 1 or not _WMF_HEADER_SIZE <= pos <= end <= len(wmf):
        raise ValueError("WMF 类型或长度异常")
    # 一些真实 Max 文件的 cbSize 比 WMF 自身的长度多算了 8 字节；不能因此读入下一属性。
    if clip_wmf_size - start - end not in (0, 8):
        raise ValueError("CLIPDATA.cbSize 与 WMF 长度不一致")
    wmf = wmf[:end]

    while pos + _WMF_RECORD_HEADER.size <= len(wmf):
        record_words, func = _WMF_RECORD_HEADER.unpack_from(wmf, pos)
        record_size = record_words * 2
        record_end = pos + record_size
        if record_size < _WMF_RECORD_HEADER.size or record_end > len(wmf):
            raise ValueError(f"WMF 记录长度异常: 0x{record_size:08x}")
        if func == META_STRETCHDIB:
            dib_offset = pos + _WMF_RECORD_HEADER.size + _STRETCHDIB_PARAMS_SIZE
            return wmf[dib_offset:record_end]
        if func == 0:  # META_EOF
            break
        pos = record_end
    raise ValueError("WMF 中找不到 META_STRETCHDIB")


def _dib_image(dib: memoryview, max_w: int, max_h: int) -> Image.Image:
    """在 STRETCHDIB 记录边界内解码原生宽高的 RGB 图。"""
    if len(dib) < _DIB_HEADER.size:
        raise ValueError("BITMAPINFOHEADER 被截断")
    (
        bi_size,
        w,
        h,
        planes,
        bitcnt,
        comp,
        img_size,
        _x_ppm,
        _y_ppm,
        clr_used,
        _clr_imp,
    ) = _DIB_HEADER.unpack_from(dib)
    if not _DIB_HEADER.size <= bi_size <= len(dib):
        raise ValueError("BITMAPINFOHEADER 尺寸异常: %d" % bi_size)
    if w <= 0 or h == 0 or planes != 1 or comp != 0 or bitcnt not in (24, 32):
        raise ValueError(
            "不支持的 DIB: %dx%d planes=%d bpp=%d comp=%d"
            % (w, h, planes, bitcnt, comp)
        )
    abs_h = abs(h)
    if max(w, abs_h) > _MAX_DIB_EDGE:
        raise ValueError("DIB 尺寸异常: %dx%d" % (w, abs_h))
    if max_w and max_h and (max_w, max_h) != (w, abs_h):
        raise ValueError(
            "DIB 尺寸 %dx%d 与 Max 宽高头 %dx%d 不一致" % (w, abs_h, max_w, max_h)
        )

    pixel_off = bi_size + clr_used * 4
    stride = (w * (bitcnt // 8) + 3) & ~3
    need = stride * abs_h
    # BI_RGB 允许 biSizeImage=0（规范说"may be 0"），故非 0 时才校验与行跨度一致
    if img_size and img_size != need:
        raise ValueError("DIB biSizeImage 与行跨度不一致: %d vs %d" % (img_size, need))
    if pixel_off + need > len(dib):
        raise ValueError("DIB 像素数据被截断")

    # 正高度 = 自下而上（行序翻转），负高度 = 自上而下；24 位 BGR、32 位 BGRX
    pixels = dib[pixel_off : pixel_off + need]
    return Image.frombytes(
        "RGB",
        (w, abs_h),
        pixels,
        "raw",
        "BGR" if bitcnt == 24 else "BGRX",
        stride,
        -1 if h > 0 else 1,
    )


def extract(src: str, dst: str) -> None:
    with olefile.OleFileIO(src) as ole:
        if not ole.exists(_SUMMARY_INFORMATION):
            raise ValueError("无 \\x05SummaryInformation 流")
        if ole.get_size(_SUMMARY_INFORMATION) > _MAX_SUMMARY_BYTES:
            raise ValueError("SummaryInformation 流过大")
        with ole.openstream(_SUMMARY_INFORMATION) as stream:
            data = stream.read()

    value = _thumbnail_property(memoryview(data))
    wmf, clip_wmf_size, max_w, max_h = _read_clipdata(value)
    dib = _find_stretchdib(wmf, clip_wmf_size)
    _dib_image(dib, max_w, max_h).save(dst, "PNG")


def main() -> None:
    if len(sys.argv) < 3:
        print("用法: extract.py <源 .max> <输出 .png> [请求边长]", file=sys.stderr)
        sys.exit(2)
    try:
        extract(sys.argv[1], sys.argv[2])
    except Exception as e:  # CLI 边界统一用非零退出通知调用方
        print("extract failed: %r" % (e,), file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
