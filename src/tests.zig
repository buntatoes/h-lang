const std = @import("std");
const skeleton = @import("skeleton.zig");

fn compileAndRun(source: []const u8, tag: []const u8) !struct { code: u8, stdout: []u8 } {
    var arena_impl = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_impl.deinit();
    const arena = arena_impl.allocator();
    const io = std.testing.io;

    const obj_path = try std.fmt.allocPrintSentinel(arena, "/tmp/hl_skel_{s}.o", .{tag}, 0);
    const bin_path = try std.fmt.allocPrint(arena, "/tmp/hl_skel_{s}", .{tag});
    defer std.Io.Dir.deleteFileAbsolute(io, obj_path) catch {};
    defer std.Io.Dir.deleteFileAbsolute(io, bin_path) catch {};

    switch (skeleton.compileSkeleton(arena, "skel_test", source, obj_path)) {
        .ok_obj => {},
        .err => |e| {
            std.debug.print("skeleton compile error (line {d}): {s}\n", .{ e.line, e.message });
            return error.CompileFailed;
        },
        .ok_ir => unreachable,
    }

    try skeleton.linkExecutable(arena, io, obj_path, "zig-out/lib/libhl_runtime.a", bin_path);
    const res = try std.process.run(std.testing.allocator, io, .{ .argv = &.{bin_path} });
    defer std.testing.allocator.free(res.stderr);
    const code: u8 = switch (res.term) {
        .exited => |c| c,
        else => 255,
    };
    return .{ .code = code, .stdout = res.stdout };
}

test "spec casing and @[nogc] rules are enforced" {
    var arena_impl = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_impl.deinit();
    const arena = arena_impl.allocator();

    // Lowercase type name rejected
    const bad_type = skeleton.compileSkeleton(
        arena,
        "bad_type",
        "def main() -> i32\n  0\nend\n",
        null,
    );
    try std.testing.expect(bad_type == .err);

    // @[nogc] calling non-@[nogc] rejected
    const bad_nogc = skeleton.compileSkeleton(
        arena,
        "bad_nogc",
        \\def helper() -> I64
        \\  10
        \\end
        \\@[nogc]
        \\def main() -> I32
        \\  x = helper()
        \\  0
        \\end
    ,
        null,
    );
    try std.testing.expect(bad_nogc == .err);
}

test "LLVM IR generation verifies clean module" {
    var arena_impl = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_impl.deinit();
    const arena = arena_impl.allocator();

    const src =
        \\@[nogc]
        \\def main() -> I32
        \\  40 + 2
        \\end
    ;
    switch (skeleton.compileSkeleton(arena, "ir_mod", src, null)) {
        .ok_ir => |ir| {
            try std.testing.expect(std.mem.indexOf(u8, ir, "hl_init") != null);
            try std.testing.expect(std.mem.indexOf(u8, ir, "ret i32 42") != null);
        },
        else => return error.UnexpectedResult,
    }
}

test "end-to-end native compile, link, and execute examples/hello.hl" {
    const src = try std.Io.Dir.cwd().readFileAlloc(
        std.testing.io,
        "examples/hello.hl",
        std.testing.allocator,
        .limited(1024 * 1024),
    );
    defer std.testing.allocator.free(src);

    const out = try compileAndRun(src, "hello");
    defer std.testing.allocator.free(out.stdout);
    try std.testing.expectEqual(@as(u8, 0), out.code);
    try std.testing.expectEqualStrings("Hello from H-lang! 6 * 7 = 42\n", out.stdout);
}

test "end-to-end native exit code propagation from implicit return" {
    const src =
        \\@[nogc]
        \\def main() -> I32
        \\  10 + 27
        \\end
    ;
    const out = try compileAndRun(src, "exitcode");
    defer std.testing.allocator.free(out.stdout);
    try std.testing.expectEqual(@as(u8, 37), out.code);
}
