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

const LoopTarget = struct {
    step_bb: llvm.BasicBlockRef,
    exit_bb: llvm.BasicBlockRef,
    cleanup_base: usize,
};

const FnEntry = struct {
    fn_ty: llvm.TypeRef,
    fn_val: llvm.ValueRef,
    ret_ty: tc.Type,
    has_env_param: bool,
    param_const_ptr: []const bool,
};

const EnumLayout = struct {
    llvm_ty: llvm.TypeRef,
    has_payload: bool,
    variant_payload_tys: []llvm.TypeRef,
};

const RuntimeDecls = struct {
    init_ty: llvm.TypeRef,
    init_fn: llvm.ValueRef,
    cstr_len_ty: llvm.TypeRef,
    cstr_len_fn: llvm.ValueRef,
    gc_alloc_ty: llvm.TypeRef,
    gc_alloc_fn: llvm.ValueRef,
    array_new_ty: llvm.TypeRef,
    array_new_fn: llvm.ValueRef,
    array_push_slot_ty: llvm.TypeRef,
    array_push_slot_fn: llvm.ValueRef,
    array_pop_slot_ty: llvm.TypeRef,
    array_pop_slot_fn: llvm.ValueRef,
    bounds_check_ty: llvm.TypeRef,
    bounds_check_fn: llvm.ValueRef,
    slice_check_ty: llvm.TypeRef,
    slice_check_fn: llvm.ValueRef,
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
    str_from_bytes_ty: llvm.TypeRef,
    str_from_bytes_fn: llvm.ValueRef,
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
    str_llvm_ty: llvm.TypeRef, // { ptr, i64 } (shared fat view layout with Slice[T])
    closure_llvm_ty: llvm.TypeRef, // { ptr fn_ptr, ptr env } for general Fn(...) -> R
    arr_hdr_llvm_ty: llvm.TypeRef, // { ptr data, i64 len, i64 cap }
    rt: RuntimeDecls = undefined,
    agg_llvm_types: []llvm.TypeRef = &.{},
    enum_layouts: []EnumLayout = &.{},
    fns: std.StringHashMap(FnEntry),
    thunk_counter: u32 = 0,

    current_fn: ?llvm.ValueRef = null,
    current_ret: tc.Type = .void_ty,
    local_allocas: []llvm.ValueRef = &.{},
    local_types: []tc.Type = &.{},
    cleanups: std.ArrayList(CleanupItem) = .empty,
    loop_stack: std.ArrayList(LoopTarget) = .empty,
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

        const ptr_ty = llvm.LLVMPointerTypeInContext(ctx, 0);
        const i64_ty = llvm.LLVMInt64TypeInContext(ctx);

        var str_fields = [_]llvm.TypeRef{ ptr_ty, i64_ty };
        const str_llvm_ty = llvm.LLVMStructTypeInContext(ctx, &str_fields, 2, 0);

        var cl_fields = [_]llvm.TypeRef{ ptr_ty, ptr_ty };
        const closure_llvm_ty = llvm.LLVMStructTypeInContext(ctx, &cl_fields, 2, 0);

        var arr_fields = [_]llvm.TypeRef{ ptr_ty, i64_ty, i64_ty };
        const arr_hdr_llvm_ty = llvm.LLVMStructTypeInContext(ctx, &arr_fields, 3, 0);

        var self: Codegen = .{
            .allocator = allocator,
            .ctx = ctx,
            .mod = mod,
            .builder = builder,
            .tm = tm,
            .td = td,
            .str_llvm_ty = str_llvm_ty,
            .closure_llvm_ty = closure_llvm_ty,
            .arr_hdr_llvm_ty = arr_hdr_llvm_ty,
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
        const i32_ty = llvm.LLVMInt32TypeInContext(self.ctx);
        const i64_ty = llvm.LLVMInt64TypeInContext(self.ctx);

        // 1a. Create named LLVM struct shells for aggregates and payload enums.
        self.agg_llvm_types = try self.allocator.alloc(llvm.TypeRef, prog.aggregates.len);
        for (prog.aggregates, 0..) |ag, i| {
            const cname = try self.allocator.dupeSentinel(u8, ag.name, 0);
            self.agg_llvm_types[i] = llvm.LLVMStructCreateNamed(self.ctx, cname.ptr);
        }

        self.enum_layouts = try self.allocator.alloc(EnumLayout, prog.enums.len);
        for (prog.enums, 0..) |en, i| {
            if (en.has_payload) {
                const cname = try self.allocator.dupeSentinel(u8, en.name, 0);
                self.enum_layouts[i] = .{
                    .llvm_ty = llvm.LLVMStructCreateNamed(self.ctx, cname.ptr),
                    .has_payload = true,
                    .variant_payload_tys = &.{},
                };
            } else {
                self.enum_layouts[i] = .{
                    .llvm_ty = i32_ty,
                    .has_payload = false,
                    .variant_payload_tys = &.{},
                };
            }
        }

        // 1b. Populate aggregate struct bodies.
        for (prog.aggregates, 0..) |ag, i| {
            var elems = try self.allocator.alloc(llvm.TypeRef, ag.fields.len);
            for (ag.fields, 0..) |fld, fi| elems[fi] = self.toLlvmType(fld.ty);
            const eptr: ?[*]llvm.TypeRef = if (elems.len > 0) elems.ptr else null;
            llvm.LLVMStructSetBody(self.agg_llvm_types[i], eptr, @intCast(elems.len), 0);
        }

        // 1c. Populate payload enum layouts: `{ i32 tag, [words x i64] payload }`.
        for (prog.enums, 0..) |en, i| {
            if (!en.has_payload) continue;
            var vtys = try self.allocator.alloc(llvm.TypeRef, en.variants.len);
            var max_bytes: u64 = 8;
            for (en.variants, 0..) |v, vi| {
                var pfields = try self.allocator.alloc(llvm.TypeRef, v.payload.len);
                for (v.payload, 0..) |pt, pi| pfields[pi] = self.toLlvmType(pt);
                const pptr: ?[*]llvm.TypeRef = if (pfields.len > 0) pfields.ptr else null;
                const vstruct = llvm.LLVMStructTypeInContext(self.ctx, pptr, @intCast(pfields.len), 0);
                vtys[vi] = vstruct;
                if (pfields.len > 0) {
                    const sz = llvm.LLVMABISizeOfType(self.td, vstruct);
                    if (sz > max_bytes) max_bytes = sz;
                }
            }
            const words = (max_bytes + 7) / 8;
            var enum_fields = [_]llvm.TypeRef{ i32_ty, llvm.LLVMArrayType2(i64_ty, words) };
            llvm.LLVMStructSetBody(self.enum_layouts[i].llvm_ty, &enum_fields, 2, 0);
            self.enum_layouts[i].variant_payload_tys = vtys;
        }

        // 2. Declare extern "C" functions (using `ext.link_name` as the C symbol!).
        for (prog.extern_fns) |ext| {
            const cname = try self.allocator.dupeSentinel(u8, ext.link_name, 0);
            var ptypes = try self.allocator.alloc(llvm.TypeRef, ext.params.len);
            const cptr_flags = try self.allocator.alloc(bool, ext.params.len);
            @memset(cptr_flags, false);
            for (ext.params, 0..) |pt, i| ptypes[i] = self.toLlvmType(pt);
            const p_ptr: ?[*]llvm.TypeRef = if (ptypes.len > 0) ptypes.ptr else null;
            const fn_ty = llvm.LLVMFunctionType(self.toLlvmType(ext.ret_ty), p_ptr, @intCast(ptypes.len), @intFromBool(ext.is_variadic));
            const fn_val = llvm.LLVMGetNamedFunction(self.mod, cname.ptr) orelse llvm.LLVMAddFunction(self.mod, cname.ptr, fn_ty);
            try self.fns.put(ext.name, .{
                .fn_ty = fn_ty,
                .fn_val = fn_val,
                .ret_ty = ext.ret_ty,
                .has_env_param = false,
                .param_const_ptr = cptr_flags,
            });
        }

        // 3. Declare H functions, methods, and closures.
        var has_main = false;
        var main_ret: tc.Type = .void_ty;
        const ptr_ty = llvm.LLVMPointerTypeInContext(self.ctx, 0);

        for (prog.functions) |f| {
            if (f.is_entry_main) {
                has_main = true;
                main_ret = f.ret_ty;
            }
            const sym = if (f.is_entry_main) "__hl_user_main" else f.name;
            const cname = try self.allocator.dupeSentinel(u8, sym, 0);
            const env_off: usize = if (f.has_env_param) 1 else 0;
            const total_params = f.param_count + env_off;
            var ptypes = try self.allocator.alloc(llvm.TypeRef, total_params);
            var cptr_flags = try self.allocator.alloc(bool, f.param_count);

            if (f.has_env_param) {
                ptypes[0] = ptr_ty;
            }
            for (0..f.param_count) |pi| {
                const pty = f.locals[pi].ty;
                const by_cptr = self.isLargeByConstPtr(pty);
                cptr_flags[pi] = by_cptr;
                ptypes[pi + env_off] = if (by_cptr) ptr_ty else self.toLlvmType(pty);
            }
            const p_ptr: ?[*]llvm.TypeRef = if (ptypes.len > 0) ptypes.ptr else null;
            const fn_ty = llvm.LLVMFunctionType(self.toLlvmType(f.ret_ty), p_ptr, @intCast(total_params), 0);
            const fn_val = llvm.LLVMAddFunction(self.mod, cname.ptr, fn_ty);
            try self.fns.put(f.name, .{
                .fn_ty = fn_ty,
                .fn_val = fn_val,
                .ret_ty = f.ret_ty,
                .has_env_param = f.has_env_param,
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

    fn isLargeByConstPtr(self: *const Codegen, ty: tc.Type) bool {
        return switch (ty) {
            .struct_ty, .static_array, .enum_ty => llvm.LLVMABISizeOfType(self.td, self.toLlvmType(ty)) > 16,
            else => false,
        };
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

        var init_args = [_]llvm.ValueRef{
            llvm.LLVMGetParam(main_fn, 0),
            llvm.LLVMGetParam(main_fn, 1),
        };
        _ = llvm.LLVMBuildCall2(self.builder, self.rt.init_ty, self.rt.init_fn, &init_args, 2, "");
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
        self.loop_stack = .empty;
        self.local_allocas = try self.allocator.alloc(llvm.ValueRef, f.locals.len);
        self.local_types = try self.allocator.alloc(tc.Type, f.locals.len);
        const env_off: c_uint = if (f.has_env_param) 1 else 0;

        for (f.locals, 0..) |loc, i| {
            self.local_types[i] = loc.ty;
            if (loc.is_param and entry_info.param_const_ptr[i]) {
                self.local_allocas[i] = llvm.LLVMGetParam(fn_val, @as(c_uint, @intCast(i)) + env_off);
            } else {
                const cname = try self.allocator.dupeSentinel(u8, loc.name, 0);
                const alloca = llvm.LLVMBuildAlloca(self.builder, self.toLlvmType(loc.ty), cname.ptr);
                self.local_allocas[i] = alloca;
                if (loc.is_param) {
                    _ = llvm.LLVMBuildStore(self.builder, llvm.LLVMGetParam(fn_val, @as(c_uint, @intCast(i)) + env_off), alloca);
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

    fn emitRawToClosureThunk(self: *Codegen, fn_info: *const tc.FnTypeInfo) CodegenError!llvm.ValueRef {
        const saved_bb = llvm.LLVMGetInsertBlock(self.builder);
        defer llvm.LLVMPositionBuilderAtEnd(self.builder, saved_bb);

        const ptr_ty = llvm.LLVMPointerTypeInContext(self.ctx, 0);
        const n = fn_info.params.len;

        var raw_ptypes = try self.allocator.alloc(llvm.TypeRef, n);
        var thunk_ptypes = try self.allocator.alloc(llvm.TypeRef, n + 1);
        thunk_ptypes[0] = ptr_ty;
        for (fn_info.params, 0..) |pty, i| {
            const lt = if (self.isLargeByConstPtr(pty)) ptr_ty else self.toLlvmType(pty);
            raw_ptypes[i] = lt;
            thunk_ptypes[i + 1] = lt;
        }
        const ret_llvm = self.toLlvmType(fn_info.ret_ty);
        const raw_ptr: ?[*]llvm.TypeRef = if (n > 0) raw_ptypes.ptr else null;
        const raw_fn_ty = llvm.LLVMFunctionType(ret_llvm, raw_ptr, @intCast(n), 0);
        const thunk_fn_ty = llvm.LLVMFunctionType(ret_llvm, thunk_ptypes.ptr, @intCast(n + 1), 0);

        const tid = self.thunk_counter;
        self.thunk_counter += 1;
        const tname = try std.fmt.allocPrintSentinel(self.allocator, "__hl_raw_thunk_{d}", .{tid}, 0);
        const thunk_fn = llvm.LLVMAddFunction(self.mod, tname.ptr, thunk_fn_ty);

        const entry = llvm.LLVMAppendBasicBlockInContext(self.ctx, thunk_fn, "entry");
        llvm.LLVMPositionBuilderAtEnd(self.builder, entry);

        const raw_callee = llvm.LLVMGetParam(thunk_fn, 0);
        var call_args = try self.allocator.alloc(llvm.ValueRef, n);
        for (0..n) |i| {
            call_args[i] = llvm.LLVMGetParam(thunk_fn, @intCast(i + 1));
        }
        const aptr: ?[*]llvm.ValueRef = if (n > 0) call_args.ptr else null;
        const cname: [*:0]const u8 = if (fn_info.ret_ty.eql(.void_ty)) "" else "res";
        const res = llvm.LLVMBuildCall2(self.builder, raw_fn_ty, raw_callee, aptr, @intCast(n), cname);
        if (fn_info.ret_ty.eql(.void_ty)) {
            _ = llvm.LLVMBuildRetVoid(self.builder);
        } else {
            _ = llvm.LLVMBuildRet(self.builder, res);
        }
        return thunk_fn;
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
                    try self.emitValueAddress(fs.base_target);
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
            .index_store => |is| {
                const idx_v = try self.emitExpr(is.index);
                const val_v = try self.emitExpr(is.value);
                const elt_ptr = try self.emitElementPtr(is.target, is.is_ptr, idx_v);
                _ = llvm.LLVMBuildStore(self.builder, val_v, elt_ptr);
            },
            .break_stmt => {
                const top = self.loop_stack.items[self.loop_stack.items.len - 1];
                try self.runCleanupsDownTo(top.cleanup_base);
                _ = llvm.LLVMBuildBr(self.builder, top.exit_bb);
            },
            .next_stmt => {
                const top = self.loop_stack.items[self.loop_stack.items.len - 1];
                try self.runCleanupsDownTo(top.cleanup_base);
                _ = llvm.LLVMBuildBr(self.builder, top.step_bb);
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
                const step_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "while.step");
                const exit_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "while.end");

                _ = llvm.LLVMBuildBr(self.builder, cond_bb);
                llvm.LLVMPositionBuilderAtEnd(self.builder, cond_bb);
                const cond = try self.emitExpr(w.cond);
                _ = llvm.LLVMBuildCondBr(self.builder, cond, body_bb, exit_bb);

                try self.loop_stack.append(self.allocator, .{
                    .step_bb = step_bb,
                    .exit_bb = exit_bb,
                    .cleanup_base = self.cleanups.items.len,
                });
                llvm.LLVMPositionBuilderAtEnd(self.builder, body_bb);
                try self.emitScopedBlock(w.body);
                _ = self.loop_stack.pop();

                if (llvm.LLVMGetBasicBlockTerminator(llvm.LLVMGetInsertBlock(self.builder)) == null) {
                    _ = llvm.LLVMBuildBr(self.builder, step_bb);
                }

                llvm.LLVMPositionBuilderAtEnd(self.builder, step_bb);
                try self.emitScopedBlock(w.step);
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

    fn emitValueAddress(self: *Codegen, ex: *const tc.HExpr) CodegenError!llvm.ValueRef {
        return switch (ex.kind) {
            .local_ref => |slot| self.local_allocas[slot],
            .deref => |ptr_ex| self.emitExpr(ptr_ex),
            .field_read => |fr| blk: {
                const base = if (fr.is_ptr) try self.emitExpr(fr.receiver) else try self.emitValueAddress(fr.receiver);
                break :blk llvm.LLVMBuildStructGEP2(self.builder, self.agg_llvm_types[fr.agg_id], base, fr.field_idx, "fld.addr");
            },
            .index_read => |ir| blk: {
                const idx_v = try self.emitExpr(ir.index);
                break :blk self.emitElementPtr(ir.target, ir.is_ptr, idx_v);
            },
            .capture_read => |cr| blk: {
                const env_ptr = llvm.LLVMGetParam(self.current_fn.?, 0);
                break :blk llvm.LLVMBuildStructGEP2(self.builder, self.agg_llvm_types[cr.env_agg_id], env_ptr, cr.field_idx, "cap.addr");
            },
            else => blk: {
                const v = try self.emitExpr(ex);
                const tmp = llvm.LLVMBuildAlloca(self.builder, self.toLlvmType(ex.ty), "val.tmp");
                _ = llvm.LLVMBuildStore(self.builder, v, tmp);
                break :blk tmp;
            },
        };
    }

    fn emitElementPtr(self: *Codegen, target: *const tc.HExpr, is_ptr: bool, idx_v: llvm.ValueRef) CodegenError!llvm.ValueRef {
        const ptr_ty = llvm.LLVMPointerTypeInContext(self.ctx, 0);
        const i64_ty = llvm.LLVMInt64TypeInContext(self.ctx);

        var data_ptr: llvm.ValueRef = undefined;
        var len_v: ?llvm.ValueRef = null;
        var elem_llvm_ty: llvm.TypeRef = undefined;

        switch (target.ty) {
            .string_ty => {
                const sv = try self.emitExpr(target);
                data_ptr = llvm.LLVMBuildExtractValue(self.builder, sv, 0, "s.p");
                len_v = llvm.LLVMBuildExtractValue(self.builder, sv, 1, "s.l");
                elem_llvm_ty = llvm.LLVMInt8TypeInContext(self.ctx);
            },
            .slice_ty => |et| {
                const sv = try self.emitExpr(target);
                data_ptr = llvm.LLVMBuildExtractValue(self.builder, sv, 0, "sl.p");
                len_v = llvm.LLVMBuildExtractValue(self.builder, sv, 1, "sl.l");
                elem_llvm_ty = self.toLlvmType(et.*);
            },
            .array_ty => |et| {
                const arr_ptr = try self.emitExpr(target);
                const data_gep = llvm.LLVMBuildStructGEP2(self.builder, self.arr_hdr_llvm_ty, arr_ptr, 0, "arr.dp");
                const len_gep = llvm.LLVMBuildStructGEP2(self.builder, self.arr_hdr_llvm_ty, arr_ptr, 1, "arr.lp");
                data_ptr = llvm.LLVMBuildLoad2(self.builder, ptr_ty, data_gep, "arr.d");
                len_v = llvm.LLVMBuildLoad2(self.builder, i64_ty, len_gep, "arr.l");
                elem_llvm_ty = self.toLlvmType(et.*);
            },
            .static_array => |sa| {
                data_ptr = try self.emitValueAddress(target);
                len_v = llvm.LLVMConstInt(i64_ty, sa.len, 0);
                elem_llvm_ty = self.toLlvmType(sa.elem.*);
            },
            .ptr => |inner| {
                if (inner.* == .static_array) {
                    const sa = inner.static_array;
                    data_ptr = if (is_ptr) try self.emitExpr(target) else try self.emitValueAddress(target);
                    len_v = llvm.LLVMConstInt(i64_ty, sa.len, 0);
                    elem_llvm_ty = self.toLlvmType(sa.elem.*);
                } else {
                    data_ptr = try self.emitExpr(target);
                    len_v = null; // raw C pointer indexing
                    elem_llvm_ty = self.toLlvmType(inner.*);
                }
            },
            else => unreachable,
        }

        if (len_v) |lv| {
            var bc_args = [_]llvm.ValueRef{ idx_v, lv };
            _ = llvm.LLVMBuildCall2(self.builder, self.rt.bounds_check_ty, self.rt.bounds_check_fn, &bc_args, 2, "");
        }

        var indices = [_]llvm.ValueRef{idx_v};
        return llvm.LLVMBuildInBoundsGEP2(self.builder, elem_llvm_ty, data_ptr, &indices, 1, "elt.p");
    }

    fn packClosure(self: *Codegen, fn_ptr: llvm.ValueRef, env_ptr: llvm.ValueRef) llvm.ValueRef {
        var c = llvm.LLVMGetUndef(self.closure_llvm_ty);
        c = llvm.LLVMBuildInsertValue(self.builder, c, fn_ptr, 0, "cl.fn");
        return llvm.LLVMBuildInsertValue(self.builder, c, env_ptr, 1, "cl.env");
    }

    fn emitExpr(self: *Codegen, expr: *const tc.HExpr) CodegenError!llvm.ValueRef {
        switch (expr.kind) {
            .int_lit => |n| return llvm.LLVMConstInt(self.toLlvmType(expr.ty), @bitCast(n), 1),
            .float_lit => |f| return llvm.LLVMConstReal(self.toLlvmType(expr.ty), f),
            .bool_lit => |b| return llvm.LLVMConstInt(llvm.LLVMInt1TypeInContext(self.ctx), @intFromBool(b), 0),
            .nil_lit, .zero_init => return llvm.LLVMConstNull(self.toLlvmType(expr.ty)),
            .rodata_cstr => |s| {
                const cs = try self.allocator.dupeSentinel(u8, s, 0);
                return llvm.LLVMBuildGlobalStringPtr(self.builder, cs.ptr, "cstr");
            },
            .string_lit => |s| return self.buildStaticString(s),
            .string_interp => |parts| return self.emitStringInterp(parts),
            .str_concat => |sc| {
                const lhs = try self.emitExpr(sc.lhs);
                const rhs = try self.emitExpr(sc.rhs);
                const i64_ty = llvm.LLVMInt64TypeInContext(self.ctx);
                const len_slot = llvm.LLVMBuildAlloca(self.builder, i64_ty, "cat.len");
                const a_ptr = llvm.LLVMBuildExtractValue(self.builder, lhs, 0, "a.p");
                const a_len = llvm.LLVMBuildExtractValue(self.builder, lhs, 1, "a.l");
                const b_ptr = llvm.LLVMBuildExtractValue(self.builder, rhs, 0, "b.p");
                const b_len = llvm.LLVMBuildExtractValue(self.builder, rhs, 1, "b.l");
                var args = [_]llvm.ValueRef{ a_ptr, a_len, b_ptr, b_len, len_slot };
                const out_ptr = llvm.LLVMBuildCall2(self.builder, self.rt.concat_ty, self.rt.concat_fn, &args, 5, "cat.p");
                const out_len = llvm.LLVMBuildLoad2(self.builder, i64_ty, len_slot, "cat.l");
                return self.packFatView(out_ptr, out_len);
            },
            .array_lit => |elems| {
                const elem_ty = expr.ty.array_ty.*;
                const elem_llvm = self.toLlvmType(elem_ty);
                const elem_sz = llvm.LLVMABISizeOfType(self.td, elem_llvm);
                const i64_ty = llvm.LLVMInt64TypeInContext(self.ctx);
                const ptr_ty = llvm.LLVMPointerTypeInContext(self.ctx, 0);

                var new_args = [_]llvm.ValueRef{
                    llvm.LLVMConstInt(i64_ty, elem_sz, 0),
                    llvm.LLVMConstInt(i64_ty, elems.len, 0),
                };
                const arr_ptr = llvm.LLVMBuildCall2(self.builder, self.rt.array_new_ty, self.rt.array_new_fn, &new_args, 2, "arr");
                if (elems.len > 0) {
                    const data_gep = llvm.LLVMBuildStructGEP2(self.builder, self.arr_hdr_llvm_ty, arr_ptr, 0, "arr.dp");
                    const data_ptr = llvm.LLVMBuildLoad2(self.builder, ptr_ty, data_gep, "arr.d");
                    for (elems, 0..) |el, idx| {
                        const v = try self.emitExpr(el);
                        var indices = [_]llvm.ValueRef{llvm.LLVMConstInt(i64_ty, idx, 0)};
                        const ep = llvm.LLVMBuildInBoundsGEP2(self.builder, elem_llvm, data_ptr, &indices, 1, "arr.ep");
                        _ = llvm.LLVMBuildStore(self.builder, v, ep);
                    }
                }
                return arr_ptr;
            },
            .static_array_lit => |elems| {
                var arr = llvm.LLVMGetUndef(self.toLlvmType(expr.ty));
                for (elems, 0..) |el, idx| {
                    const v = try self.emitExpr(el);
                    arr = llvm.LLVMBuildInsertValue(self.builder, arr, v, @intCast(idx), "sa.e");
                }
                return arr;
            },
            .local_ref => |slot| {
                return llvm.LLVMBuildLoad2(self.builder, self.toLlvmType(self.local_types[slot]), self.local_allocas[slot], "loc");
            },
            .fn_ref => |name| {
                return self.fns.get(name).?.fn_val;
            },
            .box_fn => |bf| {
                const raw_ptr = try self.emitExpr(bf.raw_fn);
                const thunk = try self.emitRawToClosureThunk(bf.fn_ty);
                return self.packClosure(thunk, raw_ptr);
            },
            .make_closure => |mc| {
                const env_ty = self.agg_llvm_types[mc.env_agg_id];
                const sz = llvm.LLVMABISizeOfType(self.td, env_ty);
                const i64_ty = llvm.LLVMInt64TypeInContext(self.ctx);
                var alloc_args = [_]llvm.ValueRef{llvm.LLVMConstInt(i64_ty, sz, 0)};
                const env_ptr = llvm.LLVMBuildCall2(self.builder, self.rt.gc_alloc_ty, self.rt.gc_alloc_fn, &alloc_args, 1, "env");
                for (mc.captures, 0..) |cap, idx| {
                    const cv = try self.emitExpr(cap);
                    const gep = llvm.LLVMBuildStructGEP2(self.builder, env_ty, env_ptr, @intCast(idx), "env.f");
                    _ = llvm.LLVMBuildStore(self.builder, cv, gep);
                }
                const fn_ptr = self.fns.get(mc.fn_name).?.fn_val;
                return self.packClosure(fn_ptr, env_ptr);
            },
            .capture_read => |cr| {
                const env_ptr = llvm.LLVMGetParam(self.current_fn.?, 0);
                const gep = llvm.LLVMBuildStructGEP2(self.builder, self.agg_llvm_types[cr.env_agg_id], env_ptr, cr.field_idx, "cap.p");
                return llvm.LLVMBuildLoad2(self.builder, self.toLlvmType(expr.ty), gep, "cap");
            },
            .block_expr => |be| {
                try self.emitScopedBlock(be.stmts);
                if (be.result) |r| return self.emitExpr(r);
                return llvm.LLVMConstInt(llvm.LLVMInt32TypeInContext(self.ctx), 0, 0);
            },
            .construct_enum => |ce| {
                const lay = self.enum_layouts[ce.enum_id];
                const i32_ty = llvm.LLVMInt32TypeInContext(self.ctx);
                if (!lay.has_payload) {
                    return llvm.LLVMConstInt(i32_ty, ce.tag, 0);
                }
                const tmp = llvm.LLVMBuildAlloca(self.builder, lay.llvm_ty, "enum.tmp");
                _ = llvm.LLVMBuildStore(self.builder, llvm.LLVMConstNull(lay.llvm_ty), tmp);
                const tag_ptr = llvm.LLVMBuildStructGEP2(self.builder, lay.llvm_ty, tmp, 0, "enum.tp");
                _ = llvm.LLVMBuildStore(self.builder, llvm.LLVMConstInt(i32_ty, ce.tag, 0), tag_ptr);
                if (ce.args.len > 0) {
                    const pay_ptr = llvm.LLVMBuildStructGEP2(self.builder, lay.llvm_ty, tmp, 1, "enum.pp");
                    const vstruct = lay.variant_payload_tys[ce.tag];
                    for (ce.args, 0..) |a, idx| {
                        const av = try self.emitExpr(a);
                        const fp = llvm.LLVMBuildStructGEP2(self.builder, vstruct, pay_ptr, @intCast(idx), "enum.fp");
                        _ = llvm.LLVMBuildStore(self.builder, av, fp);
                    }
                }
                return llvm.LLVMBuildLoad2(self.builder, lay.llvm_ty, tmp, "enum.v");
            },
            .enum_tag => |ex| {
                const v = try self.emitExpr(ex);
                const lay = self.enum_layouts[ex.ty.enum_ty];
                if (!lay.has_payload) return v;
                return llvm.LLVMBuildExtractValue(self.builder, v, 0, "enum.tag");
            },
            .enum_payload_read => |ep| {
                const lay = self.enum_layouts[ep.enum_id];
                const base_ptr = self.local_allocas[ep.slot];
                const pay_ptr = llvm.LLVMBuildStructGEP2(self.builder, lay.llvm_ty, base_ptr, 1, "enum.pp");
                const vstruct = lay.variant_payload_tys[ep.tag];
                const fp = llvm.LLVMBuildStructGEP2(self.builder, vstruct, pay_ptr, ep.field_idx, "enum.fp");
                return llvm.LLVMBuildLoad2(self.builder, self.toLlvmType(expr.ty), fp, "enum.f");
            },
            .match_expr => |me| {
                try self.emitStmt(me.setup.*);
                const fn_val = self.current_fn.?;
                const merge_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "match.end");
                const is_void = expr.ty.eql(.void_ty);

                var phi_vals: std.ArrayList(llvm.ValueRef) = .empty;
                var phi_bbs: std.ArrayList(llvm.BasicBlockRef) = .empty;

                for (me.arms) |arm| {
                    const cond = try self.emitExpr(arm.cond);
                    const arm_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "match.arm");
                    const next_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "match.next");
                    _ = llvm.LLVMBuildCondBr(self.builder, cond, arm_bb, next_bb);

                    llvm.LLVMPositionBuilderAtEnd(self.builder, arm_bb);
                    try self.emitScopedBlock(arm.body);
                    if (llvm.LLVMGetBasicBlockTerminator(llvm.LLVMGetInsertBlock(self.builder)) == null) {
                        if (!is_void) {
                            const rv = try self.emitExpr(arm.result.?);
                            try phi_vals.append(self.allocator, rv);
                            try phi_bbs.append(self.allocator, llvm.LLVMGetInsertBlock(self.builder));
                        }
                        _ = llvm.LLVMBuildBr(self.builder, merge_bb);
                    }
                    llvm.LLVMPositionBuilderAtEnd(self.builder, next_bb);
                }

                // Else / fallback arm
                try self.emitScopedBlock(me.else_body);
                if (llvm.LLVMGetBasicBlockTerminator(llvm.LLVMGetInsertBlock(self.builder)) == null) {
                    if (!is_void) {
                        const ev = if (me.else_result) |er|
                            try self.emitExpr(er)
                        else
                            llvm.LLVMConstNull(self.toLlvmType(expr.ty));
                        try phi_vals.append(self.allocator, ev);
                        try phi_bbs.append(self.allocator, llvm.LLVMGetInsertBlock(self.builder));
                    }
                    _ = llvm.LLVMBuildBr(self.builder, merge_bb);
                }

                llvm.LLVMPositionBuilderAtEnd(self.builder, merge_bb);
                if (is_void) {
                    return llvm.LLVMConstInt(llvm.LLVMInt32TypeInContext(self.ctx), 0, 0);
                }
                if (phi_vals.items.len == 0) {
                    return llvm.LLVMConstNull(self.toLlvmType(expr.ty));
                }
                const phi = llvm.LLVMBuildPhi(self.builder, self.toLlvmType(expr.ty), "match");
                llvm.LLVMAddIncoming(phi, phi_vals.items.ptr, phi_bbs.items.ptr, @intCast(phi_vals.items.len));
                return phi;
            },
            .deref => |ptr_ex| {
                const p = try self.emitExpr(ptr_ex);
                return llvm.LLVMBuildLoad2(self.builder, self.toLlvmType(expr.ty), p, "deref");
            },
            .ptr_cast => |ptr_ex| return self.emitExpr(ptr_ex),
            .int_to_ptr => |int_ex| {
                const iv = try self.emitExpr(int_ex);
                return llvm.LLVMBuildIntToPtr(self.builder, iv, self.toLlvmType(expr.ty), "inttoptr");
            },
            .ptr_offset => |po| {
                const p = try self.emitExpr(po.ptr_expr);
                const off = try self.emitExpr(po.offset);
                var indices = [_]llvm.ValueRef{off};
                return llvm.LLVMBuildGEP2(self.builder, self.toLlvmType(po.elem_ty), p, &indices, 1, "ptr.off");
            },
            .index_read => |ir| {
                const idx_v = try self.emitExpr(ir.index);
                const elt_ptr = try self.emitElementPtr(ir.target, ir.is_ptr, idx_v);
                return llvm.LLVMBuildLoad2(self.builder, self.toLlvmType(expr.ty), elt_ptr, "elt");
            },
            .str_len, .slice_len => |sexpr| {
                const sv = try self.emitExpr(sexpr);
                return llvm.LLVMBuildExtractValue(self.builder, sv, 1, "v.len");
            },
            .str_cstr, .slice_ptr => |sexpr| {
                const sv = try self.emitExpr(sexpr);
                return llvm.LLVMBuildExtractValue(self.builder, sv, 0, "v.ptr");
            },
            .str_from_cstr => |pexpr| {
                const p = try self.emitExpr(pexpr);
                var len_args = [_]llvm.ValueRef{p};
                const len = llvm.LLVMBuildCall2(self.builder, self.rt.cstr_len_ty, self.rt.cstr_len_fn, &len_args, 1, "clen");
                var args = [_]llvm.ValueRef{ p, len };
                const new_ptr = llvm.LLVMBuildCall2(self.builder, self.rt.str_from_bytes_ty, self.rt.str_from_bytes_fn, &args, 2, "str.p");
                return self.packFatView(new_ptr, len);
            },
            .str_from_bytes => |sfb| {
                const p = try self.emitExpr(sfb.ptr);
                const len = try self.emitExpr(sfb.len);
                var args = [_]llvm.ValueRef{ p, len };
                const new_ptr = llvm.LLVMBuildCall2(self.builder, self.rt.str_from_bytes_ty, self.rt.str_from_bytes_fn, &args, 2, "str.p");
                return self.packFatView(new_ptr, len);
            },
            .slice_range => |sr| {
                const sv = try self.emitExpr(sr.recv);
                const start_v = try self.emitExpr(sr.start);
                const stop_v = try self.emitExpr(sr.stop);
                const base_ptr = llvm.LLVMBuildExtractValue(self.builder, sv, 0, "sr.p");
                const orig_len = llvm.LLVMBuildExtractValue(self.builder, sv, 1, "sr.l");

                var sc_args = [_]llvm.ValueRef{ start_v, stop_v, orig_len };
                _ = llvm.LLVMBuildCall2(self.builder, self.rt.slice_check_ty, self.rt.slice_check_fn, &sc_args, 3, "");

                var indices = [_]llvm.ValueRef{start_v};
                const new_ptr = llvm.LLVMBuildInBoundsGEP2(self.builder, self.toLlvmType(sr.elem_ty), base_ptr, &indices, 1, "sl.p");
                const new_len = llvm.LLVMBuildSub(self.builder, stop_v, start_v, "sl.len");
                return self.packFatView(new_ptr, new_len);
            },
            .slice_to_string => |sexpr| {
                const sv = try self.emitExpr(sexpr);
                const ptr = llvm.LLVMBuildExtractValue(self.builder, sv, 0, "sl.p");
                const len = llvm.LLVMBuildExtractValue(self.builder, sv, 1, "sl.l");
                var args = [_]llvm.ValueRef{ ptr, len };
                const new_ptr = llvm.LLVMBuildCall2(self.builder, self.rt.str_from_bytes_ty, self.rt.str_from_bytes_fn, &args, 2, "str.p");
                return self.packFatView(new_ptr, len);
            },
            .array_len => |aexpr| {
                const arr_ptr = try self.emitExpr(aexpr);
                const gep = llvm.LLVMBuildStructGEP2(self.builder, self.arr_hdr_llvm_ty, arr_ptr, 1, "arr.lp");
                return llvm.LLVMBuildLoad2(self.builder, llvm.LLVMInt64TypeInContext(self.ctx), gep, "arr.len");
            },
            .array_cap => |aexpr| {
                const arr_ptr = try self.emitExpr(aexpr);
                const gep = llvm.LLVMBuildStructGEP2(self.builder, self.arr_hdr_llvm_ty, arr_ptr, 2, "arr.cp");
                return llvm.LLVMBuildLoad2(self.builder, llvm.LLVMInt64TypeInContext(self.ctx), gep, "arr.cap");
            },
            .array_as_slice => |aexpr| {
                const arr_ptr = try self.emitExpr(aexpr);
                const ptr_ty = llvm.LLVMPointerTypeInContext(self.ctx, 0);
                const i64_ty = llvm.LLVMInt64TypeInContext(self.ctx);
                const data_gep = llvm.LLVMBuildStructGEP2(self.builder, self.arr_hdr_llvm_ty, arr_ptr, 0, "arr.dp");
                const len_gep = llvm.LLVMBuildStructGEP2(self.builder, self.arr_hdr_llvm_ty, arr_ptr, 1, "arr.lp");
                const data_ptr = llvm.LLVMBuildLoad2(self.builder, ptr_ty, data_gep, "arr.d");
                const len_v = llvm.LLVMBuildLoad2(self.builder, i64_ty, len_gep, "arr.l");
                return self.packFatView(data_ptr, len_v);
            },
            .array_push => |ap| {
                const arr_ptr = try self.emitExpr(ap.arr);
                const val = try self.emitExpr(ap.value);
                const elem_llvm = self.toLlvmType(ap.value.ty);
                const elem_sz = llvm.LLVMABISizeOfType(self.td, elem_llvm);
                const i64_ty = llvm.LLVMInt64TypeInContext(self.ctx);
                var args = [_]llvm.ValueRef{ arr_ptr, llvm.LLVMConstInt(i64_ty, elem_sz, 0) };
                const slot_ptr = llvm.LLVMBuildCall2(self.builder, self.rt.array_push_slot_ty, self.rt.array_push_slot_fn, &args, 2, "push.p");
                _ = llvm.LLVMBuildStore(self.builder, val, slot_ptr);
                return llvm.LLVMConstInt(llvm.LLVMInt32TypeInContext(self.ctx), 0, 0);
            },
            .array_pop => |aexpr| {
                const arr_ptr = try self.emitExpr(aexpr);
                const elem_ty = aexpr.ty.array_ty.*;
                const elem_llvm = self.toLlvmType(elem_ty);
                const elem_sz = llvm.LLVMABISizeOfType(self.td, elem_llvm);
                const i64_ty = llvm.LLVMInt64TypeInContext(self.ctx);
                var args = [_]llvm.ValueRef{ arr_ptr, llvm.LLVMConstInt(i64_ty, elem_sz, 0) };
                const slot_ptr = llvm.LLVMBuildCall2(self.builder, self.rt.array_pop_slot_ty, self.rt.array_pop_slot_fn, &args, 2, "pop.p");

                const has_val = llvm.LLVMBuildIsNotNull(self.builder, slot_ptr, "pop.some");
                const fn_val = self.current_fn.?;
                const some_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "pop.hit");
                const none_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "pop.nil");
                const merge_bb = llvm.LLVMAppendBasicBlockInContext(self.ctx, fn_val, "pop.end");

                _ = llvm.LLVMBuildCondBr(self.builder, has_val, some_bb, none_bb);

                llvm.LLVMPositionBuilderAtEnd(self.builder, some_bb);
                const loaded = llvm.LLVMBuildLoad2(self.builder, elem_llvm, slot_ptr, "pop.v");
                const wrapped = if (elem_ty == .optional) loaded else self.wrapOptVal(expr.ty, elem_ty, loaded);
                const some_end = llvm.LLVMGetInsertBlock(self.builder);
                _ = llvm.LLVMBuildBr(self.builder, merge_bb);

                llvm.LLVMPositionBuilderAtEnd(self.builder, none_bb);
                const none_v = llvm.LLVMConstNull(self.toLlvmType(expr.ty));
                _ = llvm.LLVMBuildBr(self.builder, merge_bb);

                llvm.LLVMPositionBuilderAtEnd(self.builder, merge_bb);
                const phi = llvm.LLVMBuildPhi(self.builder, self.toLlvmType(expr.ty), "pop");
                var vals = [_]llvm.ValueRef{ wrapped, none_v };
                var bbs = [_]llvm.BasicBlockRef{ some_end, none_bb };
                llvm.LLVMAddIncoming(phi, &vals, &bbs, 2);
                return phi;
            },
            .static_array_len => |sal| {
                if (sal.recv.kind != .local_ref and sal.recv.kind != .field_read and sal.recv.kind != .deref) {
                    _ = try self.emitExpr(sal.recv);
                }
                return llvm.LLVMConstInt(llvm.LLVMInt64TypeInContext(self.ctx), sal.len, 0);
            },
            .static_array_as_slice => |sas| {
                const base_ptr = if (sas.is_ptr) try self.emitExpr(sas.target) else try self.emitValueAddress(sas.target);
                const len_v = llvm.LLVMConstInt(llvm.LLVMInt64TypeInContext(self.ctx), sas.len, 0);
                return self.packFatView(base_ptr, len_v);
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
                            call_args[i + 1] = try self.emitValueAddress(a);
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
                if (fr.receiver.kind == .local_ref or fr.receiver.kind == .deref or fr.receiver.kind == .field_read or fr.receiver.kind == .index_read or fr.receiver.kind == .capture_read) {
                    const p = try self.emitValueAddress(fr.receiver);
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
            .arena_alloc_slice => |aas| {
                const arena_ptr = try self.emitExpr(aas.arena_expr);
                const count_v = try self.emitExpr(aas.count);
                const elem_llvm = self.toLlvmType(aas.elem_ty);
                const elem_sz = llvm.LLVMABISizeOfType(self.td, elem_llvm);
                const elem_al = llvm.LLVMABIAlignmentOfType(self.td, elem_llvm);
                const i64_ty = llvm.LLVMInt64TypeInContext(self.ctx);
                const total_bytes = llvm.LLVMBuildMul(self.builder, count_v, llvm.LLVMConstInt(i64_ty, elem_sz, 0), "a.sz");
                var args = [_]llvm.ValueRef{
                    arena_ptr,
                    total_bytes,
                    llvm.LLVMConstInt(i64_ty, elem_al, 0),
                };
                const data_ptr = llvm.LLVMBuildCall2(self.builder, self.rt.arena_alloc_ty, self.rt.arena_alloc_fn, &args, 3, "a.sl");
                return self.packFatView(data_ptr, count_v);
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
                    .not, .bit_not => llvm.LLVMBuildNot(self.builder, v, "not"),
                };
            },
            .binary => |b| return self.emitBinary(b.op, b.lhs, b.rhs),
            .call_fn => |cf| {
                const rec = self.fns.get(cf.name).?;
                var args = try self.allocator.alloc(llvm.ValueRef, cf.args.len);
                for (cf.args, 0..) |a, i| {
                    if (i == 0 and cf.is_mut_method and a.ty == .struct_ty) {
                        args[i] = try self.emitValueAddress(a);
                    } else if (i < rec.param_const_ptr.len and rec.param_const_ptr[i]) {
                        args[i] = try self.emitValueAddress(a);
                    } else {
                        args[i] = try self.emitExpr(a);
                    }
                }
                const aptr: ?[*]llvm.ValueRef = if (args.len > 0) args.ptr else null;
                const cname: [*:0]const u8 = if (rec.ret_ty.eql(.void_ty)) "" else "call";
                return llvm.LLVMBuildCall2(self.builder, rec.fn_ty, rec.fn_val, aptr, @intCast(args.len), cname);
            },
            .call_indirect => |ci| {
                const callee_val = try self.emitExpr(ci.callee);
                const ptr_ty = llvm.LLVMPointerTypeInContext(self.ctx, 0);
                const cname: [*:0]const u8 = if (ci.fn_ty.ret_ty.eql(.void_ty)) "" else "icall";

                if (ci.fn_ty.is_nogc) {
                    var ptypes = try self.allocator.alloc(llvm.TypeRef, ci.fn_ty.params.len);
                    var args = try self.allocator.alloc(llvm.ValueRef, ci.args.len);
                    for (ci.fn_ty.params, ci.args, 0..) |pty, a, i| {
                        const by_cptr = self.isLargeByConstPtr(pty);
                        ptypes[i] = if (by_cptr) ptr_ty else self.toLlvmType(pty);
                        args[i] = if (by_cptr) try self.emitValueAddress(a) else try self.emitExpr(a);
                    }
                    const p_ptr: ?[*]llvm.TypeRef = if (ptypes.len > 0) ptypes.ptr else null;
                    const llvm_fn_ty = llvm.LLVMFunctionType(self.toLlvmType(ci.fn_ty.ret_ty), p_ptr, @intCast(ptypes.len), 0);
                    const aptr: ?[*]llvm.ValueRef = if (args.len > 0) args.ptr else null;
                    return llvm.LLVMBuildCall2(self.builder, llvm_fn_ty, callee_val, aptr, @intCast(args.len), cname);
                }

                const fn_ptr = llvm.LLVMBuildExtractValue(self.builder, callee_val, 0, "cl.fp");
                const env_ptr = llvm.LLVMBuildExtractValue(self.builder, callee_val, 1, "cl.ep");
                var ptypes = try self.allocator.alloc(llvm.TypeRef, ci.fn_ty.params.len + 1);
                var args = try self.allocator.alloc(llvm.ValueRef, ci.args.len + 1);
                ptypes[0] = ptr_ty;
                args[0] = env_ptr;
                for (ci.fn_ty.params, ci.args, 0..) |pty, a, i| {
                    const by_cptr = self.isLargeByConstPtr(pty);
                    ptypes[i + 1] = if (by_cptr) ptr_ty else self.toLlvmType(pty);
                    args[i + 1] = if (by_cptr) try self.emitValueAddress(a) else try self.emitExpr(a);
                }
                const llvm_fn_ty = llvm.LLVMFunctionType(self.toLlvmType(ci.fn_ty.ret_ty), ptypes.ptr, @intCast(ptypes.len), 0);
                return llvm.LLVMBuildCall2(self.builder, llvm_fn_ty, fn_ptr, args.ptr, @intCast(args.len), cname);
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
            .bit_and => llvm.LLVMBuildAnd(self.builder, lhs, rhs, "band"),
            .bit_or => llvm.LLVMBuildOr(self.builder, lhs, rhs, "bor"),
            .bit_xor => llvm.LLVMBuildXor(self.builder, lhs, rhs, "bxor"),
            .shl => llvm.LLVMBuildShl(self.builder, lhs, rhs, "shl"),
            .shr => if (signed) llvm.LLVMBuildAShr(self.builder, lhs, rhs, "ashr") else llvm.LLVMBuildLShr(self.builder, lhs, rhs, "lshr"),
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
        return self.packFatView(ptr, len);
    }

    fn packFatView(self: *Codegen, ptr: llvm.ValueRef, len: llvm.ValueRef) llvm.ValueRef {
        var s = llvm.LLVMGetUndef(self.str_llvm_ty);
        s = llvm.LLVMBuildInsertValue(self.builder, s, ptr, 0, "v.0");
        return llvm.LLVMBuildInsertValue(self.builder, s, len, 1, "v.1");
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
            acc = self.packFatView(cat_ptr, cat_len);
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
            return self.packFatView(p, l);
        }
        if (ex.ty.isFloat()) {
            const f64_v = if (ex.ty == .f32_ty) llvm.LLVMBuildFPExt(self.builder, v, llvm.LLVMDoubleTypeInContext(self.ctx), "fpext") else v;
            var args = [_]llvm.ValueRef{ f64_v, len_slot };
            const p = llvm.LLVMBuildCall2(self.builder, self.rt.f64_str_ty, self.rt.f64_str_fn, &args, 2, "fs.p");
            const l = llvm.LLVMBuildLoad2(self.builder, i64_ty, len_slot, "fs.l");
            return self.packFatView(p, l);
        }
        if (ex.ty.isSignedInt()) {
            const w = if (ex.ty == .i64_ty) v else llvm.LLVMBuildSExt(self.builder, v, i64_ty, "sext");
            var args = [_]llvm.ValueRef{ w, len_slot };
            const p = llvm.LLVMBuildCall2(self.builder, self.rt.i64_str_ty, self.rt.i64_str_fn, &args, 2, "is.p");
            const l = llvm.LLVMBuildLoad2(self.builder, i64_ty, len_slot, "is.l");
            return self.packFatView(p, l);
        }
        const uw = if (ex.ty == .u64_ty or ex.ty == .usize_ty) v else llvm.LLVMBuildZExt(self.builder, v, i64_ty, "zext");
        var args = [_]llvm.ValueRef{ uw, len_slot };
        const p = llvm.LLVMBuildCall2(self.builder, self.rt.u64_str_ty, self.rt.u64_str_fn, &args, 2, "us.p");
        const l = llvm.LLVMBuildLoad2(self.builder, i64_ty, len_slot, "us.l");
        return self.packFatView(p, l);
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
            .ptr, .arena_ty, .class_ty, .array_ty => true,
            .fn_ty => |fi| fi.is_nogc,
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

    fn toLlvmType(self: *const Codegen, ty: tc.Type) llvm.TypeRef {
        return switch (ty) {
            .void_ty => llvm.LLVMVoidTypeInContext(self.ctx),
            .bool_ty => llvm.LLVMInt1TypeInContext(self.ctx),
            .i8_ty, .u8_ty => llvm.LLVMInt8TypeInContext(self.ctx),
            .i16_ty, .u16_ty => llvm.LLVMInt16TypeInContext(self.ctx),
            .i32_ty, .u32_ty => llvm.LLVMInt32TypeInContext(self.ctx),
            .i64_ty, .u64_ty, .usize_ty => llvm.LLVMInt64TypeInContext(self.ctx),
            .f32_ty => llvm.LLVMFloatTypeInContext(self.ctx),
            .f64_ty => llvm.LLVMDoubleTypeInContext(self.ctx),
            .string_ty, .slice_ty => self.str_llvm_ty,
            .struct_ty => |sid| self.agg_llvm_types[sid],
            .enum_ty => |eid| self.enum_layouts[eid].llvm_ty,
            .static_array => |sa| llvm.LLVMArrayType2(self.toLlvmType(sa.elem.*), sa.len),
            .fn_ty => |fi| if (fi.is_nogc) llvm.LLVMPointerTypeInContext(self.ctx, 0) else self.closure_llvm_ty,
            .class_ty, .array_ty, .arena_ty, .ptr, .nil_ty => llvm.LLVMPointerTypeInContext(self.ctx, 0),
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

        var p_init = [_]llvm.TypeRef{ i32_ty, ptr_ty };
        self.rt.init_ty = llvm.LLVMFunctionType(void_ty, &p_init, 2, 0);
        self.rt.init_fn = llvm.LLVMAddFunction(self.mod, "hl_init_args", self.rt.init_ty);

        var p_cstr_len = [_]llvm.TypeRef{ptr_ty};
        self.rt.cstr_len_ty = llvm.LLVMFunctionType(i64_ty, &p_cstr_len, 1, 0);
        self.rt.cstr_len_fn = llvm.LLVMAddFunction(self.mod, "hl_cstr_len", self.rt.cstr_len_ty);

        var p_size = [_]llvm.TypeRef{i64_ty};
        self.rt.gc_alloc_ty = llvm.LLVMFunctionType(ptr_ty, &p_size, 1, 0);
        self.rt.gc_alloc_fn = llvm.LLVMAddFunction(self.mod, "hl_gc_alloc", self.rt.gc_alloc_ty);

        var p_two_i64 = [_]llvm.TypeRef{ i64_ty, i64_ty };
        self.rt.array_new_ty = llvm.LLVMFunctionType(ptr_ty, &p_two_i64, 2, 0);
        self.rt.array_new_fn = llvm.LLVMAddFunction(self.mod, "hl_array_new", self.rt.array_new_ty);

        var p_ptr_i64 = [_]llvm.TypeRef{ ptr_ty, i64_ty };
        self.rt.array_push_slot_ty = llvm.LLVMFunctionType(ptr_ty, &p_ptr_i64, 2, 0);
        self.rt.array_push_slot_fn = llvm.LLVMAddFunction(self.mod, "hl_array_push_slot", self.rt.array_push_slot_ty);

        self.rt.array_pop_slot_ty = llvm.LLVMFunctionType(ptr_ty, &p_ptr_i64, 2, 0);
        self.rt.array_pop_slot_fn = llvm.LLVMAddFunction(self.mod, "hl_array_pop_slot", self.rt.array_pop_slot_ty);

        self.rt.bounds_check_ty = llvm.LLVMFunctionType(void_ty, &p_two_i64, 2, 0);
        self.rt.bounds_check_fn = llvm.LLVMAddFunction(self.mod, "hl_bounds_check", self.rt.bounds_check_ty);

        var p_three_i64 = [_]llvm.TypeRef{ i64_ty, i64_ty, i64_ty };
        self.rt.slice_check_ty = llvm.LLVMFunctionType(void_ty, &p_three_i64, 3, 0);
        self.rt.slice_check_fn = llvm.LLVMAddFunction(self.mod, "hl_slice_check", self.rt.slice_check_ty);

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

        self.rt.puts_len_ty = llvm.LLVMFunctionType(i32_ty, &p_ptr_i64, 2, 0);
        self.rt.puts_len_fn = llvm.LLVMAddFunction(self.mod, "hl_puts_len", self.rt.puts_len_ty);

        var p_cat = [_]llvm.TypeRef{ ptr_ty, i64_ty, ptr_ty, i64_ty, ptr_ty };
        self.rt.concat_ty = llvm.LLVMFunctionType(ptr_ty, &p_cat, 5, 0);
        self.rt.concat_fn = llvm.LLVMAddFunction(self.mod, "hl_str_concat_len", self.rt.concat_ty);

        self.rt.str_from_bytes_ty = llvm.LLVMFunctionType(ptr_ty, &p_ptr_i64, 2, 0);
        self.rt.str_from_bytes_fn = llvm.LLVMAddFunction(self.mod, "hl_str_from_bytes", self.rt.str_from_bytes_ty);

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
