use std::io::{Read, Seek, Write};
use std::path::Path;

// 格式已对 MaxThumbnailSaver.dll（写）与 MaxThumbnailProvider.dll（读）交叉核实：
// \x05SummaryInformation 属性集的 PIDSI_THUMBNAIL(0x11) 是 VT_CF(0x47) 剪贴板数据，
// pClipData 为 {cfFormat=3, {1,w,h,0}, WMF}，WMF 里 META_STRETCHDIB 记录携带 BITMAPINFOHEADER+DIB。
const SUMMARY_INFORMATION: &str = "\u{5}SummaryInformation";
const VT_CF: u16 = 0x47;
const CF_METAFILEPICT: u32 = 3;
const META_STRETCHDIB: u16 = 0x0F43;
const META_EOF: u16 = 0;
const PIDSI_THUMBNAIL: u64 = 0x11;

const MAX_DIB_EDGE: u32 = 4096;
// 为最大 32 位 DIB 外的属性与各层头部留余量，且在物化流前拒绝超大流。
const MAX_SUMMARY_BYTES: u64 = (MAX_DIB_EDGE as u64) * (MAX_DIB_EDGE as u64) * 4 + 1024 * 1024;

const WMF_HEADER_SIZE: usize = 18;
const WMF_RECORD_HEADER_SIZE: usize = 6;
// ROP(4) + usage(2) + 8 个 int16(16)
const STRETCHDIB_PARAMS_SIZE: usize = 22;
const DIB_HEADER_SIZE: usize = 40;

fn u16le(b: &[u8], off: usize) -> u16 {
    u16::from_le_bytes([b[off], b[off + 1]])
}

fn u32le(b: &[u8], off: usize) -> u32 {
    u32::from_le_bytes([b[off], b[off + 1], b[off + 2], b[off + 3]])
}

fn i32le(b: &[u8], off: usize) -> i32 {
    i32::from_le_bytes([b[off], b[off + 1], b[off + 2], b[off + 3]])
}

fn read_summary_stream<F: Read + Seek>(
    ole: &mut cfb::CompoundFile<F>,
    max_bytes: u64,
) -> Result<Vec<u8>, String> {
    if !ole.is_stream(SUMMARY_INFORMATION) {
        return Err("无 \\x05SummaryInformation 流".to_string());
    }
    let stream = ole
        .open_stream(SUMMARY_INFORMATION)
        .map_err(|e| format!("无法打开 SummaryInformation 流: {e}"))?;
    let size = stream.len();
    if size > max_bytes {
        return Err(format!("SummaryInformation 流过大: {size} 字节（上限 {max_bytes}）"));
    }
    let mut data = Vec::with_capacity(size.min(16 * 1024 * 1024) as usize);
    // 目录项长度与实际扇区链不符时也不能读超上限；读完再核对精确长度，不符一律报错。
    stream
        .take(size + 1)
        .read_to_end(&mut data)
        .map_err(|e| format!("读取 SummaryInformation 流失败: {e}"))?;
    if data.len() as u64 != size {
        return Err(format!(
            "SummaryInformation 流长度与目录项不符: 声明 {size} 字节，实读 {} 字节",
            data.len()
        ));
    }
    Ok(data)
}

fn thumbnail_property(data: &[u8]) -> Result<&[u8], String> {
    if data.len() < 0x30 {
        return Err("属性集头被截断".into());
    }
    let section_count = u64::from(u32le(data, 0x18));
    let section_offset = u64::from(u32le(data, 0x2C));
    if section_count == 0
        || section_offset < 0x1C + 20 * section_count
        || section_offset > (data.len() as u64 - 8)
    {
        return Err("属性段偏移异常".into());
    }

    let so = section_offset as usize;
    let section_size = u64::from(u32le(data, so));
    let count = u64::from(u32le(data, so + 4));
    let section_end = section_offset + section_size;
    let len = data.len() as u64;
    // 部分 Max 文件省略段末最后的 DWORD 对齐填充；解析仍以实际字节为界。
    let aligned_end = (len + 3) & !3;
    if section_end > len && section_end != aligned_end {
        return Err("属性段被截断".into());
    }
    let section = &data[so..(section_end.min(len) as usize)];
    let table_end = 8 + count * 8;
    if table_end > section.len() as u64 {
        return Err("属性表被截断".into());
    }

    let table = &section[8..table_end as usize];
    let mut thumbnail_offset: Option<u64> = None;
    for entry in table.chunks_exact(8) {
        let pid = u64::from(u32le(entry, 0));
        let offset = u64::from(u32le(entry, 4));
        if offset < table_end || offset >= section.len() as u64 {
            return Err("属性值偏移越界".into());
        }
        if pid == PIDSI_THUMBNAIL {
            if thumbnail_offset.is_some() {
                return Err("重复的 PIDSI_THUMBNAIL(0x11)".into());
            }
            thumbnail_offset = Some(offset);
        }
    }
    let thumb_off = thumbnail_offset.ok_or("无 PIDSI_THUMBNAIL(0x11)")?;

    // 值偏移相对段起点；属性表不保证按值偏移排序，上界须取所有更大偏移的最小值。
    let end = table
        .chunks_exact(8)
        .map(|e| u64::from(u32le(e, 4)))
        .filter(|&off| off > thumb_off)
        .min()
        .unwrap_or(section.len() as u64);
    Ok(&section[thumb_off as usize..end as usize])
}

/// 返回 (属性内的 WMF 切片, 声明的 WMF 长度, Max 宽, Max 高)。
/// 声明长度单独返回，因为部分文件 cbSize 比 WMF 实际字节数多 8。
fn read_clipdata(value: &[u8]) -> Result<(&[u8], u64, u16, u16), String> {
    if value.len() < 0x18 {
        return Err("缩略图属性值被截断".into());
    }
    let vt = u16le(value, 0);
    if vt != VT_CF {
        return Err(format!("缩略图属性不是 VT_CF: 0x{vt:04x}"));
    }
    let cb_size = u32le(value, 4);
    let clip_fmt = u32le(value, 8);
    let cf_format = u32le(value, 12);
    if clip_fmt != u32::MAX {
        return Err(format!("CLIPDATA.ulClipFmt 异常: 0x{clip_fmt:08x}"));
    }
    if cf_format != CF_METAFILEPICT {
        return Err(format!("不支持的剪贴板格式: 0x{cf_format:x}"));
    }
    if cb_size < 16 {
        return Err(format!("CLIPDATA.cbSize 异常: {cb_size}"));
    }
    let max_w = u16le(value, 0x12);
    let max_h = u16le(value, 0x14);
    let wmf_size = u64::from(cb_size - 16);
    let end = (0x18_u64 + wmf_size).min(value.len() as u64) as usize;
    Ok((&value[0x18..end], wmf_size, max_w, max_h))
}

/// 返回 STRETCHDIB 记录内从 BITMAPINFOHEADER 开始的字节（严格限定在记录边界内）。
fn find_stretchdib(wmf: &[u8], clip_wmf_size: u64) -> Result<&[u8], String> {
    if wmf.len() < WMF_HEADER_SIZE {
        return Err("WMF 头被截断".into());
    }
    let wmf_type = u16le(wmf, 0);
    let hdr_words = u64::from(u16le(wmf, 2));
    // mtSize 在 WMF 头第 6 字节处（DWORD，单位 word）
    let size_words = u64::from(u32le(wmf, 6));
    let pos = hdr_words * 2;
    let end = size_words * 2;
    // 参考读路径交给 SetMetaFileBitsEx，它不接受 Aldus placeable 头，故不为该形态留分支。
    if wmf_type != 1 || pos < WMF_HEADER_SIZE as u64 || pos > end || end > wmf.len() as u64 {
        return Err("WMF 类型或长度异常".into());
    }
    // 部分真实 Max 文件的 cbSize 比 WMF 自身长度多算 8 字节；允许该差值但绝不读入下一属性。
    let diff = i128::from(clip_wmf_size) - i128::from(end);
    if diff != 0 && diff != 8 {
        return Err("CLIPDATA.cbSize 与 WMF 长度不一致".into());
    }
    let wmf = &wmf[..end as usize];

    let mut pos = pos as usize;
    while pos + WMF_RECORD_HEADER_SIZE <= wmf.len() {
        let record_words = u64::from(u32le(wmf, pos));
        let func = u16le(wmf, pos + 4);
        let record_size = record_words * 2;
        let record_end = pos as u64 + record_size;
        if record_size < WMF_RECORD_HEADER_SIZE as u64 || record_end > wmf.len() as u64 {
            return Err(format!("WMF 记录长度异常: 0x{record_size:08x}"));
        }
        let record_end_usize = record_end as usize;
        if func == META_STRETCHDIB {
            let dib_offset = pos + WMF_RECORD_HEADER_SIZE + STRETCHDIB_PARAMS_SIZE;
            return Ok(&wmf[dib_offset.min(record_end_usize)..record_end_usize]);
        }
        if func == META_EOF {
            break;
        }
        pos = record_end_usize;
    }
    Err("WMF 中找不到 META_STRETCHDIB".into())
}

/// 返回 (宽, 高, 自上而下排列的 RGB 像素)。
fn dib_to_rgb(dib: &[u8], max_w: u16, max_h: u16) -> Result<(u32, u32, Vec<u8>), String> {
    if dib.len() < DIB_HEADER_SIZE {
        return Err("BITMAPINFOHEADER 被截断".into());
    }
    let bi_size = u32le(dib, 0);
    let w = i32le(dib, 4);
    let h = i32le(dib, 8);
    let planes = u16le(dib, 12);
    let bitcnt = u16le(dib, 14);
    let comp = u32le(dib, 16);
    let img_size = u32le(dib, 20);
    let clr_used = u32le(dib, 32);

    if bi_size < DIB_HEADER_SIZE as u32 || u64::from(bi_size) > dib.len() as u64 {
        return Err(format!("BITMAPINFOHEADER 尺寸异常: {bi_size}"));
    }
    if w <= 0 || h == 0 || planes != 1 || comp != 0 || (bitcnt != 24 && bitcnt != 32) {
        return Err(format!(
            "不支持的 DIB: {w}x{h} planes={planes} bpp={bitcnt} comp={comp}"
        ));
    }
    let abs_h = h.unsigned_abs();
    let wu = w as u32;
    if wu > MAX_DIB_EDGE || abs_h > MAX_DIB_EDGE {
        return Err(format!("DIB 尺寸异常: {w}x{abs_h}"));
    }
    if max_w != 0 && max_h != 0 && (u32::from(max_w) != wu || u32::from(max_h) != abs_h) {
        return Err(format!(
            "DIB 尺寸 {w}x{abs_h} 与 Max 宽高头 {max_w}x{max_h} 不一致"
        ));
    }

    let pixel_off = u64::from(bi_size) + u64::from(clr_used) * 4;
    let stride = (u64::from(wu) * u64::from(bitcnt / 8) + 3) & !3;
    let need = stride * u64::from(abs_h);
    // BI_RGB 允许 biSizeImage=0（规范 "may be 0"），非 0 时才校验行跨度。
    if img_size != 0 && u64::from(img_size) != need {
        return Err(format!("DIB biSizeImage 与行跨度不一致: {img_size} vs {need}"));
    }
    if pixel_off + need > dib.len() as u64 {
        return Err("DIB 像素数据被截断".into());
    }

    let (w_us, h_us) = (wu as usize, abs_h as usize);
    let bpp = (bitcnt / 8) as usize;
    let stride_us = stride as usize;
    let pixel_off_us = pixel_off as usize;
    let mut rgb = vec![0u8; w_us * h_us * 3];
    for row in 0..h_us {
        // 正 biHeight 自下而上存储（行序倒转），负 biHeight 自上而下；输出统一为自上而下。
        let src_row = if h > 0 { h_us - 1 - row } else { row };
        let src_base = pixel_off_us + src_row * stride_us;
        let dst_base = row * w_us * 3;
        for col in 0..w_us {
            let s = src_base + col * bpp;
            let d = dst_base + col * 3;
            rgb[d] = dib[s + 2];
            rgb[d + 1] = dib[s + 1];
            rgb[d + 2] = dib[s];
        }
    }
    Ok((wu, abs_h, rgb))
}

fn encode_png<W: Write>(w: u32, h: u32, rgb: &[u8], out: W) -> Result<(), String> {
    let mut encoder = png::Encoder::new(out, w, h);
    encoder.set_color(png::ColorType::Rgb);
    encoder.set_depth(png::BitDepth::Eight);
    // 不写 Thumb::Image::Width tEXt，避免 KIO matches() 以「原图更大」为由拒绝预览。
    let mut writer = encoder
        .write_header()
        .map_err(|e| format!("PNG 写头失败: {e}"))?;
    writer
        .write_image_data(rgb)
        .map_err(|e| format!("PNG 写像素失败: {e}"))?;
    writer.finish().map_err(|e| format!("PNG 收尾失败: {e}"))
}

fn decode_summary(data: &[u8]) -> Result<(u32, u32, Vec<u8>), String> {
    let value = thumbnail_property(data)?;
    let (wmf, clip_wmf_size, max_w, max_h) = read_clipdata(value)?;
    let dib = find_stretchdib(wmf, clip_wmf_size)?;
    dib_to_rgb(dib, max_w, max_h)
}

pub fn extract_png<W: Write>(src: &Path, out: W) -> Result<(), String> {
    let mut ole = cfb::open(src).map_err(|e| format!("无法打开 OLE 复合文档: {e}"))?;
    let data = read_summary_stream(&mut ole, MAX_SUMMARY_BYTES)?;
    let (w, h, rgb) = decode_summary(&data)?;
    encode_png(w, h, &rgb, out)
}

#[cfg(test)]
mod tests;
