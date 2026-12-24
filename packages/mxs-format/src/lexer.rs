// 手写词法器：生成的 ANTLR lexer 因语义谓词无法预编译 DFA，词法阶段会退化到 ATN 解释。
use std::rc::Rc;

use antlr4_runtime::char_stream::{CharStream, InputStream};
use antlr4_runtime::token::{
    TokenId, TokenSink, TokenSource, TokenSpec, TokenStoreError, DEFAULT_CHANNEL, HIDDEN_CHANNEL,
};
use crate::mxs_parser::*;

static KEYWORDS: &[(&str, i32)] = &[
    ("true", TRUE),
    ("false", FALSE),
    ("and", AND),
    ("as", AS),
    ("at", AT),
    ("by", BY),
    ("case", CASE),
    ("catch", CATCH),
    ("collect", COLLECT),
    ("do", DO),
    ("else", ELSE),
    ("exit", EXIT),
    ("for", FOR),
    ("if", IF),
    ("in", IN),
    ("of", OF),
    ("on", ON),
    ("off", OFF),
    ("or", OR),
    ("return", RETURN),
    ("set", SET),
    ("then", THEN),
    ("to", TO),
    ("try", TRY),
    ("when", WHEN),
    ("where", WHERE),
    ("while", WHILE),
    ("with", WITH),
    ("not", NOT),
    ("public", PUBLIC),
    ("private", PRIVATE),
    ("about", ABOUT),
    ("coordsys", COORDSYS),
    ("level", LEVEL),
    ("time", TIME),
    ("undo", UNDO),
    ("defaultaction", DEFAULT_ACTION),
    ("animate", ANIMATE),
    ("dontrepeatmessages", DONT_REPEAT_MESSAGES),
    ("macrorecorderemitterenabled", MACRO_RECORDER_EMITTER_ENABLED),
    ("mxscallstackcaptureenabled", MX_SCALLSTACK_CAPTURE_ENABLED),
    ("printallelements", PRINT_ALL_ELEMENTS),
    ("quiet", QUIET),
    ("redraw", REDRAW),
    ("group", GROUP),
    ("macroscript", MACRO_SCRIPT),
    ("rollout", ROLLOUT),
    ("tool", TOOL),
    ("utility", UTILITY),
    ("rcmenu", R_CMENU),
    ("parameters", PARAMETERS),
    ("plugin", PLUGIN),
    ("attributes", ATTRIBUTES),
    ("angle", ANGLE),
    ("bitmap", BITMAP),
    ("button", BUTTON),
    ("checkbox", CHECK_BOX),
    ("checkbutton", CHECK_BUTTON),
    ("colorpicker", COLOR_PICKER),
    ("combobox", COMBO_BOX),
    ("curvecontrol", CURVE_CONTROL),
    ("dotnetcontrol", DOTNET_CONTROL),
    ("dropdownlist", DROPDOWN_LIST),
    ("edittext", EDIT_TEXT),
    ("groupbox", GROUP_BOX),
    ("hyperlink", HYPERLINK),
    ("imgtag", IMG_TAG),
    ("label", LABEL),
    ("listbox", LIST_BOX),
    ("mapbutton", MAP_BUTTON),
    ("materialbutton", MATERIAL_BUTTON),
    ("multilistbox", MULTILIST_BOX),
    ("pickbutton", PICK_BUTTON),
    ("popupmenu", POPUP_BENU),
    ("progressbar", PROGRESSBAR),
    ("radiobuttons", RADIO_BUTTONS),
    ("slider", SLIDER),
    ("spinner", SPINNER),
    ("subrollout", SUBROLLOUT),
    ("timer", TIMER),
    ("separator", SEPARATOR),
    ("menuitem", MENU_ITEM),
    ("submenu", SUB_MENU),
    ("mapped", MAPPED),
    ("function", FN),
    ("fn", FN),
    ("struct", STRUCT),
    ("local", LOCAL),
    ("global", GLOBAL),
    ("persistent", PERSISTENT),
];

pub struct MxsTokenSource {
    source: Rc<str>,
    chars: Vec<char>,
    bytes: Vec<usize>,
    pos: usize,
    line: usize,
    column: usize,
}

impl MxsTokenSource {
    pub fn new(input: InputStream) -> Self {
        let source = input.source_text().expect("InputStream provides source text");
        let chars: Vec<char> = source.chars().collect();
        let mut bytes = Vec::with_capacity(chars.len() + 1);
        for (b, _) in source.char_indices() {
            bytes.push(b);
        }
        bytes.push(source.len());
        Self {
            source,
            chars,
            bytes,
            pos: 0,
            line: 1,
            column: 0,
        }
    }

    fn at(&self, i: usize) -> Option<char> {
        self.chars.get(i).copied()
    }

    fn is_alpha(c: char) -> bool {
        c == '_' || c.is_alphabetic()
    }

    fn is_digit(c: char) -> bool {
        c.is_ascii_digit()
    }

    fn match_alphanum(&self, mut i: usize) -> usize {
        let start = i;
        match self.at(i) {
            Some(c) if Self::is_alpha(c) => i += 1,
            _ => return 0,
        }
        while let Some(c) = self.at(i) {
            if Self::is_alpha(c) || Self::is_digit(c) {
                i += 1;
            } else {
                break;
            }
        }
        i - start
    }

    fn match_quoted(&self, i: usize) -> usize {
        if self.at(i) != Some('\'') {
            return 0;
        }
        let mut j = i + 1;
        loop {
            match self.at(j) {
                None => return 0,
                Some('\'') => return j + 1 - i,
                Some('\\') if self.at(j + 1) == Some('\'') => j += 2,
                Some(_) => j += 1,
            }
        }
    }

    fn match_string_regular(&self, i: usize) -> usize {
        if self.at(i) != Some('"') {
            return 0;
        }
        let mut j = i + 1;
        loop {
            match self.at(j) {
                None => return 0,
                Some('"') => return j + 1 - i,
                Some('\\') => {
                    if j + 1 < self.chars.len() {
                        j += 2;
                    } else {
                        return 0;
                    }
                }
                Some('\r') | Some('\n') => return 0,
                Some(_) => j += 1,
            }
        }
    }

    fn match_string_verbatim(&self, i: usize) -> usize {
        if self.at(i) != Some('@') || self.at(i + 1) != Some('"') {
            return 0;
        }
        let mut j = i + 2;
        loop {
            match self.at(j) {
                None => return 0,
                Some('"') => return j + 1 - i,
                Some(_) => j += 1,
            }
        }
    }

    fn match_block_comment(&self, i: usize) -> usize {
        if self.at(i) != Some('/') || self.at(i + 1) != Some('*') {
            return 0;
        }
        let mut j = i + 2;
        while j < self.chars.len() {
            if self.at(j) == Some('*') && self.at(j + 1) == Some('/') {
                return j + 2 - i;
            }
            j += 1;
        }
        self.chars.len() - i
    }

    fn match_line_comment(&self, i: usize) -> usize {
        if self.at(i) != Some('-') || self.at(i + 1) != Some('-') {
            return 0;
        }
        let mut j = i + 2;
        while let Some(c) = self.at(j) {
            if c == '\r' || c == '\n' {
                break;
            }
            j += 1;
        }
        j - i
    }

    fn match_cnot(&self, i: usize) -> usize {
        let Some(c) = self.at(i) else { return 0 };
        if matches!(c, 'e' | 'E' | 'd' | 'D') {
            let mut j = i + 1;
            if matches!(self.at(j), Some('+') | Some('-')) {
                let mut k = j + 1;
                let start = k;
                while matches!(self.at(k), Some(d) if Self::is_digit(d)) {
                    k += 1;
                }
                if k > start {
                    j = k;
                }
            } else {
                while matches!(self.at(j), Some(d) if Self::is_digit(d)) {
                    j += 1;
                }
            }
            j - i
        } else if matches!(c, 'L' | 'l' | 'P' | 'p') {
            1
        } else {
            0
        }
    }

    fn match_number(&self, i: usize) -> usize {
        // Int+ Cnot?
        let mut best = 0;
        let mut j = i;
        while matches!(self.at(j), Some(d) if Self::is_digit(d)) {
            j += 1;
        }
        if j > i {
            best = j - i + self.match_cnot(j);
        }
        // Int+ '.' when not followed by '.'
        if j > i && self.at(j) == Some('.') && self.at(j + 1) != Some('.') {
            best = best.max(j + 1 - i);
        }
        // Int* '.' Int+ Cnot?
        let mut k = j;
        if self.at(k) == Some('.') {
            k += 1;
            let digits_start = k;
            while matches!(self.at(k), Some(d) if Self::is_digit(d)) {
                k += 1;
            }
            if k > digits_start {
                best = best.max(k - i + self.match_cnot(k));
            }
        }
        // Hex
        if self.at(i) == Some('0') && matches!(self.at(i + 1), Some('x') | Some('X')) {
            let mut h = i + 2;
            while matches!(self.at(h), Some(c) if c.is_ascii_hexdigit()) {
                h += 1;
            }
            if h > i + 2 {
                best = best.max(h - i);
            }
        }
        best
    }

    fn match_timeval(&self, i: usize) -> usize {
        let mut best = 0;
        // ((Int* [.])? Int+ | Int+ [.]) [mfstMFST])+
        let mut j = i;
        loop {
            let mut unit = 0usize;
            // digits
            let mut d = j;
            while matches!(self.at(d), Some(c) if Self::is_digit(c)) {
                d += 1;
            }
            let digits = d - j;
            // candidate: digits+ followed by letter
            if digits > 0
                && matches!(self.at(d), Some(c) if matches!(c, 'm'|'f'|'s'|'t'|'M'|'F'|'S'|'T'))
            {
                unit = unit.max(digits + 1);
            }
            // candidate: digits* '.' digits+ letter
            let dot_pos = if self.at(j) == Some('.') {
                Some(j)
            } else if digits > 0 && self.at(d) == Some('.') {
                Some(d)
            } else {
                None
            };
            if let Some(dp) = dot_pos {
                let mut e = dp + 1;
                let ds = e;
                while matches!(self.at(e), Some(c) if Self::is_digit(c)) {
                    e += 1;
                }
                if e > ds
                    && matches!(self.at(e), Some(c) if matches!(c, 'm'|'f'|'s'|'t'|'M'|'F'|'S'|'T'))
                {
                    unit = unit.max(e + 1 - j);
                }
                // candidate: digits+ '.' letter
                if digits > 0
                    && e == ds
                    && matches!(self.at(e), Some(c) if matches!(c, 'm'|'f'|'s'|'t'|'M'|'F'|'S'|'T'))
                {
                    unit = unit.max(e + 1 - j);
                }
            }
            if unit == 0 {
                break;
            }
            j += unit;
        }
        if j > i {
            best = j - i;
        }
        // Int+ ':' Int* '.' Int+
        let mut d = i;
        while matches!(self.at(d), Some(c) if Self::is_digit(c)) {
            d += 1;
        }
        if d > i && self.at(d) == Some(':') {
            let mut k = d + 1;
            while matches!(self.at(k), Some(c) if Self::is_digit(c)) {
                k += 1;
            }
            if self.at(k) == Some('.') {
                let mut e = k + 1;
                let ds = e;
                while matches!(self.at(e), Some(c) if Self::is_digit(c)) {
                    e += 1;
                }
                if e > ds {
                    best = best.max(e - i);
                }
            }
        }
        // Int+ [nN]
        let mut d = i;
        while matches!(self.at(d), Some(c) if Self::is_digit(c)) {
            d += 1;
        }
        if d > i && matches!(self.at(d), Some('n') | Some('N')) {
            best = best.max(d + 1 - i);
        }
        best
    }

    fn match_ws(&self, i: usize) -> usize {
        let mut j = i;
        while j < self.chars.len() {
            match self.at(j) {
                Some(' ') | Some('\t') => j += 1,
                Some('\u{feff}') if i == 0 && j == i => j += 1,
                Some('\\') => {
                    let mut k = j + 1;
                    while matches!(self.at(k), Some(' ') | Some('\t')) {
                        k += 1;
                    }
                    let mut m = k;
                    while matches!(self.at(m), Some('\r') | Some('\n') | Some('\x0c')) {
                        m += 1;
                    }
                    if m > k {
                        j = m;
                    } else {
                        break;
                    }
                }
                _ => break,
            }
        }
        j - i
    }

    fn match_nl(&self, i: usize) -> usize {
        let mut j = i;
        while matches!(self.at(j), Some('\r') | Some('\n') | Some(';')) {
            j += 1;
        }
        j - i
    }

    fn match_name(&self, i: usize) -> usize {
        if self.at(i) != Some('#') {
            return 0;
        }
        let mut j = i + 1;
        let start = j;
        while matches!(self.at(j), Some(c) if Self::is_alpha(c) || Self::is_digit(c)) {
            j += 1;
        }
        if j == start {
            0
        } else {
            j - i
        }
    }

    fn match_path(&self, i: usize) -> usize {
        if self.at(i) != Some('$') {
            return 0;
        }
        let mut j = i + 1;
        loop {
            if let Some(c) = self.at(j) {
                if Self::is_alpha(c) {
                    j += self.match_alphanum(j);
                } else if matches!(c, '*' | '?' | '\\' | '/') {
                    j += 1;
                } else if c == '\'' {
                    let q = self.match_quoted(j);
                    if q == 0 {
                        break;
                    }
                    j += q;
                } else if c == '.' && self.at(j + 1) == Some('.') {
                    if self.at(j + 2) == Some('.') {
                        j += 3;
                    } else {
                        j += 2;
                    }
                } else {
                    break;
                }
            } else {
                break;
            }
        }
        j - i
    }

    fn match_resource(&self, i: usize) -> usize {
        if self.at(i) != Some('~') {
            return 0;
        }
        let mut j = i + 1;
        let start = j;
        while matches!(self.at(j), Some(c) if c.is_ascii_alphanumeric() || c == '_') {
            j += 1;
        }
        if j == start || self.at(j) != Some('~') {
            0
        } else {
            j + 1 - i
        }
    }

    fn match_literal(&self, i: usize, lit: &str) -> usize {
        for (offset, lc) in lit.chars().enumerate() {
            match self.at(i + offset) {
                Some(c) if c.eq_ignore_ascii_case(&lc) => {}
                _ => return 0,
            }
        }
        lit.chars().count()
    }

    fn code_spans(text: &str) -> Result<Vec<(i32, usize, usize, bool)>, ()> {
        let mut lexer = Self::new(InputStream::new(text));
        let mut spans = Vec::new();
        let mut comment = false;
        while lexer.pos < lexer.chars.len() {
            let (ty, _, len) = lexer.next_lexeme();
            let start = lexer.bytes[lexer.pos];
            lexer.pos += len;
            let end = lexer.bytes[lexer.pos];
            match ty {
                ERRCHAR => return Err(()),
                BLOCK_COMMENT if !text[start + 2..end].ends_with("*/") => return Err(()),
                BLOCK_COMMENT | LINE_COMMENT => comment = true,
                NL | WS => (),
                _ => {
                    spans.push((ty, start, end, comment));
                    comment = false;
                }
            }
        }
        spans.push((EOF, text.len(), text.len(), comment));
        Ok(spans)
    }

    pub fn restore_comments(input: &str, formatted: &str) -> Result<String, ()> {
        let before = Self::code_spans(input)?;
        let after = Self::code_spans(formatted)?;
        if before.len() != after.len() {
            return Err(());
        }
        let mut result = String::with_capacity(formatted.len() + input.starts_with('\u{feff}') as usize);
        let mut prev = 0;
        if input.starts_with('\u{feff}') {
            result.push('\u{feff}');
            prev = '\u{feff}'.len_utf8();
        }
        let mut cursor = 0;
        for ((ty, start, end, comment), (other, left, right, unexpected)) in before.into_iter().zip(after) {
            if unexpected || ty != other || input[start..end] != formatted[left..right] {
                return Err(());
            }
            // 保留含注释的整个间隙，避免行注释吞掉后面的代码。
            if comment {
                result.push_str(&input[prev..start]);
            } else {
                result.push_str(&formatted[cursor..left]);
            }
            result.push_str(&formatted[left..right]);
            prev = end;
            cursor = right;
        }
        Ok(result)
    }

    fn next_lexeme(&self) -> (i32, i32, usize) {
        let i = self.pos;
        let mut best = (ERRCHAR, HIDDEN_CHANNEL, 0);
        let mut cand = |ty: i32, ch: i32, len: usize| {
            if len > best.2 {
                best = (ty, ch, len);
            }
        };
        let len = self.match_block_comment(i);
        cand(BLOCK_COMMENT, HIDDEN_CHANNEL, len);
        let len = self.match_line_comment(i);
        cand(LINE_COMMENT, HIDDEN_CHANNEL, len);
        let len = self.match_string_regular(i).max(self.match_string_verbatim(i));
        cand(STRING, DEFAULT_CHANNEL, len);
        let len = self.match_number(i);
        cand(NUMBER, DEFAULT_CHANNEL, len);
        let len = self.match_timeval(i);
        cand(TIMEVAL, DEFAULT_CHANNEL, len);
        for (lit, ty) in KEYWORDS {
            let len = self.match_literal(i, lit);
            cand(*ty, DEFAULT_CHANNEL, len);
        }
        let len = self.match_name(i);
        cand(NAME, DEFAULT_CHANNEL, len);
        let len = self.match_path(i);
        cand(PATH, DEFAULT_CHANNEL, len);
        let len = self.match_alphanum(i);
        cand(ID, DEFAULT_CHANNEL, len);
        let len = self.match_quoted(i);
        cand(QUOTED_ID, DEFAULT_CHANNEL, len);
        let len = self.match_resource(i);
        cand(RESOURCE, DEFAULT_CHANNEL, len);
        match self.at(i) {
            Some('=') => {
                if self.at(i + 1) == Some('=') {
                    cand(COMPARE, DEFAULT_CHANNEL, 2);
                } else {
                    cand(EQ, DEFAULT_CHANNEL, 1);
                }
            }
            Some('<') | Some('>') => {
                if self.at(i + 1) == Some('=') {
                    cand(COMPARE, DEFAULT_CHANNEL, 2);
                } else {
                    cand(COMPARE, DEFAULT_CHANNEL, 1);
                }
            }
            Some('!') if self.at(i + 1) == Some('=') => {
                cand(COMPARE, DEFAULT_CHANNEL, 2);
            }
            Some('+') if self.at(i + 1) == Some('=') => {
                cand(ASSIGN, DEFAULT_CHANNEL, 2);
            }
            Some('-') if self.at(i + 1) == Some('=') => {
                cand(ASSIGN, DEFAULT_CHANNEL, 2);
            }
            Some('*') if self.at(i + 1) == Some('=') => {
                cand(ASSIGN, DEFAULT_CHANNEL, 2);
            }
            Some('/') if self.at(i + 1) == Some('=') => {
                cand(ASSIGN, DEFAULT_CHANNEL, 2);
            }
            Some('-') => {
                let prev = if i == 0 { -1 } else { self.chars[i - 1] as i32 };
                let next = self.at(i + 1).map_or(-1, |c| c as i32);
                let no_alphanum_before = matches!(
                    prev,
                    0..=33
                        | 35..=40
                        | 42..=47
                        | 58..=64
                        | 91..=96
                        | 123..=127
                        | 255
                );
                let no_ws_or_equal_next = next > 32 && next != '-' as i32;
                if no_alphanum_before && no_ws_or_equal_next {
                    cand(UNARY_MINUS, DEFAULT_CHANNEL, 1);
                } else {
                    cand(MINUS, DEFAULT_CHANNEL, 1);
                }
            }
            Some('+') => cand(PLUS, DEFAULT_CHANNEL, 1),
            Some('*') => cand(PROD, DEFAULT_CHANNEL, 1),
            Some('/') => cand(DIV, DEFAULT_CHANNEL, 1),
            Some('^') => cand(POW, DEFAULT_CHANNEL, 1),
            Some('#') => cand(SHARP, DEFAULT_CHANNEL, 1),
            Some(',') => cand(COMMA, DEFAULT_CHANNEL, 1),
            Some(':') => {
                if self.at(i + 1) == Some(':') {
                    cand(GLOB, DEFAULT_CHANNEL, 2);
                } else {
                    cand(COLON, DEFAULT_CHANNEL, 1);
                }
            }
            Some('.') => {
                if self.at(i + 1) == Some('.') {
                    cand(DOTDOT, DEFAULT_CHANNEL, 2);
                } else {
                    cand(DOT, DEFAULT_CHANNEL, 1);
                }
            }
            Some('&') => cand(AMP, DEFAULT_CHANNEL, 1),
            Some('?') => cand(QUESTION, DEFAULT_CHANNEL, 1),
            Some('(') => cand(LPAREN, DEFAULT_CHANNEL, 1),
            Some(')') => cand(RPAREN, DEFAULT_CHANNEL, 1),
            Some('{') => cand(LBRACE, DEFAULT_CHANNEL, 1),
            Some('}') => cand(RBRACE, DEFAULT_CHANNEL, 1),
            Some('[') => cand(LBRACK, DEFAULT_CHANNEL, 1),
            Some(']') => cand(RBRACK, DEFAULT_CHANNEL, 1),
            _ => {}
        }
        let len = self.match_ws(i);
        cand(WS, HIDDEN_CHANNEL, len);
        let len = self.match_nl(i);
        cand(NL, DEFAULT_CHANNEL, len);
        if best.2 == 0 {
            (ERRCHAR, DEFAULT_CHANNEL, 1)
        } else {
            best
        }
    }
}

impl TokenSource for MxsTokenSource {
    fn next_token(&mut self, sink: &mut TokenSink<'_>) -> Result<TokenId, TokenStoreError> {
        let start = self.pos;
        let line = self.line;
        let column = self.column;
        if start >= self.chars.len() {
            return sink.push(TokenSpec::eof(
                start,
                self.bytes[start],
                line,
                column,
            ));
        }
        let (ty, channel, len) = self.next_lexeme();
        let end = start + len.min(self.chars.len() - start);
        let text = if ty == NL {
            let raw: String = self.chars[start..end].iter().collect();
            if raw.contains(';') {
                ";".to_owned()
            } else {
                "\r\n".to_owned()
            }
        } else {
            self.chars[start..end].iter().collect()
        };
        let spec = TokenSpec::explicit(ty, text)
            .with_channel(channel)
            .with_span(start, end.saturating_sub(1))
            .with_byte_span(self.bytes[start], self.bytes[end])
            .with_position(line, column);
        for c in &self.chars[start..end] {
            if *c == '\n' {
                self.line += 1;
                self.column = 0;
            } else {
                self.column += 1;
            }
        }
        self.pos = end;
        sink.push(spec)
    }

    fn line(&self) -> usize {
        self.line
    }

    fn column(&self) -> usize {
        self.column
    }

    fn source_name(&self) -> &str {
        ""
    }

    fn source_text(&self) -> Option<Rc<str>> {
        Some(Rc::clone(&self.source))
    }
}
