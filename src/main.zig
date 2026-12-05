// Minimal bootstrap seed CLI driver for compiling compiler/main.hl.

const std = @import("std");
const compiler = @import("compiler.zig");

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
    } else |_| {}
    const cwd_rel = "zig-out/lib/libhl_runtime.a";
    if (std.Io.Dir.cwd().access(io, cwd_rel, .{})) |_| return cwd_rel else |_| {}
    return error.RuntimeLibraryNotFound;
}

pub fn main(init: std.process.Init) !u8 {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);

    var input_path: ?[]const u8 = null;
    var output_path: ?[]const u8 = null;
    var runtime_path: ?[]const u8 = null;
    var opt: compiler.OptLevel = .o2;
    var extra_libs: std.ArrayList([]const u8) = .empty;

    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "-o") or std.mem.eql(u8, arg, "--output")) {
            i += 1;
            if (i >= args.len) {
                eprint("hlc: missing path after {s}\n", .{arg});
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
        } else if (std.mem.eql(u8, arg, "-O0")) {
            opt = .o0;
        } else if (std.mem.eql(u8, arg, "-O1") or std.mem.eql(u8, arg, "-O2")) {
            opt = .o2;
        } else if (std.mem.eql(u8, arg, "-O3")) {
            opt = .o3;
        } else if ((std.mem.startsWith(u8, arg, "-l") or std.mem.startsWith(u8, arg, "-L")) and arg.len > 2) {
            try extra_libs.append(allocator, arg);
        } else if (std.mem.startsWith(u8, arg, "-Wl,") and arg.len > 4) {
            try extra_libs.append(allocator, arg);
        } else if (arg.len > 0 and arg[0] == '-') {
            eprint("hlc: unknown option '{s}'\n", .{arg});
            return 1;
        } else {
            input_path = arg;
        }
    }

    const src_path = input_path orelse {
        eprint("Usage: hlc <file.hl> [-o <out>] [-l<lib>...] [-L<dir>...] [-Wl,...] [--runtime <path>]\n", .{});
        return 1;
    };
    const final_out = output_path orelse "a.out";
    const obj_path = try std.fmt.allocPrintSentinel(allocator, "{s}.o", .{final_out}, 0);

    switch (compiler.compileFile(allocator, init.io, src_path, obj_path, opt)) {
        .ok_obj => {},
        .err => |d| {
            eprint("{s}:{d}:{d}: {s} error: {s}\n", .{ d.file orelse src_path, d.line, d.col, d.stage, d.message });
            return 1;
        },
    }
    defer {
        if (std.fs.path.isAbsolute(obj_path)) {
            std.Io.Dir.deleteFileAbsolute(init.io, obj_path) catch {};
        } else {
            std.Io.Dir.cwd().deleteFile(init.io, obj_path) catch {};
        }
    }

    const rt_lib = findRuntimeLib(allocator, init.io, runtime_path) catch {
        eprint("hlc: could not locate libhl_runtime.a\n", .{});
        return 1;
    };
    compiler.linkExecutableWithLibs(allocator, init.io, obj_path, rt_lib, final_out, extra_libs.items) catch |err| {
        eprint("hlc: link failed: {s}\n", .{@errorName(err)});
        return 1;
    };
    return 0;
}
