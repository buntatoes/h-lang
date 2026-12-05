// Bootstrap and self-hosted compiler verification suite.
// Uses the frozen Zig seed strictly to compile compiler/main.hl once, then
// verifies fixed-point self-hosting, pure-H runtime, all example programs,
// negative SPEC.md enforcement, and native/managed interop bridges against hlc-pure.

const std = @import("std");
const build_options = @import("build_options");
const compiler = @import("compiler.zig");

fn appendLlvmFlags(arena: std.mem.Allocator, list: *std.ArrayList([]const u8)) !void {
    if (build_options.llvm_libdir.len > 0) {
        try list.append(arena, try std.fmt.allocPrint(arena, "-L{s}", .{build_options.llvm_libdir}));
        try list.append(arena, try std.fmt.allocPrint(arena, "-Wl,-rpath,{s}", .{build_options.llvm_libdir}));
    }
    try list.append(arena, try std.fmt.allocPrint(arena, "-l{s}", .{build_options.llvm_lib}));
}

fn shellCheck(io: std.Io, cmd: []const u8) bool {
    const res = std.process.run(std.testing.allocator, io, .{
        .argv = &.{ "sh", "-c", cmd },
    }) catch return false;
    defer std.testing.allocator.free(res.stdout);
    defer std.testing.allocator.free(res.stderr);
    return res.term == .exited and res.term.exited == 0;
}

test "fixed-point self-hosting bootstrap, pure-H runtime, SPEC checks, and interop" {
    var arena_impl = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_impl.deinit();
    const arena = arena_impl.allocator();
    const io = std.testing.io;

    var llvm_list: std.ArrayList([]const u8) = .empty;
    try appendLlvmFlags(arena, &llvm_list);
    const llvm_flags = llvm_list.items;

    const obj_path: [:0]const u8 = "/tmp/hl_t_self_s1.o";
    const hlc_s1 = "/tmp/hl_t_self_s1";
    const hlc_s2 = "/tmp/hl_t_self_s2";
    const hlc_s3 = "/tmp/hl_t_self_s3";
    const rt_h_obj = "/tmp/hl_t_rt_h.o";
    const hlc_pure1 = "/tmp/hl_t_pure1";
    const hlc_pure2 = "/tmp/hl_t_pure2";
    const custom_src_path = "/tmp/hl_t_self_custom.hl";
    const custom_bin_path = "/tmp/hl_t_self_custom";
    const bindgen_bin = "/tmp/hl_t_bindgen_cpp";
    const shim_cpp = "/tmp/hl_t_counter_shim.cpp";
    const shim_obj = "/tmp/hl_t_counter_shim.o";
    const bind_hl = "examples/cpp_interop/counter_bind.hl";

    defer std.Io.Dir.deleteFileAbsolute(io, obj_path) catch {};
    defer std.Io.Dir.deleteFileAbsolute(io, hlc_s1) catch {};
    defer std.Io.Dir.deleteFileAbsolute(io, hlc_s2) catch {};
    defer std.Io.Dir.deleteFileAbsolute(io, hlc_s3) catch {};
    defer std.Io.Dir.deleteFileAbsolute(io, rt_h_obj) catch {};
    defer std.Io.Dir.deleteFileAbsolute(io, hlc_pure1) catch {};
    defer std.Io.Dir.deleteFileAbsolute(io, hlc_pure2) catch {};
    defer std.Io.Dir.deleteFileAbsolute(io, custom_src_path) catch {};
    defer std.Io.Dir.deleteFileAbsolute(io, custom_bin_path) catch {};
    defer std.Io.Dir.deleteFileAbsolute(io, bindgen_bin) catch {};
    defer std.Io.Dir.deleteFileAbsolute(io, shim_cpp) catch {};
    defer std.Io.Dir.deleteFileAbsolute(io, shim_obj) catch {};
    defer std.Io.Dir.cwd().deleteFile(io, bind_hl) catch {};

    // 1. Bootstrap build: frozen Zig seed compiles compiler/main.hl once -> hlc_s1
    switch (compiler.compileFile(arena, io, "compiler/main.hl", obj_path, .o2)) {
        .ok_obj => {},
        .err => |d| {
            std.debug.print("bootstrap build failed [{s}] {s}:{d}:{d}: {s}\n", .{
                d.stage,
                d.file orelse "compiler/main.hl",
                d.line,
                d.col,
                d.message,
            });
            return error.CompileFailed;
        },
    }
    try compiler.linkExecutableWithLibs(arena, io, obj_path, "zig-out/lib/libhl_runtime.a", hlc_s1, llvm_flags);

    // 2. Self-hosted build & fixed-point (hlc_s1 -> hlc_s2 -> hlc_s3)
    {
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(arena, &.{ hlc_s1, "compiler/" });
        try appendLlvmFlags(arena, &argv);
        try argv.appendSlice(arena, &.{ "-o", hlc_s2 });
        const res = try std.process.run(std.testing.allocator, io, .{ .argv = argv.items });
        defer std.testing.allocator.free(res.stdout);
        defer std.testing.allocator.free(res.stderr);
        if (res.term != .exited or res.term.exited != 0) std.debug.print("hlc_s2 stderr: {s}\n", .{res.stderr});
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, res.term);
    }
    {
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(arena, &.{ hlc_s2, "compiler/" });
        try appendLlvmFlags(arena, &argv);
        try argv.appendSlice(arena, &.{ "-o", hlc_s3 });
        const res = try std.process.run(std.testing.allocator, io, .{ .argv = argv.items });
        defer std.testing.allocator.free(res.stdout);
        defer std.testing.allocator.free(res.stderr);
        if (res.term != .exited or res.term.exited != 0) std.debug.print("hlc_s3 stderr: {s}\n", .{res.stderr});
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, res.term);
    }
    {
        const s2_bytes = try std.Io.Dir.cwd().readFileAlloc(io, hlc_s2, std.testing.allocator, .limited(32 * 1024 * 1024));
        defer std.testing.allocator.free(s2_bytes);
        const s3_bytes = try std.Io.Dir.cwd().readFileAlloc(io, hlc_s3, std.testing.allocator, .limited(32 * 1024 * 1024));
        defer std.testing.allocator.free(s3_bytes);
        try std.testing.expectEqualSlices(u8, s2_bytes, s3_bytes);
    }

    // 3. Standalone H GC + H runtime + portable POSIX C layer fixed-point (hlc_pure1 == hlc_pure2)
    {
        const rt_gc_obj = "/tmp/hl_t_rt_gc.o";
        const rt_core_obj = "/tmp/hl_t_rt_core.o";
        const rt_os_obj = "/tmp/hl_t_rt_os.o";
        defer std.Io.Dir.deleteFileAbsolute(io, rt_gc_obj) catch {};
        defer std.Io.Dir.deleteFileAbsolute(io, rt_core_obj) catch {};
        defer std.Io.Dir.deleteFileAbsolute(io, rt_os_obj) catch {};

        const res0 = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ hlc_s3, "-c", "runtime/hl_gc.hl", "-o", rt_gc_obj },
        });
        defer std.testing.allocator.free(res0.stdout);
        defer std.testing.allocator.free(res0.stderr);
        if (res0.term != .exited or res0.term.exited != 0) std.debug.print("hl_gc.hl stderr: {s}\n", .{res0.stderr});
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, res0.term);

        const res1 = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ hlc_s3, "-c", "runtime/hl_runtime.hl", "-o", rt_core_obj },
        });
        defer std.testing.allocator.free(res1.stdout);
        defer std.testing.allocator.free(res1.stderr);
        if (res1.term != .exited or res1.term.exited != 0) std.debug.print("hl_runtime.hl stderr: {s}\n", .{res1.stderr});
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, res1.term);

        const res2 = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ "gcc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Iruntime", "-c", "runtime/hl_os.c", "-o", rt_os_obj },
        });
        defer std.testing.allocator.free(res2.stdout);
        defer std.testing.allocator.free(res2.stderr);
        if (res2.term != .exited or res2.term.exited != 0) std.debug.print("hl_os.c stderr: {s}\n", .{res2.stderr});
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, res2.term);

        const res3 = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ "gcc", "-r", "-nostdlib", rt_gc_obj, rt_core_obj, rt_os_obj, "-o", rt_h_obj },
        });
        defer std.testing.allocator.free(res3.stdout);
        defer std.testing.allocator.free(res3.stderr);
        if (res3.term != .exited or res3.term.exited != 0) std.debug.print("rt link stderr: {s}\n", .{res3.stderr});
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, res3.term);
    }
    {
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(arena, &.{ hlc_s3, "compiler/", "--runtime", rt_h_obj });
        try appendLlvmFlags(arena, &argv);
        try argv.appendSlice(arena, &.{ "-o", hlc_pure1 });
        const res = try std.process.run(std.testing.allocator, io, .{ .argv = argv.items });
        defer std.testing.allocator.free(res.stdout);
        defer std.testing.allocator.free(res.stderr);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, res.term);
    }
    {
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(arena, &.{ hlc_pure1, "compiler/", "--runtime", rt_h_obj });
        try appendLlvmFlags(arena, &argv);
        try argv.appendSlice(arena, &.{ "-o", hlc_pure2 });
        const res = try std.process.run(std.testing.allocator, io, .{ .argv = argv.items });
        defer std.testing.allocator.free(res.stdout);
        defer std.testing.allocator.free(res.stderr);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, res.term);
    }
    {
        const p1_bytes = try std.Io.Dir.cwd().readFileAlloc(io, hlc_pure1, std.testing.allocator, .limited(32 * 1024 * 1024));
        defer std.testing.allocator.free(p1_bytes);
        const p2_bytes = try std.Io.Dir.cwd().readFileAlloc(io, hlc_pure2, std.testing.allocator, .limited(32 * 1024 * 1024));
        defer std.testing.allocator.free(p2_bytes);
        try std.testing.expectEqualSlices(u8, p1_bytes, p2_bytes);
    }
    // Verify hlc_pure2 has zero dependency on Boehm libgc
    {
        const lres = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ "ldd", hlc_pure2 },
        });
        defer std.testing.allocator.free(lres.stdout);
        defer std.testing.allocator.free(lres.stderr);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, lres.term);
        try std.testing.expect(std.mem.indexOf(u8, lres.stdout, "libgc.so") == null);
    }

    // 4. Execute hlc_pure2 on all example programs (including stdlib & HTTP JSON API)
    const cases = [_]struct { file: []const u8, expected: []const u8 }{
        .{ .file = "examples/hello.hl", .expected = "Hello from H! 6 * 7 = 42\n" },
        .{ .file = "examples/vec2.hl", .expected = "a . b = 22\n" },
        .{ .file = "examples/control_flow.hl", .expected = "chained=25\nfound=8\nfallback=-1, resolved_flag=false\n" },
        .{ .file = "examples/arena_printf.hl", .expected = "packet id=7 score=98.5\n" },
        .{ .file = "examples/chaining_fn.hl", .expected = "total=100, in_bounds=true\n" },
        .{ .file = "examples/classes_safe_nav.hl", .expected = "active=Lin:115, missing=none, mentor=Ada, none=no-mentor, fast=42\n" },
        .{ .file = "examples/collections.hl", .expected = "nogc sum=120 slice=world len=5\narr_sum=19, last=5, empty_pop=-99, sub=H!\n" },
        .{ .file = "examples/blocks_closures.hl", .expected = "fast=139, add7_twice=24, closure_sum=18\n" },
        .{ .file = "examples/enum_match.hl", .expected = "c=2 same=true id(score) int(42) op(plus) bits=17\n" },
        .{ .file = "examples/modules/main.hl", .expected = "manhattan=7, a=20, b=100, ref=60, acc=120\n" },
        .{ .file = "examples/stdlib_demo.hl", .expected = "math=1024,12,9 str=alpha|beta|gamma,-42,-1 path=main.hl map=24,120,-1 fs=h-std-ok\n" },
        .{ .file = "examples/http_json_api.hl", .expected = "GET /health -> 200 {\"status\":\"ok\",\"lang\":\"H\"}\nPOST /double -> 200 {\"input\":21,\"result\":42}\nGET /missing -> 404 route /missing not found\n" },
    };
    for (cases) |tc| {
        const res = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ hlc_pure2, "run", "--runtime", rt_h_obj, tc.file },
        });
        defer std.testing.allocator.free(res.stdout);
        defer std.testing.allocator.free(res.stderr);
        if (res.term != .exited or res.term.exited != 0) {
            std.debug.print("hlc_pure2 failed on {s}: {s}\n", .{ tc.file, res.stderr });
        }
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, res.term);
        try std.testing.expectEqualStrings(tc.expected, res.stdout);
    }
    {
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(arena, &.{ hlc_pure2, "run", "--runtime", rt_h_obj, "examples/llvm_c_ir.hl" });
        try appendLlvmFlags(arena, &argv);
        const res = try std.process.run(std.testing.allocator, io, .{ .argv = argv.items });
        defer std.testing.allocator.free(res.stdout);
        defer std.testing.allocator.free(res.stderr);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, res.term);
        try std.testing.expect(std.mem.indexOf(u8, res.stdout, "define i64 @add(i64 %0, i64 %1)") != null);
    }

    // 4b. Build and exercise apps/hlcheck (non-compiler project built via h.toml)
    {
        const hlcheck_bin = "/tmp/hl_t_hlcheck";
        const bad_json_path = "/tmp/hl_t_bad_check.json";
        defer std.Io.Dir.deleteFileAbsolute(io, hlcheck_bin) catch {};
        defer std.Io.Dir.deleteFileAbsolute(io, bad_json_path) catch {};

        const bres = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ hlc_pure2, "build", "apps/hlcheck", "--runtime", rt_h_obj, "-o", hlcheck_bin },
        });
        defer std.testing.allocator.free(bres.stdout);
        defer std.testing.allocator.free(bres.stderr);
        if (bres.term != .exited or bres.term.exited != 0) std.debug.print("hlcheck build stderr: {s}\n", .{bres.stderr});
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, bres.term);

        const ok_res = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ hlcheck_bin, "apps/hlcheck" },
        });
        defer std.testing.allocator.free(ok_res.stdout);
        defer std.testing.allocator.free(ok_res.stderr);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, ok_res.term);
        try std.testing.expect(std.mem.indexOf(u8, ok_res.stdout, "0 issue(s)") != null);

        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = bad_json_path, .data = "{\"broken\": [1, 2}" });
        const bad_res = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ hlcheck_bin, "--json", bad_json_path },
        });
        defer std.testing.allocator.free(bad_res.stdout);
        defer std.testing.allocator.free(bad_res.stderr);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 1 }, bad_res.term);
        try std.testing.expect(std.mem.indexOf(u8, bad_res.stdout, "\"ok\":false") != null);
        try std.testing.expect(std.mem.indexOf(u8, bad_res.stdout, "missing-final-newline") != null);
        try std.testing.expect(std.mem.indexOf(u8, bad_res.stdout, "invalid-json") != null);

        // 4c. Build and exercise apps/hlrun launching hlcheck directly without a shell
        const hlrun_bin = "/tmp/hl_t_hlrun";
        defer std.Io.Dir.deleteFileAbsolute(io, hlrun_bin) catch {};

        const rbres = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ hlc_pure2, "build", "apps/hlrun", "--runtime", rt_h_obj, "-o", hlrun_bin },
        });
        defer std.testing.allocator.free(rbres.stdout);
        defer std.testing.allocator.free(rbres.stderr);
        if (rbres.term != .exited or rbres.term.exited != 0) std.debug.print("hlrun build stderr: {s}\n", .{rbres.stderr});
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, rbres.term);

        const cap_res = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ hlrun_bin, "--capture", "--json", "/tmp", "hl_t_hlcheck", "--", "apps/hlrun" },
        });
        defer std.testing.allocator.free(cap_res.stdout);
        defer std.testing.allocator.free(cap_res.stderr);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, cap_res.term);
        try std.testing.expect(std.mem.indexOf(u8, cap_res.stdout, "\"status\":0") != null);
        try std.testing.expect(std.mem.indexOf(u8, cap_res.stdout, "0 issue(s)") != null);
    }

    // 5. Negative SPEC.md enforcement in compiler/typecheck.hl via hlc_pure2
    const neg_cases = [_]struct { src: []const u8, needle: []const u8 }{
        .{ .src = "@[nogc]\ndef main() -> I32\n  x = 5\n  s = \"x=#{x}\"\n  0\nend\n", .needle = "@[nogc]" },
        .{ .src = "def main() -> I32\n  f: Bool? = false\n  if f\n    return 1\n  end\n  0\nend\n", .needle = "non-nullable Bool" },
        .{ .src = "def main() -> I32\n  f: Bool? = false\n  b = f || true\n  0\nend\n", .needle = "non-nullable Bool" },
        .{ .src = "enum D\n  a\n  b\nend\ndef f(d: D) -> I64\n  match d\n  when .a\n    1\n  end\nend\ndef main() -> I32\n  0\nend\n", .needle = "non-exhaustive" },
        .{ .src = "enum D\n  a\n  b\nend\ndef f(d: D) -> I64\n  match d\n  when .a\n    1\n  when .a\n    2\n  when .b\n    3\n  end\nend\ndef main() -> I32\n  0\nend\n", .needle = "duplicate" },
        .{ .src = "def main() -> I32\n  const x = 1\n  x = 2\n  0\nend\n", .needle = "immutable" },
        .{ .src = "struct C\n  n: I64\n  def bump() -> Void\n    @n += 1\n  end\nend\ndef main() -> I32\n  0\nend\n", .needle = "mut def" },
        .{ .src = "struct C\n  n: I64\n  mut def bump() -> Void\n    @n += 1\n  end\nend\ndef main() -> I32\n  const c = C.new(0)\n  c.bump()\n  0\nend\n", .needle = "immutable" },
        .{ .src = "struct C\n  n: I64\n  mut def bump() -> Void\n    @n += 1\n  end\nend\ndef main() -> I32\n  C.new(0).bump()\n  0\nend\n", .needle = "temporary" },
        .{ .src = "def main() -> I32\n  break\n  0\nend\n", .needle = "loop" },
        .{ .src = "def main() -> I32\n  next\n  0\nend\n", .needle = "loop" },
        .{ .src = "def bad(p: Ptr[Void]) -> Void\n  _ = p.*\nend\ndef main() -> I32\n  0\nend\n", .needle = "Ptr[Void]" },
        .{ .src = "def main() -> I32\n  x = 1\n  y = x ?? 2\n  0\nend\n", .needle = "nullable" },
        .{ .src = "def main() -> I32\n  x = 1\n  y = x&.to_i32\n  0\nend\n", .needle = "nullable" },
        .{ .src = "const g_lim = 10\ndef main() -> I32\n  g_lim = 20\n  0\nend\n", .needle = "immutable" },
        .{ .src = "g_bad: I64 = \"nope\"\ndef main() -> I32\n  0\nend\n", .needle = "type mismatch" },
        .{ .src = "def broken(x: I64) -> String\n  if x > 0\n    return \"pos\"\n  end\nend\ndef main() -> I32\n  0\nend\n", .needle = "missing return" },
        .{ .src = "def main() -> I32\n  cb = fn(x: I64) -> I64 do\n    if x > 0\n      return x\n    end\n  end\n  _ = cb(1)\n  0\nend\n", .needle = "missing return" },
        .{ .src = "def pick(x: I64) -> String\n  match x\n  when 1\n    \"one\"\n  end\nend\ndef main() -> I32\n  0\nend\n", .needle = "non-exhaustive" },
        .{ .src = "def add_req(a: I64, b: I64, c: I64 = 1) -> I64\n  a + b + c\nend\ndef main() -> I32\n  _ = 10.add_req\n  0\nend\n", .needle = "wrong argument count" },
        .{ .src = "struct S\n  cb: Fn(I64, I64) -> I64\nend\ndef add2(a: I64, b: I64) -> I64\n  a + b\nend\ndef main() -> I32\n  s = S.new(&add2)\n  _ = s.cb(1)\n  0\nend\n", .needle = "wrong number of arguments to Fn callback" },
        .{ .src = "struct Inner\n  n: I64\n  mut def bump() -> Void\n    @n += 1\n  end\nend\nstruct Outer\n  inner: Inner\nend\ndef main() -> I32\n  const o = Outer.new(Inner.new(0))\n  o.inner.bump()\n  0\nend\n", .needle = "immutable" },
        .{ .src = "struct Inner\n  n: I64\n  mut def bump() -> Void\n    @n += 1\n  end\nend\nstruct Outer\n  inner: Inner\nend\ndef mk() -> Outer\n  Outer.new(Inner.new(0))\nend\ndef main() -> I32\n  mk().inner.bump()\n  0\nend\n", .needle = "temporary" },
        .{ .src = "struct Inner\n  n: I64\nend\nstruct Outer\n  inner: Inner\nend\ndef mk() -> Outer\n  Outer.new(Inner.new(0))\nend\ndef main() -> I32\n  mk().inner.n = 5\n  0\nend\n", .needle = "temporary" },
        .{ .src = "def bad(p: Ptr[Void]) -> Void\n  p.* = 1\nend\ndef main() -> I32\n  0\nend\n", .needle = "Ptr[Void]" },
        .{ .src = "struct Pt\n  x: I64\nend\ndef main() -> I32\n  p = Pt.new(1)\n  _ = \"pt=#{p}\"\n  0\nend\n", .needle = "unsupported type in string interpolation" },
        .{ .src = "def gen_two() -> Void\n  yield 1, 2\nend\ndef main() -> I32\n  gen_two() do |x|\n    _ = x\n  end\n  0\nend\n", .needle = "wrong number of arguments passed to 'yield'" },
        .{ .src = "def gen_str() -> Void\n  yield \"hello\"\nend\ndef main() -> I32\n  gen_str() do |x|\n    y: I64 = x\n    _ = y\n  end\n  0\nend\n", .needle = "type mismatch" },
        .{ .src = "def main() -> I32\n  xs = [1, 2, 3]\n  xs.each do |a, b|\n    _ = a\n    _ = b\n  end\n  0\nend\n", .needle = "wrong number of block parameters for 'each'" },
        .{ .src = "def main() -> I32\n  3.times do |a, b|\n    _ = a\n    _ = b\n  end\n  0\nend\n", .needle = "'times' block accepts at most 1 parameter" },
    };
    for (neg_cases) |nc| {
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = custom_src_path, .data = nc.src });
        const res = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ hlc_pure2, custom_src_path, "--runtime", rt_h_obj, "-o", custom_bin_path },
        });
        defer std.testing.allocator.free(res.stdout);
        defer std.testing.allocator.free(res.stderr);
        if (res.term == .exited and res.term.exited == 0) {
            std.debug.print("expected rejection ({s}) for:\n{s}\n", .{ nc.needle, nc.src });
        }
        try std.testing.expect(res.term != .exited or res.term.exited != 0);
        if (std.mem.indexOf(u8, res.stderr, nc.needle) == null) {
            std.debug.print("missing needle '{s}' in stderr:\n{s}\n", .{ nc.needle, res.stderr });
        }
        try std.testing.expect(std.mem.indexOf(u8, res.stderr, nc.needle) != null);
    }

    // 5b. Multi-module type/interface visibility & ambiguity enforcement
    {
        const leaf_path = "/tmp/hl_t_mod_leaf.hl";
        const mid_path = "/tmp/hl_t_mod_mid.hl";
        const dup1_path = "/tmp/hl_t_mod_dup1.hl";
        const dup2_path = "/tmp/hl_t_mod_dup2.hl";
        defer std.Io.Dir.deleteFileAbsolute(io, leaf_path) catch {};
        defer std.Io.Dir.deleteFileAbsolute(io, mid_path) catch {};
        defer std.Io.Dir.deleteFileAbsolute(io, dup1_path) catch {};
        defer std.Io.Dir.deleteFileAbsolute(io, dup2_path) catch {};

        try std.Io.Dir.cwd().writeFile(io, .{
            .sub_path = leaf_path,
            .data = "struct SecretBox\n  val: I64\nend\n",
        });
        try std.Io.Dir.cwd().writeFile(io, .{
            .sub_path = mid_path,
            .data = "import hl_t_mod_leaf\ndef open_secret() -> SecretBox\n  SecretBox.new(77)\nend\n",
        });
        try std.Io.Dir.cwd().writeFile(io, .{
            .sub_path = dup1_path,
            .data = "struct SharedCfg\n  port: I64\nend\ninterface Measurable\n  def measure() -> I64\nend\n",
        });
        try std.Io.Dir.cwd().writeFile(io, .{
            .sub_path = dup2_path,
            .data = "struct SharedCfg\n  port: I64\nend\ninterface Measurable\n  def measure() -> I64\nend\n",
        });

        // Positive: caller of imported module can use returned value's fields without importing transitive module
        try std.Io.Dir.cwd().writeFile(io, .{
            .sub_path = custom_src_path,
            .data = "import hl_t_mod_mid\ndef main() -> I32\n  b = hl_t_mod_mid.open_secret()\n  puts(\"#{b.val}\")\n  0\nend\n",
        });
        {
            const res = try std.process.run(std.testing.allocator, io, .{
                .argv = &.{ hlc_pure2, "run", "--runtime", rt_h_obj, custom_src_path },
            });
            defer std.testing.allocator.free(res.stdout);
            defer std.testing.allocator.free(res.stderr);
            if (res.term != .exited or res.term.exited != 0) std.debug.print("mod positive stderr: {s}\n", .{res.stderr});
            try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, res.term);
            try std.testing.expectEqualStrings("77\n", res.stdout);
        }

        const mod_neg_cases = [_]struct { src: []const u8, needle: []const u8 }{
            .{ .src = "import hl_t_mod_mid\ndef main() -> I32\n  x: SecretBox = hl_t_mod_mid.open_secret()\n  _ = x\n  0\nend\n", .needle = "unknown type 'SecretBox'" },
            .{ .src = "import hl_t_mod_dup1\nimport hl_t_mod_dup2\ndef take(c: SharedCfg) -> I64\n  c.port\nend\ndef main() -> I32\n  0\nend\n", .needle = "ambiguous type 'SharedCfg'" },
            .{ .src = "import hl_t_mod_dup1\nimport hl_t_mod_dup2\nstruct Item < Measurable\n  n: I64\n  def measure() -> I64\n    @n\n  end\nend\ndef main() -> I32\n  0\nend\n", .needle = "ambiguous interface 'Measurable'" },
        };
        for (mod_neg_cases) |mnc| {
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = custom_src_path, .data = mnc.src });
            const res = try std.process.run(std.testing.allocator, io, .{
                .argv = &.{ hlc_pure2, custom_src_path, "--runtime", rt_h_obj, "-o", custom_bin_path },
            });
            defer std.testing.allocator.free(res.stdout);
            defer std.testing.allocator.free(res.stderr);
            try std.testing.expect(res.term != .exited or res.term.exited != 0);
            if (std.mem.indexOf(u8, res.stderr, mnc.needle) == null) {
                std.debug.print("missing mod needle '{s}' in stderr:\n{s}\n", .{ mnc.needle, res.stderr });
            }
            try std.testing.expect(std.mem.indexOf(u8, res.stderr, mnc.needle) != null);
        }
    }

    // 6. C++ interop bridge via pure-H hl-bindgen-cpp
    {
        const bres = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ hlc_pure2, "tools/hl_bindgen_cpp.hl", "--runtime", rt_h_obj, "-o", bindgen_bin },
        });
        defer std.testing.allocator.free(bres.stdout);
        defer std.testing.allocator.free(bres.stderr);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, bres.term);

        const gres = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ bindgen_bin, "examples/cpp_interop/counter.hpp", "--out-cpp", shim_cpp, "--out-hl", bind_hl },
        });
        defer std.testing.allocator.free(gres.stdout);
        defer std.testing.allocator.free(gres.stderr);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, gres.term);

        const cres = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ "g++", "-std=c++17", "-O2", "-I.", "-c", shim_cpp, "-o", shim_obj },
        });
        defer std.testing.allocator.free(cres.stdout);
        defer std.testing.allocator.free(cres.stderr);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, cres.term);

        const rres = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ hlc_pure2, "run", "--runtime", rt_h_obj, "examples/cpp_interop/main.hl", shim_obj, "-lstdc++" },
        });
        defer std.testing.allocator.free(rres.stdout);
        defer std.testing.allocator.free(rres.stderr);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, rres.term);
        try std.testing.expectEqualStrings("cpp v1=15 v2=42 err=negative delta not allowed after=42 reset=0 clamp=100,0\n", rres.stdout);
    }

    // 7. D runtime bridge (when ldc2 is installed)
    if (shellCheck(io, "command -v ldc2 >/dev/null 2>&1")) {
        const d_obj = "/tmp/hl_t_d_greeter.o";
        defer std.Io.Dir.deleteFileAbsolute(io, d_obj) catch {};
        const dres = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ "ldc2", "-c", "-O2", "-relocation-model=pic", "examples/d_interop/greeter.d", "-of=/tmp/hl_t_d_greeter.o" },
        });
        defer std.testing.allocator.free(dres.stdout);
        defer std.testing.allocator.free(dres.stderr);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, dres.term);

        const rres = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ hlc_pure2, "run", "--runtime", rt_h_obj, "examples/d_interop/main.hl", d_obj, "-lphobos2-ldc-shared", "-ldruntime-ldc-shared" },
        });
        defer std.testing.allocator.free(rres.stdout);
        defer std.testing.allocator.free(rres.stderr);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, rres.term);
        try std.testing.expectEqualStrings("d_interop bal=200 summary=Ada:200\n", rres.stdout);
    }

    // 8. Objective-C runtime bridge (when libobjc is installed)
    if (shellCheck(io, "printf 'int main(void){return 0;}\\n' | gcc -x c - -lobjc -o /tmp/hl_probe_objc >/dev/null 2>&1 && rm -f /tmp/hl_probe_objc")) {
        const ores = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ hlc_pure2, "run", "--runtime", rt_h_obj, "examples/objc_interop/main.hl", "-lobjc" },
        });
        defer std.testing.allocator.free(ores.stdout);
        defer std.testing.allocator.free(ores.stderr);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, ores.term);
        try std.testing.expectEqualStrings("objc class=HlObjcCounter v1=42 v2=42\n", ores.stdout);
    }

    // 9. .NET CoreCLR hostfxr bridge (when .NET 10 SDK + libhostfxr are installed)
    if (shellCheck(io, "command -v dotnet >/dev/null 2>&1 && ls -d /usr/share/dotnet/packs/Microsoft.NETCore.App.Ref/10.*/ref/net10.0 >/dev/null 2>&1 && ls -d /usr/share/dotnet/sdk/10.*/Roslyn/bincore/csc.dll >/dev/null 2>&1 && printf 'int main(void){return 0;}\\n' | gcc -x c - -lhostfxr -o /tmp/hl_probe_hostfxr >/dev/null 2>&1 && rm -f /tmp/hl_probe_hostfxr")) {
        const dn_cmd =
            "mkdir -p /tmp/hl_t_dotnet && " ++
            "REF=$(ls -d /usr/share/dotnet/packs/Microsoft.NETCore.App.Ref/10.*/ref/net10.0 | head -n 1) && " ++
            "SDK=$(ls -d /usr/share/dotnet/sdk/10.* | head -n 1) && " ++
            "for d in \"$REF\"/*.dll; do echo \"-r:$d\"; done > /tmp/hl_t_dotnet/refs.rsp && " ++
            "dotnet \"$SDK\"/Roslyn/bincore/csc.dll -nologo -target:library -out:/tmp/hl_t_dotnet/CSharpLib.dll @/tmp/hl_t_dotnet/refs.rsp examples/dotnet_interop/CSharpLib.cs && " ++
            "dotnet \"$SDK\"/FSharp/fsc.dll --nologo --target:library --targetprofile:netcore --noframework -o:/tmp/hl_t_dotnet/FSharpBridge.dll @/tmp/hl_t_dotnet/refs.rsp -r:\"$SDK\"/FSharp/FSharp.Core.dll examples/dotnet_interop/FSharpBridge.fs && " ++
            "cp \"$SDK\"/FSharp/FSharp.Core.dll /tmp/hl_t_dotnet/";
        defer {
            const cl = std.process.run(std.testing.allocator, io, .{ .argv = &.{ "rm", "-rf", "/tmp/hl_t_dotnet" } }) catch null;
            if (cl) |r| {
                std.testing.allocator.free(r.stdout);
                std.testing.allocator.free(r.stderr);
            }
        }
        const bres = try std.process.run(std.testing.allocator, io, .{ .argv = &.{ "bash", "-c", dn_cmd } });
        defer std.testing.allocator.free(bres.stdout);
        defer std.testing.allocator.free(bres.stderr);
        if (bres.term != .exited or bres.term.exited != 0) std.debug.print("dotnet build stderr: {s}\n", .{bres.stderr});
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, bres.term);

        const dn_bin = "/tmp/hl_t_dotnet/dotnet_demo";
        const cres = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ hlc_pure2, "examples/dotnet_interop/main.hl", "--runtime", rt_h_obj, "-lhostfxr", "-o", dn_bin },
        });
        defer std.testing.allocator.free(cres.stdout);
        defer std.testing.allocator.free(cres.stderr);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, cres.term);

        const rres = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ dn_bin, "examples/dotnet_interop/hl_dotnet.runtimeconfig.json", "/tmp/hl_t_dotnet/CSharpLib.dll", "/tmp/hl_t_dotnet/FSharpBridge.dll" },
        });
        defer std.testing.allocator.free(rres.stdout);
        defer std.testing.allocator.free(rres.stderr);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, rres.term);
        try std.testing.expectEqualStrings("dotnet cs=42,fib=55 fs=Rect(5x8):40,Circle(4):48\n", rres.stdout);
    }
}
