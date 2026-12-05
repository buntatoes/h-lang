const std = @import("std");
const token = @import("token.zig");
const ast = @import("ast.zig");

pub const Token = token.Token;
pub const TokenKind = token.TokenKind;
pub const Span = token.Span;

pub const ParseError = error{
    UnexpectedToken,
    OutOfMemory,
};

const DeclAttrs = struct {
    is_nogc: bool = false,
    repr_c: bool = false,
};

pub const Parser = struct {
    allocator: std.mem.Allocator,
    tokens: []const Token,
    idx: usize = 0,
    diag_msg: ?[]const u8 = null,
    diag_span: ?Span = null,

    pub fn init(allocator: std.mem.Allocator, tokens: []const Token) Parser {
        return .{ .allocator = allocator, .tokens = tokens };
    }

    fn current(self: *const Parser) Token {
        if (self.idx >= self.tokens.len) return self.tokens[self.tokens.len - 1];
        return self.tokens[self.idx];
    }

    fn peek(self: *const Parser, off: usize) Token {
        const pos = self.idx + off;
        if (pos >= self.tokens.len) return self.tokens[self.tokens.len - 1];
        return self.tokens[pos];
    }

    fn advance(self: *Parser) Token {
        const t = self.current();
        if (t.kind != .eof) self.idx += 1;
        return t;
    }

    fn skipSeparators(self: *Parser) void {
        while (self.current().kind == .newline or self.current().kind == .semicolon) {
            _ = self.advance();
        }
    }

    fn expectStmtEnd(self: *Parser) ParseError!void {
        const k = self.current().kind;
        if (k == .newline or k == .semicolon or k == .eof or k == .kw_end or k == .kw_else or k == .kw_elsif) {
            self.skipSeparators();
            return;
        }
        return self.fail("expected newline or ';' after statement");
    }

    fn fail(self: *Parser, msg: []const u8) ParseError {
        if (self.diag_msg == null) {
            self.diag_msg = msg;
            self.diag_span = self.current().span;
        }
        return error.UnexpectedToken;
    }

    fn expect(self: *Parser, kind: TokenKind, msg: []const u8) ParseError!Token {
        if (self.current().kind != kind) return self.fail(msg);
        return self.advance();
    }

    pub fn parseProgram(self: *Parser) ParseError!ast.Program {
        var decls: std.ArrayList(ast.Decl) = .empty;
        errdefer decls.deinit(self.allocator);

        self.skipSeparators();
        while (self.current().kind != .eof) {
            try decls.append(self.allocator, try self.parseDecl());
            self.skipSeparators();
        }
        return .{ .decls = try decls.toOwnedSlice(self.allocator) };
    }

    fn parseAttrs(self: *Parser) ParseError!DeclAttrs {
        var attrs: DeclAttrs = .{};
        while (self.current().kind == .attr_open) {
            _ = self.advance();
            const attr_name = try self.expect(.ident, "expected lowercase attribute name inside @[...]");
            if (std.mem.eql(u8, attr_name.lexeme, "nogc")) {
                attrs.is_nogc = true;
            } else if (std.mem.eql(u8, attr_name.lexeme, "repr")) {
                _ = try self.expect(.lparen, "expected '(' after @[repr");
                const abi = try self.expect(.type_ident, "expected 'C' inside @[repr(C)]");
                if (!std.mem.eql(u8, abi.lexeme, "C")) return self.fail("only @[repr(C)] is supported");
                _ = try self.expect(.rparen, "expected ')' after @[repr(C)");
                attrs.repr_c = true;
            } else {
                return self.fail("unknown attribute");
            }
            _ = try self.expect(.rbracket, "expected ']' after attribute");
            self.skipSeparators();
        }
        return attrs;
    }

    fn parseDecl(self: *Parser) ParseError!ast.Decl {
        const attrs = try self.parseAttrs();

        return switch (self.current().kind) {
            .kw_extern => {
                if (attrs.is_nogc or attrs.repr_c) return self.fail("attributes do not apply to extern declarations");
                return .{ .extern_fn = try self.parseExternFn() };
            },
            .kw_def => {
                if (attrs.repr_c) return self.fail("@[repr(C)] applies to struct declarations");
                return .{ .fn_decl = try self.parseFnDecl(attrs.is_nogc, false) };
            },
            .kw_struct => {
                if (attrs.is_nogc) return self.fail("@[nogc] applies to functions and methods, not struct");
                return .{ .aggregate_decl = try self.parseAggregateDecl(.struct_kind, attrs.repr_c) };
            },
            .kw_class => {
                if (attrs.is_nogc or attrs.repr_c) return self.fail("@[repr(C)]/@[nogc] does not apply to class declarations");
                return .{ .aggregate_decl = try self.parseAggregateDecl(.class_kind, false) };
            },
            else => self.fail("expected top-level declaration ('def', 'struct', 'class', or 'extern')"),
        };
    }

    fn parseAggregateDecl(self: *Parser, kind: ast.AggregateKind, repr_c: bool) ParseError!ast.AggregateDecl {
        const kw = self.advance(); // struct or class
        const name = try self.expect(.type_ident, "type name must start with an uppercase letter");
        self.skipSeparators();

        var fields: std.ArrayList(ast.FieldDecl) = .empty;
        errdefer fields.deinit(self.allocator);
        var methods: std.ArrayList(ast.FnDecl) = .empty;
        errdefer methods.deinit(self.allocator);

        while (self.current().kind != .kw_end and self.current().kind != .eof) {
            const m_attrs = try self.parseAttrs();
            if (m_attrs.repr_c) return self.fail("@[repr(C)] is not valid inside struct/class body");

            if (self.current().kind == .kw_mut) {
                if (kind == .class_kind) return self.fail("class methods mutate by reference without 'mut def'");
                _ = self.advance();
                try methods.append(self.allocator, try self.parseFnDecl(m_attrs.is_nogc, true));
            } else if (self.current().kind == .kw_def) {
                try methods.append(self.allocator, try self.parseFnDecl(m_attrs.is_nogc, false));
            } else if (self.current().kind == .ident) {
                if (m_attrs.is_nogc) return self.fail("@[nogc] applies to methods, not fields");
                const fname = self.advance();
                _ = try self.expect(.colon, "expected ':' after field name");
                const fty = try self.parseTypeExpr();
                try self.expectStmtEnd();
                try fields.append(self.allocator, .{
                    .name = fname.lexeme,
                    .type_ann = fty,
                    .span = fname.span,
                });
            } else {
                return self.fail("expected field or method inside struct/class");
            }
            self.skipSeparators();
        }
        _ = try self.expect(.kw_end, "expected 'end' to close struct/class");

        return .{
            .kind = kind,
            .name = name.lexeme,
            .repr_c = repr_c,
            .fields = try fields.toOwnedSlice(self.allocator),
            .methods = try methods.toOwnedSlice(self.allocator),
            .span = kw.span,
        };
    }

    fn parseExternFn(self: *Parser) ParseError!ast.ExternFnDecl {
        const kw = try self.expect(.kw_extern, "expected 'extern'");
        const abi = try self.expect(.string_lit, "expected ABI string such as \"C\"");
        _ = try self.expect(.kw_def, "expected 'def' after extern ABI");
        const name = try self.expect(.ident, "function name must start with a lowercase letter");
        _ = try self.expect(.lparen, "expected '('");

        var params: std.ArrayList(ast.Param) = .empty;
        errdefer params.deinit(self.allocator);
        var is_variadic = false;

        if (self.current().kind != .rparen) {
            while (true) {
                if (self.current().kind == .ellipsis) {
                    _ = self.advance();
                    is_variadic = true;
                    break;
                }
                const p_name = try self.expect(.ident, "parameter name must start with a lowercase letter");
                _ = try self.expect(.colon, "expected ':' after parameter name");
                const p_ty = try self.parseTypeExpr();
                try params.append(self.allocator, .{ .name = p_name.lexeme, .type_ann = p_ty, .span = p_name.span });
                if (self.current().kind == .comma) {
                    _ = self.advance();
                    continue;
                }
                break;
            }
        }
        _ = try self.expect(.rparen, "expected ')'");

        var ret_type: ?*const ast.TypeExpr = null;
        if (self.current().kind == .arrow) {
            _ = self.advance();
            ret_type = try self.parseTypeExpr();
        }
        return .{
            .abi = abi.lexeme,
            .name = name.lexeme,
            .params = try params.toOwnedSlice(self.allocator),
            .ret_type = ret_type,
            .is_variadic = is_variadic,
            .span = kw.span,
        };
    }

    fn parseFnDecl(self: *Parser, is_nogc: bool, is_mut: bool) ParseError!ast.FnDecl {
        const kw = try self.expect(.kw_def, "expected 'def'");
        const name = try self.expect(.ident, "function name must start with a lowercase letter");

        var params: std.ArrayList(ast.Param) = .empty;
        errdefer params.deinit(self.allocator);
        if (self.current().kind == .lparen) {
            _ = self.advance();
            if (self.current().kind != .rparen) {
                while (true) {
                    var is_ivar = false;
                    var p_name: Token = undefined;
                    if (self.current().kind == .ivar) {
                        is_ivar = true;
                        p_name = self.advance();
                    } else {
                        p_name = try self.expect(.ident, "parameter name must start with a lowercase letter");
                    }
                    var p_ty: ?*const ast.TypeExpr = null;
                    if (self.current().kind == .colon) {
                        _ = self.advance();
                        p_ty = try self.parseTypeExpr();
                    } else if (!is_ivar) {
                        return self.fail("expected ':' and type annotation on parameter");
                    }
                    try params.append(self.allocator, .{
                        .name = p_name.lexeme,
                        .is_ivar = is_ivar,
                        .type_ann = p_ty,
                        .span = p_name.span,
                    });
                    if (self.current().kind == .comma) {
                        _ = self.advance();
                        continue;
                    }
                    break;
                }
            }
            _ = try self.expect(.rparen, "expected ')'");
        }

        var ret_type: ?*const ast.TypeExpr = null;
        if (self.current().kind == .arrow) {
            _ = self.advance();
            ret_type = try self.parseTypeExpr();
        }
        self.skipSeparators();
        const body = try self.parseBlockUntil(&.{.kw_end});
        _ = try self.expect(.kw_end, "expected 'end' to close def");
        return .{
            .name = name.lexeme,
            .params = try params.toOwnedSlice(self.allocator),
            .ret_type = ret_type,
            .body = body,
            .is_nogc = is_nogc,
            .is_mut = is_mut,
            .span = kw.span,
        };
    }

    fn parseTypeExpr(self: *Parser) ParseError!*const ast.TypeExpr {
        if (self.current().kind == .lparen) {
            _ = self.advance();
            var inner = try self.parseTypeExpr();
            _ = try self.expect(.rparen, "expected ')' in parenthesized type");
            if (self.current().kind == .question) {
                const q = self.advance();
                inner = try self.box(ast.TypeExpr, .{ .optional = .{ .inner = inner, .span = q.span } });
            }
            return inner;
        }

        var fn_nogc = false;
        if (self.current().kind == .attr_open) {
            _ = self.advance();
            const attr = try self.expect(.ident, "expected 'nogc' inside @[...] on Fn type");
            if (!std.mem.eql(u8, attr.lexeme, "nogc")) return self.fail("only @[nogc] is valid on Fn types");
            _ = try self.expect(.rbracket, "expected ']'");
            fn_nogc = true;
        }

        const base = try self.expect(.type_ident, "type name must start with an uppercase letter");

        // Function pointer type: `Fn(T1, T2) -> R` or `@[nogc] Fn(T1) -> R`
        if (std.mem.eql(u8, base.lexeme, "Fn")) {
            _ = try self.expect(.lparen, "expected '(' after Fn");
            var params: std.ArrayList(*const ast.TypeExpr) = .empty;
            errdefer params.deinit(self.allocator);
            if (self.current().kind != .rparen) {
                while (true) {
                    try params.append(self.allocator, try self.parseTypeExpr());
                    if (self.current().kind == .comma) {
                        _ = self.advance();
                        continue;
                    }
                    break;
                }
            }
            _ = try self.expect(.rparen, "expected ')' after Fn parameter types");
            _ = try self.expect(.arrow, "expected '->' and return type on Fn(...) -> R");
            const ret = try self.parseTypeExpr();
            var node = try self.box(ast.TypeExpr, .{
                .fn_type = .{
                    .params = try params.toOwnedSlice(self.allocator),
                    .ret = ret,
                    .is_nogc = fn_nogc,
                    .span = base.span,
                },
            });
            if (self.current().kind == .question) {
                const q = self.advance();
                node = try self.box(ast.TypeExpr, .{ .optional = .{ .inner = node, .span = q.span } });
            }
            return node;
        }
        if (fn_nogc) return self.fail("@[nogc] in type position applies only to Fn(...) -> R");

        var node = try self.box(ast.TypeExpr, .{
            .named = .{ .name = base.lexeme, .span = base.span },
        });
        if (self.current().kind == .lbracket) {
            _ = self.advance();
            const arg = try self.parseTypeExpr();
            const rbr = try self.expect(.rbracket, "expected ']'");
            node = try self.box(ast.TypeExpr, .{
                .generic = .{ .name = base.lexeme, .arg = arg, .span = rbr.span },
            });
        }
        if (self.current().kind == .question) {
            const q = self.advance();
            node = try self.box(ast.TypeExpr, .{
                .optional = .{ .inner = node, .span = q.span },
            });
        }
        return node;
    }

    fn parseBlockUntil(self: *Parser, stops: []const TokenKind) ParseError![]const ast.Stmt {
        var stmts: std.ArrayList(ast.Stmt) = .empty;
        errdefer stmts.deinit(self.allocator);

        self.skipSeparators();
        while (!self.atAny(stops) and self.current().kind != .eof) {
            try stmts.append(self.allocator, try self.parseStmt());
            self.skipSeparators();
        }
        return stmts.toOwnedSlice(self.allocator);
    }

    fn atAny(self: *const Parser, kinds: []const TokenKind) bool {
        const cur = self.current().kind;
        for (kinds) |k| {
            if (cur == k) return true;
        }
        return false;
    }

    fn parseStmt(self: *Parser) ParseError!ast.Stmt {
        switch (self.current().kind) {
            .kw_if => return self.parseIfStmt(),
            .kw_unless => return self.parseUnlessStmt(),
            .kw_while => return self.parseWhileStmt(),
            .kw_with_arena => return self.parseWithArena(),
            .kw_defer => {
                const kw = self.advance();
                const ex = try self.parseExpr();
                try self.expectStmtEnd();
                return .{ .defer_stmt = .{ .expr = ex, .span = kw.span } };
            },
            .kw_const => {
                const kw = self.advance();
                const name = try self.expect(.ident, "constant name must start with a lowercase letter");
                var ty_ann: ?*const ast.TypeExpr = null;
                if (self.current().kind == .colon) {
                    _ = self.advance();
                    ty_ann = try self.parseTypeExpr();
                }
                _ = try self.expect(.eq, "expected '=' in const declaration");
                const val = try self.parseExpr();
                try self.expectStmtEnd();
                return .{ .var_assign = .{
                    .name = name.lexeme,
                    .is_const = true,
                    .type_ann = ty_ann,
                    .value = val,
                    .span = kw.span,
                } };
            },
            .kw_return => {
                const kw = self.advance();
                var val: ?*const ast.Expr = null;
                if (!self.atAny(&.{ .newline, .semicolon, .kw_end, .kw_else, .kw_elsif, .eof })) {
                    val = try self.parseExpr();
                }
                try self.expectStmtEnd();
                return .{ .return_stmt = .{ .value = val, .span = kw.span } };
            },
            else => {},
        }

        if (self.current().kind == .ivar and isAssignOp(self.peek(1).kind)) {
            const iv = self.advance();
            const op = self.advance();
            var val = try self.parseExpr();
            if (op.kind != .eq) {
                const lhs = try self.box(ast.Expr, .{ .ivar = .{ .name = iv.lexeme, .span = iv.span } });
                val = try self.box(ast.Expr, .{
                    .binary = .{ .op = compoundOp(op.kind), .lhs = lhs, .rhs = val, .span = op.span },
                });
            }
            try self.expectStmtEnd();
            return .{ .ivar_assign = .{ .field = iv.lexeme, .value = val, .span = iv.span } };
        }

        if (self.current().kind == .ident and self.peek(1).kind == .colon) {
            const name = self.advance();
            _ = self.advance();
            const ty = try self.parseTypeExpr();
            _ = try self.expect(.eq, "expected '=' after variable type annotation");
            const val = try self.parseExpr();
            try self.expectStmtEnd();
            return .{ .var_assign = .{
                .name = name.lexeme,
                .is_const = false,
                .type_ann = ty,
                .value = val,
                .span = name.span,
            } };
        }

        if (self.current().kind == .ident and isAssignOp(self.peek(1).kind)) {
            const name = self.advance();
            const op = self.advance();
            var val = try self.parseExpr();
            if (op.kind != .eq) {
                const lhs = try self.box(ast.Expr, .{ .ident = .{ .name = name.lexeme, .span = name.span } });
                val = try self.box(ast.Expr, .{
                    .binary = .{ .op = compoundOp(op.kind), .lhs = lhs, .rhs = val, .span = op.span },
                });
            }
            try self.expectStmtEnd();
            return .{ .var_assign = .{
                .name = name.lexeme,
                .is_const = false,
                .type_ann = null,
                .value = val,
                .span = name.span,
            } };
        }

        const expr = try self.parseExpr();

        if (isAssignOp(self.current().kind)) {
            const op = self.advance();
            var rhs = try self.parseExpr();
            if (op.kind != .eq) {
                rhs = try self.box(ast.Expr, .{
                    .binary = .{ .op = compoundOp(op.kind), .lhs = expr, .rhs = rhs, .span = op.span },
                });
            }
            try self.expectStmtEnd();
            switch (expr.*) {
                .chain_call => |cc| {
                    if (cc.safe_nav) return self.fail("cannot assign through '&.' safe navigation");
                    if (cc.has_parens or cc.type_arg != null or cc.args.len > 0) {
                        return self.fail("cannot assign to method call result");
                    }
                    return .{ .member_assign = .{
                        .target = cc.receiver,
                        .field = cc.name,
                        .value = rhs,
                        .span = cc.span,
                    } };
                },
                .deref => |d| {
                    return .{ .deref_assign = .{
                        .ptr_expr = d.operand,
                        .value = rhs,
                        .span = d.span,
                    } };
                },
                else => return self.fail("invalid assignment target"),
            }
        }

        try self.expectStmtEnd();
        return .{ .expr_stmt = .{ .expr = expr, .span = exprSpan(expr) } };
    }

    fn parseWithArena(self: *Parser) ParseError!ast.Stmt {
        const kw = try self.expect(.kw_with_arena, "expected 'with_arena'");
        _ = try self.expect(.lparen, "expected '(' after with_arena");
        const sz = try self.parseExpr();
        _ = try self.expect(.rparen, "expected ')' after arena size");
        _ = try self.expect(.kw_do, "expected 'do' after with_arena(...)");
        _ = try self.expect(.pipe, "expected '|binding|' after do");
        const binding = try self.expect(.ident, "arena binding must start with a lowercase letter");
        _ = try self.expect(.pipe, "expected closing '|'");
        self.skipSeparators();
        const body = try self.parseBlockUntil(&.{.kw_end});
        _ = try self.expect(.kw_end, "expected 'end' to close with_arena");
        return .{ .with_arena = .{
            .size_expr = sz,
            .binding = binding.lexeme,
            .body = body,
            .span = kw.span,
        } };
    }

    fn parseIfStmt(self: *Parser) ParseError!ast.Stmt {
        const kw = try self.expect(.kw_if, "expected 'if'");
        const cond = try self.parseExpr();
        self.skipSeparators();
        const then_body = try self.parseBlockUntil(&.{ .kw_elsif, .kw_else, .kw_end });

        var elsifs: std.ArrayList(ast.ElseIfBranch) = .empty;
        errdefer elsifs.deinit(self.allocator);
        while (self.current().kind == .kw_elsif) {
            const ekw = self.advance();
            const econd = try self.parseExpr();
            self.skipSeparators();
            const ebody = try self.parseBlockUntil(&.{ .kw_elsif, .kw_else, .kw_end });
            try elsifs.append(self.allocator, .{ .cond = econd, .body = ebody, .span = ekw.span });
        }

        var else_body: ?[]const ast.Stmt = null;
        if (self.current().kind == .kw_else) {
            _ = self.advance();
            self.skipSeparators();
            else_body = try self.parseBlockUntil(&.{.kw_end});
        }
        _ = try self.expect(.kw_end, "expected 'end' to close if");
        return .{ .if_stmt = .{
            .cond = cond,
            .then_body = then_body,
            .elsifs = try elsifs.toOwnedSlice(self.allocator),
            .else_body = else_body,
            .span = kw.span,
        } };
    }

    fn parseUnlessStmt(self: *Parser) ParseError!ast.Stmt {
        const kw = try self.expect(.kw_unless, "expected 'unless'");
        const cond = try self.parseExpr();
        self.skipSeparators();
        const then_body = try self.parseBlockUntil(&.{ .kw_else, .kw_end });
        var else_body: ?[]const ast.Stmt = null;
        if (self.current().kind == .kw_else) {
            _ = self.advance();
            self.skipSeparators();
            else_body = try self.parseBlockUntil(&.{.kw_end});
        }
        _ = try self.expect(.kw_end, "expected 'end' to close unless");
        return .{ .unless_stmt = .{
            .cond = cond,
            .then_body = then_body,
            .else_body = else_body,
            .span = kw.span,
        } };
    }

    fn parseWhileStmt(self: *Parser) ParseError!ast.Stmt {
        const kw = try self.expect(.kw_while, "expected 'while'");
        const cond = try self.parseExpr();
        self.skipSeparators();
        const body = try self.parseBlockUntil(&.{.kw_end});
        _ = try self.expect(.kw_end, "expected 'end' to close while");
        return .{ .while_stmt = .{ .cond = cond, .body = body, .span = kw.span } };
    }

    fn parseExpr(self: *Parser) ParseError!*const ast.Expr {
        return self.parseCoalesce();
    }

    fn parseCoalesce(self: *Parser) ParseError!*const ast.Expr {
        const lhs = try self.parseOr();
        if (self.current().kind == .qq) {
            const tok = self.advance();
            const rhs = try self.parseCoalesce();
            return self.box(ast.Expr, .{
                .binary = .{ .op = .coalesce, .lhs = lhs, .rhs = rhs, .span = tok.span },
            });
        }
        return lhs;
    }

    fn parseOr(self: *Parser) ParseError!*const ast.Expr {
        var lhs = try self.parseAnd();
        while (self.current().kind == .kw_or or self.current().kind == .or_or) {
            const tok = self.advance();
            const rhs = try self.parseAnd();
            lhs = try self.box(ast.Expr, .{
                .binary = .{ .op = .@"or", .lhs = lhs, .rhs = rhs, .span = tok.span },
            });
        }
        return lhs;
    }

    fn parseAnd(self: *Parser) ParseError!*const ast.Expr {
        var lhs = try self.parseEq();
        while (self.current().kind == .kw_and or self.current().kind == .and_and) {
            const tok = self.advance();
            const rhs = try self.parseEq();
            lhs = try self.box(ast.Expr, .{
                .binary = .{ .op = .@"and", .lhs = lhs, .rhs = rhs, .span = tok.span },
            });
        }
        return lhs;
    }

    fn parseEq(self: *Parser) ParseError!*const ast.Expr {
        var lhs = try self.parseCmp();
        while (self.current().kind == .eq_eq or self.current().kind == .bang_eq) {
            const tok = self.advance();
            const rhs = try self.parseCmp();
            const op: ast.BinaryOp = if (tok.kind == .eq_eq) .eq else .neq;
            lhs = try self.box(ast.Expr, .{
                .binary = .{ .op = op, .lhs = lhs, .rhs = rhs, .span = tok.span },
            });
        }
        return lhs;
    }

    fn parseCmp(self: *Parser) ParseError!*const ast.Expr {
        var lhs = try self.parseAdd();
        while (true) {
            const op: ast.BinaryOp = switch (self.current().kind) {
                .lt => .lt,
                .lt_eq => .lte,
                .gt => .gt,
                .gt_eq => .gte,
                else => break,
            };
            const tok = self.advance();
            const rhs = try self.parseAdd();
            lhs = try self.box(ast.Expr, .{
                .binary = .{ .op = op, .lhs = lhs, .rhs = rhs, .span = tok.span },
            });
        }
        return lhs;
    }

    fn parseAdd(self: *Parser) ParseError!*const ast.Expr {
        var lhs = try self.parseMul();
        while (self.current().kind == .plus or self.current().kind == .minus) {
            const tok = self.advance();
            const op: ast.BinaryOp = if (tok.kind == .plus) .add else .sub;
            const rhs = try self.parseMul();
            lhs = try self.box(ast.Expr, .{
                .binary = .{ .op = op, .lhs = lhs, .rhs = rhs, .span = tok.span },
            });
        }
        return lhs;
    }

    fn parseMul(self: *Parser) ParseError!*const ast.Expr {
        var lhs = try self.parseUnary();
        while (self.current().kind == .star or self.current().kind == .slash or self.current().kind == .percent) {
            const tok = self.advance();
            const op: ast.BinaryOp = switch (tok.kind) {
                .star => .mul,
                .slash => .div,
                .percent => .mod,
                else => unreachable,
            };
            const rhs = try self.parseUnary();
            lhs = try self.box(ast.Expr, .{
                .binary = .{ .op = op, .lhs = lhs, .rhs = rhs, .span = tok.span },
            });
        }
        return lhs;
    }

    fn parseUnary(self: *Parser) ParseError!*const ast.Expr {
        if (self.current().kind == .minus) {
            const tok = self.advance();
            return self.box(ast.Expr, .{
                .unary = .{ .op = .neg, .operand = try self.parseUnary(), .span = tok.span },
            });
        }
        if (self.current().kind == .bang or self.current().kind == .kw_not) {
            const tok = self.advance();
            return self.box(ast.Expr, .{
                .unary = .{ .op = .not, .operand = try self.parseUnary(), .span = tok.span },
            });
        }
        if (self.current().kind == .amp) {
            const tok = self.advance();
            const fn_tok = try self.expect(.ident, "expected lowercase function name after '&'");
            return self.box(ast.Expr, .{
                .fn_ref = .{ .name = fn_tok.lexeme, .span = tok.span },
            });
        }
        return self.parsePostfix();
    }

    fn parsePostfix(self: *Parser) ParseError!*const ast.Expr {
        var expr = try self.parsePrimary();
        while (true) {
            if (self.current().kind == .deref_star) {
                const tok = self.advance();
                expr = try self.box(ast.Expr, .{ .deref = .{ .operand = expr, .span = tok.span } });
            } else if (self.current().kind == .dot or self.current().kind == .safe_dot) {
                const dot_tok = self.advance();
                const is_safe = (dot_tok.kind == .safe_dot);
                const member = try self.expect(.ident, "expected lowercase field, method, or function name after '.'");
                var type_arg: ?*const ast.TypeExpr = null;
                if (self.current().kind == .lbracket and self.peek(1).kind == .type_ident) {
                    _ = self.advance();
                    type_arg = try self.parseTypeExpr();
                    _ = try self.expect(.rbracket, "expected ']' after generic type argument");
                    if (self.current().kind != .lparen) {
                        return self.fail("generic method call with '[Type]' requires '(...)'");
                    }
                }
                var has_parens = false;
                var args: []const *const ast.Expr = &.{};
                if (self.current().kind == .lparen) {
                    has_parens = true;
                    args = try self.parseArgList();
                }
                expr = try self.box(ast.Expr, .{
                    .chain_call = .{
                        .receiver = expr,
                        .name = member.lexeme,
                        .type_arg = type_arg,
                        .has_parens = has_parens,
                        .safe_nav = is_safe,
                        .args = args,
                        .span = member.span,
                    },
                });
            } else {
                break;
            }
        }
        return expr;
    }

    fn parsePrimary(self: *Parser) ParseError!*const ast.Expr {
        const tok = self.current();
        switch (tok.kind) {
            .int_lit => {
                _ = self.advance();
                return self.box(ast.Expr, .{ .int_lit = .{ .raw = tok.lexeme, .span = tok.span } });
            },
            .float_lit => {
                _ = self.advance();
                return self.box(ast.Expr, .{ .float_lit = .{ .raw = tok.lexeme, .span = tok.span } });
            },
            .kw_true => {
                _ = self.advance();
                return self.box(ast.Expr, .{ .bool_lit = .{ .value = true, .span = tok.span } });
            },
            .kw_false => {
                _ = self.advance();
                return self.box(ast.Expr, .{ .bool_lit = .{ .value = false, .span = tok.span } });
            },
            .kw_nil => {
                _ = self.advance();
                return self.box(ast.Expr, .{ .nil_lit = .{ .span = tok.span } });
            },
            .string_lit => {
                _ = self.advance();
                return self.box(ast.Expr, .{ .string_lit = .{ .text = tok.lexeme, .span = tok.span } });
            },
            .str_part => return self.parseInterpolatedString(),
            .ivar => {
                _ = self.advance();
                return self.box(ast.Expr, .{ .ivar = .{ .name = tok.lexeme, .span = tok.span } });
            },
            .ident => {
                _ = self.advance();
                if (self.current().kind == .lparen) {
                    const args = try self.parseArgList();
                    return self.box(ast.Expr, .{
                        .call = .{ .callee = tok.lexeme, .args = args, .span = tok.span },
                    });
                }
                return self.box(ast.Expr, .{ .ident = .{ .name = tok.lexeme, .span = tok.span } });
            },
            .type_ident => {
                _ = self.advance();
                if (self.current().kind != .dot) {
                    return self.fail("uppercase type identifier cannot be used as a variable (expected '.new' or static method)");
                }
                _ = self.advance();
                const method = try self.expect(.ident, "expected lowercase static method name after 'Type.'");
                var type_arg: ?*const ast.TypeExpr = null;
                if (self.current().kind == .lbracket) {
                    _ = self.advance();
                    type_arg = try self.parseTypeExpr();
                    _ = try self.expect(.rbracket, "expected ']' after type argument");
                }
                const args = try self.parseArgList();
                return self.box(ast.Expr, .{
                    .type_call = .{
                        .type_name = tok.lexeme,
                        .method = method.lexeme,
                        .type_arg = type_arg,
                        .args = args,
                        .span = tok.span,
                    },
                });
            },
            .lparen => {
                _ = self.advance();
                const inner = try self.parseExpr();
                _ = try self.expect(.rparen, "expected ')'");
                return inner;
            },
            else => return self.fail("unexpected token in expression"),
        }
    }

    fn parseInterpolatedString(self: *Parser) ParseError!*const ast.Expr {
        const first = self.advance();
        var parts: std.ArrayList(ast.StringPart) = .empty;
        errdefer parts.deinit(self.allocator);

        if (first.lexeme.len > 0) try parts.append(self.allocator, .{ .literal = first.lexeme });
        try parts.append(self.allocator, .{ .expr = try self.parseExpr() });
        _ = try self.expect(.interp_end, "expected '}' in string interpolation");

        while (true) {
            const nt = self.current();
            if (nt.kind == .str_part) {
                _ = self.advance();
                if (nt.lexeme.len > 0) try parts.append(self.allocator, .{ .literal = nt.lexeme });
                try parts.append(self.allocator, .{ .expr = try self.parseExpr() });
                _ = try self.expect(.interp_end, "expected '}' in string interpolation");
            } else if (nt.kind == .str_end) {
                _ = self.advance();
                if (nt.lexeme.len > 0) try parts.append(self.allocator, .{ .literal = nt.lexeme });
                break;
            } else {
                return self.fail("expected interpolated string continuation");
            }
        }
        return self.box(ast.Expr, .{
            .string_interp = .{ .parts = try parts.toOwnedSlice(self.allocator), .span = first.span },
        });
    }

    fn parseArgList(self: *Parser) ParseError![]const *const ast.Expr {
        _ = try self.expect(.lparen, "expected '('");
        var args: std.ArrayList(*const ast.Expr) = .empty;
        errdefer args.deinit(self.allocator);
        if (self.current().kind != .rparen) {
            while (true) {
                try args.append(self.allocator, try self.parseExpr());
                if (self.current().kind == .comma) {
                    _ = self.advance();
                    continue;
                }
                break;
            }
        }
        _ = try self.expect(.rparen, "expected ')'");
        return args.toOwnedSlice(self.allocator);
    }

    fn isAssignOp(k: TokenKind) bool {
        return switch (k) {
            .eq, .plus_eq, .minus_eq, .star_eq, .slash_eq => true,
            else => false,
        };
    }

    fn compoundOp(k: TokenKind) ast.BinaryOp {
        return switch (k) {
            .plus_eq => .add,
            .minus_eq => .sub,
            .star_eq => .mul,
            .slash_eq => .div,
            else => unreachable,
        };
    }

    fn box(self: *Parser, comptime T: type, val: T) ParseError!*T {
        const p = try self.allocator.create(T);
        p.* = val;
        return p;
    }

    fn exprSpan(expr: *const ast.Expr) Span {
        return switch (expr.*) {
            inline else => |v| v.span,
        };
    }
};
