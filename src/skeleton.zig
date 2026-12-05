const std = @import("std");
const llvm = @import("llvm_c.zig");

/// Minimal Stage 0 walking skeleton:
/// Parses a tiny subset of H-lang (`@[nogc]`, `extern "C" def`, `def ... end`,
/// uppercase types `I32`/`I64`/`U8`/`Void`/`Ptr[U8]`, lowercase variables/calls,
/// `.rodata` string literals, and integer arithmetic), lowers to LLVM 23 IR,
/// verifies the module, emits a native `.o`, and links an executable.

pub const SkeletonType = enum {
    void_ty,
    i32_ty,
    i64_ty,
    u8_ty,
    ptr_u8,
};

const TokenKind = enum {
    eof,
    newline,
    ident, // lowercase [a-z_][A-Za-z0-9_]*
    type_ident, // uppercase [A-Z][A-Za-z0-9_]*
    int_lit,
    string_lit,
    attr_open, // @[
    kw_def,
    kw_end,
    kw_extern,
    kw_return,
    lparen,
    rparen,
    lbracket,
    rbracket,
    comma,
    colon,
    arrow, // ->
    ellipsis, // ...
    eq,
    plus,
    minus,
    star,
    slash,
};

const Token = struct {
    kind: TokenKind,
    text: []const u8,
    line: u32,
};

const Expr = union(enum) {
    int_lit: i64,
    string_lit: []const u8,
    var_ref: []const u8,
    binary: struct {
        op: TokenKind,
        lhs: *const Expr,
        rhs: *const Expr,
    },
    call: struct {
        callee: []const u8,
        args: []const *const Expr,
    },
};

const Stmt = union(enum) {
    let_bind: struct { name: []const u8, value: *const Expr },
    return_stmt: ?*const Expr,
    expr_stmt: *const Expr,
};

const Param = struct {
    name: []const u8,
    ty: SkeletonType,
};

const ExternDecl = struct {
    name: []const u8,
    params: []const SkeletonType,
    is_variadic: bool,
    ret_ty: SkeletonType,
};

const FnDecl = struct {
    name: []const u8,
    is_nogc: bool,
    params: []const Param,
    ret_ty: SkeletonType,
    body: []const Stmt,
};

const Program = struct {
    externs: []const ExternDecl,
    functions: []const FnDecl,
};

pub const CompileError = struct {
    line: u32,
    message: []const u8,
};

pub const Result = union(enum) {
    ok_ir: []u8,
    ok_obj,
    err: CompileError,
};

fn tokenize(allocator: std.mem.Allocator, src: []const u8, err_out: *CompileError) ![]Token {
    var list: std.ArrayList(Token) = .empty;
    var i: usize = 0;
    var line: u32 = 1;

    while (i < src.len) {
        const c = src[i];
        if (c == ' ' or c == '\t' or c == '\r') {
            i += 1;
            continue;
        }
        if (c == '#') {
            while (i < src.len and src[i] != '\n') i += 1;
            continue;
        }
        if (c == '\\' and i + 1 < src.len and src[i + 1] == '\n') {
            i += 2;
            line += 1;
            continue;
        }
        if (c == '\n') {
            try list.append(allocator, .{ .kind = .newline, .text = "\n", .line = line });
            i += 1;
            line += 1;
            continue;
        }
        if (c == '@' and i + 1 < src.len and src[i + 1] == '[') {
            try list.append(allocator, .{ .kind = .attr_open, .text = "@[", .line = line });
            i += 2;
            continue;
        }
        if (c == '.' and i + 2 < src.len and src[i + 1] == '.' and src[i + 2] == '.') {
            try list.append(allocator, .{ .kind = .ellipsis, .text = "...", .line = line });
            i += 3;
            continue;
        }
        if (c == '-' and i + 1 < src.len and src[i + 1] == '>') {
            try list.append(allocator, .{ .kind = .arrow, .text = "->", .line = line });
            i += 2;
            continue;
        }
        if (c == '"') {
            i += 1;
            var buf: std.ArrayList(u8) = .empty;
            var closed = false;
            while (i < src.len) {
                const sc = src[i];
                i += 1;
                if (sc == '"') {
                    closed = true;
                    break;
                }
                if (sc == '\\') {
                    if (i >= src.len) break;
                    const esc = src[i];
                    i += 1;
                    try buf.append(allocator, switch (esc) {
                        'n' => '\n',
                        't' => '\t',
                        'r' => '\r',
                        '\\' => '\\',
                        '"' => '"',
                        '0' => 0,
                        else => {
                            err_out.* = .{ .line = line, .message = "invalid string escape" };
                            return error.SyntaxError;
                        },
                    });
                } else {
                    if (sc == '\n') line += 1;
                    try buf.append(allocator, sc);
                }
            }
            if (!closed) {
                err_out.* = .{ .line = line, .message = "unterminated string literal" };
                return error.SyntaxError;
            }
            try list.append(allocator, .{ .kind = .string_lit, .text = try buf.toOwnedSlice(allocator), .line = line });
            continue;
        }
        if (std.ascii.isDigit(c)) {
            const start = i;
            while (i < src.len and (std.ascii.isDigit(src[i]) or src[i] == '_')) i += 1;
            try list.append(allocator, .{ .kind = .int_lit, .text = src[start..i], .line = line });
            continue;
        }
        if (std.ascii.isAlphabetic(c) or c == '_') {
            const start = i;
            while (i < src.len and (std.ascii.isAlphanumeric(src[i]) or src[i] == '_')) i += 1;
            const word = src[start..i];
            if (std.ascii.isUpper(word[0])) {
                try list.append(allocator, .{ .kind = .type_ident, .text = word, .line = line });
            } else if (std.mem.eql(u8, word, "def")) {
                try list.append(allocator, .{ .kind = .kw_def, .text = word, .line = line });
            } else if (std.mem.eql(u8, word, "end")) {
                try list.append(allocator, .{ .kind = .kw_end, .text = word, .line = line });
            } else if (std.mem.eql(u8, word, "extern")) {
                try list.append(allocator, .{ .kind = .kw_extern, .text = word, .line = line });
            } else if (std.mem.eql(u8, word, "return")) {
                try list.append(allocator, .{ .kind = .kw_return, .text = word, .line = line });
            } else {
                try list.append(allocator, .{ .kind = .ident, .text = word, .line = line });
            }
            continue;
        }

        const single: ?TokenKind = switch (c) {
            '(' => .lparen,
            ')' => .rparen,
            '[' => .lbracket,
            ']' => .rbracket,
            ',' => .comma,
            ':' => .colon,
            '=' => .eq,
            '+' => .plus,
            '-' => .minus,
            '*' => .star,
            '/' => .slash,
            else => null,
        };
        if (single) |k| {
            try list.append(allocator, .{ .kind = k, .text = src[i .. i + 1], .line = line });
            i += 1;
            continue;
        }

        err_out.* = .{ .line = line, .message = "unexpected character" };
        return error.SyntaxError;
    }

    try list.append(allocator, .{ .kind = .eof, .text = "", .line = line });
    return list.toOwnedSlice(allocator);
}

const Parser = struct {
    allocator: std.mem.Allocator,
    tokens: []const Token,
    pos: usize = 0,
    err_out: *CompileError,

    fn cur(self: *const Parser) Token {
        return self.tokens[self.pos];
    }

    fn peek(self: *const Parser, off: usize) Token {
        const idx = self.pos + off;
        if (idx >= self.tokens.len) return self.tokens[self.tokens.len - 1];
        return self.tokens[idx];
    }

    fn advance(self: *Parser) Token {
        const t = self.cur();
        if (t.kind != .eof) self.pos += 1;
        return t;
    }

    fn skipNewlines(self: *Parser) void {
        while (self.cur().kind == .newline) _ = self.advance();
    }

    fn fail(self: *Parser, msg: []const u8) error{SyntaxError} {
        self.err_out.* = .{ .line = self.cur().line, .message = msg };
        return error.SyntaxError;
    }

    fn expect(self: *Parser, kind: TokenKind, msg: []const u8) !Token {
        if (self.cur().kind != kind) return self.fail(msg);
        return self.advance();
    }

    fn parseProgram(self: *Parser) !Program {
        var externs: std.ArrayList(ExternDecl) = .empty;
        var fns: std.ArrayList(FnDecl) = .empty;

        self.skipNewlines();
        while (self.cur().kind != .eof) {
            var is_nogc = false;
            while (self.cur().kind == .attr_open) {
                _ = self.advance();
                const attr = try self.expect(.ident, "expected lowercase attribute name inside @[...]");
                if (std.mem.eql(u8, attr.text, "nogc")) {
                    is_nogc = true;
                } else {
                    return self.fail("unsupported attribute in Stage 0 skeleton");
                }
                _ = try self.expect(.rbracket, "expected ']' after attribute");
                self.skipNewlines();
            }

            if (self.cur().kind == .kw_extern) {
                if (is_nogc) return self.fail("@[nogc] applies to H-lang functions, not extern declarations");
                try externs.append(self.allocator, try self.parseExtern());
            } else if (self.cur().kind == .kw_def) {
                try fns.append(self.allocator, try self.parseFn(is_nogc));
            } else {
                return self.fail("expected 'extern' or 'def' declaration");
            }
            self.skipNewlines();
        }
        return .{
            .externs = try externs.toOwnedSlice(self.allocator),
            .functions = try fns.toOwnedSlice(self.allocator),
        };
    }

    fn parseType(self: *Parser) !SkeletonType {
        const base = try self.expect(.type_ident, "type name must start with an uppercase letter");
        if (std.mem.eql(u8, base.text, "I32")) return .i32_ty;
        if (std.mem.eql(u8, base.text, "I64")) return .i64_ty;
        if (std.mem.eql(u8, base.text, "U8")) return .u8_ty;
        if (std.mem.eql(u8, base.text, "Void")) return .void_ty;
        if (std.mem.eql(u8, base.text, "Ptr")) {
            _ = try self.expect(.lbracket, "expected '[' after Ptr");
            const inner = try self.parseType();
            _ = try self.expect(.rbracket, "expected ']' after Ptr[T]");
            if (inner == .u8_ty) return .ptr_u8;
            return self.fail("walking skeleton currently supports Ptr[U8]");
        }
        return self.fail("unknown type in walking skeleton");
    }

    fn parseExtern(self: *Parser) !ExternDecl {
        _ = try self.expect(.kw_extern, "expected 'extern'");
        const abi = try self.expect(.string_lit, "expected ABI string \"C\"");
        if (!std.mem.eql(u8, abi.text, "C")) return self.fail("Stage 0 supports extern \"C\" only");
        _ = try self.expect(.kw_def, "expected 'def'");
        const name = try self.expect(.ident, "function name must start with a lowercase letter");
        _ = try self.expect(.lparen, "expected '('");

        var params: std.ArrayList(SkeletonType) = .empty;
        var is_variadic = false;
        if (self.cur().kind != .rparen) {
            while (true) {
                if (self.cur().kind == .ellipsis) {
                    _ = self.advance();
                    is_variadic = true;
                    break;
                }
                _ = try self.expect(.ident, "parameter name must start with a lowercase letter");
                _ = try self.expect(.colon, "expected ':'");
                try params.append(self.allocator, try self.parseType());
                if (self.cur().kind == .comma) {
                    _ = self.advance();
                    continue;
                }
                break;
            }
        }
        _ = try self.expect(.rparen, "expected ')'");
        var ret_ty: SkeletonType = .void_ty;
        if (self.cur().kind == .arrow) {
            _ = self.advance();
            ret_ty = try self.parseType();
        }
        return .{
            .name = name.text,
            .params = try params.toOwnedSlice(self.allocator),
            .is_variadic = is_variadic,
            .ret_ty = ret_ty,
        };
    }

    fn parseFn(self: *Parser, is_nogc: bool) !FnDecl {
        _ = try self.expect(.kw_def, "expected 'def'");
        const name = try self.expect(.ident, "function name must start with a lowercase letter");
        var params: std.ArrayList(Param) = .empty;
        if (self.cur().kind == .lparen) {
            _ = self.advance();
            if (self.cur().kind != .rparen) {
                while (true) {
                    const p_name = try self.expect(.ident, "parameter name must start with a lowercase letter");
                    _ = try self.expect(.colon, "expected ':'");
                    const p_ty = try self.parseType();
                    try params.append(self.allocator, .{ .name = p_name.text, .ty = p_ty });
                    if (self.cur().kind == .comma) {
                        _ = self.advance();
                        continue;
                    }
                    break;
                }
            }
            _ = try self.expect(.rparen, "expected ')'");
        }
        var ret_ty: SkeletonType = .void_ty;
        if (self.cur().kind == .arrow) {
            _ = self.advance();
            ret_ty = try self.parseType();
        }
        self.skipNewlines();

        var body: std.ArrayList(Stmt) = .empty;
        while (self.cur().kind != .kw_end and self.cur().kind != .eof) {
            if (self.cur().kind == .kw_return) {
                _ = self.advance();
                if (self.cur().kind == .newline or self.cur().kind == .kw_end) {
                    try body.append(self.allocator, .{ .return_stmt = null });
                } else {
                    try body.append(self.allocator, .{ .return_stmt = try self.parseExpr() });
                }
            } else if (self.cur().kind == .ident and self.peek(1).kind == .eq) {
                const vname = self.advance().text;
                _ = self.advance();
                try body.append(self.allocator, .{ .let_bind = .{ .name = vname, .value = try self.parseExpr() } });
            } else {
                try body.append(self.allocator, .{ .expr_stmt = try self.parseExpr() });
            }
            self.skipNewlines();
        }
        _ = try self.expect(.kw_end, "expected 'end' to close def");
        return .{
            .name = name.text,
            .is_nogc = is_nogc,
            .params = try params.toOwnedSlice(self.allocator),
            .ret_ty = ret_ty,
            .body = try body.toOwnedSlice(self.allocator),
        };
    }

    fn parseExpr(self: *Parser) error{ SyntaxError, OutOfMemory }!*const Expr {
        return self.parseAdd();
    }

    fn parseAdd(self: *Parser) error{ SyntaxError, OutOfMemory }!*const Expr {
        var lhs = try self.parseMul();
        while (self.cur().kind == .plus or self.cur().kind == .minus) {
            const op = self.advance().kind;
            const rhs = try self.parseMul();
            lhs = try self.box(.{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseMul(self: *Parser) error{ SyntaxError, OutOfMemory }!*const Expr {
        var lhs = try self.parsePrimary();
        while (self.cur().kind == .star or self.cur().kind == .slash) {
            const op = self.advance().kind;
            const rhs = try self.parsePrimary();
            lhs = try self.box(.{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parsePrimary(self: *Parser) error{ SyntaxError, OutOfMemory }!*const Expr {
        const t = self.cur();
        switch (t.kind) {
            .int_lit => {
                _ = self.advance();
                var buf: [64]u8 = undefined;
                var n: usize = 0;
                for (t.text) |ch| {
                    if (ch == '_') continue;
                    buf[n] = ch;
                    n += 1;
                }
                const val = std.fmt.parseInt(i64, buf[0..n], 10) catch return self.fail("invalid integer literal");
                return self.box(.{ .int_lit = val });
            },
            .string_lit => {
                _ = self.advance();
                return self.box(.{ .string_lit = t.text });
            },
            .ident => {
                _ = self.advance();
                if (self.cur().kind == .lparen) {
                    _ = self.advance();
                    var args: std.ArrayList(*const Expr) = .empty;
                    if (self.cur().kind != .rparen) {
                        while (true) {
                            try args.append(self.allocator, try self.parseExpr());
                            if (self.cur().kind == .comma) {
                                _ = self.advance();
                                continue;
                            }
                            break;
                        }
                    }
                    _ = try self.expect(.rparen, "expected ')'");
                    return self.box(.{ .call = .{ .callee = t.text, .args = try args.toOwnedSlice(self.allocator) } });
                }
                return self.box(.{ .var_ref = t.text });
            },
            .lparen => {
                _ = self.advance();
                const inner = try self.parseExpr();
                _ = try self.expect(.rparen, "expected ')'");
                return inner;
            },
            .type_ident => return self.fail("uppercase type identifier cannot be used as a variable or function"),
            else => return self.fail("unexpected token in expression"),
        }
    }

    fn box(self: *Parser, val: Expr) !*const Expr {
        const p = try self.allocator.create(Expr);
        p.* = val;
        return p;
    }
};

const FnRecord = struct {
    fn_ty: llvm.TypeRef,
    fn_val: llvm.ValueRef,
    ret_ty: SkeletonType,
    param_tys: []const SkeletonType,
    is_variadic: bool,
    is_nogc: bool,
    is_extern: bool,
};

const LocalSlot = struct {
    alloca: llvm.ValueRef,
    ty: SkeletonType,
};

const Codegen = struct {
    allocator: std.mem.Allocator,
    ctx: llvm.ContextRef,
    mod: llvm.ModuleRef,
    builder: llvm.BuilderRef,
    fns: std.StringHashMap(FnRecord),
    locals: std.StringHashMap(LocalSlot),
    current_nogc: bool = false,
    err_out: *CompileError,

    fn toLlvmType(self: *const Codegen, ty: SkeletonType) llvm.TypeRef {
        return switch (ty) {
            .void_ty => llvm.LLVMVoidTypeInContext(self.ctx),
            .i32_ty => llvm.LLVMInt32TypeInContext(self.ctx),
            .i64_ty => llvm.LLVMInt64TypeInContext(self.ctx),
            .u8_ty => llvm.LLVMInt8TypeInContext(self.ctx),
            .ptr_u8 => llvm.LLVMPointerTypeInContext(self.ctx, 0),
        };
    }

    fn emitProgram(self: *Codegen, prog: Program) !void {
        // Declare hl_init() from libhl_runtime.a
        const void_ty = llvm.LLVMVoidTypeInContext(self.ctx);
        const init_ty = llvm.LLVMFunctionType(void_ty, null, 0, 0);
        const init_fn = llvm.LLVMAddFunction(self.mod, "hl_init", init_ty);

        // Declare hl_puts(const char *) convenience builtin
        const ptr_ty = llvm.LLVMPointerTypeInContext(self.ctx, 0);
        const i32_ty = llvm.LLVMInt32TypeInContext(self.ctx);
        var puts_params = [_]llvm.TypeRef{ptr_ty};
        const puts_ty = llvm.LLVMFunctionType(i32_ty, &puts_params, 1, 0);
        const puts_fn = llvm.LLVMAddFunction(self.mod, "hl_puts", puts_ty);
        const puts_slice = try self.allocator.dupe(SkeletonType, &.{.ptr_u8});
        try self.fns.put("puts", .{
            .fn_ty = puts_ty,
            .fn_val = puts_fn,
            .ret_ty = .i32_ty,
            .param_tys = puts_slice,
            .is_variadic = false,
            .is_nogc = true,
            .is_extern = true,
        });

        for (prog.externs) |ext| {
            const cname = try self.allocator.dupeSentinel(u8, ext.name, 0);
            var ptypes = try self.allocator.alloc(llvm.TypeRef, ext.params.len);
            for (ext.params, 0..) |pt, idx| ptypes[idx] = self.toLlvmType(pt);
            const p_ptr: ?[*]llvm.TypeRef = if (ptypes.len > 0) ptypes.ptr else null;
            const fn_ty = llvm.LLVMFunctionType(self.toLlvmType(ext.ret_ty), p_ptr, @intCast(ptypes.len), @intFromBool(ext.is_variadic));
            const fn_val = llvm.LLVMAddFunction(self.mod, cname.ptr, fn_ty);
            try self.fns.put(ext.name, .{
                .fn_ty = fn_ty,
                .fn_val = fn_val,
                .ret_ty = ext.ret_ty,
                .param_tys = ext.params,
                .is_variadic = ext.is_variadic,
                .is_nogc = true,
                .is_extern = true,
            });
        }

        var has_main = false;
        var main_ret: SkeletonType = .void_ty;
        for (prog.functions) |f| {
            const is_main = std.mem.eql(u8, f.name, "main");
            if (is_main) {
                has_main = true;
                main_ret = f.ret_ty;
            }
            const sym = if (is_main) "__hl_user_main" else f.name;
            const cname = try self.allocator.dupeSentinel(u8, sym, 0);
            var ptypes = try self.allocator.alloc(llvm.TypeRef, f.params.len);
            var htypes = try self.allocator.alloc(SkeletonType, f.params.len);
            for (f.params, 0..) |p, idx| {
                ptypes[idx] = self.toLlvmType(p.ty);
                htypes[idx] = p.ty;
            }
            const p_ptr: ?[*]llvm.TypeRef = if (ptypes.len > 0) ptypes.ptr else null;
            const fn_ty = llvm.LLVMFunctionType(self.toLlvmType(f.ret_ty), p_ptr, @intCast(ptypes.len), 0);
            const fn_val = llvm.LLVMAddFunction(self.mod, cname.ptr, fn_ty);
            try self.fns.put(f.name, .{
                .fn_ty = fn_ty,
                .fn_val = fn_val,
                .ret_ty = f.ret_ty,
                .param_tys = htypes,
                .is_variadic = false,
                .is_nogc = f.is_nogc,
                .is_extern = false,
            });
        }

        for (prog.functions) |f| {
            try self.emitFnBody(f);
        }

        if (has_main) {
            var main_params = [_]llvm.TypeRef{ i32_ty, ptr_ty };
            const c_main_ty = llvm.LLVMFunctionType(i32_ty, &main_params, 2, 0);
            const c_main_fn = llvm.LLVMAddFunction(self.mod, "main", c_main_ty);
            const entry = llvm.LLVMAppendBasicBlockInContext(self.ctx, c_main_fn, "entry");
            llvm.LLVMPositionBuilderAtEnd(self.builder, entry);

            _ = llvm.LLVMBuildCall2(self.builder, init_ty, init_fn, null, 0, "");
            const umain = self.fns.get("main").?;
            const call_name: [*:0]const u8 = if (main_ret == .void_ty) "" else "rc";
            const rc = llvm.LLVMBuildCall2(self.builder, umain.fn_ty, umain.fn_val, null, 0, call_name);

            if (main_ret == .i32_ty) {
                _ = llvm.LLVMBuildRet(self.builder, rc);
            } else if (main_ret == .i64_ty) {
                _ = llvm.LLVMBuildRet(self.builder, llvm.LLVMBuildTrunc(self.builder, rc, i32_ty, "rc32"));
            } else {
                _ = llvm.LLVMBuildRet(self.builder, llvm.LLVMConstInt(i32_ty, 0, 0));
            }
        }
    }

    fn emitFnBody(self: *Codegen, f: FnDecl) !void {
        const rec = self.fns.get(f.name).?;
        const entry = llvm.LLVMAppendBasicBlockInContext(self.ctx, rec.fn_val, "entry");
        llvm.LLVMPositionBuilderAtEnd(self.builder, entry);
        self.locals.clearRetainingCapacity();
        self.current_nogc = f.is_nogc;

        for (f.params, 0..) |p, idx| {
            const cname = try self.allocator.dupeSentinel(u8, p.name, 0);
            const alloca = llvm.LLVMBuildAlloca(self.builder, self.toLlvmType(p.ty), cname.ptr);
            _ = llvm.LLVMBuildStore(self.builder, llvm.LLVMGetParam(rec.fn_val, @intCast(idx)), alloca);
            try self.locals.put(p.name, .{ .alloca = alloca, .ty = p.ty });
        }

        for (f.body, 0..) |stmt, idx| {
            const is_last = (idx + 1 == f.body.len);
            if (llvm.LLVMGetBasicBlockTerminator(llvm.LLVMGetInsertBlock(self.builder)) != null) break;

            switch (stmt) {
                .let_bind => |lb| {
                    const val = try self.emitExpr(lb.value, null);
                    if (self.locals.get(lb.name)) |existing| {
                        _ = llvm.LLVMBuildStore(self.builder, val.val, existing.alloca);
                    } else {
                        const cname = try self.allocator.dupeSentinel(u8, lb.name, 0);
                        const alloca = llvm.LLVMBuildAlloca(self.builder, self.toLlvmType(val.ty), cname.ptr);
                        _ = llvm.LLVMBuildStore(self.builder, val.val, alloca);
                        try self.locals.put(lb.name, .{ .alloca = alloca, .ty = val.ty });
                    }
                },
                .return_stmt => |rv| {
                    if (rv) |ex| {
                        const v = try self.emitExpr(ex, f.ret_ty);
                        _ = llvm.LLVMBuildRet(self.builder, v.val);
                    } else {
                        _ = llvm.LLVMBuildRetVoid(self.builder);
                    }
                },
                .expr_stmt => |ex| {
                    if (is_last and f.ret_ty != .void_ty) {
                        const v = try self.emitExpr(ex, f.ret_ty);
                        _ = llvm.LLVMBuildRet(self.builder, v.val);
                    } else {
                        _ = try self.emitExpr(ex, null);
                    }
                },
            }
        }

        if (llvm.LLVMGetBasicBlockTerminator(llvm.LLVMGetInsertBlock(self.builder)) == null) {
            if (f.ret_ty == .void_ty) {
                _ = llvm.LLVMBuildRetVoid(self.builder);
            } else {
                _ = llvm.LLVMBuildRet(self.builder, llvm.LLVMConstInt(self.toLlvmType(f.ret_ty), 0, 0));
            }
        }
    }

    const TypedVal = struct { val: llvm.ValueRef, ty: SkeletonType };

    fn emitExpr(self: *Codegen, expr: *const Expr, expected: ?SkeletonType) error{ CodegenError, OutOfMemory }!TypedVal {
        switch (expr.*) {
            .int_lit => |n| {
                const ty: SkeletonType = if (expected != null and (expected.? == .i32_ty or expected.? == .i64_ty))
                    expected.?
                else
                    .i64_ty;
                return .{ .val = llvm.LLVMConstInt(self.toLlvmType(ty), @bitCast(n), 1), .ty = ty };
            },
            .string_lit => |s| {
                // Non-interpolated string literal placed in .rodata as NUL-terminated Ptr[U8].
                const cs = try self.allocator.dupeSentinel(u8, s, 0);
                return .{ .val = llvm.LLVMBuildGlobalStringPtr(self.builder, cs.ptr, "str"), .ty = .ptr_u8 };
            },
            .var_ref => |name| {
                const slot = self.locals.get(name) orelse {
                    self.err_out.* = .{ .line = 0, .message = "undefined variable" };
                    return error.CodegenError;
                };
                const loaded = llvm.LLVMBuildLoad2(self.builder, self.toLlvmType(slot.ty), slot.alloca, "var");
                return .{ .val = loaded, .ty = slot.ty };
            },
            .binary => |b| {
                const lhs = try self.emitExpr(b.lhs, expected);
                const rhs = try self.emitExpr(b.rhs, lhs.ty);
                const v = switch (b.op) {
                    .plus => llvm.LLVMBuildAdd(self.builder, lhs.val, rhs.val, "add"),
                    .minus => llvm.LLVMBuildSub(self.builder, lhs.val, rhs.val, "sub"),
                    .star => llvm.LLVMBuildMul(self.builder, lhs.val, rhs.val, "mul"),
                    .slash => llvm.LLVMBuildSDiv(self.builder, lhs.val, rhs.val, "div"),
                    else => unreachable,
                };
                return .{ .val = v, .ty = lhs.ty };
            },
            .call => |c| {
                const rec = self.fns.get(c.callee) orelse {
                    self.err_out.* = .{ .line = 0, .message = "undefined function" };
                    return error.CodegenError;
                };
                if (self.current_nogc and !rec.is_nogc) {
                    self.err_out.* = .{ .line = 0, .message = "@[nogc] function cannot call non-@[nogc] function" };
                    return error.CodegenError;
                }
                if (!rec.is_variadic and c.args.len != rec.param_tys.len) {
                    self.err_out.* = .{ .line = 0, .message = "argument count mismatch" };
                    return error.CodegenError;
                }
                if (rec.is_variadic and c.args.len < rec.param_tys.len) {
                    self.err_out.* = .{ .line = 0, .message = "not enough arguments for variadic call" };
                    return error.CodegenError;
                }

                var args = try self.allocator.alloc(llvm.ValueRef, c.args.len);
                for (c.args, 0..) |a, idx| {
                    const exp: ?SkeletonType = if (idx < rec.param_tys.len) rec.param_tys[idx] else null;
                    const av = try self.emitExpr(a, exp);
                    if (exp) |et| {
                        if (av.ty != et) {
                            self.err_out.* = .{ .line = 0, .message = "argument type mismatch" };
                            return error.CodegenError;
                        }
                    }
                    args[idx] = av.val;
                }
                const arg_ptr: ?[*]llvm.ValueRef = if (args.len > 0) args.ptr else null;
                const call_name: [*:0]const u8 = if (rec.ret_ty == .void_ty) "" else "call";
                const res = llvm.LLVMBuildCall2(self.builder, rec.fn_ty, rec.fn_val, arg_ptr, @intCast(args.len), call_name);
                return .{ .val = res, .ty = rec.ret_ty };
            },
        }
    }
};

pub fn compileSkeleton(
    arena: std.mem.Allocator,
    module_name: [:0]const u8,
    source: []const u8,
    obj_path: ?[:0]const u8,
) Result {
    var comp_err: CompileError = .{ .line = 0, .message = "unknown error" };

    const tokens = tokenize(arena, source, &comp_err) catch {
        return .{ .err = comp_err };
    };
    var parser: Parser = .{ .allocator = arena, .tokens = tokens, .err_out = &comp_err };
    const prog = parser.parseProgram() catch {
        return .{ .err = comp_err };
    };

    llvm.initializeTargets();
    const triple = llvm.LLVMGetDefaultTargetTriple();
    defer llvm.LLVMDisposeMessage(triple);

    var target: llvm.TargetRef = undefined;
    var target_err: [*:0]u8 = undefined;
    if (llvm.LLVMGetTargetFromTriple(triple, &target, &target_err) != 0) {
        defer llvm.LLVMDisposeMessage(target_err);
        return .{ .err = .{ .line = 0, .message = "failed to resolve native LLVM target" } };
    }

    const tm = llvm.LLVMCreateTargetMachine(target, triple, "generic", "", .default, .pic, .default) orelse {
        return .{ .err = .{ .line = 0, .message = "failed to create LLVM TargetMachine" } };
    };
    defer llvm.LLVMDisposeTargetMachine(tm);

    const td = llvm.LLVMCreateTargetDataLayout(tm);
    defer llvm.LLVMDisposeTargetData(td);
    const layout = llvm.LLVMCopyStringRepOfTargetData(td);
    defer llvm.LLVMDisposeMessage(layout);

    const ctx = llvm.LLVMContextCreate();
    defer llvm.LLVMContextDispose(ctx);
    const mod = llvm.LLVMModuleCreateWithNameInContext(module_name.ptr, ctx);
    defer llvm.LLVMDisposeModule(mod);
    llvm.LLVMSetTarget(mod, triple);
    llvm.LLVMSetDataLayout(mod, layout);

    const builder = llvm.LLVMCreateBuilderInContext(ctx);
    defer llvm.LLVMDisposeBuilder(builder);

    var cg: Codegen = .{
        .allocator = arena,
        .ctx = ctx,
        .mod = mod,
        .builder = builder,
        .fns = std.StringHashMap(FnRecord).init(arena),
        .locals = std.StringHashMap(LocalSlot).init(arena),
        .err_out = &comp_err,
    };
    cg.emitProgram(prog) catch {
        return .{ .err = comp_err };
    };

    var verify_msg: [*:0]u8 = undefined;
    if (llvm.LLVMVerifyModule(mod, .return_status, &verify_msg) != 0) {
        const msg_copy = arena.dupe(u8, std.mem.span(verify_msg)) catch "LLVM verify failed";
        llvm.LLVMDisposeMessage(verify_msg);
        return .{ .err = .{ .line = 0, .message = msg_copy } };
    }

    const pass_opts = llvm.LLVMCreatePassBuilderOptions();
    defer llvm.LLVMDisposePassBuilderOptions(pass_opts);
    if (llvm.LLVMRunPasses(mod, "default<O2>", tm, pass_opts)) |err_ref| {
        const raw = llvm.LLVMGetErrorMessage(err_ref);
        const msg_copy = arena.dupe(u8, std.mem.span(raw)) catch "LLVM pass failed";
        llvm.LLVMDisposeErrorMessage(raw);
        return .{ .err = .{ .line = 0, .message = msg_copy } };
    }

    if (obj_path) |out_obj| {
        var emit_err: [*:0]u8 = undefined;
        if (llvm.LLVMTargetMachineEmitToFile(tm, mod, out_obj.ptr, .object_file, &emit_err) != 0) {
            const msg_copy = arena.dupe(u8, std.mem.span(emit_err)) catch "LLVM emit failed";
            llvm.LLVMDisposeMessage(emit_err);
            return .{ .err = .{ .line = 0, .message = msg_copy } };
        }
        return .ok_obj;
    }

    const ir_raw = llvm.LLVMPrintModuleToString(mod);
    defer llvm.LLVMDisposeMessage(ir_raw);
    const ir_copy = arena.dupe(u8, std.mem.span(ir_raw)) catch return .{ .err = .{ .line = 0, .message = "OOM" } };
    return .{ .ok_ir = ir_copy };
}

pub fn linkExecutable(
    allocator: std.mem.Allocator,
    io: std.Io,
    obj_path: []const u8,
    runtime_lib_path: []const u8,
    out_bin_path: []const u8,
) !void {
    const res = try std.process.run(allocator, io, .{
        .argv = &.{
            "gcc",
            obj_path,
            runtime_lib_path,
            "-lgc",
            "-lm",
            "-o",
            out_bin_path,
        },
    });
    defer allocator.free(res.stdout);
    defer allocator.free(res.stderr);

    switch (res.term) {
        .exited => |code| if (code == 0) return,
        else => {},
    }
    return error.LinkFailed;
}
