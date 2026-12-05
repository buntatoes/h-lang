const std = @import("std");

const LlvmInfo = struct {
    lib_name: []const u8,
    lib_dir: ?[]const u8,
};

fn isDefaultLibDir(dir: []const u8) bool {
    return std.mem.eql(u8, dir, "/usr/lib") or
        std.mem.eql(u8, dir, "/usr/lib64") or
        std.mem.eql(u8, dir, "/usr/lib/x86_64-linux-gnu") or
        std.mem.eql(u8, dir, "/usr/lib/aarch64-linux-gnu");
}

fn detectLlvm(b: *std.Build) LlvmInfo {
    const opt_lib = b.option([]const u8, "llvm-lib", "LLVM shared library name (e.g. LLVM-23, LLVM-20, LLVM)");
    const opt_dir = b.option([]const u8, "llvm-libdir", "Directory containing the LLVM shared library");
    if (opt_lib) |lib_name| {
        return .{ .lib_name = lib_name, .lib_dir = opt_dir };
    }

    const candidates = [_][]const u8{
        "llvm-config-23",
        "llvm-config-22",
        "llvm-config-21",
        "llvm-config-20",
        "llvm-config-19",
        "llvm-config",
    };
    for (candidates) |tool| {
        var code: u8 = 0;
        const ver_raw = b.runAllowFail(&.{ tool, "--version" }, &code, .ignore) catch continue;
        const ver = std.mem.trim(u8, ver_raw, " \t\r\n");
        const dot = std.mem.indexOfScalar(u8, ver, '.') orelse ver.len;
        const major = ver[0..dot];
        if (major.len == 0) continue;

        var dir_code: u8 = 0;
        const lib_dir: ?[]const u8 = if (opt_dir) |d| d else blk: {
            const raw = b.runAllowFail(&.{ tool, "--libdir" }, &dir_code, .ignore) catch break :blk null;
            const trimmed = std.mem.trim(u8, raw, " \t\r\n");
            if (trimmed.len == 0 or isDefaultLibDir(trimmed)) break :blk null;
            break :blk trimmed;
        };
        return .{
            .lib_name = b.fmt("LLVM-{s}", .{major}),
            .lib_dir = lib_dir,
        };
    }

    return .{ .lib_name = "LLVM", .lib_dir = opt_dir };
}

fn linkLlvmModule(mod: *std.Build.Module, llvm: LlvmInfo) void {
    if (llvm.lib_dir) |dir| {
        mod.addLibraryPath(.{ .cwd_relative = dir });
        mod.addRPath(.{ .cwd_relative = dir });
    }
    mod.linkSystemLibrary(llvm.lib_name, .{});
}

fn addLlvmLinkArgs(b: *std.Build, cmd: *std.Build.Step.Run, llvm: LlvmInfo) void {
    if (llvm.lib_dir) |dir| {
        cmd.addArg(b.fmt("-L{s}", .{dir}));
        cmd.addArg(b.fmt("-Wl,-rpath,{s}", .{dir}));
    }
    cmd.addArg(b.fmt("-l{s}", .{llvm.lib_name}));
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const llvm = detectLlvm(b);

    const build_options = b.addOptions();
    build_options.addOption([]const u8, "llvm_lib", llvm.lib_name);
    build_options.addOption([]const u8, "llvm_libdir", llvm.lib_dir orelse "");

    // Minimal C runtime archive used by the bootstrap seed compiler.
    const runtime_mod = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    runtime_mod.addIncludePath(b.path("runtime"));
    runtime_mod.addCSourceFile(.{
        .file = b.path("runtime/hl_runtime.c"),
        .flags = &.{ "-std=c11", "-Wall", "-Wextra", "-fno-sanitize=undefined" },
    });
    runtime_mod.addCSourceFile(.{
        .file = b.path("runtime/hl_os.c"),
        .flags = &.{ "-std=c11", "-Wall", "-Wextra", "-fno-sanitize=undefined" },
    });

    const runtime_lib = b.addLibrary(.{
        .name = "hl_runtime",
        .root_module = runtime_mod,
        .linkage = .static,
    });
    b.installArtifact(runtime_lib);

    // Bootstrap seed H compiler (hlc).
    const hlc_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    linkLlvmModule(hlc_mod, llvm);

    const hlc_exe = b.addExecutable(.{
        .name = "hlc",
        .root_module = hlc_mod,
    });
    b.installArtifact(hlc_exe);

    const test_mod = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    test_mod.addOptions("build_options", build_options);
    linkLlvmModule(test_mod, llvm);
    test_mod.linkLibrary(runtime_lib);

    const unit_tests = b.addTest(.{ .root_module = test_mod });
    const run_tests = b.addRunArtifact(unit_tests);
    run_tests.has_side_effects = true;
    run_tests.step.dependOn(b.getInstallStep());

    const test_step = b.step("test", "Run H compiler and runtime tests");
    test_step.dependOn(&run_tests.step);

    // Self-hosted compiler + pure-H runtime build (`zig build self-host`).
    const build_hlc_self = b.addSystemCommand(&.{
        "./zig-out/bin/hlc",
        "compiler/main.hl",
    });
    addLlvmLinkArgs(b, build_hlc_self, llvm);
    build_hlc_self.addArgs(&.{ "-o", "zig-out/bin/hlc-self" });
    build_hlc_self.step.dependOn(b.getInstallStep());

    const build_rt_gc = b.addSystemCommand(&.{
        "./zig-out/bin/hlc-self",
        "-c",
        "runtime/hl_gc.hl",
        "-o",
        "zig-out/lib/hl_gc.o",
    });
    build_rt_gc.step.dependOn(&build_hlc_self.step);

    const build_rt_core = b.addSystemCommand(&.{
        "./zig-out/bin/hlc-self",
        "-c",
        "runtime/hl_runtime.hl",
        "-o",
        "zig-out/lib/hl_runtime_core.o",
    });
    build_rt_core.step.dependOn(&build_hlc_self.step);

    const build_rt_os = b.addSystemCommand(&.{
        "gcc",
        "-std=c11",
        "-O2",
        "-Wall",
        "-Wextra",
        "-Iruntime",
        "-c",
        "runtime/hl_os.c",
        "-o",
        "zig-out/lib/hl_os.o",
    });
    build_rt_os.step.dependOn(b.getInstallStep());

    const build_rt_h = b.addSystemCommand(&.{
        "gcc",
        "-r",
        "-nostdlib",
        "zig-out/lib/hl_gc.o",
        "zig-out/lib/hl_runtime_core.o",
        "zig-out/lib/hl_os.o",
        "-o",
        "zig-out/lib/libhl_runtime_h.o",
    });
    build_rt_h.step.dependOn(&build_rt_gc.step);
    build_rt_h.step.dependOn(&build_rt_core.step);
    build_rt_h.step.dependOn(&build_rt_os.step);

    const build_hlc_pure = b.addSystemCommand(&.{
        "./zig-out/bin/hlc-self",
        "compiler/",
    });
    addLlvmLinkArgs(b, build_hlc_pure, llvm);
    build_hlc_pure.addArgs(&.{
        "--runtime",
        "zig-out/lib/libhl_runtime_h.o",
        "-o",
        "zig-out/bin/hlc-pure",
    });
    build_hlc_pure.step.dependOn(&build_rt_h.step);

    const self_host_step = b.step("self-host", "Build the self-hosted H compiler and pure-H runtime");
    self_host_step.dependOn(&build_hlc_pure.step);

    // Fixed-point self-hosting verification (`zig build fixed-point`).
    const build_hlc_pure2 = b.addSystemCommand(&.{
        "./zig-out/bin/hlc-pure",
        "compiler/",
    });
    addLlvmLinkArgs(b, build_hlc_pure2, llvm);
    build_hlc_pure2.addArgs(&.{
        "--runtime",
        "zig-out/lib/libhl_runtime_h.o",
        "-o",
        "zig-out/bin/hlc-pure2",
    });
    build_hlc_pure2.step.dependOn(self_host_step);

    const cmp_fixed = b.addSystemCommand(&.{
        "cmp",
        "zig-out/bin/hlc-pure",
        "zig-out/bin/hlc-pure2",
    });
    cmp_fixed.step.dependOn(&build_hlc_pure2.step);

    const fixed_point_step = b.step("fixed-point", "Verify bit-for-bit fixed-point compilation of hlc-pure");
    fixed_point_step.dependOn(&cmp_fixed.step);

    // Pure-H developer tools (`zig build tools`).
    const build_bindgen = b.addSystemCommand(&.{
        "./zig-out/bin/hlc-pure",
        "tools/hl_bindgen_cpp.hl",
        "--runtime",
        "zig-out/lib/libhl_runtime_h.o",
        "-o",
        "zig-out/bin/hl-bindgen-cpp",
    });
    build_bindgen.step.dependOn(self_host_step);

    const build_hlfmt = b.addSystemCommand(&.{
        "./zig-out/bin/hlc-pure",
        "tools/hlfmt.hl",
        "--runtime",
        "zig-out/lib/libhl_runtime_h.o",
        "-o",
        "zig-out/bin/hlfmt",
    });
    build_hlfmt.step.dependOn(self_host_step);

    const build_hl_lsp = b.addSystemCommand(&.{
        "./zig-out/bin/hlc-pure",
        "tools/hl_lsp.hl",
        "--runtime",
        "zig-out/lib/libhl_runtime_h.o",
        "-o",
        "zig-out/bin/hl-lsp",
    });
    build_hl_lsp.step.dependOn(self_host_step);

    const build_hlcheck = b.addSystemCommand(&.{
        "./zig-out/bin/hlc-pure",
        "build",
        "apps/hlcheck",
        "--runtime",
        "zig-out/lib/libhl_runtime_h.o",
        "-o",
        "zig-out/bin/hlcheck",
    });
    build_hlcheck.step.dependOn(self_host_step);

    const build_hlrun = b.addSystemCommand(&.{
        "./zig-out/bin/hlc-pure",
        "build",
        "apps/hlrun",
        "--runtime",
        "zig-out/lib/libhl_runtime_h.o",
        "-o",
        "zig-out/bin/hlrun",
    });
    build_hlrun.step.dependOn(self_host_step);

    const tools_step = b.step("tools", "Build pure-H tools and apps (hl-bindgen-cpp, hlfmt, hl-lsp, hlcheck, hlrun)");
    tools_step.dependOn(&build_bindgen.step);
    tools_step.dependOn(&build_hlfmt.step);
    tools_step.dependOn(&build_hl_lsp.step);
    tools_step.dependOn(&build_hlcheck.step);
    tools_step.dependOn(&build_hlrun.step);

    // Native pure-H test suite (`zig build htest`).
    const run_htest = b.addSystemCommand(&.{
        "./zig-out/bin/hlc-pure",
        "test",
        "tests/",
        "--runtime",
        "zig-out/lib/libhl_runtime_h.o",
    });
    run_htest.step.dependOn(self_host_step);

    const run_hlcheck_test = b.addSystemCommand(&.{
        "./zig-out/bin/hlc-pure",
        "test",
        "apps/hlcheck/",
        "--runtime",
        "zig-out/lib/libhl_runtime_h.o",
    });
    run_hlcheck_test.step.dependOn(&run_htest.step);

    const run_hlrun_test = b.addSystemCommand(&.{
        "./zig-out/bin/hlc-pure",
        "test",
        "apps/hlrun/",
        "--runtime",
        "zig-out/lib/libhl_runtime_h.o",
    });
    run_hlrun_test.step.dependOn(&run_hlcheck_test.step);

    const htest_step = b.step("htest", "Run the native pure-H test suites via hlc-pure test");
    htest_step.dependOn(&run_hlrun_test.step);
}
