const std = @import("std");
const compiler = @import("compiler.zig");

extern "c" fn fprintf(stream: *anyopaque, fmt: [*:0]const u8, ...) c_int;
extern "c" var stderr: *anyopaque;
extern "c" fn getpid() c_int;

fn eprint(comptime fmt: []const u8, args: anytype) void {
    var buf: [2048]u8 = undefined;
    const msg = std.fmt.bufPrintSentinel(&buf, fmt, args, 0) catch return;
    _ = fprintf(stderr, "%s", msg.ptr);
}

fn printUsage() void {
    eprint(
        \\Usage:
        \\  hlc <file.hl> [-o <out>] [-l<lib>...] [--run|-r] [--emit-llvm] [-O0|-O1|-O2|-O3]
        \\  hlc run <file.hl> [-l<lib>...]
        \\
    , .{});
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
    var output_path: ?[]const u8 = null;
    var runtime_path: ?[]const u8 = null;
    var emit_llvm = false;
    var run_after = false;
    var opt: compiler.OptLevel = .o2;
    var extra_libs: std.ArrayList([]const u8) = .empty;

    var i: usize = 1;
    if (i < args.len and std.mem.eql(u8, args[i], "run")) {
        run_after = true;
        i += 1;
    }

    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "-o") or std.mem.eql(u8, arg, "--output")) {
            i += 1;
            if (i >= args.len) {
                eprint("hlc: missing path after {s}\n", .{arg});
                return 1;
            }
            output_path = args[i];
        } else if (std.mem.startsWith(u8, arg, "-o") and arg.len > 2 and arg[1] == 'o' and arg[2] != '-') {
            output_path = arg[2..];
        } else if (std.mem.startsWith(u8, arg, "--output=")) {
            output_path = arg["--output=".len..];
        } else if (std.mem.eql(u8, arg, "--runtime")) {
            i += 1;
            if (i >= args.len) {
                eprint("hlc: missing path after --runtime\n", .{});
                return 1;
            }
            runtime_path = args[i];
        } else if (std.mem.eql(u8, arg, "--emit-llvm") or std.mem.eql(u8, arg, "-emit-llvm")) {
            emit_llvm = true;
        } else if (std.mem.eql(u8, arg, "--run") or std.mem.eql(u8, arg, "-run") or std.mem.eql(u8, arg, "-r")) {
            run_after = true;
        } else if (std.mem.eql(u8, arg, "-O0")) {
            opt = .o0;
        } else if (std.mem.eql(u8, arg, "-O1") or std.mem.eql(u8, arg, "-O2")) {
            opt = .o2;
        } else if (std.mem.eql(u8, arg, "-O3")) {
            opt = .o3;
        } else if (std.mem.startsWith(u8, arg, "-l") and arg.len > 2) {
            try extra_libs.append(allocator, arg);
        } else if (std.mem.eql(u8, arg, "-l")) {
            i += 1;
            if (i >= args.len) {
                eprint("hlc: missing library name after -l\n", .{});
                return 1;
            }
            try extra_libs.append(allocator, try std.fmt.allocPrint(allocator, "-l{s}", .{args[i]}));
        } else if (std.mem.startsWith(u8, arg, "-L") and arg.len > 2) {
            try extra_libs.append(allocator, arg);
        } else if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            printUsage();
            return 0;
        } else if (arg.len > 0 and arg[0] == '-') {
            eprint("hlc: unknown option '{s}'\n", .{arg});
            printUsage();
            return 1;
        } else {
            input_path = arg;
        }
    }

    const src_path = input_path orelse {
        printUsage();
        return 1;
    };

    if (emit_llvm) {
        switch (compiler.compileFile(allocator, init.io, src_path, null, opt)) {
            .ok_ir => |ir| {
                try std.Io.File.stdout().writeStreamingAll(init.io, ir);
                return 0;
            },
            .err => |d| {
                eprint("{s}:{d}:{d}: {s} error: {s}\n", .{ d.file orelse src_path, d.line, d.col, d.stage, d.message });
                return 1;
            },
            .ok_obj => unreachable,
        }
    }

    const temp_bin = (output_path == null and run_after);
    const final_out = output_path orelse if (temp_bin)
        try std.fmt.allocPrint(allocator, "/tmp/hl_run_{d}", .{getpid()})
    else
        "a.out";
    defer if (temp_bin) {
        std.Io.Dir.deleteFileAbsolute(init.io, final_out) catch {};
    };

    const obj_path = try std.fmt.allocPrintSentinel(allocator, "{s}.o", .{final_out}, 0);
    switch (compiler.compileFile(allocator, init.io, src_path, obj_path, opt)) {
        .ok_obj => {},
        .err => |d| {
            eprint("{s}:{d}:{d}: {s} error: {s}\n", .{ d.file orelse src_path, d.line, d.col, d.stage, d.message });
            return 1;
        },
        .ok_ir => unreachable,
    }
    defer {
        if (std.fs.path.isAbsolute(obj_path)) {
            std.Io.Dir.deleteFileAbsolute(init.io, obj_path) catch {};
        } else {
            std.Io.Dir.cwd().deleteFile(init.io, obj_path) catch {};
        }
    }

    const rt_lib = findRuntimeLib(allocator, init.io, runtime_path) catch {
        eprint("hlc: could not locate libhl_runtime.a (run zig build first)\n", .{});
        return 1;
    };

    compiler.linkExecutableWithLibs(allocator, init.io, obj_path, rt_lib, final_out, extra_libs.items) catch |err| {
        eprint("hlc: link failed: {s}\n", .{@errorName(err)});
        return 1;
    };

    if (run_after) {
        const exec_target = if (std.fs.path.dirname(final_out) == null)
            try std.fmt.allocPrint(allocator, "./{s}", .{final_out})
        else
            final_out;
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
