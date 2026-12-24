mod formatter;
mod hooks;
mod lexer;
mod mxs_parser;

use antlr4_runtime::{CommonTokenStream, InputStream, Parser};
use formatter::{Formatter, Options};
use hooks::MxsHooks;
use lexer::MxsTokenSource;
use mxs_parser::MxsParser;

fn detect_newline(input: &str) -> &str {
    // 沿用旧 JS 包装器的按输入探测换行，避免把 CRLF 文件改成 LF（扩展内建 prettify 默认固定 CRLF）。
    if input.contains("\r\n") { "\r\n" } else { "\n" }
}

fn format_code(input: &str) -> Result<String, ()> {
    let source = MxsTokenSource::new(InputStream::new(input));
    let tokens = CommonTokenStream::new(source);
    let mut parser = MxsParser::with_hooks(tokens, MxsHooks);
    parser.remove_error_listeners();
    let root = parser.program().map_err(|_| ())?;
    if parser.number_of_syntax_errors() > 0 {
        return Err(());
    }
    let file = parser.into_parsed_file(root);
    let root_node = file.tree();
    let root_rule = root_node.as_rule().ok_or(())?;
    let newline = detect_newline(input);
    let options = Options::mxs_format(newline);
    let mut formatter = Formatter::new(&options);
    let formatted = formatter.format_root(root_rule).ok_or(())?;
    MxsTokenSource::restore_comments(input, &formatted)
}

fn write_stdout(text: &str) -> std::io::Result<()> {
    use std::io::Write;
    let stdout = std::io::stdout();
    let mut output = stdout.lock();
    output.write_all(text.as_bytes())
}

fn emit(text: &str) {
    if let Err(error) = write_stdout(text) {
        if error.kind() != std::io::ErrorKind::BrokenPipe {
            eprintln!("mxs-format: {error}");
            std::process::exit(1);
        }
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.len() > 1 {
        eprintln!("mxs-format: 用法: mxs-format [文件]（省略文件或写 - 时读标准输入）");
        std::process::exit(1);
    }
    let input = if args.len() == 1 && args[0] != "-" {
        std::fs::read_to_string(&args[0]).unwrap_or_else(|e| {
            eprintln!("mxs-format: {e}");
            std::process::exit(1);
        })
    } else {
        use std::io::Read;
        let mut buffer = String::new();
        std::io::stdin().read_to_string(&mut buffer).unwrap_or_else(|e| {
            eprintln!("mxs-format: {e}");
            std::process::exit(1);
        });
        buffer
    };
    if input.trim_start_matches('\u{feff}').trim().is_empty() {
        emit(&input);
        return;
    }
    let output = match format_code(&input) {
        Ok(output) => output,
        Err(()) => {
            eprintln!("mxs-format: 无法解析或重排 MaxScript 代码");
            std::process::exit(1);
        }
    };
    let newline = detect_newline(&input);
    // 沿用旧 CLI 的补行规则，避免编辑器按行替换时丢掉尾行。
    if input.ends_with('\n') && !output.ends_with('\n') {
        emit(&format!("{output}{newline}"));
    } else {
        emit(&output);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_basic_program_and_is_idempotent() {
        let input = "global a=1\nfn f x=(x+1)\n";
        let once = format_code(input).unwrap();
        assert_eq!(once, "global a = 1\nfn f x =\n( x + 1 )");
        assert_eq!(format_code(&once).unwrap(), once);
    }

    #[test]
    fn preserves_crlf_newlines() {
        let input = "global a=1\r\nglobal b=2\r\n";
        assert_eq!(format_code(input).unwrap(), "global a = 1\r\nglobal b = 2");
    }

    #[test]
    fn preserves_comments() {
        let input = "-- header\n/* block */\nglobal a=1 -- tail\n";
        assert_eq!(format_code(input).unwrap(), "-- header\n/* block */\nglobal a = 1 -- tail\n");
    }

    #[test]
    fn keeps_prefixes_adjacent() {
        let input = "fn f &a = 1\nlocal n = *foo\nlocal p = &$foo\n";
        let output = format_code(input).unwrap();
        assert_eq!(output, "fn f &a =\n1\nlocal n = *foo\nlocal p = &$foo");
        assert_eq!(format_code(&output).unwrap(), output);
    }

    #[test]
    fn rejects_syntax_errors() {
        assert!(format_code("if then else\n").is_err());
    }
}
