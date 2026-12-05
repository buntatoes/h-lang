const std = @import("std");
const skeleton = @import("skeleton.zig");

extern "c" fn fprintf(stream: *anyopaque, fmt: [*:0]const u8, ...) c_int;
extern "c" var stderr: *anyopaque;

fn eprint(comptime fmt: []const u8, args: anytype) void {
    var buf: [2048]u8 = undefined;
    const msg = std.fmt.bufPrintSentinel(&buf, fmt, args, 0) catch return;
    _ = fprintf(stderr, "%s", msg.ptr);
}

fn findRuntimeLib(allocator: std.mem.Allocator, io: std.Io, explicit: ?[]const u8) ![]const u8 {
    if (explicit) |p| return p;

    if (std.process.executableDirPathAlloc(io, allocator)) |exe_dir| {
        const c1 = try std.fs.path.join(allocator, &.{ exe_dir, "..", "lib", "libhl_runtime.a" });
        if (std.Io.Dir.accessAbsolute(io, c1, .{})) |_| return c1 else |_| {}
        const c2 = try std.fs.path.join(allocator, &.{ exe_dir, "libhl_runtime.a" });
        if (std.Io.Dir.accessAbsolute(io, c2, .{})) |_| return c2 else |_| {}
    } else |_| {}

    const cwd_rel = "zig-out/lib/libhl_runtime.a";
    if (std.Io.Dir.cwd().access(io, cwd_rel, .{})) |_| return cwd_rel else |_| {}

    return error.RuntimeLibraryNotFound;
}

pub fn main(init: std.process.Init) !u8 {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);

    var input_path: ?[]const u8 = null;
    var output_path: []const u8 = "a.out";
    var runtime_path: ?[]const u8 = null;
    var emit_llvm = false;
    var run_after = false;

    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "-o")) {
            i += 1;
            if (i >= args.len) {
                eprint("hlc: missing path after -o\n", .{});
                return 1;
            }
            output_path = args[i];
        } else if (std.mem.eql(u8, arg, "--runtime")) {
            i += 1;
            if (i >= args.len) {
                eprint("hlc: missing path after --runtime\n", .{});
                return 1;
            }
            runtime_path = args[i];
        } else if (std.mem.eql(u8, arg, "--emit-llvm")) {
            emit_llvm = true;
        } else if (std.mem.eql(u8, arg, "--run")) {
            run_after = true;
        } else if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            eprint("Usage: hlc <file.hl> [-o <out>] [--emit-llvm] [--run] [--runtime <libhl_runtime.a>]\n", .{});
            return 0;
        } else if (arg[0] == '-') {
            eprint("hlc: unknown option '{s}'\n", .{arg});
            return 1;
        } else {
            input_path = arg;
        }
    }

    const src_path = input_path orelse {
        eprint("Usage: hlc <file.hl> [-o <out>] [--emit-llvm] [--run]\n", .{});
        return 1;
    };

    const source = std.Io.Dir.cwd().readFileAlloc(init.io, src_path, allocator, .limited(8 * 1024 * 1024)) catch |err| {
        eprint("hlc: cannot read '{s}': {s}\n", .{ src_path, @errorName(err) });
        return 1;
    };
    const mod_name = try allocator.dupeSentinel(u8, src_path, 0);

    if (emit_llvm) {
        switch (skeleton.compileSkeleton(allocator, mod_name, source, null)) {
            .ok_ir => |ir| {
                try std.Io.File.stdout().writeStreamingAll(init.io, ir);
                return 0;
            },
            .err => |e| {
                eprint("{s}:{d}: error: {s}\n", .{ src_path, e.line, e.message });
                return 1;
            },
            .ok_obj => unreachable,
        }
    }

    const obj_path = try std.fmt.allocPrintSentinel(allocator, "{s}.o", .{output_path}, 0);
    switch (skeleton.compileSkeleton(allocator, mod_name, source, obj_path)) {
        .ok_obj => {},
        .err => |e| {
            eprint("{s}:{d}: error: {s}\n", .{ src_path, e.line, e.message });
            return 1;
        },
        .ok_ir => unreachable,
    }
    defer std.Io.Dir.cwd().deleteFile(init.io, obj_path) catch {};

    const rt_lib = findRuntimeLib(allocator, init.io, runtime_path) catch {
        eprint("hlc: could not locate libhl_runtime.a (run zig build first)\n", .{});
        return 1;
    };

    skeleton.linkExecutable(allocator, init.io, obj_path, rt_lib, output_path) catch |err| {
        eprint("hlc: link failed: {s}\n", .{@errorName(err)});
        return 1;
    };

    if (run_after) {
        const exec_target = if (std.fs.path.dirname(output_path) == null)
            try std.fmt.allocPrint(allocator, "./{s}", .{output_path})
        else
            output_path;
        const res = try std.process.run(allocator, init.io, .{ .argv = &.{exec_target} });
        try std.Io.File.stdout().writeStreamingAll(init.io, res.stdout);
        if (res.stderr.len > 0) {
            try std.Io.File.stderr().writeStreamingAll(init.io, res.stderr);
        }
        return switch (res.term) {
            .exited => |code| code,
            else => 1,
        };
    }

    return 0;
}
