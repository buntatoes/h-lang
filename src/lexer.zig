const std = @import("std");
const token = @import("token.zig");

pub const Token = token.Token;
pub const TokenKind = token.TokenKind;
pub const Span = token.Span;

pub const LexError = error{
    UnexpectedChar,
    UnterminatedString,
    InvalidEscape,
    InvalidFieldSigil,
    OutOfMemory,
};

const InterpDepth = struct {
    braces: u32,
};

pub const Lexer = struct {
    allocator: std.mem.Allocator,
    src: []const u8,
    pos: usize = 0,
    line: u32 = 1,
    col: u32 = 1,
    interp_stack: std.ArrayList(InterpDepth) = .empty,
    resume_string: bool = false,
    diag_msg: ?[]const u8 = null,
    diag_line: u32 = 1,
    diag_col: u32 = 1,

    pub fn init(allocator: std.mem.Allocator, src: []const u8) Lexer {
        return .{ .allocator = allocator, .src = src };
    }

    pub fn deinit(self: *Lexer) void {
        self.interp_stack.deinit(self.allocator);
    }

    pub fn tokenizeAll(self: *Lexer) LexError![]Token {
        var out: std.ArrayList(Token) = .empty;
        errdefer out.deinit(self.allocator);

        while (true) {
            const tok = try self.nextToken();
            try out.append(self.allocator, tok);
            if (tok.kind == .eof) break;
        }
        return out.toOwnedSlice(self.allocator);
    }

    fn peek(self: *const Lexer, off: usize) ?u8 {
        const idx = self.pos + off;
        if (idx >= self.src.len) return null;
        return self.src[idx];
    }

    fn advance(self: *Lexer) ?u8 {
        if (self.pos >= self.src.len) return null;
        const ch = self.src[self.pos];
        self.pos += 1;
        if (ch == '\n') {
            self.line += 1;
            self.col = 1;
        } else {
            self.col += 1;
        }
        return ch;
    }

    fn fail(self: *Lexer, line: u32, col: u32, msg: []const u8, err: LexError) LexError {
        if (self.diag_msg == null) {
            self.diag_msg = msg;
            self.diag_line = line;
            self.diag_col = col;
        }
        return err;
    }

    fn spanFrom(self: *const Lexer, start: usize, line: u32, col: u32) Span {
        return .{ .start = start, .end = self.pos, .line = line, .col = col };
    }

    fn skipHorizontalAndComments(self: *Lexer) LexError!void {
        while (self.pos < self.src.len) {
            const ch = self.src[self.pos];
            if (ch == ' ' or ch == '\t' or ch == '\r') {
                _ = self.advance();
            } else if (ch == '#') {
                while (self.pos < self.src.len and self.src[self.pos] != '\n') {
                    _ = self.advance();
                }
            } else if (ch == '\\') {
                // Rule B: trailing '\' before newline (with optional spaces/CR) continues the line.
                var look: usize = 1;
                while (self.peek(look) == ' ' or self.peek(look) == '\t' or self.peek(look) == '\r') : (look += 1) {}
                if (self.peek(look) == '\n') {
                    var k: usize = 0;
                    while (k <= look) : (k += 1) _ = self.advance();
                } else {
                    return self.fail(self.line, self.col, "trailing '\\' must be followed by a newline", error.UnexpectedChar);
                }
            } else {
                break;
            }
        }
    }

    /// Returns true if the next non-blank, non-comment token on a following line starts with `.` (not `...`) or `&.`.
    fn nextLineContinuesChain(self: *const Lexer) bool {
        var scan = self.pos;
        while (scan < self.src.len) {
            const c = self.src[scan];
            if (c == ' ' or c == '\t' or c == '\r' or c == '\n') {
                scan += 1;
            } else if (c == '#') {
                while (scan < self.src.len and self.src[scan] != '\n') scan += 1;
            } else {
                break;
            }
        }
        if (scan >= self.src.len) return false;
        if (self.src[scan] == '.') {
            if (scan + 1 < self.src.len and (self.src[scan + 1] == '.' or self.src[scan + 1] == '*')) {
                return self.src[scan + 1] == '*';
            }
            return true;
        }
        if (self.src[scan] == '&' and scan + 1 < self.src.len and self.src[scan + 1] == '.') {
            return true;
        }
        return false;
    }

    pub fn nextToken(self: *Lexer) LexError!Token {
        if (self.resume_string) {
            self.resume_string = false;
            return self.lexStringChunk(self.pos, self.line, self.col);
        }

        while (true) {
            try self.skipHorizontalAndComments();
            if (self.pos >= self.src.len) {
                if (self.interp_stack.items.len > 0) {
                    return self.fail(self.line, self.col, "unterminated string interpolation", error.UnterminatedString);
                }
                return .{ .kind = .eof, .lexeme = "", .span = self.spanFrom(self.pos, self.line, self.col) };
            }

            if (self.src[self.pos] == '\n') {
                const start = self.pos;
                const ln = self.line;
                const cl = self.col;
                _ = self.advance();
                // Collapse consecutive blank lines and suppress newline if next line starts with `.` or `&.`.
                if (self.nextLineContinuesChain()) {
                    while (self.pos < self.src.len and (self.src[self.pos] == '\n' or self.src[self.pos] == ' ' or self.src[self.pos] == '\t' or self.src[self.pos] == '\r')) {
                        _ = self.advance();
                    }
                    continue;
                }
                return .{ .kind = .newline, .lexeme = "\n", .span = self.spanFrom(start, ln, cl) };
            }
            break;
        }

        const start = self.pos;
        const line = self.line;
        const col = self.col;
        const ch = self.advance().?;

        if (ch == '"') {
            return self.lexString(start, line, col);
        }

        if (ch == '\'') {
            return self.lexChar(start, line, col);
        }

        if (ch == '@') {
            if (self.peek(0) == '[') {
                _ = self.advance();
                return .{ .kind = .attr_open, .lexeme = "@[", .span = self.spanFrom(start, line, col) };
            }
            if (self.peek(0)) |nc| {
                if (std.ascii.isLower(nc) or nc == '_') {
                    while (self.peek(0)) |c| {
                        if (!isIdentCont(c)) break;
                        _ = self.advance();
                    }
                    return .{
                        .kind = .ivar,
                        .lexeme = self.src[start + 1 .. self.pos],
                        .span = self.spanFrom(start, line, col),
                    };
                }
            }
            return self.fail(line, col, "expected '@[...]' attribute or lowercase '@field'", error.InvalidFieldSigil);
        }

        if (std.ascii.isUpper(ch)) {
            while (self.peek(0)) |c| {
                if (!isIdentCont(c)) break;
                _ = self.advance();
            }
            return .{
                .kind = .type_ident,
                .lexeme = self.src[start..self.pos],
                .span = self.spanFrom(start, line, col),
            };
        }

        if (std.ascii.isLower(ch) or ch == '_') {
            while (self.peek(0)) |c| {
                if (!isIdentCont(c)) break;
                _ = self.advance();
            }
            const word = self.src[start..self.pos];
            const kind = token.keywordLookup(word) orelse .ident;
            return .{ .kind = kind, .lexeme = word, .span = self.spanFrom(start, line, col) };
        }

        if (std.ascii.isDigit(ch)) {
            return self.lexNumber(start, line, col, ch);
        }

        if (ch == '}') {
            if (self.interp_stack.items.len > 0) {
                const top = &self.interp_stack.items[self.interp_stack.items.len - 1];
                if (top.braces == 0) {
                    _ = self.interp_stack.pop();
                    self.resume_string = true;
                    return .{ .kind = .interp_end, .lexeme = "}", .span = self.spanFrom(start, line, col) };
                }
                top.braces -= 1;
            }
            return self.fail(line, col, "unexpected '}'", error.UnexpectedChar);
        }
        if (ch == '{') {
            if (self.interp_stack.items.len > 0) {
                self.interp_stack.items[self.interp_stack.items.len - 1].braces += 1;
            }
            return self.fail(line, col, "unexpected '{'", error.UnexpectedChar);
        }

        const kind: TokenKind = switch (ch) {
            '(' => .lparen,
            ')' => .rparen,
            '[' => .lbracket,
            ']' => .rbracket,
            ',' => .comma,
            ':' => .colon,
            ';' => .semicolon,
            '%' => .percent,
            '^' => .caret,
            '~' => .tilde,
            '.' => blk: {
                if (self.peek(0) == '*') {
                    _ = self.advance();
                    break :blk .deref_star;
                }
                if (self.peek(0) == '.' and self.peek(1) == '.') {
                    _ = self.advance();
                    _ = self.advance();
                    break :blk .ellipsis;
                }
                break :blk .dot;
            },
            '&' => blk: {
                if (self.peek(0) == '.') {
                    _ = self.advance();
                    break :blk .safe_dot;
                }
                if (self.peek(0) == '&') {
                    _ = self.advance();
                    break :blk .and_and;
                }
                break :blk .amp;
            },
            '|' => blk: {
                if (self.peek(0) == '|') {
                    _ = self.advance();
                    break :blk .or_or;
                }
                break :blk .pipe;
            },
            '?' => blk: {
                if (self.peek(0) == '?') {
                    _ = self.advance();
                    break :blk .qq;
                }
                break :blk .question;
            },
            '!' => blk: {
                if (self.peek(0) == '=') {
                    _ = self.advance();
                    break :blk .bang_eq;
                }
                break :blk .bang;
            },
            '=' => blk: {
                if (self.peek(0) == '=') {
                    _ = self.advance();
                    break :blk .eq_eq;
                }
                break :blk .eq;
            },
            '<' => blk: {
                if (self.peek(0) == '<') {
                    _ = self.advance();
                    break :blk .shl;
                }
                if (self.peek(0) == '=') {
                    _ = self.advance();
                    break :blk .lt_eq;
                }
                break :blk .lt;
            },
            '>' => blk: {
                if (self.peek(0) == '>') {
                    _ = self.advance();
                    break :blk .shr;
                }
                if (self.peek(0) == '=') {
                    _ = self.advance();
                    break :blk .gt_eq;
                }
                break :blk .gt;
            },
            '+' => blk: {
                if (self.peek(0) == '=') {
                    _ = self.advance();
                    break :blk .plus_eq;
                }
                break :blk .plus;
            },
            '-' => blk: {
                if (self.peek(0) == '>') {
                    _ = self.advance();
                    break :blk .arrow;
                }
                if (self.peek(0) == '=') {
                    _ = self.advance();
                    break :blk .minus_eq;
                }
                break :blk .minus;
            },
            '*' => blk: {
                if (self.peek(0) == '=') {
                    _ = self.advance();
                    break :blk .star_eq;
                }
                break :blk .star;
            },
            '/' => blk: {
                if (self.peek(0) == '=') {
                    _ = self.advance();
                    break :blk .slash_eq;
                }
                break :blk .slash;
            },
            else => return self.fail(line, col, "unexpected character", error.UnexpectedChar),
        };

        return .{ .kind = kind, .lexeme = self.src[start..self.pos], .span = self.spanFrom(start, line, col) };
    }

    fn lexNumber(self: *Lexer, start: usize, line: u32, col: u32, first: u8) Token {
        var is_float = false;
        if (first == '0' and (self.peek(0) == 'x' or self.peek(0) == 'X')) {
            _ = self.advance();
            while (self.peek(0)) |c| {
                if (c == '_') {
                    if (self.peek(1) == null or !std.ascii.isHex(self.peek(1).?)) break;
                } else if (!std.ascii.isHex(c)) {
                    break;
                }
                _ = self.advance();
            }
        } else {
            while (self.peek(0)) |c| {
                if (c == '_') {
                    if (self.peek(1) == null or !std.ascii.isDigit(self.peek(1).?)) break;
                } else if (!std.ascii.isDigit(c)) {
                    break;
                }
                _ = self.advance();
            }
            if (self.peek(0) == '.' and self.peek(1) != null and std.ascii.isDigit(self.peek(1).?)) {
                is_float = true;
                _ = self.advance();
                while (self.peek(0)) |c| {
                    if (c == '_') {
                        if (self.peek(1) == null or !std.ascii.isDigit(self.peek(1).?)) break;
                    } else if (!std.ascii.isDigit(c)) {
                        break;
                    }
                    _ = self.advance();
                }
            }
        }
        return .{
            .kind = if (is_float) .float_lit else .int_lit,
            .lexeme = self.src[start..self.pos],
            .span = self.spanFrom(start, line, col),
        };
    }

    fn lexString(self: *Lexer, start: usize, line: u32, col: u32) LexError!Token {
        var scan = self.pos;
        var has_interp = false;
        while (scan < self.src.len) {
            const c = self.src[scan];
            if (c == '\\') {
                scan += 2;
                continue;
            }
            if (c == '"') break;
            if (c == '#' and scan + 1 < self.src.len and self.src[scan + 1] == '{') {
                has_interp = true;
                break;
            }
            scan += 1;
        }
        if (!has_interp) {
            var buf: std.ArrayList(u8) = .empty;
            errdefer buf.deinit(self.allocator);
            while (self.pos < self.src.len) {
                const c = self.advance().?;
                if (c == '"') {
                    return .{
                        .kind = .string_lit,
                        .lexeme = try buf.toOwnedSlice(self.allocator),
                        .span = self.spanFrom(start, line, col),
                    };
                }
                if (c == '\\') {
                    try buf.append(self.allocator, try self.readEscape(line, col));
                } else {
                    try buf.append(self.allocator, c);
                }
            }
            return self.fail(line, col, "unterminated string literal", error.UnterminatedString);
        }
        return self.lexStringChunk(start, line, col);
    }

    fn lexStringChunk(self: *Lexer, start: usize, line: u32, col: u32) LexError!Token {
        var buf: std.ArrayList(u8) = .empty;
        errdefer buf.deinit(self.allocator);
        while (self.pos < self.src.len) {
            const c = self.advance().?;
            if (c == '"') {
                return .{
                    .kind = .str_end,
                    .lexeme = try buf.toOwnedSlice(self.allocator),
                    .span = self.spanFrom(start, line, col),
                };
            }
            if (c == '#' and self.peek(0) == '{') {
                _ = self.advance();
                try self.interp_stack.append(self.allocator, .{ .braces = 0 });
                return .{
                    .kind = .str_part,
                    .lexeme = try buf.toOwnedSlice(self.allocator),
                    .span = self.spanFrom(start, line, col),
                };
            }
            if (c == '\\') {
                try buf.append(self.allocator, try self.readEscape(line, col));
            } else {
                try buf.append(self.allocator, c);
            }
        }
        return self.fail(line, col, "unterminated interpolated string", error.UnterminatedString);
    }

    fn lexChar(self: *Lexer, start: usize, line: u32, col: u32) LexError!Token {
        const c = self.advance() orelse return self.fail(line, col, "unterminated char literal", error.UnterminatedString);
        if (c == '\'' or c == '\n') return self.fail(line, col, "empty or invalid char literal", error.InvalidEscape);
        const byte: u8 = if (c == '\\') try self.readEscape(line, col) else c;
        if (self.advance() != '\'') {
            return self.fail(line, col, "expected closing '\'' in char literal", error.UnterminatedString);
        }
        const buf = try self.allocator.alloc(u8, 1);
        buf[0] = byte;
        return .{ .kind = .char_lit, .lexeme = buf, .span = self.spanFrom(start, line, col) };
    }

    fn readEscape(self: *Lexer, line: u32, col: u32) LexError!u8 {
        const esc = self.advance() orelse return self.fail(line, col, "unterminated escape", error.UnterminatedString);
        return switch (esc) {
            'n' => '\n',
            't' => '\t',
            'r' => '\r',
            '\\' => '\\',
            '"' => '"',
            '\'' => '\'',
            '0' => 0,
            '#' => '#',
            else => self.fail(line, col, "invalid string escape", error.InvalidEscape),
        };
    }

    fn isIdentCont(c: u8) bool {
        return std.ascii.isAlphanumeric(c) or c == '_';
    }
};
