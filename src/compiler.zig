const std = @import("std");
const lexer = @import("lexer.zig");
const parser = @import("parser.zig");
const typecheck = @import("typecheck.zig");
const codegen = @import("codegen.zig");

pub const OptLevel = codegen.OptLevel;

pub const Diagnostic = struct {
    stage: []const u8,
    message: []const u8,
    line: u32 = 0,
    col: u32 = 0,
};

pub const CompileResult = union(enum) {
    ok_ir: []u8,
    ok_obj,
    err: Diagnostic,
};

pub fn checkSource(arena: std.mem.Allocator, source: []const u8, out_diag: *?Diagnostic) !typecheck.HProgram {
    var lex = lexer.Lexer.init(arena, source);
    defer lex.deinit();
    const tokens = lex.tokenizeAll() catch |err| {
        out_diag.* = .{
            .stage = "lexer",
            .message = lex.diag_msg orelse @errorName(err),
            .line = lex.diag_line,
            .col = lex.diag_col,
        };
        return err;
    };

    var p = parser.Parser.init(arena, tokens);
    const prog = p.parseProgram() catch |err| {
        const sp = p.diag_span;
        out_diag.* = .{
            .stage = "parser",
            .message = p.diag_msg orelse @errorName(err),
            .line = if (sp) |s| s.line else 0,
            .col = if (sp) |s| s.col else 0,
        };
        return err;
    };

    var tc = typecheck.TypeChecker.init(arena);
    return tc.check(prog) catch |err| {
        const sp = tc.diag_span;
        out_diag.* = .{
            .stage = "typecheck",
            .message = tc.diag_msg orelse @errorName(err),
            .line = if (sp) |s| s.line else 0,
            .col = if (sp) |s| s.col else 0,
        };
        return err;
    };
}

pub fn compile(
    arena: std.mem.Allocator,
    mod_name: [:0]const u8,
    source: []const u8,
    obj_path: ?[:0]const u8,
    opt: OptLevel,
) CompileResult {
    var diag: ?Diagnostic = null;
    const hprog = checkSource(arena, source, &diag) catch |err| {
        return .{ .err = diag orelse .{ .stage = "frontend", .message = @errorName(err) } };
    };

    var cg = codegen.Codegen.init(arena, mod_name, opt) catch |err| {
        return .{ .err = .{ .stage = "llvm", .message = @errorName(err) } };
    };
    defer cg.deinit();

    cg.emitProgram(hprog) catch |err| {
        return .{ .err = .{ .stage = "codegen", .message = cg.last_error orelse @errorName(err) } };
    };

    cg.optimize(opt) catch |err| {
        return .{ .err = .{ .stage = "llvm-opt", .message = cg.last_error orelse @errorName(err) } };
    };

    if (obj_path) |out_obj| {
        cg.emitObject(out_obj) catch |err| {
            return .{ .err = .{ .stage = "llvm-emit", .message = cg.last_error orelse @errorName(err) } };
        };
        return .ok_obj;
    }

    const ir = cg.printIrAlloc() catch |err| {
        return .{ .err = .{ .stage = "codegen", .message = @errorName(err) } };
    };
    return .{ .ok_ir = ir };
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
