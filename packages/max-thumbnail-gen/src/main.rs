use std::ffi::{OsStr, OsString};
use std::fs::{self, File, OpenOptions};
use std::io::{BufWriter, Write};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::sync::atomic::{AtomicU64, Ordering};

const USAGE: &str = "用法: max-thumbnail-render show <源 .max> <输出 .png> [边长]\n\n从 .max 内嵌属性提取原生尺寸的缩略图（忽略请求边长）；缓存由文件管理器管理。\n";

// 暂存文件与目标同目录创建，靠 POSIX rename 原子替换目标目录项；
// 进程被 KIO 超时 SIGKILL 时来不及跑 Drop，.render-* 由 KIO 自身的临时目录回收兜底。
struct TempGuard(PathBuf);

impl Drop for TempGuard {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

fn run() -> Result<(), (u8, String)> {
    let args: Vec<OsString> = std::env::args_os().skip(1).collect();
    if let Some(first) = args.first() {
        if first == OsStr::new("-h") || first == OsStr::new("--help") {
            print!("{USAGE}");
            return Ok(());
        }
    }
    if args.first().map(|s| s.as_os_str()) != Some(OsStr::new("show")) {
        return Err((2, USAGE.to_string()));
    }
    let rest = &args[1..];
    if !(2..=3).contains(&rest.len()) || rest[0].is_empty() || rest[1].is_empty() {
        return Err((2, USAGE.to_string()));
    }

    let src = Path::new(&rest[0]);
    let dst = Path::new(&rest[1]);

    let src_meta = fs::metadata(src)
        .ok()
        .filter(|m| m.is_file())
        .ok_or_else(|| (1, format!("源文件不存在或不是普通文件: {}", src.display())))?;

    // -ef 语义跟随符号链接比较设备号与 inode；目标不存在时无同一文件风险。
    if let Ok(dst_meta) = fs::metadata(dst) {
        if src_meta.dev() == dst_meta.dev() && src_meta.ino() == dst_meta.ino() {
            return Err((
                1,
                format!("源文件和输出不能是同一文件: {}", dst.display()),
            ));
        }
    }

    // 不用 Path::extension/file_name 判断末尾斜杠，因为 Rust Path 会规整掉尾部 '/'。
    if dst.as_os_str().as_bytes().ends_with(b"/")
        || fs::metadata(dst).map(|m| m.is_dir()).unwrap_or(false)
    {
        return Err((1, format!("输出路径不能是目录: {}", dst.display())));
    }

    let out_dir = match dst.parent() {
        Some(p) if !p.as_os_str().is_empty() => p,
        _ => Path::new("."),
    };
    fs::create_dir_all(out_dir).map_err(|e| {
        (
            1,
            format!("无法创建输出目录 {}: {e}", out_dir.display()),
        )
    })?;

    static COUNTER: AtomicU64 = AtomicU64::new(0);
    let mut created = None;
    for _ in 0..1024 {
        let n = COUNTER.fetch_add(1, Ordering::Relaxed);
        let candidate = out_dir.join(format!(".render-{}-{n}", std::process::id()));
        // create_new（O_EXCL）同时避免文件名碰撞与符号链接预占攻击。
        match OpenOptions::new().write(true).create_new(true).open(&candidate) {
            Ok(file) => {
                created = Some((candidate, file));
                break;
            }
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(e) => {
                return Err((
                    1,
                    format!("无法创建临时文件（目录 {}）: {e}", out_dir.display()),
                ))
            }
        }
    }
    let (tmp_path, mut tmp_file) = created.ok_or_else(|| {
        (
            1,
            format!("无法创建临时文件（目录 {}）: 文件名碰撞过多", out_dir.display()),
        )
    })?;
    let _guard = TempGuard(tmp_path.clone());

    write_png_to(&mut tmp_file, src).map_err(|e| (1, format!("提取失败 {}: {e}", src.display())))?;
    drop(tmp_file);

    // fs::rename 覆盖目标目录项且不跟随末级符号链接，行为对应 mv -fT（目标为目录时报错）。
    fs::rename(&tmp_path, dst)
        .map_err(|e| (1, format!("写入输出失败 {}: {e}", dst.display())))?;
    Ok(())
}

fn write_png_to(file: &mut File, src: &Path) -> Result<(), String> {
    {
        let mut writer = BufWriter::new(&mut *file);
        max_thumbnail_gen::extract_png(src, &mut writer)?;
        writer.flush().map_err(|e| format!("写入暂存文件失败: {e}"))?;
    }
    let len = file.metadata().map_err(|e| e.to_string())?.len();
    if len == 0 {
        return Err("未生成图像数据".into());
    }
    Ok(())
}

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err((2, usage)) => {
            eprint!("{usage}");
            ExitCode::from(2)
        }
        Err((_, msg)) => {
            eprintln!("max-thumbnail-render: {msg}");
            ExitCode::from(1)
        }
    }
}
