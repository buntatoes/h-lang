const std = @import("std");
const compiler = @import("compiler.zig");

fn expectRejects(source: []const u8, expected_err: anyerror) !void {
    var arena_impl = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_impl.deinit();
    var diag: ?compiler.Diagnostic = null;
    const res = compiler.checkSource(arena_impl.allocator(), source, &diag);
    try std.testing.expectError(expected_err, res);
}

fn compileAndRun(source: []const u8, tag: []const u8) !struct { code: u8, stdout: []u8 } {
    var arena_impl = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_impl.deinit();
    const arena = arena_impl.allocator();
    const io = std.testing.io;

    const obj_path = try std.fmt.allocPrintSentinel(arena, "/tmp/hl_t_{s}.o", .{tag}, 0);
    const bin_path = try std.fmt.allocPrint(arena, "/tmp/hl_t_{s}", .{tag});
    defer std.Io.Dir.deleteFileAbsolute(io, obj_path) catch {};
    defer std.Io.Dir.deleteFileAbsolute(io, bin_path) catch {};

    switch (compiler.compile(arena, "test_mod", source, obj_path, .o2)) {
        .ok_obj => {},
        .err => |d| {
            std.debug.print("compile failed [{s}] {d}:{d}: {s}\n", .{ d.stage, d.line, d.col, d.message });
            return error.CompileFailed;
        },
        .ok_ir => unreachable,
    }

    try compiler.linkExecutable(arena, io, obj_path, "zig-out/lib/libhl_runtime.a", bin_path);
    const res = try std.process.run(std.testing.allocator, io, .{ .argv = &.{bin_path} });
    defer std.testing.allocator.free(res.stderr);
    const code: u8 = switch (res.term) {
        .exited => |c| c,
        else => 255,
    };
    return .{ .code = code, .stdout = res.stdout };
}

test "spec rules: casing, const immutability, Bool? safety, @[nogc], and Ptr[U8] literal coercion" {
    try expectRejects("def main() -> i32\n  0\nend\n", error.UnexpectedToken);

    try expectRejects(
        \\def main() -> I32
        \\  const limit = 10
        \\  limit = 20
        \\  0
        \\end
    , error.ConstReassign);

    try expectRejects(
        \\def main() -> I32
        \\  flag: Bool? = false
        \\  if flag
        \\    return 1
        \\  end
        \\  0
        \\end
    , error.TypeMismatch);

    try expectRejects(
        \\def main() -> I32
        \\  flag: Bool? = false
        \\  b = flag || true
        \\  0
        \\end
    , error.TypeMismatch);

    try expectRejects(
        \\@[nogc]
        \\def main() -> I32
        \\  x = 5
        \\  s = "x=#{x}"
        \\  0
        \\end
    , error.NoGcViolation);

    try expectRejects(
        \\extern "C" def c_puts(s: Ptr[U8]) -> I32
        \\def main() -> I32
        \\  x = 5
        \\  c_puts("x=#{x}")
        \\end
    , error.TypeMismatch);
}

test "struct mutability and single-level pointer auto-deref rules" {
    // 1. Mutating @field inside non-'mut def' rejected
    try expectRejects(
        \\struct Counter
        \\  n: I64
        \\  def bump() -> Void
        \\    @n += 1
        \\  end
        \\end
        \\def main() -> I32
        \\  0
        \\end
    , error.ImmutableMutation);

    // 2. Calling 'mut def' on a 'const' struct binding rejected
    try expectRejects(
        \\struct Counter
        \\  n: I64
        \\  mut def bump() -> Void
        \\    @n += 1
        \\  end
        \\end
        \\def main() -> I32
        \\  const c = Counter.new(0)
        \\  c.bump()
        \\  0
        \\end
    , error.ImmutableMutation);

    // 3. Calling 'mut def' on a temporary rvalue rejected
    try expectRejects(
        \\struct Counter
        \\  n: I64
        \\  mut def bump() -> Void
        \\    @n += 1
        \\  end
        \\end
        \\def main() -> I32
        \\  Counter.new(0).bump()
        \\  0
        \\end
    , error.ImmutableMutation);

    // 4. Calling 'mut def' on an immutable struct parameter rejected
    try expectRejects(
        \\struct Counter
        \\  n: I64
        \\  mut def bump() -> Void
        \\    @n += 1
        \\  end
        \\end
        \\def bad(c: Counter) -> Void
        \\  c.bump()
        \\end
        \\def main() -> I32
        \\  0
        \\end
    , error.ImmutableMutation);

    // 5. Multi-level Ptr[Ptr[T]] does NOT implicitly chain auto-deref
    try expectRejects(
        \\struct Box
        \\  v: I64
        \\end
        \\def read_pp(pp: Ptr[Ptr[Box]]) -> I64
        \\  pp.v
        \\end
        \\def main() -> I32
        \\  0
        \\end
    , error.UndefinedSymbol);
}

test "end-to-end native: examples/hello.hl and examples/control_flow.hl" {
    const h_src = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "examples/hello.hl", std.testing.allocator, .limited(1024 * 1024));
    defer std.testing.allocator.free(h_src);
    const h_out = try compileAndRun(h_src, "hello");
    defer std.testing.allocator.free(h_out.stdout);
    try std.testing.expectEqual(@as(u8, 0), h_out.code);
    try std.testing.expectEqualStrings("Hello from H! 6 * 7 = 42\n", h_out.stdout);

    const cf_src = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "examples/control_flow.hl", std.testing.allocator, .limited(1024 * 1024));
    defer std.testing.allocator.free(cf_src);
    const cf_out = try compileAndRun(cf_src, "control_flow");
    defer std.testing.allocator.free(cf_out.stdout);
    try std.testing.expectEqual(@as(u8, 0), cf_out.code);
    try std.testing.expectEqualStrings("chained=25\nfound=8\nfallback=-1, resolved_flag=false\n", cf_out.stdout);
}

test "end-to-end native: spec Example 2 (examples/vec2.hl) and Example 4 (examples/arena_printf.hl)" {
    const v_src = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "examples/vec2.hl", std.testing.allocator, .limited(1024 * 1024));
    defer std.testing.allocator.free(v_src);
    const v_out = try compileAndRun(v_src, "vec2");
    defer std.testing.allocator.free(v_out.stdout);
    try std.testing.expectEqual(@as(u8, 0), v_out.code);
    try std.testing.expectEqualStrings("a . b = 22\n", v_out.stdout);

    const a_src = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "examples/arena_printf.hl", std.testing.allocator, .limited(1024 * 1024));
    defer std.testing.allocator.free(a_src);
    const a_out = try compileAndRun(a_src, "arena_printf");
    defer std.testing.allocator.free(a_out.stdout);
    try std.testing.expectEqual(@as(u8, 0), a_out.code);
    try std.testing.expectEqualStrings("packet id=7 score=98.5\n", a_out.stdout);
}

test "end-to-end native: >16B const-ptr struct passing, method shadowing UFCS, Heap.alloc + LIFO defer, and .*" {
    const src =
        \\extern "C" def printf(fmt: Ptr[U8], ...) -> I32
        \\
        \\# 32-byte struct (> 16B -> passed by hidden const-pointer without copying)
        \\struct Mat2
        \\  m00: F64
        \\  m01: F64
        \\  m10: F64
        \\  m11: F64
        \\
        \\  @[nogc]
        \\  def trace() -> F64
        \\    @m00 + @m11
        \\  end
        \\end
        \\
        \\# Free function of the same name; member method Mat2.trace must shadow this!
        \\@[nogc]
        \\def trace(m: Mat2) -> F64
        \\  999.0
        \\end
        \\
        \\@[nogc]
        \\def sum_trace(m: Mat2) -> F64
        \\  m.trace
        \\end
        \\
        \\@[nogc]
        \\def manual_test() -> I64
        \\  p = Heap.alloc[I64]()
        \\  defer Heap.free(p)
        \\  defer printf("defer-1\n")
        \\  defer printf("defer-2\n")
        \\  p.* = 123
        \\  p.*
        \\end
        \\
        \\def main() -> I32
        \\  mat = Mat2.new(10.0, 1.0, 2.0, 25.0)
        \\  t = sum_trace(mat)
        \\  v = manual_test()
        \\  printf("trace=%.0f manual=%lld\n", t, v)
        \\  0
        \\end
    ;
    const out = try compileAndRun(src, "large_struct_defer");
    defer std.testing.allocator.free(out.stdout);
    try std.testing.expectEqual(@as(u8, 0), out.code);
    try std.testing.expectEqualStrings("defer-2\ndefer-1\ntrace=35 manual=123\n", out.stdout);
}

test "class @[nogc] rules, Fn callback @[nogc] enforcement, and '&.' safe navigation checks" {
    // 1. Class allocation forbidden inside @[nogc] (SPEC.md §3.5 #2)
    try expectRejects(
        \\class Node
        \\  val: I64
        \\end
        \\@[nogc]
        \\def bad() -> I32
        \\  n = Node.new(1)
        \\  0
        \\end
        \\def main() -> I32
        \\  0
        \\end
    , error.NoGcViolation);

    // 2. Calling non-@[nogc] Fn callback inside @[nogc] rejected (SPEC.md §3.5 #1)
    try expectRejects(
        \\@[nogc]
        \\def run_fast(x: I64, cb: Fn(I64) -> I64) -> I64
        \\  cb(x)
        \\end
        \\def main() -> I32
        \\  0
        \\end
    , error.NoGcViolation);

    // 3. Passing non-@[nogc] &fn where @[nogc] Fn is required rejected
    try expectRejects(
        \\def gc_fn(x: I64) -> I64
        \\  x + 1
        \\end
        \\@[nogc]
        \\def run_fast(x: I64, cb: @[nogc] Fn(I64) -> I64) -> I64
        \\  cb(x)
        \\end
        \\def main() -> I32
        \\  _ = run_fast(5, &gc_fn)
        \\  0
        \\end
    , error.NoGcViolation);

    // 4. Safe navigation '&.' on non-nullable value rejected
    try expectRejects(
        \\class Player
        \\  score: I64
        \\end
        \\def main() -> I32
        \\  p = Player.new(10)
        \\  x = p&.score ?? 0
        \\  0
        \\end
    , error.TypeMismatch);

    // 5. Unguarded '.' access on nullable Class? rejected
    try expectRejects(
        \\class Player
        \\  score: I64
        \\end
        \\def main() -> I32
        \\  p: Player? = nil
        \\  x = p.score
        \\  0
        \\end
    , error.TypeMismatch);

    // 6. Field assignment through 'const' class binding rejected
    try expectRejects(
        \\class Player
        \\  score: I64
        \\end
        \\def main() -> I32
        \\  const p = Player.new(10)
        \\  p.score = 20
        \\  0
        \\end
    , error.ImmutableMutation);
}

test "end-to-end native: spec Example 1 (examples/chaining_fn.hl), GC class, and safe navigation" {
    const c1_src = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "examples/chaining_fn.hl", std.testing.allocator, .limited(1024 * 1024));
    defer std.testing.allocator.free(c1_src);
    const c1_out = try compileAndRun(c1_src, "chaining_fn");
    defer std.testing.allocator.free(c1_out.stdout);
    try std.testing.expectEqual(@as(u8, 0), c1_out.code);
    try std.testing.expectEqualStrings("total=100, in_bounds=true\n", c1_out.stdout);

    const cls_src = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "examples/classes_safe_nav.hl", std.testing.allocator, .limited(1024 * 1024));
    defer std.testing.allocator.free(cls_src);
    const cls_out = try compileAndRun(cls_src, "classes_safe_nav");
    defer std.testing.allocator.free(cls_out.stdout);
    try std.testing.expectEqual(@as(u8, 0), cls_out.code);
    try std.testing.expectEqualStrings("active=Lin:115, missing=none, mentor=Ada, none=no-mentor, fast=42\n", cls_out.stdout);

    // Verify safe navigation evaluates receiver expression at most once and supports nullable (Fn(...) -> R)?
    const single_eval_src =
        \\class Counter
        \\  hits: I64
        \\  def next_opt() -> Counter?
        \\    @hits += 1
        \\    self
        \\  end
        \\end
        \\
        \\def inc(x: I64) -> I64
        \\  x + 1
        \\end
        \\
        \\def main() -> I32
        \\  c = Counter.new(0)
        \\  v = c.next_opt()&.hits ?? -1
        \\  cb: (Fn(I64) -> I64)? = &inc
        \\  res = 0
        \\  if cb != nil
        \\    res = cb(v)
        \\  end
        \\  if c.hits == 1 and res == 2
        \\    puts("single-eval ok")
        \\  end
        \\  0
        \\end
    ;
    const se_out = try compileAndRun(single_eval_src, "safe_nav_single_eval");
    defer std.testing.allocator.free(se_out.stdout);
    try std.testing.expectEqual(@as(u8, 0), se_out.code);
    try std.testing.expectEqualStrings("single-eval ok\n", se_out.stdout);
}
