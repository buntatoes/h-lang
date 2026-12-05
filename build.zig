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

    // Stage 0 H-lang walking-skeleton compiler (hlc).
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
    run_tests.step.dependOn(b.getInstallStep());

    const test_step = b.step("test", "Run H-lang walking skeleton tests");
    test_step.dependOn(&run_tests.step);
}
