// 格式化逻辑移植自 HAG87/vscode-maxscript-lsp 3.0.4 的 mxsParserVisitorFormatter（MIT），
// 保持与扩展 prettifyCode 在当前 mxs-format 参数下的输出一致。
use antlr4_runtime::token::Token;
use antlr4_runtime::tree::{Node, RuleNodeView, TerminalNodeView};

use crate::mxs_parser::*;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum CodeType {
    Assign,
    BlockComment,
    Colon,
    Comma,
    Dot,
    Empty,
    Id,
    Keyword,
    LBrace,
    LBrack,
    LineBreak,
    Break,
    LineComment,
    LParen,
    Modif,
    Number,
    Operator,
    RBrace,
    RBrack,
    RParen,
    Sharp,
    Symbol,
    Unary,
    Value,
    Void,
    Whitespace,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum BlockType {
    Decl,
    Expr,
    Fields,
    List,
    Sequence,
}

#[derive(Clone, Debug)]
struct CodeToken {
    val: String,
    ty: CodeType,
    indent: Option<i32>,
    has_prefix: bool,
}

impl CodeToken {
    fn new(val: impl Into<String>, ty: CodeType) -> Self {
        Self {
            val: val.into(),
            ty,
            indent: None,
            has_prefix: false,
        }
    }
}

#[derive(Clone, Debug)]
enum R {
    Token(CodeToken),
    Block(CodeBlock),
}

impl R {
    fn has_line_breaks(&self) -> bool {
        match self {
            R::Token(t) => is_break_like(t.ty),
            R::Block(b) => b.has_line_breaks(),
        }
    }
}

#[derive(Clone, Debug)]
struct CodeBlock {
    vals: Vec<R>,
    indent: i32,
    start: Option<Vec<CodeToken>>,
    end: Option<Vec<CodeToken>>,
    ty: BlockType,
}

impl CodeBlock {
    fn new(
        vals: Vec<R>,
        indent: i32,
        start: Option<Vec<CodeToken>>,
        end: Option<Vec<CodeToken>>,
        ty: BlockType,
    ) -> Self {
        Self {
            vals,
            indent,
            start,
            end,
            ty,
        }
    }

    fn new_plain(vals: Vec<R>) -> Self {
        Self::new(vals, 0, None, None, BlockType::Sequence)
    }

    fn has_line_breaks(&self) -> bool {
        let mut res = false;
        for val in &self.vals {
            match val {
                R::Block(b) => {
                    if !res {
                        res = b.has_line_breaks();
                    }
                }
                R::Token(t) => {
                    if t.ty == CodeType::LineBreak {
                        res = true;
                    }
                }
            }
        }
        res
    }

    fn ends_with_break_like(&self) -> bool {
        matches!(self.vals.last(), Some(R::Token(t)) if is_break_like(t.ty))
    }

    fn flatten(&self, options: &Options) -> Vec<CodeToken> {
        let mut result = Vec::new();
        for item in &self.vals {
            match item {
                R::Token(token) => {
                    if token.ty != CodeType::Void {
                        if options.codeblock_newline_allways || token.ty != CodeType::LineBreak {
                            result.push(token.clone());
                        }
                    }
                }
                R::Block(block) => {
                    let mut inner = block.flatten(options);
                    match block.ty {
                        BlockType::Decl | BlockType::Expr => {}
                        BlockType::List => {
                            if options.list_use_line_breaks && inner.len() > 1 {
                                insert_at(
                                    &mut inner,
                                    options.emmit_nl(block.indent).to_owned(),
                                    Some(&[CodeType::Comma]),
                                );
                            }
                            block_wrap(block, &mut inner, options.list_use_line_breaks);
                        }
                        BlockType::Sequence | BlockType::Fields => {
                            block_wrap(block, &mut inner, true);
                        }
                    }
                    if !options.codeblock_parens_in_new_line {
                        if let Some(last) = result.last() {
                            if last.ty == CodeType::LineBreak {
                                if let Some(start) = inner.first() {
                                    if block_pairs(start.ty) {
                                        result.pop();
                                    }
                                }
                            }
                        }
                    }
                    result.extend(inner);
                }
            }
        }
        result
    }

    fn to_string(&self, options: &Options) -> String {
        let result = self.flatten(options);
        let mut acc = String::new();
        for (i, current) in result.iter().enumerate() {
            let next = result.get(i + 1);
            match current.ty {
                CodeType::Break => {
                    acc.push_str(&current.val);
                    if !options.condense_whitespace {
                        acc.push_str(&options.indent_char.repeat(current.indent.unwrap_or(0).max(0) as usize));
                    }
                }
                CodeType::LineBreak => {
                    if options.codeblock_newline_allways {
                        let mut emmit = true;
                        if !options.codeblock_parens_in_new_line {
                            if let Some(next) = next {
                                if next.ty == CodeType::LParen || next.ty == CodeType::LBrace {
                                    emmit = false;
                                }
                            }
                        }
                        if emmit {
                            acc.push_str(&current.val);
                            if !options.condense_whitespace {
                                acc.push_str(&options.indent_char.repeat(current.indent.unwrap_or(0).max(0) as usize));
                            }
                        }
                    }
                }
                _ => acc.push_str(&current.val),
            }
            if let Some(next) = next {
                if options.condense_whitespace {
                    if (is_alpha_numeric_like(current) && is_alpha_numeric_like(next))
                        || next.ty == CodeType::Unary
                        || creates_double_minus(current, next)
                        || next.has_prefix
                        || is_mandatory_pair(current.ty, next.ty)
                    {
                        acc.push_str(options.whitespace_char);
                    }
                } else {
                    let invalid_ws = should_skip(current.ty) || should_skip_next(next.ty);
                    if !invalid_ws && !current.has_prefix {
                        if options.codeblock_spaced {
                            acc.push_str(options.whitespace_char);
                        } else if (current.ty != CodeType::LParen && current.ty != CodeType::LBrace)
                            && (next.ty != CodeType::RParen && next.ty != CodeType::RBrace)
                        {
                            acc.push_str(options.whitespace_char);
                        }
                    }
                }
            }
        }
        acc
    }
}

pub struct Options<'a> {
    whitespace_char: &'a str,
    new_line_char: &'a str,
    indent_char: &'a str,
    expr_end_char: &'a str,
    codeblock_newline_allways: bool,
    codeblock_parens_in_new_line: bool,
    codeblock_spaced: bool,
    list_use_line_breaks: bool,
    condense_whitespace: bool,
}

impl<'a> Options<'a> {
    pub fn mxs_format(new_line: &'a str) -> Self {
        Self {
            whitespace_char: " ",
            new_line_char: new_line,
            indent_char: "\t",
            expr_end_char: new_line,
            codeblock_newline_allways: true,
            codeblock_parens_in_new_line: true,
            codeblock_spaced: true,
            list_use_line_breaks: false,
            condense_whitespace: false,
        }
    }

    fn emmit_nl(&self, indent: i32) -> CodeToken {
        let mut token = CodeToken::new(self.new_line_char, CodeType::LineBreak);
        token.indent = Some(indent);
        token
    }
}

fn is_break_like(ty: CodeType) -> bool {
    ty == CodeType::LineBreak || ty == CodeType::Break
}

fn block_pairs(ty: CodeType) -> bool {
    matches!(ty, CodeType::LParen | CodeType::RParen | CodeType::LBrace | CodeType::RBrace)
}

fn should_skip(ty: CodeType) -> bool {
    matches!(
        ty,
        CodeType::Whitespace
            | CodeType::LineBreak
            | CodeType::Break
            | CodeType::Sharp
            | CodeType::Dot
            | CodeType::Unary
            | CodeType::LBrack
    )
}

fn should_skip_next(ty: CodeType) -> bool {
    matches!(
        ty,
        CodeType::Empty
            | CodeType::Whitespace
            | CodeType::LineBreak
            | CodeType::Break
            | CodeType::Comma
            | CodeType::Colon
            | CodeType::Dot
            | CodeType::LBrack
            | CodeType::RBrack
    )
}

fn is_mandatory_pair(left: CodeType, right: CodeType) -> bool {
    (left == CodeType::Colon && right == CodeType::Assign)
        || (left == CodeType::Colon && right == CodeType::Operator)
}

fn is_alpha_numeric_like(token: &CodeToken) -> bool {
    if matches!(token.ty, CodeType::Id | CodeType::Number | CodeType::Keyword | CodeType::Modif) {
        return true;
    }
    if token.ty == CodeType::Value {
        if let Some(c) = token.val.chars().next() {
            return c == '$' || c.is_ascii_digit() || c == '_' || c.is_alphabetic();
        }
    }
    false
}

fn creates_double_minus(left: &CodeToken, right: &CodeToken) -> bool {
    left.val.ends_with('-') && right.val.starts_with('-')
}

fn insert_at(items: &mut Vec<CodeToken>, insert: CodeToken, markers: Option<&[CodeType]>) {
    let mut i = 0usize;
    if let Some(markers) = markers {
        while i < items.len() {
            if markers.contains(&items[i].ty) {
                items.insert(i + 1, insert.clone());
                i += 2;
            } else {
                i += 1;
            }
        }
    } else {
        i = 1;
        while i <= items.len().saturating_sub(1) {
            items.insert(i, insert.clone());
            i += 2;
        }
    }
}

fn block_wrap(block: &CodeBlock, items: &mut Vec<CodeToken>, linebreaks: bool) {
    let (Some(start), Some(end)) = (&block.start, &block.end) else {
        return;
    };
    let mut start = start.clone();
    let mut end = end.clone();
    if !items.is_empty() {
        if let Some(last) = start.last() {
            if is_break_like(last.ty) && is_break_like(items[0].ty) {
                start.pop();
            }
        }
        if let Some(first_end) = end.first() {
            if is_break_like(first_end.ty) && is_break_like(items.last().unwrap().ty) {
                if items.last().unwrap().ty == CodeType::Break {
                    items.pop();
                } else {
                    end.remove(0);
                }
            }
        }
    }
    let mut new_items = Vec::new();
    for item in start {
        if linebreaks || item.ty != CodeType::LineBreak {
            new_items.push(item);
        }
    }
    new_items.append(items);
    for item in end {
        if linebreaks || item.ty != CodeType::LineBreak {
            new_items.push(item);
        }
    }
    *items = new_items;
}

fn token_code_type(ty: i32) -> Option<CodeType> {
    use CodeType::*;
    Some(match ty {
        BLOCK_COMMENT => BlockComment,
        LINE_COMMENT => LineComment,
        STRING => Value,
        TIMEVAL => Number,
        NUMBER => Number,
        TRUE | FALSE => Value,
        ABOUT | AND | ANIMATE | AS | AT | ATTRIBUTES | BY | CASE | CATCH | COLLECT | COORDSYS
        | DEFAULT_ACTION | DO | DONT_REPEAT_MESSAGES | DOTDOT | ELSE | EXIT | FOR | FN | GLOB
        | GLOBAL | GROUP | IF | IN | LEVEL | LOCAL | MACRO_RECORDER_EMITTER_ENABLED | MACRO_SCRIPT
        | MX_SCALLSTACK_CAPTURE_ENABLED | NOT | OF | OFF | ON | OR | PARAMETERS | PLUGIN | PRINT_ALL_ELEMENTS
        | PRIVATE | PUBLIC | QUIET | REDRAW | R_CMENU | RETURN | ROLLOUT | SET | STRUCT | THEN | TIME | TO
        | TOOL | TRY | UNDO | UTILITY | WHEN | WHERE | WHILE | WITH => {
            if matches!(ty, PRIVATE | PUBLIC) {
                Modif
            } else {
                Keyword
            }
        }
        MAPPED | PERSISTENT => Modif,
        ANGLE | BITMAP | BUTTON | CHECK_BOX | CHECK_BUTTON | COLOR_PICKER | COMBO_BOX | CURVE_CONTROL
        | DOTNET_CONTROL | DROPDOWN_LIST | EDIT_TEXT | GROUP_BOX | HYPERLINK | IMG_TAG | LABEL | LIST_BOX
        | MAP_BUTTON | MATERIAL_BUTTON | MULTILIST_BOX | PICK_BUTTON | POPUP_BENU | PROGRESSBAR
        | RADIO_BUTTONS | SEPARATOR | SLIDER | SPINNER | SUBROLLOUT | TIMER | MENU_ITEM | SUB_MENU
        | ID | QUOTED_ID | PATH | NAME | RESOURCE => {
            if ty == RESOURCE {
                Value
            } else {
                Id
            }
        }
        EQ | ASSIGN => Assign,
        COMPARE | MINUS | PLUS | PROD | POW | UNARY_MINUS => Operator,
        SHARP => Sharp,
        COMMA => Comma,
        COLON => Colon,
        DOT => Dot,
        AMP | QUESTION | LBRACK | RBRACK => Symbol,
        LPAREN => LParen,
        RPAREN => RParen,
        LBRACE => LBrace,
        RBRACE => RBrace,
        WS => Whitespace,
        NL => LineBreak,
        _ => return None,
    })
}

#[derive(Clone, Copy)]
enum ChildKind {
    None,
    Terminal(i32),
    Rule(usize),
}

fn terminal_of(node: Node<'_>) -> Option<TerminalNodeView<'_>> {
    if let Some(terminal) = node.as_terminal() {
        Some(terminal)
    } else {
        node.as_error().map(|error| error.terminal())
    }
}

impl ChildKind {
    fn of(node: Node<'_>) -> Self {
        if let Some(rule) = node.as_rule() {
            ChildKind::Rule(rule.rule_index())
        } else if let Some(terminal) = terminal_of(node) {
            ChildKind::Terminal(terminal.symbol().token_type())
        } else {
            ChildKind::None
        }
    }
}

fn node_text(node: Node<'_>) -> String {
    if let Some(rule) = node.as_rule() {
        rule.text()
    } else if let Some(terminal) = terminal_of(node) {
        terminal.text().to_owned()
    } else {
        String::new()
    }
}

pub struct Formatter<'a> {
    indent_level: i32,
    options: &'a Options<'a>,
}

impl<'a> Formatter<'a> {
    pub fn new(options: &'a Options<'a>) -> Self {
        Self {
            indent_level: 0,
            options,
        }
    }

    pub fn format_root(&mut self, root: RuleNodeView<'_>) -> Option<String> {
        let result = self.visit_rule(root);
        if result.len() == 1 {
            if let Some(R::Block(block)) = result.first() {
                return Some(block.to_string(self.options));
            }
        }
        None
    }

    fn emmit_line_break(&self, mandatory: bool, indent: i32) -> CodeToken {
        let (val, ty) = if mandatory {
            (self.options.expr_end_char, CodeType::Break)
        } else {
            (self.options.new_line_char, CodeType::LineBreak)
        };
        let mut token = CodeToken::new(val, ty);
        token.indent = Some(indent);
        token
    }

    fn emmit_line_break_default(&self) -> CodeToken {
        self.emmit_line_break(false, self.indent_level)
    }

    fn emmit_white_spac(&self) -> CodeToken {
        CodeToken::new(self.options.whitespace_char, CodeType::Whitespace)
    }

    fn default_result(&self, _pos: Option<usize>) -> CodeToken {
        CodeToken::new("", CodeType::Void)
    }

    fn visit_terminal(&mut self, node: TerminalNodeView<'_>) -> CodeToken {
        let symbol = node.symbol();
        let ty = symbol.token_type();
        match ty {
            UNARY_MINUS | AMP => {
                let mut token = CodeToken::new(node.text(), CodeType::Unary);
                token.has_prefix = true;
                token
            }
            NL | EOF => self.default_result(None),
            _ => CodeToken::new(node.text(), token_code_type(ty).unwrap_or(CodeType::Value)),
        }
    }

    fn visit_node(&mut self, node: Node<'_>) -> Vec<R> {
        if let Some(rule) = node.as_rule() {
            self.visit_rule(rule)
        } else if let Some(terminal) = terminal_of(node) {
            vec![R::Token(self.visit_terminal(terminal))]
        } else {
            Vec::new()
        }
    }

    fn visit_children(&mut self, node: RuleNodeView<'_>) -> Vec<R> {
        let mut result = Vec::new();
        for child in node.children() {
            if let Some(terminal) = terminal_of(child) {
                if terminal.symbol().token_type() == NL {
                    continue;
                }
                result.push(R::Token(self.visit_terminal(terminal)));
            } else if let Some(rule) = child.as_rule() {
                result.extend(self.visit_rule(rule));
            }
        }
        result
    }

    fn visit_rule_token(&mut self, node: RuleNodeView<'_>) -> CodeToken {
        let mut values = self.visit_rule(node);
        if values.len() == 1 {
            if let Some(R::Token(token)) = values.pop() {
                return token;
            }
        }
        CodeToken::new("", CodeType::Void)
    }

    fn visit_child_token_rule(&mut self, node: RuleNodeView<'_>, rule_index: usize) -> CodeToken {
        match node.child_rule(rule_index) {
            Some(child) => self.visit_rule_token(child),
            None => CodeToken::new("", CodeType::Void),
        }
    }

    fn visit_child_token(&mut self, node: RuleNodeView<'_>, token_type: i32) -> CodeToken {
        match node.child_token(token_type) {
            Some(child) => self.visit_terminal(child),
            None => CodeToken::new("", CodeType::Void),
        }
    }

    fn collect_with_line_break(
        &mut self,
        rules: &[RuleNodeView<'_>],
        is_optional: bool,
    ) -> Vec<R> {
        let mut result = Vec::new();
        for (i, ex) in rules.iter().enumerate() {
            let curr = self.visit_rule(*ex);
            let ends_with_break_like = result_ends_with_break_like_vec(&curr);
            result.extend(curr);
            if i + 1 < rules.len() && !ends_with_break_like {
                result.push(R::Token(
                    self.emmit_line_break(!is_optional, self.indent_level),
                ));
            }
        }
        result
    }

    fn visit_definition(
        &mut self,
        node: RuleNodeView<'_>,
        clause_rule: usize,
        members_rule: usize,
    ) -> CodeBlock {
        let clause_node = node.child_rule(clause_rule).expect("definition clause");
        let mut vals = self.visit_rule(clause_node);
        self.indent_level += 1;
        let members: Vec<RuleNodeView<'_>> = node.child_rules(members_rule).collect();
        let content = self.collect_with_line_break(&members, false);
        let lp = self.visit_child_token_rule(node, RULE_LP);
        let rp = self.visit_child_token_rule(node, RULE_RP);
        let start = vec![lp, self.emmit_line_break(false, self.indent_level)];
        let end = vec![
            self.emmit_line_break(false, self.indent_level.saturating_sub(1).max(0)),
            rp,
        ];
        let clause = CodeBlock::new(
            content,
            self.indent_level,
            Some(start),
            Some(end),
            BlockType::Sequence,
        );
        self.indent_level -= 1;
        vals.push(R::Token(self.emmit_line_break(false, self.indent_level)));
        vals.push(R::Block(clause));
        CodeBlock::new(vals, self.indent_level, None, None, BlockType::Decl)
    }

    fn visit_rule(&mut self, node: RuleNodeView<'_>) -> Vec<R> {
        match node.rule_index() {
            RULE_PROGRAM => vec![R::Block(self.visit_program(node))],
            RULE_MACROSCRIPT_DEFINITION => vec![R::Block(self.visit_definition(node, RULE_MACROSCRIPT_CLAUSE, RULE_MACROSCRIPT_MEMBERS))],
            RULE_MACROSCRIPT_CLAUSE => vec![R::Block(self.visit_macroscript_clause(node))],
            RULE_UTILITY_DEFINITION => vec![R::Block(self.visit_definition(node, RULE_UTILITY_CLAUSE, RULE_ROLLOUT_MEMBERS))],
            RULE_ROLLOUT_DEFINITION => vec![R::Block(self.visit_definition(node, RULE_ROLLOUT_CLAUSE, RULE_ROLLOUT_MEMBERS))],
            RULE_ROLLOUT_GROUP_DEFINITION => vec![R::Block(self.visit_definition(node, RULE_GROUP_CLAUSE, RULE_ROLLOUT_CONTROL))],
            RULE_TOOL_DEFINITION => vec![R::Block(self.visit_definition(node, RULE_TOOL_CLAUSE, RULE_TOOL_MEMBERS))],
            RULE_RCMENU_DEFINITION => vec![R::Block(self.visit_definition(node, RULE_RCMENU_CLAUSE, RULE_RC_MEMBERS))],
            RULE_RC_SUBMENU_DEFINITION => vec![R::Block(self.visit_definition(node, RULE_SUBMENU_CLAUSE, RULE_RC_MEMBERS))],
            RULE_PLUGIN_DEFINITION => vec![R::Block(self.visit_definition(node, RULE_PLUGIN_CLAUSE, RULE_PLUGIN_MEMBERS))],
            RULE_PLUGIN_CLAUSE => vec![R::Block(self.visit_plugin_clause(node))],
            RULE_PARAMS_DEFINITION => vec![R::Block(self.visit_definition(node, RULE_PARAMS_CLAUSE, RULE_PARAMS_MEMBERS))],
            RULE_ATTRIBUTES_DEFINITION => vec![R::Block(self.visit_definition(node, RULE_ATTRIBUTES_CLAUSE, RULE_ATTRIBUTES_MEMBERS))],
            RULE_ATTRIBUTES_CLAUSE => vec![R::Block(self.visit_attributes_clause(node))],
            RULE_ROLLOUT_CONTROL | RULE_RCMENU_CONTROL => {
                vec![R::Block(CodeBlock::new(
                    self.visit_children(node),
                    self.indent_level,
                    None,
                    None,
                    BlockType::Expr,
                ))]
            }
            RULE_STRUCT_DEFINITION => vec![R::Block(self.visit_struct_definition(node))],
            RULE_STRUCT_BODY => vec![R::Block(self.visit_struct_body(node))],
            RULE_FN_DEFINITION => vec![R::Block(CodeBlock::new(
                self.visit_children(node),
                self.indent_level,
                None,
                None,
                BlockType::Decl,
            ))],
            RULE_FN_BODY => vec![R::Block(self.visit_fn_body(node))],
            RULE_FN_RETURN_STATEMENT => vec![R::Block(self.visit_fn_return_statement(node))],
            RULE_WHILE_LOOP_STATEMENT => vec![R::Block(self.visit_while_loop(node))],
            RULE_DO_LOOP_STATEMENT => vec![R::Block(self.visit_do_loop(node))],
            RULE_FOR_LOOP_STATEMENT => vec![R::Block(self.visit_for_loop(node))],
            RULE_FOR_SEQUENCE => vec![R::Block(self.visit_for_loop_part(node))],
            RULE_FOR_WHILE | RULE_FOR_WHERE => vec![R::Block(self.visit_for_loop_part(node))],
            RULE_TRY_STATEMENT => vec![R::Block(self.visit_try(node))],
            RULE_CASE_STATEMENT => vec![R::Block(self.visit_case_statement(node))],
            RULE_CASE_ITEM => vec![R::Block(self.visit_case_item(node))],
            RULE_IF_STATEMENT => vec![R::Block(self.visit_if_statement(node))],
            RULE_DECLARATION_STATEMENT => vec![R::Block(CodeBlock::new(
                self.visit_children(node),
                self.indent_level,
                None,
                None,
                BlockType::Decl,
            ))],
            RULE_SIMPLE_EXPRESSION => vec![R::Block(CodeBlock::new(
                self.visit_children(node),
                self.indent_level,
                None,
                None,
                BlockType::Expr,
            ))],
            RULE_FUNCTION_CALL => vec![R::Block(CodeBlock::new(
                self.visit_children(node),
                self.indent_level,
                None,
                None,
                BlockType::Expr,
            ))],
            RULE_CONTEXT_STATEMENT => vec![R::Block(CodeBlock::new(
                self.visit_children(node),
                self.indent_level,
                None,
                None,
                BlockType::Expr,
            ))],
            RULE_EVENT_HANDLER_STATEMENT => vec![R::Block(self.visit_event_handler(node))],
            RULE_WHEN_STATEMENT => vec![R::Block(self.visit_when_statement(node))],
            RULE_EXPR_SEQ => vec![R::Block(self.visit_expr_seq(node))],
            RULE_ARRAY => vec![R::Block(self.visit_array(node))],
            RULE_BIT_ARRAY => vec![R::Block(self.visit_bit_array(node))],
            RULE_PAREN_PAIR => vec![R::Token(self.visit_paren_pair(node))],
            RULE_LP => vec![R::Token(self.visit_lp(node))],
            RULE_RP => vec![R::Token(self.visit_rp(node))],
            RULE_LC => vec![R::Token(self.visit_lc(node))],
            RULE_RC => vec![R::Token(self.visit_rc(node))],
            RULE_LB => vec![R::Token(self.visit_lb(node))],
            RULE_RB => vec![R::Token(self.visit_rb(node))],
            RULE_COMMA => vec![R::Token(self.visit_comma(node))],
            RULE_LBK => vec![R::Token(self.visit_lbk(node))],
            RULE_IDENTIFIER => vec![R::Token(self.visit_identifier(node))],
            RULE_DE_REF => {
                let mut parts = self.visit_children(node);
                if let Some(R::Token(prefix)) = parts.first_mut() {
                    prefix.has_prefix = true;
                }
                parts
            }
            RULE_REFERENCE => vec![R::Token(self.visit_reference(node))],
            _ => self.visit_children(node),
        }
    }

    fn visit_program(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        let exprs: Vec<RuleNodeView<'_>> = node.child_rules(RULE_EXPR).collect();
        let vals = self.collect_with_line_break(&exprs, false);
        CodeBlock::new_plain(vals)
    }

    fn visit_macroscript_clause(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        let mut vals = Vec::new();
        vals.push(R::Token(self.visit_child_token(node, MACRO_SCRIPT)));
        let identifier = node.child_rule(RULE_IDENTIFIER).expect("macroscript name");
        vals.extend(self.visit_rule(identifier));
        for param in node.child_rules(RULE_PARAM) {
            vals.push(R::Token(self.emmit_line_break(false, self.indent_level + 1)));
            vals.extend(self.visit_rule(param));
        }
        CodeBlock::new(vals, self.indent_level, None, None, BlockType::Decl)
    }

    fn visit_plugin_clause(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        let mut vals = Vec::new();
        let plugin = node.child_token(PLUGIN).expect("plugin keyword");
        vals.push(R::Token(self.visit_terminal(plugin)));
        let mut identifiers = node.child_rules(RULE_IDENTIFIER);
        if let Some(kind) = identifiers.next() {
            vals.extend(self.visit_rule(kind));
        }
        if let Some(name) = identifiers.next() {
            vals.extend(self.visit_rule(name));
        }
        for param in node.child_rules(RULE_PARAM) {
            vals.push(R::Token(self.emmit_line_break(false, self.indent_level + 1)));
            vals.extend(self.visit_rule(param));
        }
        CodeBlock::new(vals, self.indent_level, None, None, BlockType::Decl)
    }

    fn visit_attributes_clause(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        let mut vals = Vec::new();
        let attributes = node.child_token(ATTRIBUTES).expect("attributes keyword");
        vals.push(R::Token(self.visit_terminal(attributes)));
        if let Some(identifier) = node.child_rule(RULE_IDENTIFIER) {
            vals.extend(self.visit_rule(identifier));
        }
        for param in node.child_rules(RULE_PARAM) {
            vals.push(R::Token(self.emmit_line_break(true, self.indent_level + 1)));
            vals.extend(self.visit_rule(param));
        }
        CodeBlock::new(vals, self.indent_level, None, None, BlockType::Decl)
    }

    fn visit_struct_definition(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        let body_node = node.child_rule(RULE_STRUCT_BODY).expect("struct body");
        let mut body = match self.visit_rule(body_node).pop() {
            Some(R::Block(block)) => block,
            _ => CodeBlock::new(Vec::new(), self.indent_level, None, None, BlockType::Expr),
        };
        let lp = self.visit_child_token_rule(node, RULE_LP);
        let rp = self.visit_child_token_rule(node, RULE_RP);
        body.start = Some(vec![
            lp,
            self.emmit_line_break(false, self.indent_level + 1),
        ]);
        body.end = Some(vec![
            self.emmit_line_break(false, self.indent_level),
            rp,
        ]);
        let mut vals = Vec::new();
        let struct_token = node.child_token(STRUCT).expect("struct keyword");
        vals.push(R::Token(self.visit_terminal(struct_token)));
        if let Some(name) = node.child_rule(RULE_IDENTIFIER) {
            vals.extend(self.visit_rule(name));
        }
        vals.push(R::Token(self.emmit_line_break_default()));
        vals.push(R::Block(body));
        CodeBlock::new(vals, self.indent_level, None, None, BlockType::Decl)
    }

    fn visit_struct_body(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        self.indent_level += 1;
        let mut vals = Vec::new();
        let children: Vec<Node<'_>> = node.children().collect();
        for child in children {
            vals.extend(self.visit_node(child));
            if matches!(ChildKind::of(child), ChildKind::Rule(RULE_COMMA | RULE_STRUCT_ACCESS)) {
                vals.push(R::Token(self.emmit_line_break_default()));
            }
        }
        let block = CodeBlock::new(vals, self.indent_level, None, None, BlockType::Fields);
        self.indent_level -= 1;
        block
    }

    fn visit_fn_body(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        let mut vals = Vec::new();
        let eq = node.child_token(EQ).expect("fn body eq");
        vals.push(R::Token(self.visit_terminal(eq)));
        vals.push(R::Token(self.emmit_line_break(false, self.indent_level)));
        if let Some(expr) = node.child_rule(RULE_EXPR) {
            vals.extend(self.visit_rule(expr));
        }
        CodeBlock::new(vals, self.indent_level, None, None, BlockType::Decl)
    }

    fn visit_fn_return_statement(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        let mut vals = Vec::new();
        for child in node.children() {
            vals.extend(self.visit_node(child));
        }
        CodeBlock::new(vals, self.indent_level, None, None, BlockType::Expr)
    }

    fn visit_event_handler(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        let children: Vec<Node<'_>> = node.children().collect();
        let mut vals = Vec::new();
        let mut has_last = false;
        let mut last_terminal: Option<i32> = None;
        for (i, child) in children.iter().enumerate() {
            if has_last && last_terminal.is_some() {
                let mut indent = self.indent_level;
                let mut r = i;
                while r < children.len()
                    && matches!(ChildKind::of(children[r]), ChildKind::Terminal(NL))
                {
                    r += 1;
                }
                if r < children.len() && !node_text(children[r]).starts_with('(') {
                    indent += 1;
                }
                if last_terminal == Some(DO) {
                    vals.push(R::Token(self.emmit_line_break(false, indent)));
                }
            }
            vals.extend(self.visit_node(*child));
            has_last = true;
            last_terminal = match ChildKind::of(*child) {
                ChildKind::Terminal(ty) => Some(ty),
                _ => None,
            };
        }
        CodeBlock::new(vals, self.indent_level, None, None, BlockType::Expr)
    }

    fn visit_when_statement(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        let children: Vec<Node<'_>> = node.children().collect();
        let mut vals = Vec::new();
        let mut has_last = false;
        let mut last_terminal: Option<i32> = None;
        for (i, child) in children.iter().enumerate() {
            if has_last && last_terminal.is_some() {
                let mut indent = self.indent_level;
                let mut r = i;
                while r < children.len()
                    && matches!(ChildKind::of(children[r]), ChildKind::Terminal(NL))
                {
                    r += 1;
                }
                if r < children.len() && !node_text(children[r]).starts_with('(') {
                    indent += 1;
                }
                if last_terminal == Some(DO) {
                    vals.push(R::Token(self.emmit_line_break(false, indent)));
                }
            }
            vals.extend(self.visit_node(*child));
            has_last = true;
            last_terminal = match ChildKind::of(*child) {
                ChildKind::Terminal(ty) => Some(ty),
                _ => None,
            };
        }
        CodeBlock::new(vals, self.indent_level, None, None, BlockType::Expr)
    }

    fn visit_case_statement(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        let case_clause = node.child_rule(RULE_CASE_CLAUSE).expect("case clause");
        let mut vals = self.visit_rule(case_clause);
        self.indent_level += 1;
        let items: Vec<RuleNodeView<'_>> = node.child_rules(RULE_CASE_ITEM).collect();
        let content = self.collect_with_line_break(&items, false);
        let lp = self.visit_child_token_rule(node, RULE_LP);
        let rp = self.visit_child_token_rule(node, RULE_RP);
        let start = vec![lp, self.emmit_line_break(false, self.indent_level)];
        let end = vec![
            self.emmit_line_break(false, self.indent_level.saturating_sub(1).max(0)),
            rp,
        ];
        let clause = CodeBlock::new(
            content,
            self.indent_level,
            Some(start),
            Some(end),
            BlockType::Sequence,
        );
        self.indent_level -= 1;
        vals.push(R::Token(self.emmit_line_break(false, self.indent_level)));
        vals.push(R::Block(clause));
        vals.push(R::Token(self.emmit_line_break(true, self.indent_level)));
        CodeBlock::new(vals, self.indent_level, None, None, BlockType::Expr)
    }

    fn visit_case_item(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        let mut vals = Vec::new();
        let factor = node.child_rule(RULE_FACTOR).expect("case factor");
        vals.extend(self.visit_rule(factor));
        if node_text(factor.node()).ends_with(|c: char| c.is_ascii_digit()) {
            vals.push(R::Token(self.emmit_white_spac()));
        }
        let colon = node.child_token(COLON).expect("case colon");
        vals.push(R::Token(self.visit_terminal(colon)));
        let expr = node.child_rule(RULE_EXPR).expect("case expr");
        if node_text(expr.node()).starts_with(|c: char| matches!(c, '-' | '+' | '0'..='9')) {
            vals.push(R::Token(self.emmit_white_spac()));
        }
        vals.extend(self.visit_rule(expr));
        CodeBlock::new(vals, self.indent_level, None, None, BlockType::Expr)
    }

    fn visit_if_statement(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        let mut vals = Vec::new();
        let if_token = node.child_token(IF).expect("if keyword");
        vals.push(R::Token(self.visit_terminal(if_token)));
        if let Some(condition) = node.child_rule(RULE_SIMPLE_EXPRESSION) {
            vals.extend(self.visit_rule(condition));
        }
        let expr_nodes: Vec<RuleNodeView<'_>> = node.child_rules(RULE_EXPR).collect();
        if let Some(then_token) = node.child_token(THEN) {
            vals.push(R::Token(self.visit_terminal(then_token)));
            if let Some(then_body) = expr_nodes.first() {
                let indent = if node_text(then_body.node()).starts_with('(') {
                    self.indent_level
                } else {
                    self.indent_level + 1
                };
                vals.push(R::Token(self.emmit_line_break(false, indent)));
                vals.extend(self.visit_rule(*then_body));
            }
            if let Some(else_token) = node.child_token(ELSE) {
                vals.push(R::Token(self.emmit_line_break(false, self.indent_level)));
                vals.push(R::Token(self.visit_terminal(else_token)));
                if let Some(else_body) = expr_nodes.get(1) {
                    let indent = if node_text(else_body.node()).starts_with('(') {
                        self.indent_level
                    } else {
                        self.indent_level + 1
                    };
                    vals.push(R::Token(self.emmit_line_break(false, indent)));
                    vals.extend(self.visit_rule(*else_body));
                }
            }
        } else if let Some(do_token) = node.child_token(DO) {
            vals.push(R::Token(self.visit_terminal(do_token)));
            if let Some(do_body) = expr_nodes.first() {
                let indent = if node_text(do_body.node()).starts_with('(') {
                    self.indent_level
                } else {
                    self.indent_level + 1
                };
                vals.push(R::Token(self.emmit_line_break(false, indent)));
                vals.extend(self.visit_rule(*do_body));
            }
        }
        CodeBlock::new(vals, self.indent_level, None, None, BlockType::Expr)
    }

    fn visit_do_loop(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        let mut vals = Vec::new();
        let do_token = node.child_token(DO).expect("do keyword");
        vals.push(R::Token(self.visit_terminal(do_token)));
        let exprs: Vec<RuleNodeView<'_>> = node.child_rules(RULE_EXPR).collect();
        if let Some(body) = exprs.first() {
            let indent = if node_text(body.node()).starts_with('(') {
                self.indent_level
            } else {
                self.indent_level + 1
            };
            vals.push(R::Token(self.emmit_line_break(false, indent)));
            vals.extend(self.visit_rule(*body));
        }
        let while_token = node.child_token(WHILE).expect("while keyword");
        vals.push(R::Token(self.visit_terminal(while_token)));
        if let Some(condition) = exprs.get(1) {
            let indent = if node_text(condition.node()).starts_with('(') {
                self.indent_level
            } else {
                self.indent_level + 1
            };
            vals.push(R::Token(self.emmit_line_break(false, indent)));
            vals.extend(self.visit_rule(*condition));
        }
        CodeBlock::new(vals, self.indent_level, None, None, BlockType::Expr)
    }

    fn visit_while_loop(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        let mut vals = Vec::new();
        let while_token = node.child_token(WHILE).expect("while keyword");
        vals.push(R::Token(self.visit_terminal(while_token)));
        let exprs: Vec<RuleNodeView<'_>> = node.child_rules(RULE_EXPR).collect();
        if let Some(condition) = exprs.first() {
            vals.extend(self.visit_rule(*condition));
        }
        let do_token = node.child_token(DO).expect("do keyword");
        vals.push(R::Token(self.visit_terminal(do_token)));
        if let Some(body) = exprs.get(1) {
            let indent = if node_text(body.node()).starts_with('(') {
                self.indent_level
            } else {
                self.indent_level + 1
            };
            vals.push(R::Token(self.emmit_line_break(false, indent)));
            vals.extend(self.visit_rule(*body));
        }
        CodeBlock::new(vals, self.indent_level, None, None, BlockType::Expr)
    }

    fn visit_for_loop(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        let mut vals = Vec::new();
        let for_token = node.child_token(FOR).expect("for keyword");
        vals.push(R::Token(self.visit_terminal(for_token)));
        if let Some(for_body) = node.child_rule(RULE_FOR_BODY) {
            vals.extend(self.visit_rule(for_body));
        }
        let for_operator = node
            .child_token(IN)
            .or_else(|| node.child_token(EQ))
            .expect("for operator");
        let op_symbol = for_operator.symbol();
        let op_type = token_code_type(op_symbol.token_type()).unwrap_or(CodeType::Keyword);
        vals.push(R::Token(CodeToken::new(
            op_symbol.text().unwrap_or(""),
            op_type,
        )));
        if let Some(sequence) = node.child_rule(RULE_FOR_SEQUENCE) {
            vals.extend(self.visit_rule(sequence));
        }
        let for_action = node
            .child_token(DO)
            .or_else(|| node.child_token(COLLECT))
            .expect("for action");
        let action_symbol = for_action.symbol();
        let action_type = token_code_type(action_symbol.token_type()).unwrap_or(CodeType::Keyword);
        vals.push(R::Token(CodeToken::new(
            action_symbol.text().unwrap_or(""),
            action_type,
        )));
        if let Some(body) = node.child_rule(RULE_EXPR) {
            let indent = if node_text(body.node()).starts_with('(') {
                self.indent_level
            } else {
                self.indent_level + 1
            };
            vals.push(R::Token(self.emmit_line_break(false, indent)));
            vals.extend(self.visit_rule(body));
        }
        CodeBlock::new(vals, self.indent_level, None, None, BlockType::Expr)
    }

    fn visit_for_loop_part(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        let children: Vec<Node<'_>> = node.children().collect();
        let mut entries: Vec<Vec<R>> = Vec::new();
        let mut has_last = false;
        let mut last_terminal: Option<i32> = None;
        for (i, child) in children.iter().enumerate() {
            if has_last && last_terminal.is_some() {
                let mut indent = self.indent_level;
                let mut r = i;
                while r < children.len()
                    && matches!(ChildKind::of(children[r]), ChildKind::Terminal(NL))
                {
                    r += 1;
                }
                if r < children.len() && !node_text(children[r]).starts_with('(') {
                    indent += 1;
                }
                if matches!(last_terminal, Some(WHILE) | Some(WHERE)) {
                    let insert = vec![R::Token(self.emmit_line_break(false, self.indent_level))];
                    if !entries.is_empty() {
                        entries.insert(entries.len() - 1, insert);
                    } else {
                        entries.push(insert);
                    }
                    entries.push(vec![R::Token(self.emmit_line_break(false, indent))]);
                }
            }
            entries.push(self.visit_node(*child));
            has_last = true;
            last_terminal = match ChildKind::of(*child) {
                ChildKind::Terminal(ty) => Some(ty),
                _ => None,
            };
        }
        let vals: Vec<R> = entries.into_iter().flatten().collect();
        CodeBlock::new(vals, self.indent_level, None, None, BlockType::Expr)
    }

    fn visit_try(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        let mut vals = Vec::new();
        let try_token = node.child_token(TRY).expect("try keyword");
        vals.push(R::Token(self.visit_terminal(try_token)));
        let exprs: Vec<RuleNodeView<'_>> = node.child_rules(RULE_EXPR).collect();
        if let Some(body) = exprs.first() {
            let indent = if node_text(body.node()).starts_with('(') {
                self.indent_level
            } else {
                self.indent_level + 1
            };
            vals.push(R::Token(self.emmit_line_break(false, indent)));
            vals.extend(self.visit_rule(*body));
        }
        vals.push(R::Token(self.emmit_line_break(false, self.indent_level)));
        let catch_token = node.child_token(CATCH).expect("catch keyword");
        vals.push(R::Token(self.visit_terminal(catch_token)));
        if let Some(body) = exprs.get(1) {
            let indent = if node_text(body.node()).starts_with('(') {
                self.indent_level
            } else {
                self.indent_level + 1
            };
            vals.push(R::Token(self.emmit_line_break(false, indent)));
            vals.extend(self.visit_rule(*body));
        }
        CodeBlock::new(vals, self.indent_level, None, None, BlockType::Expr)
    }

    fn visit_expr_seq(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        self.indent_level += 1;
        let exprs: Vec<RuleNodeView<'_>> = node.child_rules(RULE_EXPR).collect();
        let res = self.collect_with_line_break(&exprs, false);
        let mut start = vec![self.visit_child_token_rule(node, RULE_LP)];
        let mut end = vec![self.visit_child_token_rule(node, RULE_RP)];
        let single_case_expr = exprs.len() == 1 && self.should_force_case_tail_separator(exprs[0]);
        let last_expr_is_case = exprs
            .last()
            .is_some_and(|expr| self.should_force_case_tail_separator(*expr));
        let last_expr_is_attributes = exprs
            .last()
            .is_some_and(|expr| expr.child_rule(RULE_ATTRIBUTES_DEFINITION).is_some());
        if res.iter().any(|item| item.has_line_breaks()) || res.len() > 1 {
            start.push(self.emmit_line_break(false, self.indent_level));
            end.insert(
                0,
                if last_expr_is_case || last_expr_is_attributes {
                    self.emmit_line_break(true, self.indent_level.saturating_sub(1).max(0))
                } else {
                    self.emmit_line_break(false, self.indent_level.saturating_sub(1).max(0))
                },
            );
        } else if single_case_expr || last_expr_is_attributes {
            end.insert(
                0,
                self.emmit_line_break(true, self.indent_level.saturating_sub(1).max(0)),
            );
        }
        let block = CodeBlock::new(
            res,
            self.indent_level,
            Some(start),
            Some(end),
            BlockType::Sequence,
        );
        self.indent_level -= 1;
        block
    }

    fn should_force_case_tail_separator(&self, expr: RuleNodeView<'_>) -> bool {
        if expr.child_rule(RULE_CASE_STATEMENT).is_some() {
            return true;
        }
        let text = expr.text();
        let lower_prefix: String = text.chars().take(4).collect::<String>().to_ascii_lowercase();
        if lower_prefix == "case" {
            return true;
        }
        self.expr_contains_case_statement(expr)
    }

    fn expr_contains_case_statement(&self, expr: RuleNodeView<'_>) -> bool {
        let mut stack: Vec<Node<'_>> = vec![expr.node()];
        while let Some(node) = stack.pop() {
            if let Some(rule) = node.as_rule() {
                if rule.rule_index() == RULE_CASE_STATEMENT {
                    return true;
                }
            }
            for child in node.children() {
                stack.push(child);
            }
        }
        false
    }

    fn visit_array(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        self.indent_level += 1;
        let list = node.child_rule(RULE_ARRAY_LIST);
        let vals = match list {
            Some(list) => self.visit_rule(list),
            None => Vec::new(),
        };
        let sharp = self.visit_child_token(node, SHARP);
        let lp = self.visit_child_token_rule(node, RULE_LP);
        let rp = self.visit_child_token_rule(node, RULE_RP);
        let start = vec![
            sharp,
            lp,
            self.emmit_line_break(false, self.indent_level),
        ];
        let end = vec![
            self.emmit_line_break(false, self.indent_level.saturating_sub(1).max(0)),
            rp,
        ];
        let block = CodeBlock::new(vals, self.indent_level, Some(start), Some(end), BlockType::List);
        self.indent_level -= 1;
        block
    }

    fn visit_bit_array(&mut self, node: RuleNodeView<'_>) -> CodeBlock {
        self.indent_level += 1;
        let list = node.child_rule(RULE_BIT_LIST);
        let vals = match list {
            Some(list) => self.visit_rule(list),
            None => Vec::new(),
        };
        let sharp = self.visit_child_token(node, SHARP);
        let lc = self.visit_child_token_rule(node, RULE_LC);
        let rc = self.visit_child_token_rule(node, RULE_RC);
        let start = vec![
            sharp,
            lc,
            self.emmit_line_break(false, self.indent_level),
        ];
        let end = vec![
            self.emmit_line_break(false, self.indent_level),
            rc,
        ];
        let block = CodeBlock::new(vals, self.indent_level, Some(start), Some(end), BlockType::List);
        self.indent_level -= 1;
        block
    }

    fn visit_paren_pair(&mut self, node: RuleNodeView<'_>) -> CodeToken {
        let mut text = String::new();
        if let Some(lp) = node.child_token(LPAREN) {
            text.push_str(lp.text());
        }
        if let Some(rp) = node.child_token(RPAREN) {
            text.push_str(rp.text());
        }
        CodeToken::new(text, CodeType::Empty)
    }

    fn visit_lp(&mut self, _node: RuleNodeView<'_>) -> CodeToken {
        CodeToken::new("(", CodeType::LParen)
    }
    fn visit_rp(&mut self, _node: RuleNodeView<'_>) -> CodeToken {
        CodeToken::new(")", CodeType::RParen)
    }
    fn visit_lc(&mut self, _node: RuleNodeView<'_>) -> CodeToken {
        CodeToken::new("{", CodeType::LBrace)
    }
    fn visit_rc(&mut self, _node: RuleNodeView<'_>) -> CodeToken {
        CodeToken::new("}", CodeType::RBrace)
    }
    fn visit_lb(&mut self, _node: RuleNodeView<'_>) -> CodeToken {
        CodeToken::new("[", CodeType::LBrack)
    }
    fn visit_rb(&mut self, _node: RuleNodeView<'_>) -> CodeToken {
        CodeToken::new("]", CodeType::RBrack)
    }
    fn visit_comma(&mut self, _node: RuleNodeView<'_>) -> CodeToken {
        CodeToken::new(",", CodeType::Comma)
    }
    fn visit_lbk(&mut self, _node: RuleNodeView<'_>) -> CodeToken {
        self.default_result(None)
    }

    fn visit_identifier(&mut self, node: RuleNodeView<'_>) -> CodeToken {
        CodeToken::new(node.text(), CodeType::Id)
    }

    fn visit_reference(&mut self, node: RuleNodeView<'_>) -> CodeToken {
        let mut token = CodeToken::new(node.text(), CodeType::Id);
        if node.child_token(AMP).is_some() || node.child_token(GLOB).is_some() {
            token.has_prefix = true;
        }
        token
    }
}

fn result_ends_with_break_like_vec(values: &[R]) -> bool {
    match values.last() {
        None => false,
        Some(R::Block(block)) => block.ends_with_break_like(),
        Some(R::Token(token)) => is_break_like(token.ty),
    }
}
