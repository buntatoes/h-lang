const std = @import("std");

pub const Span = struct {
    start: usize,
    end: usize,
    line: u32,
    col: u32,
};

pub const TokenKind = enum {
    eof,
    newline,

    // Identifiers & literals
    ident, // [a-z_][A-Za-z0-9_]*
    type_ident, // [A-Z][A-Za-z0-9_]*
    ivar, // @[a-z][A-Za-z0-9_]*
    int_lit,
    char_lit, // 'a', '\n' -> U8
    float_lit,
    string_lit, // non-interpolated "..."
    str_part, // "...#{"
    str_end, // "...\"" closing interpolated string
    interp_end, // "}" closing #{...}

    // Keywords
    kw_def,
    kw_mut,
    kw_end,
    kw_struct,
    kw_class,
    kw_const,
    kw_if,
    kw_elsif,
    kw_else,
    kw_unless,
    kw_while,
    kw_return,
    kw_extern,
    kw_and,
    kw_or,
    kw_not,
    kw_true,
    kw_false,
    kw_nil,
    kw_do,
    kw_with_arena,
    kw_defer,
    kw_fn,
    kw_yield,
    kw_import,
    kw_enum,
    kw_match,
    kw_when,
    kw_break,
    kw_next,

    // Attributes, delimiters & operators
    attr_open, // @[
    lparen,
    rparen,
    lbracket,
    rbracket,
    comma,
    colon,
    semicolon,
    dot,
    safe_dot, // &.
    deref_star, // .*
    arrow, // ->
    ellipsis, // ...
    pipe, // |
    amp, // &
    caret, // ^
    tilde, // ~
    shl, // <<
    shr, // >>
    question, // ?
    qq, // ??
    or_or, // ||
    and_and, // &&
    bang, // !
    eq, // =
    plus_eq, // +=
    minus_eq, // -=
    star_eq, // *=
    slash_eq, // /=
    eq_eq, // ==
    bang_eq, // !=
    lt, // <
    lt_eq, // <=
    gt, // >
    gt_eq, // >=
    plus,
    minus,
    star,
    slash,
    percent,
};

pub const Token = struct {
    kind: TokenKind,
    lexeme: []const u8,
    span: Span,
};

pub fn keywordLookup(word: []const u8) ?TokenKind {
    const map = std.StaticStringMap(TokenKind).initComptime(.{
        .{ "def", .kw_def },
        .{ "mut", .kw_mut },
        .{ "end", .kw_end },
        .{ "struct", .kw_struct },
        .{ "class", .kw_class },
        .{ "const", .kw_const },
        .{ "if", .kw_if },
        .{ "elsif", .kw_elsif },
        .{ "else", .kw_else },
        .{ "unless", .kw_unless },
        .{ "while", .kw_while },
        .{ "return", .kw_return },
        .{ "extern", .kw_extern },
        .{ "and", .kw_and },
        .{ "or", .kw_or },
        .{ "not", .kw_not },
        .{ "true", .kw_true },
        .{ "false", .kw_false },
        .{ "nil", .kw_nil },
        .{ "do", .kw_do },
        .{ "with_arena", .kw_with_arena },
        .{ "defer", .kw_defer },
        .{ "fn", .kw_fn },
        .{ "yield", .kw_yield },
        .{ "import", .kw_import },
        .{ "enum", .kw_enum },
        .{ "match", .kw_match },
        .{ "when", .kw_when },
        .{ "break", .kw_break },
        .{ "next", .kw_next },
    });
    return map.get(word);
}
