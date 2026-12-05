const std = @import("std");
const llvm = @import("llvm_c.zig");
const tc = @import("typecheck.zig");
const ast = @import("ast.zig");

pub const OptLevel = enum {
    o0,
    o2,
    o3,
};

pub const CodegenError = error{
    TargetFailed,
    VerifyFailed,
    PassFailed,
    EmitFailed,
    OutOfMemory,
};

const CleanupItem = union(enum) {
    defer_expr: *const tc.HExpr,
    destroy_arena: u32,
};

const FnEntry = struct {
    fn_ty: llvm.TypeRef,
    fn_val: llvm.ValueRef,
    ret_ty: tc.Type,
    param_const_ptr: []const bool,
};

const RuntimeDecls = struct {
    init_ty: llvm.TypeRef,
    init_fn: llvm.ValueRef,
    gc_alloc_ty: llvm.TypeRef,
    gc_alloc_fn: llvm.ValueRef,
    manual_alloc_ty: llvm.TypeRef,
    manual_alloc_fn: llvm.ValueRef,
    manual_free_ty: llvm.TypeRef,
    manual_free_fn: llvm.ValueRef,
    arena_create_ty: llvm.TypeRef,
    arena_create_fn: llvm.ValueRef,
    arena_alloc_ty: llvm.TypeRef,
    arena_alloc_fn: llvm.ValueRef,
    arena_destroy_ty: llvm.TypeRef,
    arena_destroy_fn: llvm.ValueRef,
    puts_cstr_ty: llvm.TypeRef,
    puts_cstr_fn: llvm.ValueRef,
    puts_len_ty: llvm.TypeRef,
    puts_len_fn: llvm.ValueRef,
    concat_ty: llvm.TypeRef,
    concat_fn: llvm.ValueRef,
    str_eq_ty: llvm.TypeRef,
    str_eq_fn: llvm.ValueRef,
    i64_str_ty: llvm.TypeRef,
    i64_str_fn: llvm.ValueRef,
    u64_str_ty: llvm.TypeRef,
    u64_str_fn: llvm.ValueRef,
    f64_str_ty: llvm.TypeRef,
    f64_str_fn: llvm.ValueRef,
    bool_str_ty: llvm.TypeRef,
    bool_str_fn: llvm.ValueRef,
};

pub const Codegen = struct {
    allocator: std.mem.Allocator,
    ctx: llvm.ContextRef,
    mod: llvm.ModuleRef,
    builder: llvm.BuilderRef,
    tm: llvm.TargetMachineRef,
    td: llvm.TargetDataRef,
    str_llvm_ty: llvm.TypeRef,
    rt: RuntimeDecls = undefined,
    agg_llvm_types: []llvm.TypeRef = &.{},
    fns: std.StringHashMap(FnEntry),

    current_fn: ?llvm.ValueRef = null,
    current_ret: tc.Type = .void_ty,
    local_allocas: []llvm.ValueRef = &.{},
    local_types: []tc.Type = &.{},
    cleanups: std.ArrayList(CleanupItem) = .empty,
    last_error: ?[]const u8 = null,

    pub fn init(allocator: std.mem.Allocator, mod_name: [:0]const u8, opt: OptLevel) CodegenError!Codegen {
        llvm.initializeTargets();
        const triple = llvm.LLVMGetDefaultTargetTriple();
        defer llvm.LLVMDisposeMessage(triple);

        var target: llvm.TargetRef = undefined;
        var err_msg: [*:0]u8 = undefined;
        if (llvm.LLVMGetTargetFromTriple(triple, &target, &err_msg) != 0) {
            llvm.LLVMDisposeMessage(err_msg);
            return error.TargetFailed;
        }

        const cg_opt: llvm.CodeGenOptLevel = switch (opt) {
            .o0 => .none,
            .o2 => .default,
            .o3 => .aggressive,
        };
        const tm = llvm.LLVMCreateTargetMachine(target, triple, "generic", "", cg_opt, .pic, .default) orelse {
            return error.TargetFailed;
        };
        const td = llvm.LLVMCreateTargetDataLayout(tm);
        const layout = llvm.LLVMCopyStringRepOfTargetData(td);
        defer llvm.LLVMDisposeMessage(layout);

        const ctx = llvm.LLVMContextCreate();
        const mod = llvm.LLVMModuleCreateWithNameInContext(mod_name.ptr, ctx);
        llvm.LLVMSetTarget(mod, triple);
        llvm.LLVMSetDataLayout(mod, layout);
        const builder = llvm.LLVMCreateBuilderInContext(ctx);

        var str_fields = [_]llvm.TypeRef{
            llvm.LLVMPointerTypeInContext(ctx, 0),
            llvm.LLVMInt64TypeInContext(ctx),
        };
        const str_llvm_ty = llvm.LLVMStructTypeInContext(ctx, &str_fields, 2, 0);

        var self: Codegen = .{
            .allocator = allocator,
            .ctx = ctx,
            .mod = mod,
            .builder = builder,
            .tm = tm,
            .td = td,
            .str_llvm_ty = str_llvm_ty,
            .fns = std.StringHashMap(FnEntry).init(allocator),
        };
        self.declareRuntime();
        return self;
    }

    pub fn deinit(self: *Codegen) void {
        llvm.LLVMDisposeBuilder(self.builder);
        llvm.LLVMDisposeModule(self.mod);
        llvm.LLVMContextDispose(self.ctx);
        llvm.LLVMDisposeTargetData(self.td);
        llvm.LLVMDisposeTargetMachine(self.tm);
    }

    pub fn emitProgram(self: *Codegen, prog: tc.HProgram) CodegenError!void {
        // 1. Define named LLVM struct layouts for both `struct` values and `class` heap objects.
        self.agg_llvm_types = try self.allocator.alloc(llvm.TypeRef, prog.aggregates.len);
        for (prog.aggregates, 0..) |ag, i| {
            const cname = try self.allocator.dupeSentinel(u8, ag.name, 0);
            self.agg_llvm_types[i] = llvm.LLVMStructCreateNamed(self.ctx, cname.ptr);
        }
        for (prog.aggregates, 0..) |ag, i| {
            var elems = try self.allocator.alloc(llvm.TypeRef, ag.fields.len);
            for (ag.fields, 0..) |fld, fi| elems[fi] = self.toLlvmType(fld.ty);
            const eptr: ?[*]llvm.TypeRef = if (elems.len > 0) elems.ptr else null;
            llvm.LLVMStructSetBody(self.agg_llvm_types[i], eptr, @intCast(elems.len), 0);
        }

        // 2. Declare extern "C" functions.
        for (prog.extern_fns) |ext| {
            const cname = try self.allocator.dupeSentinel(u8, ext.name, 0);
            var ptypes = try self.allocator.alloc(llvm.TypeRef, ext.params.len);
            const cptr_flags = try self.allocator.alloc(bool, ext.params.len);
            @memset(cptr_flags, false);
            for (ext.params, 0..) |pt, i| ptypes[i] = self.toLlvmType(pt);
            const p_ptr: ?[*]llvm.TypeRef = if (ptypes.len > 0) ptypes.ptr else null;
            const fn_ty = llvm.LLVMFunctionType(self.toLlvmType(ext.ret_ty), p_ptr, @intCast(ptypes.len), @intFromBool(ext.is_variadic));
            const fn_val = llvm.LLVMAddFunction(self.mod, cname.ptr, fn_ty);
            try self.fns.put(ext.name, .{
                .fn_ty = fn_ty,
                .fn_val = fn_val,
                .ret_ty = ext.ret_ty,
                .param_const_ptr = cptr_flags,
            });
        }

        // 3. Declare H functions & struct/class methods (value structs > 16B pass via hidden const-ptr).
        var has_main = false;
        var main_ret: tc.Type = .void_ty;
        const ptr_ty = llvm.LLVMPointerTypeInContext(self.ctx, 0);

        for (prog.functions) |f| {
            const is_main = std.mem.eql(u8, f.name, "main") and f.owner_agg == null;
            if (is_main) {
                has_main = true;
                main_ret = f.ret_ty;
            }
            const sym = if (is_main) "__hl_user_main" else f.name;
            const cname = try self.allocator.dupeSentinel(u8, sym, 0);
            var ptypes = try self.allocator.alloc(llvm.TypeRef, f.param_count);
            var cptr_flags = try self.allocator.alloc(bool, f.param_count);

            for (0..f.param_count) |pi| {
                const pty = f.locals[pi].ty;
                const by_cptr = self.isLargeStruct(pty);
                cptr_flags[pi] = by_cptr;
                ptypes[pi] = if (by_cptr) ptr_ty else self.toLlvmType(pty);
            }
            const p_ptr: ?[*]llvm.TypeRef = if (ptypes.len > 0) ptypes.ptr else null;
            const fn_ty = llvm.LLVMFunctionType(self.toLlvmType(f.ret_ty), p_ptr, @intCast(f.param_count), 0);
            const fn_val = llvm.LLVMAddFunction(self.mod, cname.ptr, fn_ty);
            try self.fns.put(f.name, .{
                .fn_ty = fn_ty,
                .fn_val = fn_val,
                .ret_ty = f.ret_ty,
                .param_const_ptr = cptr_flags,
            });
        }

        for (prog.functions) |f| {
            try self.emitFn(f);
        }

        if (has_main) {
            self.emitCMain(main_ret);
        }

        var verify_msg: [*:0]u8 = undefined;
        if (llvm.LLVMVerifyModule(self.mod, .return_status, &verify_msg) != 0) {
            self.last_error = try self.allocator.dupe(u8, std.mem.span(verify_msg));
            llvm.LLVMDisposeMessage(verify_msg);
            return error.VerifyFailed;
        }
    }

    fn isLargeStruct(self: *const Codegen, ty: tc.Type) bool {
        if (ty != .struct_ty) return false;
        return llvm.LLVMABISizeOfType(self.td, self.agg_llvm_types[ty.struct_ty]) > 16;
    }

    pub fn optimize(self: *Codegen, opt: OptLevel) CodegenError!void {
        const passes: [*:0]const u8 = switch (opt) {
            .o0 => "default<O0>",
            .o2 => "default<O2>",
            .o3 => "default<O3>",
        };
        const opts = llvm.LLVMCreatePassBuilderOptions();
        defer llvm.LLVMDisposePassBuilderOptions(opts);
        if (llvm.LLVMRunPasses(self.mod, passes, self.tm, opts)) |err_ref| {
            const raw = llvm.LLVMGetErrorMessage(err_ref);
            defer llvm.LLVMDisposeErrorMessage(raw);
            self.last_error = try self.allocator.dupe(u8, std.mem.span(raw));
            return error.PassFailed;
        }
    }

    pub fn emitObject(self: *Codegen, obj_path: [:0]const u8) CodegenError!void {
        var emit_err: [*:0]u8 = undefined;
        if (llvm.LLVMTargetMachineEmitToFile(self.tm, self.mod, obj_path.ptr, .object_file, &emit_err) != 0) {
            self.last_error = try self.allocator.dupe(u8, std.mem.span(emit_err));
            llvm.LLVMDisposeMessage(emit_err);
            return error.EmitFailed;
        }
    }

    pub fn printIrAlloc(self: *Codegen) ![]u8 {
        const raw = llvm.LLVMPrintModuleToString(self.mod);
        defer llvm.LLVMDisposeMessage(raw);
        return self.allocator.dupe(u8, std.mem.span(raw));
    }

    fn emitCMain(self: *Codegen, user_ret: tc.Type) void {
        const i32_ty = llvm.LLVMInt32TypeInContext(self.ctx);
        const ptr_ty = llvm.LLVMPointerTypeInContext(self.ctx, 0);
        var params = [_]llvm.TypeRef{ i32_ty, ptr_ty };
        const main_ty = llvm.LLVMFunctionType(i32_ty, &params, 2, 0);
        const main_fn = llvm.LLVMAddFunction(self.mod, "main", main_ty);
        const entry = llvm.LLVMAppendBasicBlockInContext(self.ctx, main_fn, "entry");
        llvm.LLVMPositionBuilderAtEnd(self.builder, entry);

        _ = llvm.LLVMBuildCall2(self.builder, self.rt.init_ty, self.rt.init_fn, null, 0, "");
        const umain = self.fns.get("main").?;
        const cname: [*:0]const u8 = if (user_ret.eql(.void_ty)) "" else "rc";
        const rc = llvm.LLVMBuildCall2(self.builder, umain.fn_ty, umain.fn_val, null, 0, cname);

        if (user_ret == .i32_ty) {
            _ = llvm.LLVMBuildRet(self.builder, rc);
        } else if (user_ret == .i64_ty) {
            _ = llvm.LLVMBuildRet(self.builder, llvm.LLVMBuildTrunc(self.builder, rc, i32_ty, "rc32"));
        } else {
            _ = llvm.LLVMBuildRet(self.builder, llvm.LLVMConstInt(i32_ty, 0, 0));
        }
    }

    fn emitFn(self: *Codegen, f: tc.FnInfo) CodegenError!void {
        const entry_info = self.fns.get(f.name).?;
        const fn_val = entry_info.fn_val;
        const entry_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "entry");
        llvm.LLVMPositionBuilderAtEnd(self.builder, entry_bb);

        self.current_fn = fn_val;
        self.current_ret = f.ret_ty;
        self.cleanups = .empty;
        self.local_allocas = try self.allocator.alloc(llvm.ValueRef, f.locals.len);
        self.local_types = try self.allocator.alloc(tc.Type, f.locals.len);

        for (f.locals, 0..) |loc, i| {
            self.local_types[i] = loc.ty;
            if (loc.is_param and entry_info.param_const_ptr[i]) {
                // Zero-copy hidden const-pointer parameter (> 16B value struct)
                self.local_allocas[i] = llvm.LLVMGetParam(fn_val, @intCast(i));
            } else {
                const cname = try self.allocator.dupeSentinel(u8, loc.name, 0);
                const alloca = llvm.LLVMBuildAlloca(self.builder, self.toLlvmType(loc.ty), cname.ptr);
                self.local_allocas[i] = alloca;
                if (loc.is_param) {
                    _ = llvm.LLVMBuildStore(self.builder, llvm.LLVMGetParam(fn_val, @intCast(i)), alloca);
                }
            }
        }

        try self.emitScopedBlock(f.body);

        const cur_bb = llvm.LLVMGetInsertBlock(self.builder);
        if (llvm.LLVMGetBasicBlockTerminator(cur_bb) == null) {
            if (f.ret_ty.eql(.void_ty)) {
                _ = llvm.LLVMBuildRetVoid(self.builder);
            } else {
                _ = llvm.LLVMBuildRet(self.builder, llvm.LLVMConstNull(self.toLlvmType(f.ret_ty)));
            }
        }
    }

    fn emitScopedBlock(self: *Codegen, stmts: []const tc.HStmt) CodegenError!void {
        const base = self.cleanups.items.len;
        for (stmts) |s| {
            if (llvm.LLVMGetBasicBlockTerminator(llvm.LLVMGetInsertBlock(self.builder)) != null) break;
            try self.emitStmt(s);
        }
        if (llvm.LLVMGetBasicBlockTerminator(llvm.LLVMGetInsertBlock(self.builder)) == null) {
            try self.runCleanupsDownTo(base);
        }
        self.cleanups.shrinkRetainingCapacity(base);
    }

    fn runCleanupsDownTo(self: *Codegen, base: usize) CodegenError!void {
        var i = self.cleanups.items.len;
        while (i > base) {
            i -= 1;
            switch (self.cleanups.items[i]) {
                .defer_expr => |ex| {
                    _ = try self.emitExpr(ex);
                },
                .destroy_arena => |slot| {
                    const a_ptr = llvm.LLVMBuildLoad2(self.builder, self.toLlvmType(.arena_ty), self.local_allocas[slot], "arena.drop");
                    var args = [_]llvm.ValueRef{a_ptr};
                    _ = llvm.LLVMBuildCall2(self.builder, self.rt.arena_destroy_ty, self.rt.arena_destroy_fn, &args, 1, "");
                },
            }
        }
    }

    fn emitStmt(self: *Codegen, stmt: tc.HStmt) CodegenError!void {
        switch (stmt) {
            .assign => |a| {
                const v = try self.emitExpr(a.value);
                _ = llvm.LLVMBuildStore(self.builder, v, self.local_allocas[a.slot]);
            },
            .field_store => |fs| {
                const v = try self.emitExpr(fs.value);
                const base_ptr = if (fs.is_ptr)
                    try self.emitExpr(fs.base_target)
                else
                    self.local_allocas[fs.base_target.kind.local_ref];
                const gep = llvm.LLVMBuildStructGEP2(
                    self.builder,
                    self.agg_llvm_types[fs.agg_id],
                    base_ptr,
                    fs.field_idx,
                    "fld.ptr",
                );
                _ = llvm.LLVMBuildStore(self.builder, v, gep);
            },
            .deref_store => |ds| {
                const p = try self.emitExpr(ds.ptr_expr);
                const v = try self.emitExpr(ds.value);
                _ = llvm.LLVMBuildStore(self.builder, v, p);
            },
            .return_stmt => |rv| {
                const ret_val = if (rv) |ex| try self.emitExpr(ex) else null;
                try self.runCleanupsDownTo(0);
                if (ret_val) |v| {
                    _ = llvm.LLVMBuildRet(self.builder, v);
                } else {
                    _ = llvm.LLVMBuildRetVoid(self.builder);
                }
            },
            .if_stmt => |ifs| {
                const cond = try self.emitExpr(ifs.cond);
                const fn_val = self.current_fn.?;
                const then_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "if.then");
                const else_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "if.else");
                const merge_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "if.end");

                _ = llvm.LLVMBuildCondBr(self.builder, cond, then_bb, else_bb);

                llvm.LLVMPositionBuilderAtEnd(self.builder, then_bb);
                try self.emitScopedBlock(ifs.then_body);
                const then_term = llvm.LLVMGetBasicBlockTerminator(llvm.LLVMGetInsertBlock(self.builder)) != null;
                if (!then_term) _ = llvm.LLVMBuildBr(self.builder, merge_bb);

                llvm.LLVMPositionBuilderAtEnd(self.builder, else_bb);
                try self.emitScopedBlock(ifs.else_body);
                const else_term = llvm.LLVMGetBasicBlockTerminator(llvm.LLVMGetInsertBlock(self.builder)) != null;
                if (!else_term) _ = llvm.LLVMBuildBr(self.builder, merge_bb);

                llvm.LLVMPositionBuilderAtEnd(self.builder, merge_bb);
                if (then_term and else_term) {
                    if (self.current_ret.eql(.void_ty)) {
                        _ = llvm.LLVMBuildRetVoid(self.builder);
                    } else {
                        _ = llvm.LLVMBuildRet(self.builder, llvm.LLVMConstNull(self.toLlvmType(self.current_ret)));
                    }
                }
            },
            .while_stmt => |w| {
                const fn_val = self.current_fn.?;
                const cond_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "while.cond");
                const body_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "while.body");
                const exit_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "while.end");

                _ = llvm.LLVMBuildBr(self.builder, cond_bb);
                llvm.LLVMPositionBuilderAtEnd(self.builder, cond_bb);
                const cond = try self.emitExpr(w.cond);
                _ = llvm.LLVMBuildCondBr(self.builder, cond, body_bb, exit_bb);

                llvm.LLVMPositionBuilderAtEnd(self.builder, body_bb);
                try self.emitScopedBlock(w.body);
                if (llvm.LLVMGetBasicBlockTerminator(llvm.LLVMGetInsertBlock(self.builder)) == null) {
                    _ = llvm.LLVMBuildBr(self.builder, cond_bb);
                }
                llvm.LLVMPositionBuilderAtEnd(self.builder, exit_bb);
            },
            .with_arena => |wa| {
                const base = self.cleanups.items.len;
                const sz = try self.emitExpr(wa.size_expr);
                var args = [_]llvm.ValueRef{sz};
                const arena_ptr = llvm.LLVMBuildCall2(self.builder, self.rt.arena_create_ty, self.rt.arena_create_fn, &args, 1, "arena");
                _ = llvm.LLVMBuildStore(self.builder, arena_ptr, self.local_allocas[wa.arena_slot]);
                try self.cleanups.append(self.allocator, .{ .destroy_arena = wa.arena_slot });

                for (wa.body) |s| {
                    if (llvm.LLVMGetBasicBlockTerminator(llvm.LLVMGetInsertBlock(self.builder)) != null) break;
                    try self.emitStmt(s);
                }
                if (llvm.LLVMGetBasicBlockTerminator(llvm.LLVMGetInsertBlock(self.builder)) == null) {
                    try self.runCleanupsDownTo(base);
                }
                self.cleanups.shrinkRetainingCapacity(base);
            },
            .defer_stmt => |ex| {
                try self.cleanups.append(self.allocator, .{ .defer_expr = ex });
            },
            .expr_stmt => |ex| {
                _ = try self.emitExpr(ex);
            },
        }
    }

    fn emitStructAddress(self: *Codegen, ex: *const tc.HExpr) CodegenError!llvm.ValueRef {
        return switch (ex.kind) {
            .local_ref => |slot| self.local_allocas[slot],
            .deref => |ptr_ex| self.emitExpr(ptr_ex),
            else => blk: {
                const v = try self.emitExpr(ex);
                const tmp = llvm.LLVMBuildAlloca(self.builder, self.toLlvmType(ex.ty), "st.tmp");
                _ = llvm.LLVMBuildStore(self.builder, v, tmp);
                break :blk tmp;
            },
        };
    }

    fn emitExpr(self: *Codegen, expr: *const tc.HExpr) CodegenError!llvm.ValueRef {
        switch (expr.kind) {
            .int_lit => |n| return llvm.LLVMConstInt(self.toLlvmType(expr.ty), @bitCast(n), 1),
            .float_lit => |f| return llvm.LLVMConstReal(self.toLlvmType(expr.ty), f),
            .bool_lit => |b| return llvm.LLVMConstInt(llvm.LLVMInt1TypeInContext(self.ctx), @intFromBool(b), 0),
            .nil_lit => return llvm.LLVMConstNull(self.toLlvmType(expr.ty)),
            .rodata_cstr => |s| {
                const cs = try self.allocator.dupeSentinel(u8, s, 0);
                return llvm.LLVMBuildGlobalStringPtr(self.builder, cs.ptr, "cstr");
            },
            .string_lit => |s| return self.buildStaticString(s),
            .string_interp => |parts| return self.emitStringInterp(parts),
            .local_ref => |slot| {
                return llvm.LLVMBuildLoad2(self.builder, self.toLlvmType(self.local_types[slot]), self.local_allocas[slot], "loc");
            },
            .fn_ref => |name| {
                return self.fns.get(name).?.fn_val;
            },
            .retag => |inner| return self.emitExpr(inner),
            .deref => |ptr_ex| {
                const p = try self.emitExpr(ptr_ex);
                return llvm.LLVMBuildLoad2(self.builder, self.toLlvmType(expr.ty), p, "deref");
            },
            .str_len => |sexpr| {
                const sv = try self.emitExpr(sexpr);
                return llvm.LLVMBuildExtractValue(self.builder, sv, 1, "s.len");
            },
            .str_cstr => |sexpr| {
                const sv = try self.emitExpr(sexpr);
                return llvm.LLVMBuildExtractValue(self.builder, sv, 0, "s.ptr");
            },
            .construct_struct => |cs| {
                var agg = llvm.LLVMGetUndef(self.agg_llvm_types[cs.agg_id]);
                for (cs.args, 0..) |a, idx| {
                    const av = try self.emitExpr(a);
                    agg = llvm.LLVMBuildInsertValue(self.builder, agg, av, @intCast(idx), "st.f");
                }
                return agg;
            },
            .construct_class => |cc| {
                const cls_struct_ty = self.agg_llvm_types[cc.agg_id];
                const sz = llvm.LLVMABISizeOfType(self.td, cls_struct_ty);
                const i64_ty = llvm.LLVMInt64TypeInContext(self.ctx);
                var alloc_args = [_]llvm.ValueRef{llvm.LLVMConstInt(i64_ty, sz, 0)};
                const obj_ptr = llvm.LLVMBuildCall2(self.builder, self.rt.gc_alloc_ty, self.rt.gc_alloc_fn, &alloc_args, 1, "cls.obj");

                if (cc.init_mangled) |mangled| {
                    const rec = self.fns.get(mangled).?;
                    var call_args = try self.allocator.alloc(llvm.ValueRef, cc.args.len + 1);
                    call_args[0] = obj_ptr;
                    for (cc.args, 0..) |a, i| {
                        if (i + 1 < rec.param_const_ptr.len and rec.param_const_ptr[i + 1]) {
                            call_args[i + 1] = try self.emitStructAddress(a);
                        } else {
                            call_args[i + 1] = try self.emitExpr(a);
                        }
                    }
                    _ = llvm.LLVMBuildCall2(self.builder, rec.fn_ty, rec.fn_val, call_args.ptr, @intCast(call_args.len), "");
                } else {
                    for (cc.args, 0..) |a, idx| {
                        const av = try self.emitExpr(a);
                        const gep = llvm.LLVMBuildStructGEP2(self.builder, cls_struct_ty, obj_ptr, @intCast(idx), "cls.f");
                        _ = llvm.LLVMBuildStore(self.builder, av, gep);
                    }
                }
                return obj_ptr;
            },
            .field_read => |fr| {
                const st_ty = self.agg_llvm_types[fr.agg_id];
                if (fr.is_ptr) {
                    const p = try self.emitExpr(fr.receiver);
                    const gep = llvm.LLVMBuildStructGEP2(self.builder, st_ty, p, fr.field_idx, "fld.p");
                    return llvm.LLVMBuildLoad2(self.builder, self.toLlvmType(expr.ty), gep, "fld");
                }
                if (fr.receiver.kind == .local_ref or fr.receiver.kind == .deref) {
                    const p = try self.emitStructAddress(fr.receiver);
                    const gep = llvm.LLVMBuildStructGEP2(self.builder, st_ty, p, fr.field_idx, "fld.p");
                    return llvm.LLVMBuildLoad2(self.builder, self.toLlvmType(expr.ty), gep, "fld");
                }
                const agg_v = try self.emitExpr(fr.receiver);
                return llvm.LLVMBuildExtractValue(self.builder, agg_v, fr.field_idx, "fld");
            },
            .safe_nav => |sn| {
                const opt_v = try self.emitExpr(sn.recv_opt);
                const cond = self.isSomeVal(sn.recv_opt.ty, opt_v);
                const fn_val = self.current_fn.?;
                const some_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "safe.some");
                const none_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "safe.none");
                const merge_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "safe.end");

                _ = llvm.LLVMBuildCondBr(self.builder, cond, some_bb, none_bb);

                llvm.LLVMPositionBuilderAtEnd(self.builder, some_bb);
                const inner_v = self.unwrapOptVal(sn.recv_opt.ty, opt_v);
                _ = llvm.LLVMBuildStore(self.builder, inner_v, self.local_allocas[sn.unwrapped_slot]);

                if (expr.ty.eql(.void_ty)) {
                    _ = try self.emitExpr(sn.body);
                    _ = llvm.LLVMBuildBr(self.builder, merge_bb);
                    llvm.LLVMPositionBuilderAtEnd(self.builder, none_bb);
                    _ = llvm.LLVMBuildBr(self.builder, merge_bb);
                    llvm.LLVMPositionBuilderAtEnd(self.builder, merge_bb);
                    return llvm.LLVMConstInt(llvm.LLVMInt32TypeInContext(self.ctx), 0, 0);
                }

                const raw_res = try self.emitExpr(sn.body);
                const some_val = if (sn.body.ty == .optional)
                    raw_res
                else
                    self.wrapOptVal(expr.ty, sn.body.ty, raw_res);
                const some_end = llvm.LLVMGetInsertBlock(self.builder);
                _ = llvm.LLVMBuildBr(self.builder, merge_bb);

                llvm.LLVMPositionBuilderAtEnd(self.builder, none_bb);
                const none_val = llvm.LLVMConstNull(self.toLlvmType(expr.ty));
                _ = llvm.LLVMBuildBr(self.builder, merge_bb);

                llvm.LLVMPositionBuilderAtEnd(self.builder, merge_bb);
                const phi = llvm.LLVMBuildPhi(self.builder, self.toLlvmType(expr.ty), "safe");
                var vals = [_]llvm.ValueRef{ some_val, none_val };
                var bbs = [_]llvm.BasicBlockRef{ some_end, none_bb };
                llvm.LLVMAddIncoming(phi, &vals, &bbs, 2);
                return phi;
            },
            .arena_alloc => |aa| {
                const arena_ptr = try self.emitExpr(aa.arena_expr);
                const elem_llvm = self.toLlvmType(aa.elem_ty);
                const sz = llvm.LLVMABISizeOfType(self.td, elem_llvm);
                const al = llvm.LLVMABIAlignmentOfType(self.td, elem_llvm);
                const i64_ty = llvm.LLVMInt64TypeInContext(self.ctx);
                var args = [_]llvm.ValueRef{
                    arena_ptr,
                    llvm.LLVMConstInt(i64_ty, sz, 0),
                    llvm.LLVMConstInt(i64_ty, al, 0),
                };
                return llvm.LLVMBuildCall2(self.builder, self.rt.arena_alloc_ty, self.rt.arena_alloc_fn, &args, 3, "a.alloc");
            },
            .heap_alloc => |ha| {
                const elem_llvm = self.toLlvmType(ha.elem_ty);
                const sz = llvm.LLVMABISizeOfType(self.td, elem_llvm);
                const i64_ty = llvm.LLVMInt64TypeInContext(self.ctx);
                var args = [_]llvm.ValueRef{llvm.LLVMConstInt(i64_ty, sz, 0)};
                return llvm.LLVMBuildCall2(self.builder, self.rt.manual_alloc_ty, self.rt.manual_alloc_fn, &args, 1, "h.alloc");
            },
            .heap_free => |pexpr| {
                const p = try self.emitExpr(pexpr);
                var args = [_]llvm.ValueRef{p};
                _ = llvm.LLVMBuildCall2(self.builder, self.rt.manual_free_ty, self.rt.manual_free_fn, &args, 1, "");
                return llvm.LLVMConstInt(llvm.LLVMInt32TypeInContext(self.ctx), 0, 0);
            },
            .cast => |c| return self.emitCast(c.expr, c.to_ty),
            .wrap_opt => |inner| {
                const v = try self.emitExpr(inner);
                return self.wrapOptVal(expr.ty, inner.ty, v);
            },
            .unwrap_opt => |opt_ex| {
                const v = try self.emitExpr(opt_ex);
                return self.unwrapOptVal(opt_ex.ty, v);
            },
            .is_some => |opt_ex| {
                const v = try self.emitExpr(opt_ex);
                return self.isSomeVal(opt_ex.ty, v);
            },
            .coalesce => |c| {
                const lhs_v = try self.emitExpr(c.lhs);
                const cond = self.isSomeVal(c.lhs.ty, lhs_v);
                const fn_val = self.current_fn.?;
                const some_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "qq.some");
                const none_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "qq.none");
                const merge_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "qq.end");

                _ = llvm.LLVMBuildCondBr(self.builder, cond, some_bb, none_bb);

                llvm.LLVMPositionBuilderAtEnd(self.builder, some_bb);
                const unwrapped = self.unwrapOptVal(c.lhs.ty, lhs_v);
                const some_end = llvm.LLVMGetInsertBlock(self.builder);
                _ = llvm.LLVMBuildBr(self.builder, merge_bb);

                llvm.LLVMPositionBuilderAtEnd(self.builder, none_bb);
                const rhs_v = try self.emitExpr(c.rhs);
                const none_end = llvm.LLVMGetInsertBlock(self.builder);
                _ = llvm.LLVMBuildBr(self.builder, merge_bb);

                llvm.LLVMPositionBuilderAtEnd(self.builder, merge_bb);
                const phi = llvm.LLVMBuildPhi(self.builder, self.toLlvmType(expr.ty), "qq");
                var vals = [_]llvm.ValueRef{ unwrapped, rhs_v };
                var bbs = [_]llvm.BasicBlockRef{ some_end, none_end };
                llvm.LLVMAddIncoming(phi, &vals, &bbs, 2);
                return phi;
            },
            .unary => |u| {
                const v = try self.emitExpr(u.operand);
                return switch (u.op) {
                    .neg => if (expr.ty.isFloat()) llvm.LLVMBuildFNeg(self.builder, v, "fneg") else llvm.LLVMBuildNeg(self.builder, v, "neg"),
                    .not => llvm.LLVMBuildNot(self.builder, v, "not"),
                };
            },
            .binary => |b| return self.emitBinary(b.op, b.lhs, b.rhs),
            .call_fn => |cf| {
                const rec = self.fns.get(cf.name).?;
                var args = try self.allocator.alloc(llvm.ValueRef, cf.args.len);
                for (cf.args, 0..) |a, i| {
                    if (i == 0 and cf.is_mut_method and a.ty == .struct_ty) {
                        args[i] = try self.emitStructAddress(a);
                    } else if (i < rec.param_const_ptr.len and rec.param_const_ptr[i]) {
                        args[i] = try self.emitStructAddress(a);
                    } else {
                        args[i] = try self.emitExpr(a);
                    }
                }
                const aptr: ?[*]llvm.ValueRef = if (args.len > 0) args.ptr else null;
                const cname: [*:0]const u8 = if (rec.ret_ty.eql(.void_ty)) "" else "call";
                return llvm.LLVMBuildCall2(self.builder, rec.fn_ty, rec.fn_val, aptr, @intCast(args.len), cname);
            },
            .call_indirect => |ci| {
                const callee_ptr = try self.emitExpr(ci.callee);
                const ptr_ty = llvm.LLVMPointerTypeInContext(self.ctx, 0);
                var ptypes = try self.allocator.alloc(llvm.TypeRef, ci.fn_ty.params.len);
                var args = try self.allocator.alloc(llvm.ValueRef, ci.args.len);
                for (ci.fn_ty.params, ci.args, 0..) |pty, a, i| {
                    const by_cptr = self.isLargeStruct(pty);
                    ptypes[i] = if (by_cptr) ptr_ty else self.toLlvmType(pty);
                    args[i] = if (by_cptr) try self.emitStructAddress(a) else try self.emitExpr(a);
                }
                const p_ptr: ?[*]llvm.TypeRef = if (ptypes.len > 0) ptypes.ptr else null;
                const llvm_fn_ty = llvm.LLVMFunctionType(self.toLlvmType(ci.fn_ty.ret_ty), p_ptr, @intCast(ptypes.len), 0);
                const aptr: ?[*]llvm.ValueRef = if (args.len > 0) args.ptr else null;
                const cname: [*:0]const u8 = if (ci.fn_ty.ret_ty.eql(.void_ty)) "" else "icall";
                return llvm.LLVMBuildCall2(self.builder, llvm_fn_ty, callee_ptr, aptr, @intCast(args.len), cname);
            },
            .builtin_puts => |arg| {
                const v = try self.emitExpr(arg);
                if (arg.ty == .string_ty) {
                    const ptr = llvm.LLVMBuildExtractValue(self.builder, v, 0, "p.ptr");
                    const len = llvm.LLVMBuildExtractValue(self.builder, v, 1, "p.len");
                    var args = [_]llvm.ValueRef{ ptr, len };
                    return llvm.LLVMBuildCall2(self.builder, self.rt.puts_len_ty, self.rt.puts_len_fn, &args, 2, "puts");
                }
                var args = [_]llvm.ValueRef{v};
                return llvm.LLVMBuildCall2(self.builder, self.rt.puts_cstr_ty, self.rt.puts_cstr_fn, &args, 1, "puts");
            },
        }
    }

    fn emitBinary(self: *Codegen, op: ast.BinaryOp, lhs_ex: *const tc.HExpr, rhs_ex: *const tc.HExpr) CodegenError!llvm.ValueRef {
        if (op == .@"and" or op == .@"or") {
            const lhs = try self.emitExpr(lhs_ex);
            const lhs_bb = llvm.LLVMGetInsertBlock(self.builder);
            const fn_val = self.current_fn.?;
            const rhs_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "logic.rhs");
            const merge_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "logic.end");

            if (op == .@"and") {
                _ = llvm.LLVMBuildCondBr(self.builder, lhs, rhs_bb, merge_bb);
            } else {
                _ = llvm.LLVMBuildCondBr(self.builder, lhs, merge_bb, rhs_bb);
            }

            llvm.LLVMPositionBuilderAtEnd(self.builder, rhs_bb);
            const rhs = try self.emitExpr(rhs_ex);
            const rhs_end = llvm.LLVMGetInsertBlock(self.builder);
            _ = llvm.LLVMBuildBr(self.builder, merge_bb);

            llvm.LLVMPositionBuilderAtEnd(self.builder, merge_bb);
            const i1_ty = llvm.LLVMInt1TypeInContext(self.ctx);
            const phi = llvm.LLVMBuildPhi(self.builder, i1_ty, "logic");
            const short_val = llvm.LLVMConstInt(i1_ty, if (op == .@"or") 1 else 0, 0);
            var vals = [_]llvm.ValueRef{ short_val, rhs };
            var bbs = [_]llvm.BasicBlockRef{ lhs_bb, rhs_end };
            llvm.LLVMAddIncoming(phi, &vals, &bbs, 2);
            return phi;
        }

        const lhs = try self.emitExpr(lhs_ex);
        const rhs = try self.emitExpr(rhs_ex);
        const op_ty = lhs_ex.ty;

        if (op_ty == .string_ty) {
            const a_ptr = llvm.LLVMBuildExtractValue(self.builder, lhs, 0, "sa.p");
            const a_len = llvm.LLVMBuildExtractValue(self.builder, lhs, 1, "sa.l");
            const b_ptr = llvm.LLVMBuildExtractValue(self.builder, rhs, 0, "sb.p");
            const b_len = llvm.LLVMBuildExtractValue(self.builder, rhs, 1, "sb.l");
            var args = [_]llvm.ValueRef{ a_ptr, a_len, b_ptr, b_len };
            const eq = llvm.LLVMBuildCall2(self.builder, self.rt.str_eq_ty, self.rt.str_eq_fn, &args, 4, "str.eq");
            return if (op == .eq) eq else llvm.LLVMBuildNot(self.builder, eq, "str.ne");
        }

        if (op_ty.isFloat()) {
            return switch (op) {
                .add => llvm.LLVMBuildFAdd(self.builder, lhs, rhs, "fadd"),
                .sub => llvm.LLVMBuildFSub(self.builder, lhs, rhs, "fsub"),
                .mul => llvm.LLVMBuildFMul(self.builder, lhs, rhs, "fmul"),
                .div => llvm.LLVMBuildFDiv(self.builder, lhs, rhs, "fdiv"),
                .mod => llvm.LLVMBuildFRem(self.builder, lhs, rhs, "frem"),
                .eq => llvm.LLVMBuildFCmp(self.builder, .oeq, lhs, rhs, "feq"),
                .neq => llvm.LLVMBuildFCmp(self.builder, .one, lhs, rhs, "fne"),
                .lt => llvm.LLVMBuildFCmp(self.builder, .olt, lhs, rhs, "flt"),
                .lte => llvm.LLVMBuildFCmp(self.builder, .ole, lhs, rhs, "fle"),
                .gt => llvm.LLVMBuildFCmp(self.builder, .ogt, lhs, rhs, "fgt"),
                .gte => llvm.LLVMBuildFCmp(self.builder, .oge, lhs, rhs, "fge"),
                else => unreachable,
            };
        }

        const signed = op_ty.isSignedInt();
        return switch (op) {
            .add => llvm.LLVMBuildAdd(self.builder, lhs, rhs, "add"),
            .sub => llvm.LLVMBuildSub(self.builder, lhs, rhs, "sub"),
            .mul => llvm.LLVMBuildMul(self.builder, lhs, rhs, "mul"),
            .div => if (signed) llvm.LLVMBuildSDiv(self.builder, lhs, rhs, "sdiv") else llvm.LLVMBuildUDiv(self.builder, lhs, rhs, "udiv"),
            .mod => if (signed) llvm.LLVMBuildSRem(self.builder, lhs, rhs, "srem") else llvm.LLVMBuildURem(self.builder, lhs, rhs, "urem"),
            .eq => llvm.LLVMBuildICmp(self.builder, .eq, lhs, rhs, "eq"),
            .neq => llvm.LLVMBuildICmp(self.builder, .ne, lhs, rhs, "ne"),
            .lt => llvm.LLVMBuildICmp(self.builder, if (signed) .slt else .ult, lhs, rhs, "lt"),
            .lte => llvm.LLVMBuildICmp(self.builder, if (signed) .sle else .ule, lhs, rhs, "le"),
            .gt => llvm.LLVMBuildICmp(self.builder, if (signed) .sgt else .ugt, lhs, rhs, "gt"),
            .gte => llvm.LLVMBuildICmp(self.builder, if (signed) .sge else .uge, lhs, rhs, "ge"),
            else => unreachable,
        };
    }

    fn buildStaticString(self: *Codegen, text: []const u8) CodegenError!llvm.ValueRef {
        const cs = try self.allocator.dupeSentinel(u8, text, 0);
        const ptr = llvm.LLVMBuildGlobalStringPtr(self.builder, cs.ptr, "str.ro");
        const len = llvm.LLVMConstInt(llvm.LLVMInt64TypeInContext(self.ctx), text.len, 0);
        return self.packStringStruct(ptr, len);
    }

    fn packStringStruct(self: *Codegen, ptr: llvm.ValueRef, len: llvm.ValueRef) llvm.ValueRef {
        var s = llvm.LLVMGetUndef(self.str_llvm_ty);
        s = llvm.LLVMBuildInsertValue(self.builder, s, ptr, 0, "s.0");
        return llvm.LLVMBuildInsertValue(self.builder, s, len, 1, "s.1");
    }

    fn emitStringInterp(self: *Codegen, parts: []const tc.HStringPart) CodegenError!llvm.ValueRef {
        var acc = try self.buildStaticString("");
        const i64_ty = llvm.LLVMInt64TypeInContext(self.ctx);
        const len_slot = llvm.LLVMBuildAlloca(self.builder, i64_ty, "out.len");

        for (parts) |p| {
            const seg = switch (p) {
                .literal => |lit| try self.buildStaticString(lit),
                .expr => |ex| try self.emitExprToString(ex, len_slot),
            };
            const a_ptr = llvm.LLVMBuildExtractValue(self.builder, acc, 0, "a.p");
            const a_len = llvm.LLVMBuildExtractValue(self.builder, acc, 1, "a.l");
            const b_ptr = llvm.LLVMBuildExtractValue(self.builder, seg, 0, "b.p");
            const b_len = llvm.LLVMBuildExtractValue(self.builder, seg, 1, "b.l");
            var args = [_]llvm.ValueRef{ a_ptr, a_len, b_ptr, b_len, len_slot };
            const cat_ptr = llvm.LLVMBuildCall2(self.builder, self.rt.concat_ty, self.rt.concat_fn, &args, 5, "cat.p");
            const cat_len = llvm.LLVMBuildLoad2(self.builder, i64_ty, len_slot, "cat.l");
            acc = self.packStringStruct(cat_ptr, cat_len);
        }
        return acc;
    }

    fn emitExprToString(self: *Codegen, ex: *const tc.HExpr, len_slot: llvm.ValueRef) CodegenError!llvm.ValueRef {
        const v = try self.emitExpr(ex);
        if (ex.ty == .string_ty) return v;
        const i64_ty = llvm.LLVMInt64TypeInContext(self.ctx);

        if (ex.ty == .bool_ty) {
            var args = [_]llvm.ValueRef{ v, len_slot };
            const p = llvm.LLVMBuildCall2(self.builder, self.rt.bool_str_ty, self.rt.bool_str_fn, &args, 2, "bs.p");
            const l = llvm.LLVMBuildLoad2(self.builder, i64_ty, len_slot, "bs.l");
            return self.packStringStruct(p, l);
        }
        if (ex.ty.isFloat()) {
            const f64_v = if (ex.ty == .f32_ty) llvm.LLVMBuildFPExt(self.builder, v, llvm.LLVMDoubleTypeInContext(self.ctx), "fpext") else v;
            var args = [_]llvm.ValueRef{ f64_v, len_slot };
            const p = llvm.LLVMBuildCall2(self.builder, self.rt.f64_str_ty, self.rt.f64_str_fn, &args, 2, "fs.p");
            const l = llvm.LLVMBuildLoad2(self.builder, i64_ty, len_slot, "fs.l");
            return self.packStringStruct(p, l);
        }
        if (ex.ty.isSignedInt()) {
            const w = if (ex.ty == .i64_ty) v else llvm.LLVMBuildSExt(self.builder, v, i64_ty, "sext");
            var args = [_]llvm.ValueRef{ w, len_slot };
            const p = llvm.LLVMBuildCall2(self.builder, self.rt.i64_str_ty, self.rt.i64_str_fn, &args, 2, "is.p");
            const l = llvm.LLVMBuildLoad2(self.builder, i64_ty, len_slot, "is.l");
            return self.packStringStruct(p, l);
        }
        const uw = if (ex.ty == .u64_ty or ex.ty == .usize_ty) v else llvm.LLVMBuildZExt(self.builder, v, i64_ty, "zext");
        var args = [_]llvm.ValueRef{ uw, len_slot };
        const p = llvm.LLVMBuildCall2(self.builder, self.rt.u64_str_ty, self.rt.u64_str_fn, &args, 2, "us.p");
        const l = llvm.LLVMBuildLoad2(self.builder, i64_ty, len_slot, "us.l");
        return self.packStringStruct(p, l);
    }

    fn emitCast(self: *Codegen, ex: *const tc.HExpr, to_ty: tc.Type) CodegenError!llvm.ValueRef {
        const v = try self.emitExpr(ex);
        const from_ty = ex.ty;
        if (from_ty.eql(to_ty)) return v;
        const dest = self.toLlvmType(to_ty);

        if (from_ty.isFloat() and to_ty.isFloat()) {
            return if (from_ty == .f32_ty) llvm.LLVMBuildFPExt(self.builder, v, dest, "fpext") else llvm.LLVMBuildFPTrunc(self.builder, v, dest, "fptrunc");
        }
        if (from_ty.isInt() and to_ty.isFloat()) {
            return if (from_ty.isSignedInt()) llvm.LLVMBuildSIToFP(self.builder, v, dest, "sitofp") else llvm.LLVMBuildUIToFP(self.builder, v, dest, "uitofp");
        }
        if (from_ty.isFloat() and to_ty.isInt()) {
            return if (to_ty.isSignedInt()) llvm.LLVMBuildFPToSI(self.builder, v, dest, "fptosi") else llvm.LLVMBuildFPToUI(self.builder, v, dest, "fptoui");
        }
        const fb = intBits(from_ty);
        const tb = intBits(to_ty);
        if (fb == tb) return v;
        if (tb < fb) return llvm.LLVMBuildTrunc(self.builder, v, dest, "trunc");
        return if (from_ty.isSignedInt()) llvm.LLVMBuildSExt(self.builder, v, dest, "sext") else llvm.LLVMBuildZExt(self.builder, v, dest, "zext");
    }

    fn intBits(ty: tc.Type) u8 {
        return switch (ty) {
            .i8_ty, .u8_ty => 8,
            .i16_ty, .u16_ty => 16,
            .i32_ty, .u32_ty => 32,
            else => 64,
        };
    }

    fn isPointerBacked(ty: tc.Type) bool {
        return switch (ty) {
            .ptr, .arena_ty, .class_ty, .fn_ty => true,
            else => false,
        };
    }

    fn wrapOptVal(self: *Codegen, opt_ty: tc.Type, inner_ty: tc.Type, v: llvm.ValueRef) llvm.ValueRef {
        if (isPointerBacked(inner_ty)) return v;
        var opt_v = llvm.LLVMGetUndef(self.toLlvmType(opt_ty));
        opt_v = llvm.LLVMBuildInsertValue(self.builder, opt_v, llvm.LLVMConstInt(llvm.LLVMInt1TypeInContext(self.ctx), 1, 0), 0, "opt.tag");
        return llvm.LLVMBuildInsertValue(self.builder, opt_v, v, 1, "opt.val");
    }

    fn isSomeVal(self: *Codegen, opt_ty: tc.Type, v: llvm.ValueRef) llvm.ValueRef {
        const inner = opt_ty.unwrapOptional().?;
        if (isPointerBacked(inner)) return llvm.LLVMBuildIsNotNull(self.builder, v, "is.some");
        return llvm.LLVMBuildExtractValue(self.builder, v, 0, "is.some");
    }

    fn unwrapOptVal(self: *Codegen, opt_ty: tc.Type, v: llvm.ValueRef) llvm.ValueRef {
        const inner = opt_ty.unwrapOptional().?;
        if (isPointerBacked(inner)) return v;
        return llvm.LLVMBuildExtractValue(self.builder, v, 1, "opt.val");
    }

    fn toLlvmType(self: *Codegen, ty: tc.Type) llvm.TypeRef {
        return switch (ty) {
            .void_ty => llvm.LLVMVoidTypeInContext(self.ctx),
            .bool_ty => llvm.LLVMInt1TypeInContext(self.ctx),
            .i8_ty, .u8_ty => llvm.LLVMInt8TypeInContext(self.ctx),
            .i16_ty, .u16_ty => llvm.LLVMInt16TypeInContext(self.ctx),
            .i32_ty, .u32_ty => llvm.LLVMInt32TypeInContext(self.ctx),
            .i64_ty, .u64_ty, .usize_ty => llvm.LLVMInt64TypeInContext(self.ctx),
            .f32_ty => llvm.LLVMFloatTypeInContext(self.ctx),
            .f64_ty => llvm.LLVMDoubleTypeInContext(self.ctx),
            .string_ty => self.str_llvm_ty,
            .struct_ty => |sid| self.agg_llvm_types[sid],
            .class_ty, .fn_ty, .arena_ty, .ptr, .nil_ty => llvm.LLVMPointerTypeInContext(self.ctx, 0),
            .optional => |inner| {
                if (isPointerBacked(inner.*)) return llvm.LLVMPointerTypeInContext(self.ctx, 0);
                var elems = [_]llvm.TypeRef{
                    llvm.LLVMInt1TypeInContext(self.ctx),
                    self.toLlvmType(inner.*),
                };
                return llvm.LLVMStructTypeInContext(self.ctx, &elems, 2, 0);
            },
        };
    }

    fn declareRuntime(self: *Codegen) void {
        const void_ty = llvm.LLVMVoidTypeInContext(self.ctx);
        const i1_ty = llvm.LLVMInt1TypeInContext(self.ctx);
        const i32_ty = llvm.LLVMInt32TypeInContext(self.ctx);
        const i64_ty = llvm.LLVMInt64TypeInContext(self.ctx);
        const f64_ty = llvm.LLVMDoubleTypeInContext(self.ctx);
        const ptr_ty = llvm.LLVMPointerTypeInContext(self.ctx, 0);

        self.rt.init_ty = llvm.LLVMFunctionType(void_ty, null, 0, 0);
        self.rt.init_fn = llvm.LLVMAddFunction(self.mod, "hl_init", self.rt.init_ty);

        var p_size = [_]llvm.TypeRef{i64_ty};
        self.rt.gc_alloc_ty = llvm.LLVMFunctionType(ptr_ty, &p_size, 1, 0);
        self.rt.gc_alloc_fn = llvm.LLVMAddFunction(self.mod, "hl_gc_alloc", self.rt.gc_alloc_ty);

        self.rt.manual_alloc_ty = llvm.LLVMFunctionType(ptr_ty, &p_size, 1, 0);
        self.rt.manual_alloc_fn = llvm.LLVMAddFunction(self.mod, "hl_manual_alloc", self.rt.manual_alloc_ty);

        var p1_ptr = [_]llvm.TypeRef{ptr_ty};
        self.rt.manual_free_ty = llvm.LLVMFunctionType(void_ty, &p1_ptr, 1, 0);
        self.rt.manual_free_fn = llvm.LLVMAddFunction(self.mod, "hl_manual_free", self.rt.manual_free_ty);

        self.rt.arena_create_ty = llvm.LLVMFunctionType(ptr_ty, &p_size, 1, 0);
        self.rt.arena_create_fn = llvm.LLVMAddFunction(self.mod, "hl_arena_create", self.rt.arena_create_ty);

        var p_arena_alloc = [_]llvm.TypeRef{ ptr_ty, i64_ty, i64_ty };
        self.rt.arena_alloc_ty = llvm.LLVMFunctionType(ptr_ty, &p_arena_alloc, 3, 0);
        self.rt.arena_alloc_fn = llvm.LLVMAddFunction(self.mod, "hl_arena_alloc", self.rt.arena_alloc_ty);

        self.rt.arena_destroy_ty = llvm.LLVMFunctionType(void_ty, &p1_ptr, 1, 0);
        self.rt.arena_destroy_fn = llvm.LLVMAddFunction(self.mod, "hl_arena_destroy", self.rt.arena_destroy_ty);

        self.rt.puts_cstr_ty = llvm.LLVMFunctionType(i32_ty, &p1_ptr, 1, 0);
        self.rt.puts_cstr_fn = llvm.LLVMAddFunction(self.mod, "hl_puts", self.rt.puts_cstr_ty);

        var p_puts_len = [_]llvm.TypeRef{ ptr_ty, i64_ty };
        self.rt.puts_len_ty = llvm.LLVMFunctionType(i32_ty, &p_puts_len, 2, 0);
        self.rt.puts_len_fn = llvm.LLVMAddFunction(self.mod, "hl_puts_len", self.rt.puts_len_ty);

        var p_cat = [_]llvm.TypeRef{ ptr_ty, i64_ty, ptr_ty, i64_ty, ptr_ty };
        self.rt.concat_ty = llvm.LLVMFunctionType(ptr_ty, &p_cat, 5, 0);
        self.rt.concat_fn = llvm.LLVMAddFunction(self.mod, "hl_str_concat_len", self.rt.concat_ty);

        var p_str_eq = [_]llvm.TypeRef{ ptr_ty, i64_ty, ptr_ty, i64_ty };
        self.rt.str_eq_ty = llvm.LLVMFunctionType(i1_ty, &p_str_eq, 4, 0);
        self.rt.str_eq_fn = llvm.LLVMAddFunction(self.mod, "hl_str_eq_len", self.rt.str_eq_ty);

        var p_i64 = [_]llvm.TypeRef{ i64_ty, ptr_ty };
        self.rt.i64_str_ty = llvm.LLVMFunctionType(ptr_ty, &p_i64, 2, 0);
        self.rt.i64_str_fn = llvm.LLVMAddFunction(self.mod, "hl_i64_to_str_len", self.rt.i64_str_ty);
        self.rt.u64_str_ty = self.rt.i64_str_ty;
        self.rt.u64_str_fn = llvm.LLVMAddFunction(self.mod, "hl_u64_to_str_len", self.rt.u64_str_ty);

        var p_f64 = [_]llvm.TypeRef{ f64_ty, ptr_ty };
        self.rt.f64_str_ty = llvm.LLVMFunctionType(ptr_ty, &p_f64, 2, 0);
        self.rt.f64_str_fn = llvm.LLVMAddFunction(self.mod, "hl_f64_to_str_len", self.rt.f64_str_ty);

        var p_bool = [_]llvm.TypeRef{ i1_ty, ptr_ty };
        self.rt.bool_str_ty = llvm.LLVMFunctionType(ptr_ty, &p_bool, 2, 0);
        self.rt.bool_str_fn = llvm.LLVMAddFunction(self.mod, "hl_bool_to_str_len", self.rt.bool_str_ty);
    }
};
