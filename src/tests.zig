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

test "collections @[nogc] enforcement, StaticArray sizing, and immutability rules" {
    // 1. GC array literal forbidden inside @[nogc] (SPEC.md §3.5 #4)
    try expectRejects(
        \\@[nogc]
        \\def bad() -> I32
        \\  xs = [1, 2, 3]
        \\  0
        \\end
        \\def main() -> I32
        \\  0
        \\end
    , error.NoGcViolation);

    // 2. Array[T].new() forbidden inside @[nogc]
    try expectRejects(
        \\@[nogc]
        \\def bad() -> I32
        \\  xs = Array[I64].new()
        \\  0
        \\end
        \\def main() -> I32
        \\  0
        \\end
    , error.NoGcViolation);

    // 3. Array.push forbidden inside @[nogc]
    try expectRejects(
        \\@[nogc]
        \\def bad(xs: Array[I64]) -> Void
        \\  xs.push(1)
        \\end
        \\def main() -> I32
        \\  0
        \\end
    , error.NoGcViolation);

    // 4. String '+' concatenation forbidden inside @[nogc] (SPEC.md §3.5 #3)
    try expectRejects(
        \\@[nogc]
        \\def bad() -> String
        \\  "a" + "b"
        \\end
        \\def main() -> I32
        \\  0
        \\end
    , error.NoGcViolation);

    // 5. Slice[U8].to_string forbidden inside @[nogc]
    try expectRejects(
        \\@[nogc]
        \\def bad(s: String) -> String
        \\  s.slice(0, 1).to_string
        \\end
        \\def main() -> I32
        \\  0
        \\end
    , error.NoGcViolation);

    // 6. StaticArray literal element count mismatch rejected
    try expectRejects(
        \\def main() -> I32
        \\  a: StaticArray[I32, 3] = [1, 2]
        \\  0
        \\end
    , error.InvalidArgCount);

    // 7. Mutating const StaticArray element rejected
    try expectRejects(
        \\def main() -> I32
        \\  const a: StaticArray[I32, 2] = [1, 2]
        \\  a[0] = 9
        \\  0
        \\end
    , error.ImmutableMutation);

    // 8. Mutating String by index rejected (String is immutable, SPEC.md §3.4)
    try expectRejects(
        \\def main() -> I32
        \\  s = "abc"
        \\  s[0] = 65
        \\  0
        \\end
    , error.ImmutableMutation);

    // 9. Calling push on const Array binding rejected
    try expectRejects(
        \\def main() -> I32
        \\  const a = [1, 2]
        \\  a.push(3)
        \\  0
        \\end
    , error.ImmutableMutation);
}

test "end-to-end native: collections (StaticArray, Slice, Array, String.slice, arena.alloc_slice)" {
    const c_src = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "examples/collections.hl", std.testing.allocator, .limited(1024 * 1024));
    defer std.testing.allocator.free(c_src);
    const c_out = try compileAndRun(c_src, "collections");
    defer std.testing.allocator.free(c_out.stdout);
    try std.testing.expectEqual(@as(u8, 0), c_out.code);
    try std.testing.expectEqualStrings(
        "nogc sum=120 slice=world len=5\narr_sum=19, last=5, empty_pop=-99, sub=H!\n",
        c_out.stdout,
    );

    // Verify >16B StaticArray const-ptr passing, StaticArray.zero(), and String byte indexing
    const sa_src =
        \\@[nogc]
        \\def sum4(a: StaticArray[I64, 4]) -> I64
        \\  a[0] + a[1] + a[2] + a[3]
        \\end
        \\
        \\def main() -> I32
        \\  z = StaticArray[I64, 4].zero()
        \\  z[1] = 15
        \\  z[3] = 27
        \\  b = "H!"[0]
        \\  puts("sum4=#{sum4(z)}, byte=#{b}, len=#{z.len}")
        \\  0
        \\end
    ;
    const sa_out = try compileAndRun(sa_src, "static_array_large");
    defer std.testing.allocator.free(sa_out.stdout);
    try std.testing.expectEqual(@as(u8, 0), sa_out.code);
    try std.testing.expectEqualStrings("sum4=42, byte=72, len=4\n", sa_out.stdout);

    // Verify out-of-bounds index triggers runtime panic (non-zero abort)
    const oob_src =
        \\def main() -> I32
        \\  xs = [1, 2, 3]
        \\  _ = xs[5]
        \\  0
        \\end
    ;
    const oob_out = try compileAndRun(oob_src, "bounds_panic");
    defer std.testing.allocator.free(oob_out.stdout);
    try std.testing.expect(oob_out.code != 0);
}

fn expectRejectsVirtual(source: []const u8, virtual_mods: []const compiler.VirtualModule, expected_err: anyerror) !void {
    var arena_impl = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_impl.deinit();
    var diag: ?compiler.Diagnostic = null;
    const res = compiler.checkSourceWithVirtual(arena_impl.allocator(), source, virtual_mods, &diag);
    try std.testing.expectError(expected_err, res);
}

fn compileFileAndRun(src_path: []const u8, tag: []const u8) !struct { code: u8, stdout: []u8 } {
    var arena_impl = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_impl.deinit();
    const arena = arena_impl.allocator();
    const io = std.testing.io;

    const obj_path = try std.fmt.allocPrintSentinel(arena, "/tmp/hl_tf_{s}.o", .{tag}, 0);
    const bin_path = try std.fmt.allocPrint(arena, "/tmp/hl_tf_{s}", .{tag});
    defer std.Io.Dir.deleteFileAbsolute(io, obj_path) catch {};
    defer std.Io.Dir.deleteFileAbsolute(io, bin_path) catch {};

    switch (compiler.compileFile(arena, io, src_path, obj_path, .o2)) {
        .ok_obj => {},
        .err => |d| {
            std.debug.print("compileFile failed [{s}] {s}:{d}:{d}: {s}\n", .{ d.stage, d.file orelse src_path, d.line, d.col, d.message });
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

test "closures @[nogc] rules, yield checks, and multi-module ambiguity / cycle enforcement" {
    // 1. Capturing closure forbidden inside @[nogc] (SPEC.md §3.5 #5)
    try expectRejects(
        \\@[nogc]
        \\def bad(k: I64) -> I64
        \\  f = fn(x: I64) -> I64 do x + k end
        \\  0
        \\end
        \\def main() -> I32
        \\  0
        \\end
    , error.NoGcViolation);

    // 2. Passing capturing closure where @[nogc] Fn is required rejected
    try expectRejects(
        \\@[nogc]
        \\def run_fast(x: I64, cb: @[nogc] Fn(I64) -> I64) -> I64
        \\  cb(x)
        \\end
        \\def main() -> I32
        \\  k = 5
        \\  _ = run_fast(10, fn(x: I64) -> I64 do x + k end)
        \\  0
        \\end
    , error.NoGcViolation);

    // 3. Reassigning captured outer variable inside fn(...) rejected
    try expectRejects(
        \\def main() -> I32
        \\  k = 1
        \\  f = fn(x: I64) -> I64 do
        \\    k = x
        \\    k
        \\  end
        \\  _ = f(2)
        \\  0
        \\end
    , error.ConstReassign);

    // 4. Calling yield function without a 'do' block rejected
    try expectRejects(
        \\def gen(n: I64) -> Void
        \\  yield(n)
        \\end
        \\def main() -> I32
        \\  gen(5)
        \\  0
        \\end
    , error.TypeMismatch);

    // 5. Ambiguous multi-module UFCS rejected (SPEC.md §3.6)
    const amb_mods = [_]compiler.VirtualModule{
        .{ .path = "alpha.hl", .source = "def transform(n: I64) -> I64\n  n + 1\nend\n" },
        .{ .path = "beta.hl", .source = "def transform(n: I64) -> I64\n  n * 2\nend\n" },
    };
    try expectRejectsVirtual(
        \\import alpha
        \\import beta
        \\def main() -> I32
        \\  _ = 10.transform
        \\  0
        \\end
    , &amb_mods, error.AmbiguousSymbol);

    // 6. Ambiguous unqualified call across modules rejected
    try expectRejectsVirtual(
        \\import alpha
        \\import beta
        \\def main() -> I32
        \\  _ = transform(10)
        \\  0
        \\end
    , &amb_mods, error.AmbiguousSymbol);

    // 7. Cyclic module import rejected
    const cyc_mods = [_]compiler.VirtualModule{
        .{ .path = "a.hl", .source = "import b\ndef fa() -> I64\n  1\nend\n" },
        .{ .path = "b.hl", .source = "import a\ndef fb() -> I64\n  2\nend\n" },
    };
    try expectRejectsVirtual(
        \\import a
        \\def main() -> I32
        \\  0
        \\end
    , &cyc_mods, error.CyclicImport);

    // 8. Missing module rejected
    try expectRejectsVirtual(
        \\import does_not_exist
        \\def main() -> I32
        \\  0
        \\end
    , &.{}, error.ModuleNotFound);
}

test "end-to-end native: blocks, closures (stateless & capturing), nested capture, and multi-file modules" {
    const bc_src = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "examples/blocks_closures.hl", std.testing.allocator, .limited(1024 * 1024));
    defer std.testing.allocator.free(bc_src);
    const bc_out = try compileAndRun(bc_src, "blocks_closures");
    defer std.testing.allocator.free(bc_out.stdout);
    try std.testing.expectEqual(@as(u8, 0), bc_out.code);
    try std.testing.expectEqualStrings("fast=139, add7_twice=24, closure_sum=18\n", bc_out.stdout);

    // Nested closures capturing grandparent variable + early return from inlined `each do` block
    const nested_src =
        \\def find_first_gt(xs: Slice[I64], target: I64) -> I64?
        \\  xs.each do |v|
        \\    if v > target
        \\      return v
        \\    end
        \\  end
        \\  nil
        \\end
        \\
        \\def make_nested(a: I64) -> Fn(I64) -> Fn(I64) -> I64
        \\  fn(b: I64) -> Fn(I64) -> I64 do
        \\    fn(c: I64) -> I64 do
        \\      a + b + c
        \\    end
        \\  end
        \\end
        \\
        \\def main() -> I32
        \\  f1 = make_nested(100)
        \\  f2 = f1(20)
        \\  sum = f2(3)
        \\  arr = [2, 5, 9, 12]
        \\  hit = find_first_gt(arr.as_slice, 6) ?? -1
        \\  puts("nested=#{sum}, hit=#{hit}")
        \\  0
        \\end
    ;
    const n_out = try compileAndRun(nested_src, "nested_closure_return");
    defer std.testing.allocator.free(n_out.stdout);
    try std.testing.expectEqual(@as(u8, 0), n_out.code);
    try std.testing.expectEqualStrings("nested=123, hit=9\n", n_out.stdout);

    // Real multi-file module import example on disk
    const mod_out = try compileFileAndRun("examples/modules/main.hl", "modules_main");
    defer std.testing.allocator.free(mod_out.stdout);
    try std.testing.expectEqual(@as(u8, 0), mod_out.code);
    try std.testing.expectEqualStrings("manhattan=7, a=20, b=100, ref=60, acc=120\n", mod_out.stdout);
}

fn compileFileWithLibsAndRun(src_path: []const u8, tag: []const u8, extra_libs: []const []const u8) !struct { code: u8, stdout: []u8 } {
    var arena_impl = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_impl.deinit();
    const arena = arena_impl.allocator();
    const io = std.testing.io;

    const obj_path = try std.fmt.allocPrintSentinel(arena, "/tmp/hl_tfl_{s}.o", .{tag}, 0);
    const bin_path = try std.fmt.allocPrint(arena, "/tmp/hl_tfl_{s}", .{tag});
    defer std.Io.Dir.deleteFileAbsolute(io, obj_path) catch {};
    defer std.Io.Dir.deleteFileAbsolute(io, bin_path) catch {};

    switch (compiler.compileFile(arena, io, src_path, obj_path, .o2)) {
        .ok_obj => {},
        .err => |d| {
            std.debug.print("compileFile failed [{s}] {s}:{d}:{d}: {s}\n", .{ d.stage, d.file orelse src_path, d.line, d.col, d.message });
            return error.CompileFailed;
        },
        .ok_ir => unreachable,
    }

    try compiler.linkExecutableWithLibs(arena, io, obj_path, "zig-out/lib/libhl_runtime.a", bin_path, extra_libs);
    const res = try std.process.run(std.testing.allocator, io, .{ .argv = &.{bin_path} });
    defer std.testing.allocator.free(res.stderr);
    const code: u8 = switch (res.term) {
        .exited => |c| c,
        else => 255,
    };
    return .{ .code = code, .stdout = res.stdout };
}

test "enum exhaustiveness, duplicate variants, break/next outside loop, and Ptr[Void] deref checks" {
    // 1. Non-exhaustive enum match without 'else' rejected
    try expectRejects(
        \\enum Dir
        \\  up
        \\  down
        \\  left
        \\end
        \\def f(d: Dir) -> I64
        \\  match d
        \\  when .up
        \\    1
        \\  when .down
        \\    2
        \\  end
        \\end
        \\def main() -> I32
        \\  0
        \\end
    , error.NonExhaustiveMatch);

    // 2. Duplicate enum variant in match rejected
    try expectRejects(
        \\enum Dir
        \\  up
        \\  down
        \\end
        \\def f(d: Dir) -> I64
        \\  match d
        \\  when .up
        \\    1
        \\  when .up
        \\    2
        \\  when .down
        \\    3
        \\  end
        \\end
        \\def main() -> I32
        \\  0
        \\end
    , error.DuplicateSymbol);

    // 3. break outside loop rejected
    try expectRejects(
        \\def main() -> I32
        \\  break
        \\  0
        \\end
    , error.UnsupportedFeature);

    // 4. next outside loop rejected
    try expectRejects(
        \\def main() -> I32
        \\  next
        \\  0
        \\end
    , error.UnsupportedFeature);

    // 5. Dereferencing Ptr[Void] rejected
    try expectRejects(
        \\def bad(p: Ptr[Void]) -> Void
        \\  _ = p.*
        \\end
        \\def main() -> I32
        \\  0
        \\end
    , error.TypeMismatch);
}

test "end-to-end native: enum/match/bitwise/break/next and direct LLVM-C 23 IR emission from H" {
    const em_out = try compileFileAndRun("examples/enum_match.hl", "enum_match");
    defer std.testing.allocator.free(em_out.stdout);
    try std.testing.expectEqual(@as(u8, 0), em_out.code);
    try std.testing.expectEqualStrings("c=2 same=true id(score) int(42) op(plus) bits=17\n", em_out.stdout);

    // Verify defer cleanups fire on `break` and `next` + bitwise `~` + Ptr.as_ptr + Ptr.offset
    const loop_cleanup_src =
        \\extern "C" def printf(fmt: Ptr[U8], ...) -> I32
        \\
        \\@[nogc]
        \\def test_cleanups_and_ptrs() -> I32
        \\  i = 0
        \\  while i < 4
        \\    defer printf("d%lld,", i)
        \\    i += 1
        \\    if i == 2
        \\      next
        \\    end
        \\    if i == 3
        \\      break
        \\    end
        \\  end
        \\
        \\  with_arena(64) do |a|
        \\    sl = a.alloc_slice[I32](2)
        \\    sl[0] = 11
        \\    sl[1] = 29
        \\    vp = sl.ptr.as_ptr[Void]()
        \\    ip = vp.as_ptr[I32]()
        \\    v = ip.offset(1).*
        \\    inv = (~0.to_u8) & 0x0F.to_u8
        \\    printf("v=%d,inv=%u\n", v, inv.to_u32)
        \\  end
        \\  0
        \\end
        \\
        \\def main() -> I32
        \\  test_cleanups_and_ptrs()
        \\end
    ;
    const lc_out = try compileAndRun(loop_cleanup_src, "loop_cleanup_ptrs");
    defer std.testing.allocator.free(lc_out.stdout);
    try std.testing.expectEqual(@as(u8, 0), lc_out.code);
    try std.testing.expectEqualStrings("d1,d2,d3,v=29,inv=15\n", lc_out.stdout);

    // Direct LLVM-C 23 native code generation from an H program linked with -lLLVM-23!
    const llvm_out = try compileFileWithLibsAndRun("examples/llvm_c_ir.hl", "llvm_c_ir", &.{"-lLLVM-23"});
    defer std.testing.allocator.free(llvm_out.stdout);
    try std.testing.expectEqual(@as(u8, 0), llvm_out.code);
    try std.testing.expect(std.mem.indexOf(u8, llvm_out.stdout, "ModuleID = 'self_host_demo'") != null);
    try std.testing.expect(std.mem.indexOf(u8, llvm_out.stdout, "define i64 @add(i64 %0, i64 %1)") != null);
    try std.testing.expect(std.mem.indexOf(u8, llvm_out.stdout, "%sum = add i64 %0, %1") != null);
}
