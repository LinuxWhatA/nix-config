use super::*;
use std::fs;
use std::io::{Cursor, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

fn put_u16(buf: &mut [u8], off: usize, v: u16) {
    buf[off..off + 2].copy_from_slice(&v.to_le_bytes());
}

fn put_u32(buf: &mut [u8], off: usize, v: u32) {
    buf[off..off + 4].copy_from_slice(&v.to_le_bytes());
}

fn put_i32(buf: &mut [u8], off: usize, v: i32) {
    buf[off..off + 4].copy_from_slice(&v.to_le_bytes());
}

fn push_u16(v: &mut Vec<u8>, x: u16) {
    v.extend_from_slice(&x.to_le_bytes());
}

fn push_u32(v: &mut Vec<u8>, x: u32) {
    v.extend_from_slice(&x.to_le_bytes());
}

struct TestDir(PathBuf);

impl TestDir {
    fn new() -> Self {
        static N: AtomicU64 = AtomicU64::new(0);
        let n = N.fetch_add(1, Ordering::Relaxed);
        let p = std::env::temp_dir().join(format!("max-thumb-unit-{}-{n}", std::process::id()));
        fs::create_dir_all(&p).unwrap();
        TestDir(p)
    }

    fn join(&self, name: &str) -> PathBuf {
        self.0.join(name)
    }
}

impl Drop for TestDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn write_ole_stream(path: &Path, name: &str, bytes: &[u8]) {
    let file = fs::OpenOptions::new()
        .read(true)
        .write(true)
        .create_new(true)
        .open(path)
        .unwrap();
    let mut comp = cfb::CompoundFile::create(file).unwrap();
    {
        let mut stream = comp.create_stream(name).unwrap();
        stream.write_all(bytes).unwrap();
    }
    comp.flush().unwrap();
    drop(comp);
}

fn decode_png(bytes: &[u8]) -> (u32, u32, Vec<u8>) {
    assert_eq!(&bytes[..8], b"\x89PNG\r\n\x1a\n");
    // KIO matches() 不应读到 Thumb::Image::Width tEXt；确认输出只有标准图像块。
    let mut off = 8;
    let mut saw_iend = false;
    while off + 12 <= bytes.len() {
        let len = u32::from_be_bytes([
            bytes[off],
            bytes[off + 1],
            bytes[off + 2],
            bytes[off + 3],
        ]) as usize;
        let kind = &bytes[off + 4..off + 8];
        assert!(
            kind == b"IHDR" || kind == b"IDAT" || kind == b"IEND",
            "意外的 PNG 块: {kind:?}"
        );
        if kind == b"IEND" {
            saw_iend = true;
        }
        off += 12 + len;
    }
    assert!(saw_iend);

    let decoder = png::Decoder::new(Cursor::new(bytes));
    let mut reader = decoder.read_info().unwrap();
    assert_eq!(
        reader.output_color_type(),
        (png::ColorType::Rgb, png::BitDepth::Eight)
    );
    let mut buf = vec![0; reader.output_buffer_size().expect("测试图像输出大小")];
    let info = reader.next_frame(&mut buf).unwrap();
    buf.truncate(info.buffer_size());
    (info.width, info.height, buf)
}

/// 构造 24/32bpp BI_RGB DIB，并给出期望的自上而下 RGB 字节。
fn build_dib(
    w: i32,
    h: i32,
    bpp: u16,
    bi_size: u32,
    clr_used: u32,
    img_size: Option<u32>,
) -> (Vec<u8>, Vec<u8>) {
    let abs_h = h.unsigned_abs();
    let stride = (w as usize * (bpp as usize / 8) + 3) & !3;
    let need = stride * abs_h as usize;
    let pixel_off = bi_size as usize + clr_used as usize * 4;
    let mut dib = vec![0u8; pixel_off + need];
    put_u32(&mut dib, 0, bi_size);
    put_i32(&mut dib, 4, w);
    put_i32(&mut dib, 8, h);
    put_u16(&mut dib, 12, 1);
    put_u16(&mut dib, 14, bpp);
    put_u32(&mut dib, 16, 0);
    put_u32(&mut dib, 20, img_size.unwrap_or(need as u32));
    put_u32(&mut dib, 32, clr_used);
    for b in &mut dib[DIB_HEADER_SIZE..pixel_off] {
        *b = 0x5A;
    }

    let bpp_bytes = (bpp / 8) as usize;
    let mut expected = vec![0u8; w as usize * abs_h as usize * 3];
    for logical_row in 0..abs_h as usize {
        let stored_row = if h > 0 {
            abs_h as usize - 1 - logical_row
        } else {
            logical_row
        };
        let row_start = pixel_off + stored_row * stride;
        for col in 0..w as usize {
            let r = ((10 + logical_row * 50 + col * 11) % 251) as u8;
            let g = ((20 + logical_row * 40 + col * 17) % 251) as u8;
            let b = ((30 + logical_row * 30 + col * 23) % 251) as u8;
            let p = row_start + col * bpp_bytes;
            dib[p] = b;
            dib[p + 1] = g;
            dib[p + 2] = r;
            if bpp_bytes == 4 {
                dib[p + 3] = 0xEE;
            }
            let d = (logical_row * w as usize + col) * 3;
            expected[d] = r;
            expected[d + 1] = g;
            expected[d + 2] = b;
        }
    }
    (dib, expected)
}

fn wmf_record(func: u16, params: &[u8]) -> Vec<u8> {
    let total_bytes = WMF_RECORD_HEADER_SIZE + params.len();
    assert_eq!(total_bytes % 2, 0);
    let mut v = Vec::with_capacity(total_bytes);
    push_u32(&mut v, (total_bytes / 2) as u32);
    push_u16(&mut v, func);
    v.extend_from_slice(params);
    v
}

fn stretchdib_record(dib: &[u8]) -> Vec<u8> {
    let mut params = Vec::with_capacity(STRETCHDIB_PARAMS_SIZE + dib.len());
    push_u32(&mut params, 0x00CC0020);
    params.extend_from_slice(&[0; STRETCHDIB_PARAMS_SIZE - 4]);
    params.extend_from_slice(dib);
    wmf_record(META_STRETCHDIB, &params)
}

fn wrap_wmf(records: &[Vec<u8>]) -> Vec<u8> {
    let body_len: usize = records.iter().map(|r| r.len()).sum();
    let total = WMF_HEADER_SIZE + body_len;
    assert_eq!(total % 2, 0);
    let mut out = vec![0u8; WMF_HEADER_SIZE];
    put_u16(&mut out, 0, 1);
    put_u16(&mut out, 2, 9);
    put_u16(&mut out, 4, 0x0300);
    put_u32(&mut out, 6, (total / 2) as u32);
    for r in records {
        out.extend_from_slice(r);
    }
    out
}

fn stretchdib_wmf(dib: &[u8]) -> Vec<u8> {
    wrap_wmf(&[stretchdib_record(dib), wmf_record(META_EOF, &[])])
}

fn clip_value_with_cb(wmf: &[u8], cb_size: u32, w: u16, h: u16) -> Vec<u8> {
    let mut v = vec![0u8; 0x18];
    put_u16(&mut v, 0, VT_CF);
    put_u32(&mut v, 4, cb_size);
    put_u32(&mut v, 8, u32::MAX);
    put_u32(&mut v, 12, CF_METAFILEPICT);
    put_u16(&mut v, 0x10, 1);
    put_u16(&mut v, 0x12, w);
    put_u16(&mut v, 0x14, h);
    v.extend_from_slice(wmf);
    v
}

fn clip_value(wmf: &[u8], w: u16, h: u16) -> Vec<u8> {
    clip_value_with_cb(wmf, (wmf.len() + 16) as u32, w, h)
}

/// 按 props 给定顺序写属性表，按物理紧凑顺序排值（4 字节对齐）；偏移均相对段起点。
fn build_summary_at(props: &[(u32, Vec<u8>)], section_offset: usize, section_count: u32) -> Vec<u8> {
    let table_len = 8 + 8 * props.len();
    let mut body = vec![0u8; table_len];
    let mut offsets = Vec::with_capacity(props.len());
    let mut cursor = table_len;
    for (_, value) in props {
        while cursor % 4 != 0 {
            body.push(0);
            cursor += 1;
        }
        offsets.push(cursor);
        body.extend_from_slice(value);
        cursor += value.len();
        body.resize(cursor, 0);
    }
    let aligned_section_size = (cursor + 3) & !3;
    body.resize(aligned_section_size, 0);
    put_u32(&mut body, 0, aligned_section_size as u32);
    put_u32(&mut body, 4, props.len() as u32);
    for (i, ((pid, _), off)) in props.iter().zip(offsets.iter()).enumerate() {
        let entry = 8 + i * 8;
        put_u32(&mut body, entry, *pid);
        put_u32(&mut body, entry + 4, *off as u32);
    }

    let mut data = vec![0xABu8; section_offset];
    data[..0x30].fill(0);
    data[0..2].copy_from_slice(&0xFFFEu16.to_le_bytes());
    put_u32(&mut data, 0x18, section_count);
    put_u32(&mut data, 0x2C, section_offset as u32);
    data.extend_from_slice(&body);
    data
}

fn build_summary(props: &[(u32, Vec<u8>)]) -> Vec<u8> {
    build_summary_at(props, 0x30, 1)
}

fn valid_summary(w: i32, h: i32, bpp: u16) -> (Vec<u8>, Vec<u8>) {
    let (dib, expected) = build_dib(w, h, bpp, 40, 0, None);
    let wmf = stretchdib_wmf(&dib);
    let value = clip_value(&wmf, w as u16, h.unsigned_abs() as u16);
    (build_summary(&[(0x11, value)]), expected)
}

#[test]
fn end_to_end_cfb_mini_stream_24bpp_bottom_up() {
    let dir = TestDir::new();
    let path = dir.join("sample.max");
    let (summary, expected) = valid_summary(3, 2, 24);
    assert!(summary.len() < 4096, "小流应走 OLE mini-stream");
    write_ole_stream(&path, SUMMARY_INFORMATION, &summary);

    let mut png = Vec::new();
    extract_png(&path, &mut png).unwrap();
    let (w, h, rgb) = decode_png(&png);
    assert_eq!((w, h), (3, 2));
    assert_eq!(rgb, expected);
}

#[test]
fn end_to_end_cfb_fat_stream_32bpp_top_down() {
    let dir = TestDir::new();
    let path = dir.join("large.max");
    let (summary, expected) = valid_summary(80, 60, 32);
    assert!(summary.len() > 4096, "大流应走常规 FAT 链");
    write_ole_stream(&path, SUMMARY_INFORMATION, &summary);

    let mut png = Vec::new();
    extract_png(&path, &mut png).unwrap();
    let (w, h, rgb) = decode_png(&png);
    assert_eq!((w, h), (80, 60));
    assert_eq!(rgb, expected);
}

#[test]
fn end_to_end_32bpp_bottom_up_and_24bpp_top_down() {
    for (w, h, bpp) in [(3, 2, 32u16), (3, -2, 24u16), (4, -3, 32u16)] {
        let (summary, expected) = valid_summary(w, h, bpp);
        let (rw, rh, rgb) = decode_summary(&summary).unwrap();
        assert_eq!((rw, rh), (w as u32, h.unsigned_abs()));
        assert_eq!(rgb, expected, "w={w} h={h} bpp={bpp}");
    }
}

#[test]
fn dib_extended_header_palette_and_zero_imgsize() {
    let (dib, expected) = build_dib(3, 2, 24, 108, 4, Some(0));
    let (w, h, rgb) = dib_to_rgb(&dib, 3, 2).unwrap();
    assert_eq!((w, h), (3, 2));
    assert_eq!(rgb, expected);
}

#[test]
fn max_header_zero_component_skips_dimension_check() {
    let (dib, _) = build_dib(3, 2, 24, 40, 0, None);
    assert!(dib_to_rgb(&dib, 0, 99).is_ok());
    assert!(dib_to_rgb(&dib, 99, 0).is_ok());
    assert!(dib_to_rgb(&dib, 0, 0).is_ok());
    assert!(dib_to_rgb(&dib, 3, 3).is_err());
}

#[test]
fn cb_size_tolerance_plus8_and_record_bounds() {
    let (dib, expected) = build_dib(3, 2, 24, 40, 0, None);
    let wmf = stretchdib_wmf(&dib);

    // cbSize 比 WMF 多算 8 字节且 value 内带 8 字节余量 -> 接受
    let mut value = clip_value_with_cb(&wmf, (wmf.len() + 24) as u32, 3, 2);
    value.extend_from_slice(&[0xFF; 8]);
    let summary = build_summary(&[(0x11, value)]);
    assert_eq!(decode_summary(&summary).unwrap(), (3, 2, expected));

    // 偏差为 4 或负数 -> 拒绝
    for cb in [(wmf.len() + 20) as u32, (wmf.len() + 15) as u32] {
        assert_eq!(
            find_stretchdib(&wmf, u64::from(cb) - 16).unwrap_err(),
            "CLIPDATA.cbSize 与 WMF 长度不一致"
        );
    }

    // 紧跟下一属性时，value 上界与 mtSize 双重限制，不能借 cbSize 越界读到下一属性。
    let next_value = vec![0x11u8; 64];
    let summary = build_summary(&[(0x11, clip_value_with_cb(&wmf, (wmf.len() + 40) as u32, 3, 2)), (0x02, next_value)]);
    assert!(decode_summary(&summary).is_err());

    // STRETCHDIB 记录自身跨越 mtSize（但仍在 cbSize 内）-> 记录长度检查拒绝
    let mut bad_wmf = wmf.clone();
    put_u32(&mut bad_wmf, WMF_HEADER_SIZE, 0xFFFF);
    assert!(find_stretchdib(&bad_wmf, (wmf.len() + 8) as u64).is_err());
}

#[test]
fn other_wmf_records_skipped_and_eof_stops() {
    let (dib, expected) = build_dib(3, 2, 24, 40, 0, None);
    let dummy = wmf_record(0x020B, &[1, 0, 2, 0]); // META_SETWINDOWORG，4 字节参数
    let wmf = wrap_wmf(&[
        dummy,
        stretchdib_record(&dib),
        wmf_record(META_EOF, &[]),
        stretchdib_record(&dib),
    ]);
    let found = find_stretchdib(&wmf, wmf.len() as u64).unwrap();
    assert_eq!(dib_to_rgb(found, 3, 2).unwrap().2, expected);

    let wmf_eof_first = wrap_wmf(&[wmf_record(META_EOF, &[]), stretchdib_record(&dib)]);
    assert_eq!(
        find_stretchdib(&wmf_eof_first, wmf_eof_first.len() as u64).unwrap_err(),
        "WMF 中找不到 META_STRETCHDIB"
    );
}

#[test]
fn summary_offset_relative_to_section_and_alignment_tail() {
    let (dib, expected) = build_dib(3, 2, 24, 40, 0, None);
    let wmf = stretchdib_wmf(&dib);
    let value = clip_value(&wmf, 3, 2);
    // section_offset=0x50，且 section_count=2（第二段留空不解析，只验证 min 偏移合法性）
    let summary = build_summary_at(&[(0x11, value.clone())], 0x50, 2);
    assert_eq!(decode_summary(&summary).unwrap().2, expected);

    // 属性表乱序：0x11 物理值在中间，但表中排在它后面的项物理偏移反而更小，
    // 上界必须取所有更大偏移的最小值，而不能取表中下一项。
    let mut unsorted = build_summary(&[
        (0x01, vec![0xEE; 10]),
        (0x11, value),
        (0x02, vec![0xDD; 12]),
    ]);
    let sec = 0x30;
    for k in 0..8 {
        unsorted.swap(sec + 8 + k, sec + 16 + 8 + k);
    }
    assert_eq!(decode_summary(&unsorted).unwrap(), (3, 2, expected.clone()));

    // 省略段末 1~3 字节对齐填充
    let base = build_summary(&[(0x11, clip_value(&wmf, 3, 2)), (0x01, vec![1, 0])]);
    for cut in [1usize, 2, 3] {
        let truncated = &base[..base.len() - cut];
        assert_eq!(decode_summary(truncated).unwrap().2, expected, "cut={cut}");
    }
    // 少 5 字节则超出 aligned_end 容差
    assert_eq!(
        decode_summary(&base[..base.len() - 5]).unwrap_err(),
        "属性段被截断"
    );
}

#[test]
fn property_table_error_branches() {
    let (summary, _) = valid_summary(3, 2, 24);
    assert_eq!(
        thumbnail_property(&summary[..0x2F]).unwrap_err(),
        "属性集头被截断"
    );

    let mut s = summary.clone();
    put_u32(&mut s, 0x18, 0);
    assert_eq!(thumbnail_property(&s).unwrap_err(), "属性段偏移异常");

    let mut s = summary.clone();
    put_u32(&mut s, 0x2C, 0x20); // 0x1C + 20*1 = 0x30，0x20 不合法
    assert_eq!(thumbnail_property(&s).unwrap_err(), "属性段偏移异常");

    let mut s = summary.clone();
    let bad_sec_off = (s.len() - 7) as u32;
    put_u32(&mut s, 0x2C, bad_sec_off);
    assert_eq!(thumbnail_property(&s).unwrap_err(), "属性段偏移异常");

    let mut s = summary.clone();
    let sec = 0x30usize;
    put_u32(&mut s, sec, 200); // 表 count=1 -> table_end=16，section_size=200 但流长不够且非 aligned_end
    assert_eq!(thumbnail_property(&s).unwrap_err(), "属性段被截断");

    let mut s = summary.clone();
    put_u32(&mut s, sec + 4, 50); // count 太大，表本身越出 section
    assert_eq!(thumbnail_property(&s).unwrap_err(), "属性表被截断");

    // 构造两条 0x11
    let dup = build_summary(&[(0x11, vec![0; 24]), (0x11, vec![0; 24])]);
    assert_eq!(
        thumbnail_property(&dup).unwrap_err(),
        "重复的 PIDSI_THUMBNAIL(0x11)"
    );

    let no_thumb = build_summary(&[(0x01, vec![0; 8])]);
    assert_eq!(
        thumbnail_property(&no_thumb).unwrap_err(),
        "无 PIDSI_THUMBNAIL(0x11)"
    );

    for bad_off in [8u32, 15, 4096] {
        let mut s = build_summary(&[(0x11, vec![0; 24])]);
        put_u32(&mut s, 0x30 + 8 + 4, bad_off);
        assert_eq!(thumbnail_property(&s).unwrap_err(), "属性值偏移越界");
    }
}

#[test]
fn clipdata_error_branches() {
    let (summary, _) = valid_summary(3, 2, 24);
    let value = thumbnail_property(&summary).unwrap().to_vec();

    assert_eq!(
        read_clipdata(&value[..0x17]).unwrap_err(),
        "缩略图属性值被截断"
    );
    let mut v = value.clone();
    put_u16(&mut v, 0, 0x40);
    assert_eq!(
        read_clipdata(&v).unwrap_err(),
        "缩略图属性不是 VT_CF: 0x0040"
    );
    let mut v = value.clone();
    put_u32(&mut v, 8, 0x10);
    assert_eq!(
        read_clipdata(&v).unwrap_err(),
        "CLIPDATA.ulClipFmt 异常: 0x00000010"
    );
    let mut v = value.clone();
    put_u32(&mut v, 12, 8);
    assert_eq!(read_clipdata(&v).unwrap_err(), "不支持的剪贴板格式: 0x8");
    let mut v = value;
    put_u32(&mut v, 4, 15);
    assert_eq!(read_clipdata(&v).unwrap_err(), "CLIPDATA.cbSize 异常: 15");
}

#[test]
fn wmf_and_stretchdib_error_branches() {
    let (dib, _) = build_dib(3, 2, 24, 40, 0, None);
    let wmf = stretchdib_wmf(&dib);

    assert_eq!(
        find_stretchdib(&wmf[..17], 17).unwrap_err(),
        "WMF 头被截断"
    );
    let mut w = wmf.clone();
    put_u16(&mut w, 0, 2);
    assert_eq!(find_stretchdib(&w, w.len() as u64).unwrap_err(), "WMF 类型或长度异常");
    let mut w = wmf.clone();
    put_u16(&mut w, 2, 4); // header 4 words = 8 字节 < 18
    assert_eq!(find_stretchdib(&w, w.len() as u64).unwrap_err(), "WMF 类型或长度异常");
    let mut w = wmf.clone();
    let oversized_mt_size = (w.len() as u32 / 2) + 2;
    put_u32(&mut w, 6, oversized_mt_size); // mtSize 超出切片
    assert_eq!(find_stretchdib(&w, w.len() as u64).unwrap_err(), "WMF 类型或长度异常");

    // 非 EOF、非 STRETCHDIB 的记录 record_words=2（size=4 < 6）
    let bad_rec = wrap_wmf(&[wmf_record(0x020B, &[0; 2]), wmf_record(META_EOF, &[])]);
    let mut bad_rec = bad_rec;
    put_u32(&mut bad_rec, WMF_HEADER_SIZE, 2);
    assert_eq!(
        find_stretchdib(&bad_rec, bad_rec.len() as u64).unwrap_err(),
        "WMF 记录长度异常: 0x00000004"
    );

    // STRETCHDIB 记录短于参数区，切出的 dib 为空 -> DIB 头截断错误
    let tiny_stretch = wrap_wmf(&[wmf_record(META_STRETCHDIB, &[0; 2])]);
    let slice = find_stretchdib(&tiny_stretch, tiny_stretch.len() as u64).unwrap();
    assert!(slice.is_empty());
    assert_eq!(
        dib_to_rgb(slice, 0, 0).unwrap_err(),
        "BITMAPINFOHEADER 被截断"
    );
    // 无 EOF 记录但 mtSize 如实声明时，扫描到缓冲末尾也能找到 STRETCHDIB
    let no_eof = wrap_wmf(&[stretchdib_record(&dib)]);
    assert!(find_stretchdib(&no_eof, no_eof.len() as u64).is_ok());
}

#[test]
fn dib_validation_error_branches() {
    assert_eq!(
        dib_to_rgb(&[0u8; 39], 0, 0).unwrap_err(),
        "BITMAPINFOHEADER 被截断"
    );

    let cases: Vec<(&str, Box<dyn Fn(&mut Vec<u8>)>)> = vec![
        ("BITMAPINFOHEADER 尺寸异常: 39", Box::new(|d| put_u32(d, 0, 39))),
        ("BITMAPINFOHEADER 尺寸异常: 4000", Box::new(|d| put_u32(d, 0, 4000))),
        ("不支持的 DIB: 0x2 planes=1 bpp=24 comp=0", Box::new(|d| put_i32(d, 4, 0))),
        ("不支持的 DIB: -3x2 planes=1 bpp=24 comp=0", Box::new(|d| put_i32(d, 4, -3))),
        ("不支持的 DIB: 3x0 planes=1 bpp=24 comp=0", Box::new(|d| put_i32(d, 8, 0))),
        ("不支持的 DIB: 3x2 planes=2 bpp=24 comp=0", Box::new(|d| put_u16(d, 12, 2))),
        ("不支持的 DIB: 3x2 planes=1 bpp=16 comp=0", Box::new(|d| put_u16(d, 14, 16))),
        ("不支持的 DIB: 3x2 planes=1 bpp=8 comp=0", Box::new(|d| put_u16(d, 14, 8))),
        ("不支持的 DIB: 3x2 planes=1 bpp=24 comp=1", Box::new(|d| put_u32(d, 16, 1))),
        ("DIB 尺寸异常: 4097x2", Box::new(|d| put_i32(d, 4, 4097))),
        ("DIB 尺寸异常: 3x4097", Box::new(|d| put_i32(d, 8, -4097))),
        (
            "DIB 尺寸异常: 3x2147483648",
            Box::new(|d| put_i32(d, 8, i32::MIN)),
        ),
    ];
    for (expected_msg, mutate) in cases {
        let (mut dib, _) = build_dib(3, 2, 24, 40, 0, None);
        mutate(&mut dib);
        assert_eq!(dib_to_rgb(&dib, 0, 0).unwrap_err(), expected_msg);
    }

    let (dib, _) = build_dib(3, 2, 24, 40, 0, Some(10));
    let expected_stride = (3 * 3 + 3) & !3;
    assert_eq!(
        dib_to_rgb(&dib, 0, 0).unwrap_err(),
        format!("DIB biSizeImage 与行跨度不一致: 10 vs {}", expected_stride * 2)
    );

    let (mut dib, _) = build_dib(3, 2, 24, 40, 0, None);
    dib.pop();
    assert_eq!(dib_to_rgb(&dib, 3, 2).unwrap_err(), "DIB 像素数据被截断");
    let (dib, _) = build_dib(3, 2, 24, 40, 0, None);
    assert_eq!(
        dib_to_rgb(&dib, 4, 2).unwrap_err(),
        "DIB 尺寸 3x2 与 Max 宽高头 4x2 不一致"
    );
}

#[test]
fn ole_open_and_stream_guards() {
    assert_eq!(MAX_SUMMARY_BYTES, 65 * 1024 * 1024);

    let dir = TestDir::new();
    let not_ole = dir.join("plain.max");
    fs::write(&not_ole, b"not an ole file at all").unwrap();
    assert!(extract_png(&not_ole, Vec::new()).unwrap_err().contains("无法打开 OLE"));

    let missing = dir.join("missing.max");
    write_ole_stream(&missing, "OtherStream", &[1, 2, 3]);
    assert_eq!(
        extract_png(&missing, Vec::new()).unwrap_err(),
        "无 \\x05SummaryInformation 流"
    );

    // 同名 storage 而不是 stream 也必须拒绝
    let storage = dir.join("storage.max");
    let file = fs::OpenOptions::new()
        .read(true)
        .write(true)
        .create_new(true)
        .open(&storage)
        .unwrap();
    let mut comp = cfb::CompoundFile::create(file).unwrap();
    comp.create_storage(SUMMARY_INFORMATION).unwrap();
    comp.flush().unwrap();
    drop(comp);
    assert_eq!(
        extract_png(&storage, Vec::new()).unwrap_err(),
        "无 \\x05SummaryInformation 流"
    );

    // 子 storage 里的同名流不在根目录，不能误读
    let nested = dir.join("nested.max");
    let file = fs::OpenOptions::new()
        .read(true)
        .write(true)
        .create_new(true)
        .open(&nested)
        .unwrap();
    let mut comp = cfb::CompoundFile::create(file).unwrap();
    comp.create_storage("Sub").unwrap();
    let mut s = comp.create_stream("Sub/SummaryInformation").unwrap();
    s.write_all(&[1, 2, 3]).unwrap();
    drop(s);
    comp.flush().unwrap();
    drop(comp);
    assert_eq!(
        extract_png(&nested, Vec::new()).unwrap_err(),
        "无 \\x05SummaryInformation 流"
    );

    // 物化前的流大小上限（用小上限验证检查顺序，避免单元测试分配 65 MiB）
    let tiny_summary = dir.join("tiny-summary.max");
    write_ole_stream(&tiny_summary, SUMMARY_INFORMATION, &[1, 2, 3]);
    let mut ole = cfb::open(&tiny_summary).unwrap();
    assert_eq!(
        read_summary_stream(&mut ole, 1).unwrap_err(),
        "SummaryInformation 流过大: 3 字节（上限 1）"
    );
}

#[test]
fn truncated_and_mutated_inputs_never_panic() {
    let (summary, _) = valid_summary(3, 2, 24);
    for len in 0..summary.len() {
        let _ = decode_summary(&summary[..len]);
    }

    let mut state: u64 = 0x9E37_79B9_7F4A_7C15;
    let mut next = || {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        state
    };
    for _ in 0..20_000 {
        let mut s = summary.clone();
        let mode = next() % 4;
        match mode {
            0 => {
                let idx = next() as usize % s.len();
                s[idx] = (next() & 0xFF) as u8;
            }
            1 => {
                let len = s.len();
                let idx = next() as usize % len;
                let val = next() as u32;
                put_u32(&mut s, idx.min(len - 4), val);
            }
            2 => {
                s.truncate(next() as usize % (s.len() + 1));
            }
            _ => {
                for _ in 0..4 {
                    let idx = next() as usize % s.len();
                    s[idx] ^= (next() & 0xFF) as u8;
                }
            }
        }
        if let Ok((w, h, rgb)) = decode_summary(&s) {
            assert!(w <= MAX_DIB_EDGE && h <= MAX_DIB_EDGE);
            assert_eq!(rgb.len(), w as usize * h as usize * 3);
        }
    }
}
