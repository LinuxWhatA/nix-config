use antlr4_runtime::parser::{ParserSemCtx, SemanticHooks};
use antlr4_runtime::token::{Token, TokenSource, DEFAULT_CHANNEL};

use crate::mxs_parser::{COLON, RPAREN};

// antlr-rust-codegen 按语法中谓词出现顺序给 HookId 编号，和生成器 semantics.json 中的
// pred_index 对应：0/12/13/14 = noWSBeNext，1/11 = colonBeNext，10 = closedParens。
// 重新生成 parser 后如果坐标变化，运行时的 UnknownSemanticPolicy::Error 会兜底报错。
const NO_WS_BE_NEXT: &[usize] = &[0, 12, 13, 14];
const COLON_BE_NEXT: &[usize] = &[1, 11];
const CLOSED_PARENS: usize = 10;

pub struct MxsHooks;

impl SemanticHooks for MxsHooks {
    fn sempred<S: TokenSource>(
        &mut self,
        ctx: &mut ParserSemCtx<'_, S>,
        _rule_index: usize,
        pred_index: usize,
    ) -> Option<bool> {
        let index = ctx.input_index();
        let current = ctx.token_at(index);
        let next = ctx.token_at(index + 1);
        Some(if NO_WS_BE_NEXT.contains(&pred_index) {
            current.is_none() || next.map_or(true, |token| token.channel() == DEFAULT_CHANNEL)
        } else if COLON_BE_NEXT.contains(&pred_index) {
            if current.is_none() {
                false
            } else {
                next.map_or(true, |token| token.token_type() == COLON)
            }
        } else if pred_index == CLOSED_PARENS {
            if current.is_none() {
                false
            } else {
                next.map_or(true, |token| token.token_type() == RPAREN)
            }
        } else {
            return None;
        })
    }
}
