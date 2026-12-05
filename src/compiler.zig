const std = @import("std");
const ast = @import("ast.zig");
const lexer = @import("lexer.zig");
const parser = @import("parser.zig");
const typecheck = @import("typecheck.zig");
const codegen = @import("codegen.zig");

pub const OptLevel = codegen.OptLevel;

pub const ModuleLoadError = error{
    ModuleNotFound,
    CyclicImport,
    DuplicateImportAlias,
    OutOfMemory,
};

pub const VirtualModule = struct {
    path: []const u8,
    source: []const u8,
};

pub const Diagnostic = struct {
    stage: []const u8,
    message: []const u8,
    file: ?[]const u8 = null,
    line: u32 = 0,
    col: u32 = 0,
};

pub const CompileResult = union(enum) {
    ok_ir: []u8,
    ok_obj,
    err: Diagnostic,
};

const ModuleLoader = struct {
    arena: std.mem.Allocator,
    io: ?std.Io,
    virtual_mods: []const VirtualModule,
    loaded: std.StringHashMap(u32),
    visiting: std.StringHashMap(void),
    used_names: std.StringHashMap(void),
    modules: std.ArrayList(ast.Module) = .empty,
    out_diag: *?Diagnostic,

    fn init(arena: std.mem.Allocator, io: ?std.Io, virtual_mods: []const VirtualModule, out_diag: *?Diagnostic) ModuleLoader {
        return .{
            .arena = arena,
            .io = io,
            .virtual_mods = virtual_mods,
            .loaded = std.StringHashMap(u32).init(arena),
            .visiting = std.StringHashMap(void).init(arena),
            .used_names = std.StringHashMap(void).init(arena),
            .out_diag = out_diag,
        };
    }

    fn loadEntry(self: *ModuleLoader, entry_path: []const u8, entry_source: ?[]const u8) !ast.Program {
        _ = try self.loadOne(entry_path, entry_source, true);
        return .{ .modules = try self.modules.toOwnedSlice(self.arena) };
    }

    fn loadOne(self: *ModuleLoader, file_path: []const u8, explicit_src: ?[]const u8, is_entry: bool) !u32 {
        const norm = try std.fs.path.resolve(self.arena, &.{file_path});
        if (self.visiting.contains(norm)) {
            self.out_diag.* = .{
                .stage = "module",
                .message = "cyclic module import detected",
                .file = file_path,
            };
            return error.CyclicImport;
        }
        if (self.loaded.get(norm)) |existing_id| {
            return existing_id;
        }

        const source = if (explicit_src) |s|
            s
        else
            try self.readModuleSource(file_path, norm);

        var lex = lexer.Lexer.init(self.arena, source);
        defer lex.deinit();
        const tokens = lex.tokenizeAll() catch |err| {
            self.out_diag.* = .{
                .stage = "lexer",
                .message = lex.diag_msg orelse @errorName(err),
                .file = file_path,
                .line = lex.diag_line,
                .col = lex.diag_col,
            };
            return err;
        };

        var p = parser.Parser.init(self.arena, tokens);
        const parsed = p.parseFile() catch |err| {
            const sp = p.diag_span;
            self.out_diag.* = .{
                .stage = "parser",
                .message = p.diag_msg orelse @errorName(err),
                .file = file_path,
                .line = if (sp) |s| s.line else 0,
                .col = if (sp) |s| s.col else 0,
            };
            return err;
        };

        try self.visiting.put(norm, {});

        var resolved_imports: std.ArrayList(ast.ResolvedImport) = .empty;
        const parent_dir = std.fs.path.dirname(file_path) orelse ".";

        for (parsed.imports) |imp| {
            for (resolved_imports.items) |prev| {
                if (std.mem.eql(u8, prev.alias, imp.alias)) {
                    self.out_diag.* = .{
                        .stage = "module",
                        .message = "duplicate import alias in module",
                        .file = file_path,
                        .line = imp.span.line,
                        .col = imp.span.col,
                    };
                    return error.DuplicateImportAlias;
                }
            }
            const child_path = try self.resolveImportPath(parent_dir, imp.path, imp.span, file_path);
            const child_id = try self.loadOne(child_path, null, false);
            try resolved_imports.append(self.arena, .{
                .alias = imp.alias,
                .target_mod = child_id,
                .span = imp.span,
            });
        }

        _ = self.visiting.remove(norm);

        const mod_id: u32 = @intCast(self.modules.items.len);
        const mod_name = if (is_entry)
            "main"
        else
            try self.uniqueModName(file_path, mod_id);

        try self.modules.append(self.arena, .{
            .id = mod_id,
            .name = mod_name,
            .file_path = file_path,
            .is_entry = is_entry,
            .imports = try resolved_imports.toOwnedSlice(self.arena),
            .decls = parsed.decls,
        });
        try self.loaded.put(norm, mod_id);
        return mod_id;
    }

    fn uniqueModName(self: *ModuleLoader, file_path: []const u8, mod_id: u32) ![]const u8 {
        var stem = std.fs.path.basename(file_path);
        if (std.mem.endsWith(u8, stem, ".hl")) stem = stem[0 .. stem.len - 3];
        var clean = try self.arena.alloc(u8, stem.len);
        for (stem, 0..) |c, i| {
            clean[i] = if (std.ascii.isAlphanumeric(c) or c == '_') c else '_';
        }
        if (clean.len == 0 or std.mem.eql(u8, clean, "main") or self.used_names.contains(clean)) {
            const suffixed = try std.fmt.allocPrint(self.arena, "m{d}_{s}", .{ mod_id, clean });
            try self.used_names.put(suffixed, {});
            return suffixed;
        }
        try self.used_names.put(clean, {});
        return clean;
    }

    fn resolveImportPath(self: *ModuleLoader, parent_dir: []const u8, imp_path: []const u8, span: ast.Span, from_file: []const u8) ![]const u8 {
        const with_ext = if (std.mem.endsWith(u8, imp_path, ".hl"))
            imp_path
        else
            try std.fmt.allocPrint(self.arena, "{s}.hl", .{imp_path});

        const rel_cand = if (std.mem.eql(u8, parent_dir, "."))
            with_ext
        else
            try std.fs.path.join(self.arena, &.{ parent_dir, with_ext });

        if (self.findVirtual(rel_cand) != null or self.findVirtual(with_ext) != null) {
            return if (self.findVirtual(rel_cand) != null) rel_cand else with_ext;
        }

        if (self.io) |io| {
            if (fileExists(io, rel_cand)) return rel_cand;
            if (fileExists(io, with_ext)) return with_ext;
            const std_cand = try std.fmt.allocPrint(self.arena, "std/{s}", .{with_ext});
            if (fileExists(io, std_cand)) return std_cand;
        }

        self.out_diag.* = .{
            .stage = "module",
            .message = try std.fmt.allocPrint(self.arena, "imported module '{s}' not found", .{imp_path}),
            .file = from_file,
            .line = span.line,
            .col = span.col,
        };
        return error.ModuleNotFound;
    }

    fn findVirtual(self: *const ModuleLoader, path: []const u8) ?[]const u8 {
        for (self.virtual_mods) |vm| {
            if (std.mem.eql(u8, vm.path, path)) return vm.source;
        }
        return null;
    }

    fn readModuleSource(self: *ModuleLoader, raw_path: []const u8, norm_path: []const u8) ![]const u8 {
        if (self.findVirtual(raw_path)) |s| return s;
        if (self.findVirtual(norm_path)) |s| return s;
        if (self.io) |io| {
            return std.Io.Dir.cwd().readFileAlloc(io, raw_path, self.arena, .limited(16 * 1024 * 1024)) catch {
                self.out_diag.* = .{ .stage = "module", .message = "cannot read imported module", .file = raw_path };
                return error.ModuleNotFound;
            };
        }
        self.out_diag.* = .{ .stage = "module", .message = "imported module not found", .file = raw_path };
        return error.ModuleNotFound;
    }

    fn fileExists(io: std.Io, path: []const u8) bool {
        if (std.fs.path.isAbsolute(path)) {
            if (std.Io.Dir.accessAbsolute(io, path, .{})) |_| return true else |_| return false;
        }
        if (std.Io.Dir.cwd().access(io, path, .{})) |_| return true else |_| return false;
    }
};

pub fn checkSource(arena: std.mem.Allocator, source: []const u8, out_diag: *?Diagnostic) !typecheck.HProgram {
    return checkSourceWithVirtual(arena, source, &.{}, out_diag);
}

pub fn checkSourceWithVirtual(
    arena: std.mem.Allocator,
    source: []const u8,
    virtual_mods: []const VirtualModule,
    out_diag: *?Diagnostic,
) !typecheck.HProgram {
    var loader = ModuleLoader.init(arena, null, virtual_mods, out_diag);
    const prog = try loader.loadEntry("main.hl", source);
    return checkLoadedProgram(arena, prog, out_diag);
}

pub fn checkFile(arena: std.mem.Allocator, io: std.Io, entry_path: []const u8, out_diag: *?Diagnostic) !typecheck.HProgram {
    var loader = ModuleLoader.init(arena, io, &.{}, out_diag);
    const prog = try loader.loadEntry(entry_path, null);
    return checkLoadedProgram(arena, prog, out_diag);
}

fn checkLoadedProgram(arena: std.mem.Allocator, prog: ast.Program, out_diag: *?Diagnostic) !typecheck.HProgram {
    var tc = typecheck.TypeChecker.init(arena);
    return tc.check(prog) catch |err| {
        const sp = tc.diag_span;
        const dfile = if (tc.diag_mod) |mid| (if (mid < prog.modules.len and prog.modules[mid].file_path.len > 0) prog.modules[mid].file_path else null) else null;
        out_diag.* = .{
            .stage = "typecheck",
            .message = tc.diag_msg orelse @errorName(err),
            .file = dfile,
            .line = if (sp) |s| s.line else 0,
            .col = if (sp) |s| s.col else 0,
        };
        return err;
    };
}

pub fn compile(
    arena: std.mem.Allocator,
    mod_name: [:0]const u8,
    source: []const u8,
    obj_path: ?[:0]const u8,
    opt: OptLevel,
) CompileResult {
    return compileWithVirtual(arena, mod_name, source, &.{}, obj_path, opt);
}

pub fn compileWithVirtual(
    arena: std.mem.Allocator,
    mod_name: [:0]const u8,
    source: []const u8,
    virtual_mods: []const VirtualModule,
    obj_path: ?[:0]const u8,
    opt: OptLevel,
) CompileResult {
    var diag: ?Diagnostic = null;
    const hprog = checkSourceWithVirtual(arena, source, virtual_mods, &diag) catch |err| {
        return .{ .err = diag orelse .{ .stage = "frontend", .message = @errorName(err) } };
    };
    return emitCheckedProgram(arena, mod_name, hprog, obj_path, opt);
}

pub fn compileFile(
    arena: std.mem.Allocator,
    io: std.Io,
    src_path: []const u8,
    obj_path: ?[:0]const u8,
    opt: OptLevel,
) CompileResult {
    var diag: ?Diagnostic = null;
    const hprog = checkFile(arena, io, src_path, &diag) catch |err| {
        return .{ .err = diag orelse .{ .stage = "frontend", .message = @errorName(err) } };
    };
    const mod_name = arena.dupeSentinel(u8, src_path, 0) catch {
        return .{ .err = .{ .stage = "frontend", .message = "OutOfMemory" } };
    };
    return emitCheckedProgram(arena, mod_name, hprog, obj_path, opt);
}

fn emitCheckedProgram(
    arena: std.mem.Allocator,
    mod_name: [:0]const u8,
    hprog: typecheck.HProgram,
    obj_path: ?[:0]const u8,
    opt: OptLevel,
) CompileResult {
    var cg = codegen.Codegen.init(arena, mod_name, opt) catch |err| {
        return .{ .err = .{ .stage = "llvm", .message = @errorName(err) } };
    };
    defer cg.deinit();

    cg.emitProgram(hprog) catch |err| {
        return .{ .err = .{ .stage = "codegen", .message = cg.last_error orelse @errorName(err) } };
    };

    cg.optimize(opt) catch |err| {
        return .{ .err = .{ .stage = "llvm-opt", .message = cg.last_error orelse @errorName(err) } };
    };

    if (obj_path) |out_obj| {
        cg.emitObject(out_obj) catch |err| {
            return .{ .err = .{ .stage = "llvm-emit", .message = cg.last_error orelse @errorName(err) } };
        };
        return .ok_obj;
    }

    const ir = cg.printIrAlloc() catch |err| {
        return .{ .err = .{ .stage = "codegen", .message = @errorName(err) } };
    };
    return .{ .ok_ir = ir };
}

pub fn linkExecutable(
    allocator: std.mem.Allocator,
    io: std.Io,
    obj_path: []const u8,
    runtime_lib_path: []const u8,
    out_bin_path: []const u8,
) !void {
    return linkExecutableWithLibs(allocator, io, obj_path, runtime_lib_path, out_bin_path, &.{});
}

pub fn linkExecutableWithLibs(
    allocator: std.mem.Allocator,
    io: std.Io,
    obj_path: []const u8,
    runtime_lib_path: []const u8,
    out_bin_path: []const u8,
    extra_libs: []const []const u8,
) !void {
    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(allocator);
    try argv.appendSlice(allocator, &.{ "gcc", obj_path, runtime_lib_path, "-lgc", "-lm" });
    for (extra_libs) |lib_flag| {
        try argv.append(allocator, lib_flag);
    }
    try argv.appendSlice(allocator, &.{ "-o", out_bin_path });

    const res = try std.process.run(allocator, io, .{ .argv = argv.items });
    defer allocator.free(res.stdout);
    defer allocator.free(res.stderr);

    switch (res.term) {
        .exited => |code| if (code == 0) return,
        else => {},
    }
    return error.LinkFailed;
}
