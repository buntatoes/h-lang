const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Minimal C runtime archive linked into compiled .hl executables.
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
    runtime_mod.linkSystemLibrary("gc", .{});

    const runtime_lib = b.addLibrary(.{
        .name = "hl_runtime",
        .root_module = runtime_mod,
        .linkage = .static,
    });
    b.installArtifact(runtime_lib);

    // H compiler (hlc).
    const hlc_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    hlc_mod.linkSystemLibrary("LLVM-23", .{});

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
    test_mod.linkSystemLibrary("LLVM-23", .{});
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
        "-lLLVM-23",
        "-o",
        "zig-out/bin/hlc-self",
    });
    build_hlc_self.step.dependOn(b.getInstallStep());

    const build_rt_h = b.addSystemCommand(&.{
        "./zig-out/bin/hlc-self",
        "-c",
        "runtime/hl_runtime.hl",
        "-o",
        "zig-out/lib/libhl_runtime_h.o",
    });
    build_rt_h.step.dependOn(&build_hlc_self.step);

    const build_hlc_pure = b.addSystemCommand(&.{
        "./zig-out/bin/hlc-self",
        "compiler/",
        "-lLLVM-23",
        "--runtime",
        "zig-out/lib/libhl_runtime_h.o",
        "-o",
        "zig-out/bin/hlc-pure",
    });
    build_hlc_pure.step.dependOn(&build_rt_h.step);

    const self_host_step = b.step("self-host", "Build the self-hosted H compiler and pure-H runtime");
    self_host_step.dependOn(&build_hlc_pure.step);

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

    const tools_step = b.step("tools", "Build pure-H tools (hl-bindgen-cpp, hlfmt, hl-lsp)");
    tools_step.dependOn(&build_bindgen.step);
    tools_step.dependOn(&build_hlfmt.step);
    tools_step.dependOn(&build_hl_lsp.step);

    // Native pure-H test suite (`zig build htest`).
    const run_htest = b.addSystemCommand(&.{
        "./zig-out/bin/hlc-pure",
        "test",
        "tests/",
        "--runtime",
        "zig-out/lib/libhl_runtime_h.o",
    });
    run_htest.step.dependOn(self_host_step);

    const htest_step = b.step("htest", "Run the native pure-H test suite via hlc-pure test");
    htest_step.dependOn(&run_htest.step);
}
