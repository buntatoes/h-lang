const std = @import("std");
const ast = @import("ast.zig");
const token = @import("token.zig");

pub const SemaError = error{
    UndefinedSymbol,
    DuplicateSymbol,
    TypeMismatch,
    ConstReassign,
    ImmutableMutation,
    NoGcViolation,
    InvalidArgCount,
    UnsupportedFeature,
    OutOfMemory,
};

pub const AggregateId = u32;

pub const FnTypeInfo = struct {
    params: []const Type,
    ret_ty: Type,
    is_nogc: bool,

    pub fn sameSignature(a: FnTypeInfo, b: FnTypeInfo) bool {
        if (!a.ret_ty.eql(b.ret_ty)) return false;
        if (a.params.len != b.params.len) return false;
        for (a.params, b.params) |pa, pb| {
            if (!pa.eql(pb)) return false;
        }
        return true;
    }
};

pub const Type = union(enum) {
    void_ty,
    bool_ty,
    i8_ty,
    i16_ty,
    i32_ty,
    i64_ty,
    u8_ty,
    u16_ty,
    u32_ty,
    u64_ty,
    usize_ty,
    f32_ty,
    f64_ty,
    string_ty, // { ptr: Ptr[U8], len: Usize }
    arena_ty,
    nil_ty,
    struct_ty: AggregateId,
    class_ty: AggregateId,
    fn_ty: *const FnTypeInfo,
    ptr: *const Type,
    optional: *const Type,

    pub fn eql(a: Type, b: Type) bool {
        if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
        return switch (a) {
            .struct_ty => |sa| sa == b.struct_ty,
            .class_ty => |ca| ca == b.class_ty,
            .fn_ty => |fa| fa.is_nogc == b.fn_ty.is_nogc and fa.sameSignature(b.fn_ty.*),
            .ptr => |pa| pa.eql(b.ptr.*),
            .optional => |oa| oa.eql(b.optional.*),
            else => true,
        };
    }

    pub fn isSignedInt(self: Type) bool {
        return switch (self) {
            .i8_ty, .i16_ty, .i32_ty, .i64_ty => true,
            else => false,
        };
    }

    pub fn isUnsignedInt(self: Type) bool {
        return switch (self) {
            .u8_ty, .u16_ty, .u32_ty, .u64_ty, .usize_ty => true,
            else => false,
        };
    }

    pub fn isInt(self: Type) bool {
        return self.isSignedInt() or self.isUnsignedInt();
    }

    pub fn isFloat(self: Type) bool {
        return self == .f32_ty or self == .f64_ty;
    }

    pub fn isNumeric(self: Type) bool {
        return self.isInt() or self.isFloat();
    }

    pub fn unwrapOptional(self: Type) ?Type {
        return switch (self) {
            .optional => |inner| inner.*,
            else => null,
        };
    }
};

pub const FieldInfo = struct {
    name: []const u8,
    ty: Type,
    index: u32,
};

pub const AggregateInfo = struct {
    id: AggregateId,
    kind: ast.AggregateKind,
    name: []const u8,
    repr_c: bool,
    fields: []const FieldInfo,
};

pub const LocalInfo = struct {
    name: []const u8,
    ty: Type,
    is_param: bool,
    is_const: bool,
};

pub const ExternFnInfo = struct {
    name: []const u8,
    params: []const Type,
    ret_ty: Type,
    is_variadic: bool,
};

pub const FnInfo = struct {
    name: []const u8,
    owner_agg: ?AggregateId = null,
    is_mut_method: bool = false,
    is_nogc: bool,
    param_count: u32,
    locals: []const LocalInfo,
    ret_ty: Type,
    body: []const HStmt,
};

pub const HProgram = struct {
    aggregates: []const AggregateInfo,
    extern_fns: []const ExternFnInfo,
    functions: []const FnInfo,
};

pub const HStmt = union(enum) {
    assign: struct {
        slot: u32,
        value: *const HExpr,
    },
    field_store: struct {
        base_target: *const HExpr, // local_ref (struct slot) or pointer/class expr
        is_ptr: bool,
        agg_id: AggregateId,
        field_idx: u32,
        value: *const HExpr,
    },
    deref_store: struct {
        ptr_expr: *const HExpr,
        value: *const HExpr,
    },
    if_stmt: struct {
        cond: *const HExpr,
        then_body: []const HStmt,
        else_body: []const HStmt,
    },
    while_stmt: struct {
        cond: *const HExpr,
        body: []const HStmt,
    },
    with_arena: struct {
        arena_slot: u32,
        size_expr: *const HExpr,
        body: []const HStmt,
    },
    defer_stmt: *const HExpr,
    return_stmt: ?*const HExpr,
    expr_stmt: *const HExpr,
};

pub const HStringPart = union(enum) {
    literal: []const u8,
    expr: *const HExpr,
};

pub const HExpr = struct {
    ty: Type,
    kind: Kind,

    pub const Kind = union(enum) {
        int_lit: i64,
        float_lit: f64,
        bool_lit: bool,
        nil_lit,
        rodata_cstr: []const u8,
        string_lit: []const u8,
        string_interp: []const HStringPart,
        local_ref: u32,
        fn_ref: []const u8,
        retag: *const HExpr,
        deref: *const HExpr,
        str_len: *const HExpr,
        str_cstr: *const HExpr,
        construct_struct: struct {
            agg_id: AggregateId,
            args: []const *const HExpr,
        },
        construct_class: struct {
            agg_id: AggregateId,
            init_mangled: ?[]const u8,
            args: []const *const HExpr,
        },
        field_read: struct {
            receiver: *const HExpr,
            is_ptr: bool,
            agg_id: AggregateId,
            field_idx: u32,
        },
        safe_nav: struct {
            recv_opt: *const HExpr,
            unwrapped_slot: u32,
            body: *const HExpr,
        },
        arena_alloc: struct {
            arena_expr: *const HExpr,
            elem_ty: Type,
        },
        heap_alloc: struct {
            elem_ty: Type,
        },
        heap_free: *const HExpr,
        cast: struct {
            expr: *const HExpr,
            to_ty: Type,
        },
        wrap_opt: *const HExpr,
        unwrap_opt: *const HExpr,
        is_some: *const HExpr,
        coalesce: struct {
            lhs: *const HExpr,
            rhs: *const HExpr,
        },
        unary: struct {
            op: ast.UnaryOp,
            operand: *const HExpr,
        },
        binary: struct {
            op: ast.BinaryOp,
            lhs: *const HExpr,
            rhs: *const HExpr,
        },
        call_fn: struct {
            name: []const u8,
            is_extern: bool,
            is_mut_method: bool,
            args: []const *const HExpr,
        },
        call_indirect: struct {
            callee: *const HExpr,
            fn_ty: *const FnTypeInfo,
            args: []const *const HExpr,
        },
        builtin_puts: *const HExpr,
    };
};

const MethodSig = struct {
    name: []const u8,
    mangled: []const u8,
    owner_agg: AggregateId,
    is_mut: bool,
    is_nogc: bool,
    params: []const Type, // excludes implicit self
    ret_ty: Type,
    ast_decl: ast.FnDecl,
};

const AggregateEntry = struct {
    id: AggregateId,
    kind: ast.AggregateKind,
    name: []const u8,
    repr_c: bool,
    fields: []FieldInfo,
    methods: std.ArrayList(MethodSig) = .empty,
};

const FnSig = struct {
    name: []const u8,
    is_nogc: bool,
    params: []const Type,
    ret_ty: Type,
    ast_decl: ast.FnDecl,
};

const ScopedVar = struct {
    slot: u32,
    name: []const u8,
    ty: Type,
    is_param: bool,
    is_const: bool,
};

pub const TypeChecker = struct {
    allocator: std.mem.Allocator,
    aggregates: std.ArrayList(AggregateEntry) = .empty,
    extern_fns: std.ArrayList(ExternFnInfo) = .empty,
    fn_sigs: std.ArrayList(FnSig) = .empty,
    diag_msg: ?[]const u8 = null,
    diag_span: ?token.Span = null,

    // Per-function state
    scoped_vars: std.ArrayList(ScopedVar) = .empty,
    local_infos: std.ArrayList(LocalInfo) = .empty,
    narrowed: std.StringHashMap(Type),
    current_ret: Type = .void_ty,
    current_nogc: bool = false,
    current_agg: ?AggregateId = null,
    current_is_mut_method: bool = false,

    pub fn init(allocator: std.mem.Allocator) TypeChecker {
        return .{
            .allocator = allocator,
            .narrowed = std.StringHashMap(Type).init(allocator),
        };
    }

    fn fail(self: *TypeChecker, span: ?token.Span, msg: []const u8, err: SemaError) SemaError {
        if (self.diag_msg == null) {
            self.diag_msg = msg;
            self.diag_span = span;
        }
        return err;
    }

    pub fn check(self: *TypeChecker, prog: ast.Program) SemaError!HProgram {
        // Pass 1a: register all struct and class names first so fields/methods can self-reference or cross-reference.
        for (prog.decls) |decl| {
            if (decl == .aggregate_decl) {
                const ad = decl.aggregate_decl;
                if (self.findAggregate(ad.name) != null or isBuiltinTypeName(ad.name)) {
                    return self.fail(ad.span, "duplicate or reserved type name", error.DuplicateSymbol);
                }
                const id: AggregateId = @intCast(self.aggregates.items.len);
                try self.aggregates.append(self.allocator, .{
                    .id = id,
                    .kind = ad.kind,
                    .name = ad.name,
                    .repr_c = ad.repr_c,
                    .fields = &.{},
                });
            }
        }

        // Pass 1b: resolve aggregate fields & method signatures, extern fns, and top-level fn signatures.
        for (prog.decls) |decl| {
            switch (decl) {
                .aggregate_decl => |ad| try self.registerAggregateMembers(ad),
                .extern_fn => |ext| {
                    if (!std.mem.eql(u8, ext.abi, "C")) {
                        return self.fail(ext.span, "only extern \"C\" ABI is supported", error.UnsupportedFeature);
                    }
                    var params = try self.allocator.alloc(Type, ext.params.len);
                    for (ext.params, 0..) |p, i| {
                        params[i] = try self.resolveType(p.type_ann.?);
                    }
                    const ret = if (ext.ret_type) |rt| try self.resolveType(rt) else Type.void_ty;
                    try self.extern_fns.append(self.allocator, .{
                        .name = ext.name,
                        .params = params,
                        .ret_ty = ret,
                        .is_variadic = ext.is_variadic,
                    });
                },
                .fn_decl => |f| {
                    for (self.fn_sigs.items) |existing| {
                        if (std.mem.eql(u8, existing.name, f.name)) {
                            return self.fail(f.span, "duplicate function declaration", error.DuplicateSymbol);
                        }
                    }
                    var params = try self.allocator.alloc(Type, f.params.len);
                    for (f.params, 0..) |p, i| {
                        if (p.is_ivar) {
                            return self.fail(p.span, "@field parameter shorthand is only valid in class 'initialize'", error.TypeMismatch);
                        }
                        params[i] = try self.resolveType(p.type_ann.?);
                    }
                    const ret = if (f.ret_type) |rt| try self.resolveType(rt) else Type.void_ty;
                    try self.fn_sigs.append(self.allocator, .{
                        .name = f.name,
                        .is_nogc = f.is_nogc,
                        .params = params,
                        .ret_ty = ret,
                        .ast_decl = f,
                    });
                },
            }
        }

        // Pass 2: check all top-level functions and struct/class methods.
        var hir_fns: std.ArrayList(FnInfo) = .empty;
        for (self.fn_sigs.items) |sig| {
            try hir_fns.append(self.allocator, try self.checkTopFn(sig));
        }
        for (self.aggregates.items) |ag| {
            for (ag.methods.items) |msig| {
                try hir_fns.append(self.allocator, try self.checkAggregateMethod(ag, msig));
            }
        }

        var hir_aggs = try self.allocator.alloc(AggregateInfo, self.aggregates.items.len);
        for (self.aggregates.items, 0..) |ag, i| {
            hir_aggs[i] = .{
                .id = ag.id,
                .kind = ag.kind,
                .name = ag.name,
                .repr_c = ag.repr_c,
                .fields = ag.fields,
            };
        }

        return .{
            .aggregates = hir_aggs,
            .extern_fns = try self.extern_fns.toOwnedSlice(self.allocator),
            .functions = try hir_fns.toOwnedSlice(self.allocator),
        };
    }

    fn registerAggregateMembers(self: *TypeChecker, ad: ast.AggregateDecl) SemaError!void {
        const aid = self.findAggregate(ad.name).?;
        var fields = try self.allocator.alloc(FieldInfo, ad.fields.len);
        for (ad.fields, 0..) |fld, i| {
            for (ad.fields[0..i]) |prev| {
                if (std.mem.eql(u8, prev.name, fld.name)) {
                    return self.fail(fld.span, "duplicate field in type declaration", error.DuplicateSymbol);
                }
            }
            fields[i] = .{
                .name = fld.name,
                .ty = try self.resolveType(fld.type_ann),
                .index = @intCast(i),
            };
        }
        self.aggregates.items[aid].fields = fields;

        for (ad.methods) |m| {
            if (self.findField(aid, m.name) != null) {
                return self.fail(m.span, "method name collides with field name", error.DuplicateSymbol);
            }
            for (self.aggregates.items[aid].methods.items) |existing| {
                if (std.mem.eql(u8, existing.name, m.name)) {
                    return self.fail(m.span, "duplicate method in type declaration", error.DuplicateSymbol);
                }
            }
            const is_init = std.mem.eql(u8, m.name, "initialize");
            if (is_init and ad.kind != .class_kind) {
                return self.fail(m.span, "'initialize' constructor is only supported on 'class' types", error.UnsupportedFeature);
            }

            var params = try self.allocator.alloc(Type, m.params.len);
            for (m.params, 0..) |p, i| {
                if (p.is_ivar) {
                    if (!is_init or ad.kind != .class_kind) {
                        return self.fail(p.span, "@field parameter shorthand is only valid in class 'initialize'", error.TypeMismatch);
                    }
                    const fld = self.findField(aid, p.name) orelse {
                        return self.fail(p.span, "unknown @field in 'initialize' parameter list", error.UndefinedSymbol);
                    };
                    if (p.type_ann) |ta| {
                        const resolved = try self.resolveType(ta);
                        if (!resolved.eql(fld.ty)) {
                            return self.fail(p.span, "@field parameter type does not match declared field type", error.TypeMismatch);
                        }
                    }
                    params[i] = fld.ty;
                } else {
                    params[i] = try self.resolveType(p.type_ann.?);
                }
            }

            const ret = if (m.ret_type) |rt| try self.resolveType(rt) else Type.void_ty;
            if (is_init and !ret.eql(.void_ty)) {
                return self.fail(m.span, "class 'initialize' must have Void return type", error.TypeMismatch);
            }

            const mangled = try std.fmt.allocPrint(self.allocator, "{s}__{s}", .{ ad.name, m.name });
            try self.aggregates.items[aid].methods.append(self.allocator, .{
                .name = m.name,
                .mangled = mangled,
                .owner_agg = aid,
                .is_mut = m.is_mut,
                .is_nogc = m.is_nogc,
                .params = params,
                .ret_ty = ret,
                .ast_decl = m,
            });
        }
    }

    fn checkTopFn(self: *TypeChecker, sig: FnSig) SemaError!FnInfo {
        self.resetFnState(sig.ret_ty, sig.is_nogc, null, false);
        for (sig.ast_decl.params, sig.params) |p, pty| {
            _ = try self.addLocal(p.name, pty, true, true);
        }
        var body = try self.checkBlock(sig.ast_decl.body);
        body = try self.applyImplicitReturn(body, sig.ret_ty, sig.ast_decl.span);
        return .{
            .name = sig.name,
            .owner_agg = null,
            .is_mut_method = false,
            .is_nogc = sig.is_nogc,
            .param_count = @intCast(sig.params.len),
            .locals = try self.local_infos.toOwnedSlice(self.allocator),
            .ret_ty = sig.ret_ty,
            .body = body,
        };
    }

    fn checkAggregateMethod(self: *TypeChecker, ag: AggregateEntry, msig: MethodSig) SemaError!FnInfo {
        const is_class = (ag.kind == .class_kind);
        self.resetFnState(msig.ret_ty, msig.is_nogc, ag.id, msig.is_mut or is_class);

        // Class methods receive `self: Class` (GC heap pointer); `mut def` struct methods receive `Ptr[Struct]`;
        // non-mut struct methods receive `Struct` (passed in reg or const-ptr by codegen).
        const self_ty: Type = if (is_class)
            .{ .class_ty = ag.id }
        else if (msig.is_mut)
            .{ .ptr = try self.boxType(.{ .struct_ty = ag.id }) }
        else
            .{ .struct_ty = ag.id };
        const self_slot = try self.addLocal("self", self_ty, true, !(msig.is_mut or is_class));

        var prefix_stmts: std.ArrayList(HStmt) = .empty;
        for (msig.ast_decl.params, msig.params) |p, pty| {
            const p_slot = try self.addLocal(p.name, pty, true, true);
            if (p.is_ivar) {
                const fld = self.findField(ag.id, p.name).?;
                const self_ref = try self.boxExpr(.{ .ty = self_ty, .kind = .{ .local_ref = self_slot } });
                const param_ref = try self.boxExpr(.{ .ty = pty, .kind = .{ .local_ref = p_slot } });
                try prefix_stmts.append(self.allocator, .{ .field_store = .{
                    .base_target = self_ref,
                    .is_ptr = true,
                    .agg_id = ag.id,
                    .field_idx = fld.index,
                    .value = param_ref,
                } });
            }
        }

        const checked_body = try self.checkBlock(msig.ast_decl.body);
        var full_body: []const HStmt = checked_body;
        if (prefix_stmts.items.len > 0) {
            try prefix_stmts.appendSlice(self.allocator, checked_body);
            full_body = try prefix_stmts.toOwnedSlice(self.allocator);
        }
        full_body = try self.applyImplicitReturn(full_body, msig.ret_ty, msig.ast_decl.span);

        return .{
            .name = msig.mangled,
            .owner_agg = ag.id,
            .is_mut_method = msig.is_mut,
            .is_nogc = msig.is_nogc,
            .param_count = @intCast(msig.params.len + 1),
            .locals = try self.local_infos.toOwnedSlice(self.allocator),
            .ret_ty = msig.ret_ty,
            .body = full_body,
        };
    }

    fn resetFnState(self: *TypeChecker, ret_ty: Type, is_nogc: bool, owner_agg: ?AggregateId, can_mutate_self: bool) void {
        self.scoped_vars = .empty;
        self.local_infos = .empty;
        self.narrowed.clearRetainingCapacity();
        self.current_ret = ret_ty;
        self.current_nogc = is_nogc;
        self.current_agg = owner_agg;
        self.current_is_mut_method = can_mutate_self;
    }

    fn applyImplicitReturn(self: *TypeChecker, stmts: []const HStmt, ret_ty: Type, fn_span: token.Span) SemaError![]const HStmt {
        if (ret_ty.eql(.void_ty)) return stmts;
        if (stmts.len == 0) {
            return self.fail(fn_span, "non-Void function has empty body", error.TypeMismatch);
        }
        var out = try self.allocator.dupe(HStmt, stmts);
        const last = out.len - 1;
        switch (out[last]) {
            .return_stmt => {},
            .expr_stmt => |ex| {
                const coerced = try self.coerceValueToType(ex, ret_ty, fn_span);
                out[last] = .{ .return_stmt = coerced };
            },
            .if_stmt => |ifs| {
                if (ifs.else_body.len > 0) {
                    out[last] = .{ .if_stmt = .{
                        .cond = ifs.cond,
                        .then_body = try self.applyImplicitReturn(ifs.then_body, ret_ty, fn_span),
                        .else_body = try self.applyImplicitReturn(ifs.else_body, ret_ty, fn_span),
                    } };
                }
            },
            else => {},
        }
        return out;
    }

    fn checkBlock(self: *TypeChecker, stmts: []const ast.Stmt) SemaError![]const HStmt {
        const saved_scope = self.scoped_vars.items.len;
        defer self.scoped_vars.shrinkRetainingCapacity(saved_scope);

        var out: std.ArrayList(HStmt) = .empty;
        for (stmts) |s| {
            try out.append(self.allocator, try self.checkStmt(s));
        }
        return out.toOwnedSlice(self.allocator);
    }

    fn checkStmt(self: *TypeChecker, stmt: ast.Stmt) SemaError!HStmt {
        switch (stmt) {
            .var_assign => |va| {
                if (va.is_const) {
                    if (self.findVar(va.name) != null) {
                        return self.fail(va.span, "cannot shadow or redefine variable with const", error.DuplicateSymbol);
                    }
                    const val = if (va.type_ann) |ta|
                        try self.checkExprExpected(va.value, try self.resolveType(ta))
                    else
                        try self.checkExpr(va.value);
                    if (val.ty == .nil_ty or val.ty == .void_ty) {
                        return self.fail(va.span, "cannot infer nil/Void type without explicit annotation", error.TypeMismatch);
                    }
                    const slot = try self.addLocal(va.name, val.ty, false, true);
                    return .{ .assign = .{ .slot = slot, .value = val } };
                }

                if (self.findVar(va.name)) |existing| {
                    if (existing.is_const) {
                        return self.fail(va.span, "cannot reassign immutable binding", error.ConstReassign);
                    }
                    if (va.type_ann) |ta| {
                        const ann_ty = try self.resolveType(ta);
                        if (!ann_ty.eql(existing.ty)) {
                            return self.fail(va.span, "variable re-annotation does not match original type", error.TypeMismatch);
                        }
                    }
                    const val = try self.checkExprExpected(va.value, existing.ty);
                    _ = self.narrowed.remove(va.name);
                    return .{ .assign = .{ .slot = existing.slot, .value = val } };
                }

                if (va.type_ann) |ta| {
                    const target_ty = try self.resolveType(ta);
                    const val = try self.checkExprExpected(va.value, target_ty);
                    const slot = try self.addLocal(va.name, target_ty, false, false);
                    return .{ .assign = .{ .slot = slot, .value = val } };
                }

                const val = try self.checkExpr(va.value);
                if (val.ty == .nil_ty or val.ty == .void_ty) {
                    return self.fail(va.span, "cannot infer nil/Void without explicit 'T?' annotation", error.TypeMismatch);
                }
                const slot = try self.addLocal(va.name, val.ty, false, false);
                return .{ .assign = .{ .slot = slot, .value = val } };
            },
            .ivar_assign => |ia| {
                const aid = self.current_agg orelse {
                    return self.fail(ia.span, "@field used outside of a struct or class method", error.UndefinedSymbol);
                };
                if (!self.current_is_mut_method) {
                    return self.fail(ia.span, "cannot mutate @field inside non-'mut def' struct method", error.ImmutableMutation);
                }
                const fld = self.findField(aid, ia.field) orelse {
                    return self.fail(ia.span, "unknown @field on enclosing type", error.UndefinedSymbol);
                };
                const self_var = self.findVar("self").?;
                const self_ref = try self.boxExpr(.{ .ty = self_var.ty, .kind = .{ .local_ref = self_var.slot } });
                const val = try self.checkExprExpected(ia.value, fld.ty);
                return .{ .field_store = .{
                    .base_target = self_ref,
                    .is_ptr = true,
                    .agg_id = aid,
                    .field_idx = fld.index,
                    .value = val,
                } };
            },
            .member_assign => |ma| {
                // Case A: local struct variable `a.x = 5.0` or const binding check
                if (ma.target.* == .ident) {
                    const v = self.findVar(ma.target.ident.name) orelse {
                        return self.fail(ma.target.ident.span, "undefined variable", error.UndefinedSymbol);
                    };
                    if (v.ty == .struct_ty) {
                        if (v.is_const) {
                            return self.fail(ma.span, "cannot mutate field of immutable struct binding", error.ImmutableMutation);
                        }
                        const fld = self.findField(v.ty.struct_ty, ma.field) orelse {
                            return self.fail(ma.span, "unknown field on struct", error.UndefinedSymbol);
                        };
                        const ref = try self.boxExpr(.{ .ty = v.ty, .kind = .{ .local_ref = v.slot } });
                        const val = try self.checkExprExpected(ma.value, fld.ty);
                        return .{ .field_store = .{
                            .base_target = ref,
                            .is_ptr = false,
                            .agg_id = v.ty.struct_ty,
                            .field_idx = fld.index,
                            .value = val,
                        } };
                    }
                    if (v.is_const and !v.is_param and v.ty == .class_ty) {
                        return self.fail(ma.span, "cannot mutate field through 'const' binding", error.ImmutableMutation);
                    }
                }

                // Case B: class reference (`p.score = 10`) or 1-level pointer auto-deref (`pkt.id = 7`)
                const recv = try self.checkExpr(ma.target);
                if (recv.ty == .class_ty) {
                    const cid = recv.ty.class_ty;
                    const fld = self.findField(cid, ma.field) orelse {
                        return self.fail(ma.span, "unknown field on class", error.UndefinedSymbol);
                    };
                    const val = try self.checkExprExpected(ma.value, fld.ty);
                    return .{ .field_store = .{
                        .base_target = recv,
                        .is_ptr = true,
                        .agg_id = cid,
                        .field_idx = fld.index,
                        .value = val,
                    } };
                }
                if (recv.ty == .ptr and recv.ty.ptr.* == .struct_ty) {
                    const sid = recv.ty.ptr.struct_ty;
                    const fld = self.findField(sid, ma.field) orelse {
                        return self.fail(ma.span, "unknown field on struct", error.UndefinedSymbol);
                    };
                    const val = try self.checkExprExpected(ma.value, fld.ty);
                    return .{ .field_store = .{
                        .base_target = recv,
                        .is_ptr = true,
                        .agg_id = sid,
                        .field_idx = fld.index,
                        .value = val,
                    } };
                }
                if (recv.ty == .struct_ty) {
                    return self.fail(ma.span, "cannot mutate field of temporary struct rvalue", error.ImmutableMutation);
                }
                return self.fail(ma.span, "field assignment requires class, mutable struct, or Ptr[Struct] (1-level auto-deref)", error.TypeMismatch);
            },
            .deref_assign => |da| {
                const pexpr = try self.checkExpr(da.ptr_expr);
                if (pexpr.ty != .ptr) {
                    return self.fail(da.span, "'.*' assignment requires Ptr[T]", error.TypeMismatch);
                }
                const val = try self.checkExprExpected(da.value, pexpr.ty.ptr.*);
                return .{ .deref_store = .{ .ptr_expr = pexpr, .value = val } };
            },
            .if_stmt => |ifs| return self.lowerIfChain(ifs.cond, ifs.then_body, ifs.elsifs, ifs.else_body, ifs.span),
            .unless_stmt => |u| {
                const cond_res = try self.checkCondition(u.cond, u.span);
                const neg_cond = try self.boxExpr(.{ .ty = .bool_ty, .kind = .{ .unary = .{ .op = .not, .operand = cond_res.expr } } });
                const then_body = try self.checkBlockWithNarrow(u.then_body, cond_res.narrow_else);
                const else_body = if (u.else_body) |eb|
                    try self.checkBlockWithNarrow(eb, cond_res.narrow_then)
                else
                    &[_]HStmt{};
                return .{ .if_stmt = .{ .cond = neg_cond, .then_body = then_body, .else_body = else_body } };
            },
            .while_stmt => |w| {
                const cond_res = try self.checkCondition(w.cond, w.span);
                const body = try self.checkBlockWithNarrow(w.body, cond_res.narrow_then);
                return .{ .while_stmt = .{ .cond = cond_res.expr, .body = body } };
            },
            .with_arena => |wa| {
                const sz = try self.checkExprExpected(wa.size_expr, .usize_ty);
                const saved = self.scoped_vars.items.len;
                defer self.scoped_vars.shrinkRetainingCapacity(saved);

                const arena_slot = try self.addLocal(wa.binding, .arena_ty, false, true);
                var body_out: std.ArrayList(HStmt) = .empty;
                for (wa.body) |bs| try body_out.append(self.allocator, try self.checkStmt(bs));
                return .{ .with_arena = .{
                    .arena_slot = arena_slot,
                    .size_expr = sz,
                    .body = try body_out.toOwnedSlice(self.allocator),
                } };
            },
            .defer_stmt => |d| return .{ .defer_stmt = try self.checkExpr(d.expr) },
            .return_stmt => |r| {
                if (r.value) |rv| {
                    if (self.current_ret.eql(.void_ty)) {
                        return self.fail(r.span, "Void function cannot return a value", error.TypeMismatch);
                    }
                    const v = try self.checkExprExpected(rv, self.current_ret);
                    return .{ .return_stmt = v };
                }
                if (!self.current_ret.eql(.void_ty)) {
                    return self.fail(r.span, "non-Void function must return a value", error.TypeMismatch);
                }
                return .{ .return_stmt = null };
            },
            .expr_stmt => |e| return .{ .expr_stmt = try self.checkExpr(e.expr) },
        }
    }

    fn lowerIfChain(
        self: *TypeChecker,
        cond_ast: *const ast.Expr,
        then_ast: []const ast.Stmt,
        elsifs: []const ast.ElseIfBranch,
        else_ast: ?[]const ast.Stmt,
        span: token.Span,
    ) SemaError!HStmt {
        const cond_res = try self.checkCondition(cond_ast, span);
        const then_body = try self.checkBlockWithNarrow(then_ast, cond_res.narrow_then);

        var else_body: []const HStmt = &.{};
        const prev = if (cond_res.narrow_else) |nr| self.narrowed.get(nr.name) else null;
        if (cond_res.narrow_else) |nr| try self.narrowed.put(nr.name, nr.ty);
        defer if (cond_res.narrow_else) |nr| self.restoreNarrow(nr.name, prev);

        if (elsifs.len > 0) {
            const first = elsifs[0];
            const nested = try self.lowerIfChain(first.cond, first.body, elsifs[1..], else_ast, first.span);
            const nested_slice = try self.allocator.alloc(HStmt, 1);
            nested_slice[0] = nested;
            else_body = nested_slice;
        } else if (else_ast) |eb| {
            else_body = try self.checkBlock(eb);
        }

        return .{ .if_stmt = .{ .cond = cond_res.expr, .then_body = then_body, .else_body = else_body } };
    }

    const Narrow = struct { name: []const u8, ty: Type };
    const CondCheck = struct {
        expr: *const HExpr,
        narrow_then: ?Narrow = null,
        narrow_else: ?Narrow = null,
    };

    fn checkBlockWithNarrow(self: *TypeChecker, stmts: []const ast.Stmt, nr_opt: ?Narrow) SemaError![]const HStmt {
        if (nr_opt) |nr| {
            const prev = self.narrowed.get(nr.name);
            try self.narrowed.put(nr.name, nr.ty);
            defer self.restoreNarrow(nr.name, prev);
            return self.checkBlock(stmts);
        }
        return self.checkBlock(stmts);
    }

    fn restoreNarrow(self: *TypeChecker, name: []const u8, prev: ?Type) void {
        if (prev) |p| {
            self.narrowed.put(name, p) catch {};
        } else {
            _ = self.narrowed.remove(name);
        }
    }

    fn checkCondition(self: *TypeChecker, cond_ast: *const ast.Expr, span: token.Span) SemaError!CondCheck {
        if (cond_ast.* == .binary) {
            const b = cond_ast.binary;
            if ((b.op == .neq or b.op == .eq) and (b.lhs.* == .nil_lit or b.rhs.* == .nil_lit)) {
                const other = if (b.lhs.* == .nil_lit) b.rhs else b.lhs;
                const val = try self.checkExprRawIdent(other);
                if (val.ty.unwrapOptional()) |inner| {
                    const is_some = try self.boxExpr(.{ .ty = .bool_ty, .kind = .{ .is_some = val } });
                    const cexpr = if (b.op == .neq)
                        is_some
                    else
                        try self.boxExpr(.{ .ty = .bool_ty, .kind = .{ .unary = .{ .op = .not, .operand = is_some } } });
                    if (other.* == .ident) {
                        const nm = other.ident.name;
                        return if (b.op == .neq)
                            .{ .expr = cexpr, .narrow_then = .{ .name = nm, .ty = inner } }
                        else
                            .{ .expr = cexpr, .narrow_else = .{ .name = nm, .ty = inner } };
                    }
                    return .{ .expr = cexpr };
                }
            }
        }

        const c = try self.checkExpr(cond_ast);
        if (c.ty != .bool_ty) {
            return self.fail(span, "condition must be non-nullable Bool (use '!= nil' for nullable values)", error.TypeMismatch);
        }
        return .{ .expr = c };
    }

    fn checkExprRawIdent(self: *TypeChecker, expr_ast: *const ast.Expr) SemaError!*const HExpr {
        if (expr_ast.* == .ident) {
            const v = self.findVar(expr_ast.ident.name) orelse {
                return self.fail(expr_ast.ident.span, "undefined variable", error.UndefinedSymbol);
            };
            return self.boxExpr(.{ .ty = v.ty, .kind = .{ .local_ref = v.slot } });
        }
        return self.checkExpr(expr_ast);
    }

    fn checkExprExpected(self: *TypeChecker, expr_ast: *const ast.Expr, expected: Type) SemaError!*const HExpr {
        if (expr_ast.* == .nil_lit) {
            if (expected != .optional) {
                return self.fail(expr_ast.nil_lit.span, "nil is only assignable to a nullable 'T?' type", error.TypeMismatch);
            }
            return self.boxExpr(.{ .ty = expected, .kind = .nil_lit });
        }

        if (expr_ast.* == .string_lit and expected == .ptr and expected.ptr.* == .u8_ty) {
            return self.boxExpr(.{ .ty = expected, .kind = .{ .rodata_cstr = expr_ast.string_lit.text } });
        }

        const num_target = if (expected.unwrapOptional()) |inner| inner else expected;
        if (expr_ast.* == .int_lit and num_target.isInt()) {
            const n = parseInt(expr_ast.int_lit.raw) catch {
                return self.fail(expr_ast.int_lit.span, "invalid integer literal", error.TypeMismatch);
            };
            const base = try self.boxExpr(.{ .ty = num_target, .kind = .{ .int_lit = n } });
            return if (expected == .optional)
                self.boxExpr(.{ .ty = expected, .kind = .{ .wrap_opt = base } })
            else
                base;
        }
        if (expr_ast.* == .float_lit and num_target.isFloat()) {
            const f = parseFloat(expr_ast.float_lit.raw) catch {
                return self.fail(expr_ast.float_lit.span, "invalid float literal", error.TypeMismatch);
            };
            const base = try self.boxExpr(.{ .ty = num_target, .kind = .{ .float_lit = f } });
            return if (expected == .optional)
                self.boxExpr(.{ .ty = expected, .kind = .{ .wrap_opt = base } })
            else
                base;
        }

        const checked = try self.checkExpr(expr_ast);
        return self.coerceValueToType(checked, expected, astSpan(expr_ast));
    }

    fn coerceValueToType(self: *TypeChecker, checked: *const HExpr, expected: Type, span: token.Span) SemaError!*const HExpr {
        if (checked.ty.eql(expected)) return checked;
        const inner_target = if (expected.unwrapOptional()) |inner| inner else expected;

        if (checked.kind == .int_lit and inner_target.isInt()) {
            const adapted = try self.boxExpr(.{ .ty = inner_target, .kind = checked.kind });
            return if (expected == .optional)
                self.boxExpr(.{ .ty = expected, .kind = .{ .wrap_opt = adapted } })
            else
                adapted;
        }
        if (checked.kind == .float_lit and inner_target.isFloat()) {
            const adapted = try self.boxExpr(.{ .ty = inner_target, .kind = checked.kind });
            return if (expected == .optional)
                self.boxExpr(.{ .ty = expected, .kind = .{ .wrap_opt = adapted } })
            else
                adapted;
        }

        // Subtyping: `@[nogc] Fn(...) -> R` safely coerces to general `Fn(...) -> R`, while the reverse is a NoGcViolation.
        if (checked.ty == .fn_ty and inner_target == .fn_ty and checked.ty.fn_ty.sameSignature(inner_target.fn_ty.*)) {
            if (checked.ty.fn_ty.is_nogc and !inner_target.fn_ty.is_nogc) {
                const retagged = try self.boxExpr(.{ .ty = inner_target, .kind = .{ .retag = checked } });
                return if (expected == .optional)
                    self.boxExpr(.{ .ty = expected, .kind = .{ .wrap_opt = retagged } })
                else
                    retagged;
            }
            if (!checked.ty.fn_ty.is_nogc and inner_target.fn_ty.is_nogc) {
                return self.fail(span, "expected @[nogc] Fn callback, but function is not marked @[nogc]", error.NoGcViolation);
            }
        }

        if (expected.unwrapOptional()) |inner| {
            if (checked.ty.eql(inner)) {
                return self.boxExpr(.{ .ty = expected, .kind = .{ .wrap_opt = checked } });
            }
            if (checked.ty == .nil_ty) {
                return self.boxExpr(.{ .ty = expected, .kind = .nil_lit });
            }
        }
        return self.fail(span, "type mismatch", error.TypeMismatch);
    }

    fn checkExpr(self: *TypeChecker, expr_ast: *const ast.Expr) SemaError!*const HExpr {
        switch (expr_ast.*) {
            .int_lit => |il| {
                const n = parseInt(il.raw) catch return self.fail(il.span, "invalid integer literal", error.TypeMismatch);
                return self.boxExpr(.{ .ty = .i64_ty, .kind = .{ .int_lit = n } });
            },
            .float_lit => |fl| {
                const f = parseFloat(fl.raw) catch return self.fail(fl.span, "invalid float literal", error.TypeMismatch);
                return self.boxExpr(.{ .ty = .f64_ty, .kind = .{ .float_lit = f } });
            },
            .bool_lit => |bl| return self.boxExpr(.{ .ty = .bool_ty, .kind = .{ .bool_lit = bl.value } }),
            .nil_lit => return self.boxExpr(.{ .ty = .nil_ty, .kind = .nil_lit }),
            .string_lit => |sl| return self.boxExpr(.{ .ty = .string_ty, .kind = .{ .string_lit = sl.text } }),
            .string_interp => |si| {
                if (self.current_nogc) {
                    return self.fail(si.span, "interpolated strings allocate on the GC heap and are forbidden in @[nogc]", error.NoGcViolation);
                }
                var parts = try self.allocator.alloc(HStringPart, si.parts.len);
                for (si.parts, 0..) |p, i| {
                    parts[i] = switch (p) {
                        .literal => |lit| .{ .literal = lit },
                        .expr => |ex| blk: {
                            const checked = try self.checkExpr(ex);
                            if (checked.ty != .string_ty and checked.ty != .bool_ty and !checked.ty.isNumeric()) {
                                return self.fail(astSpan(ex), "interpolated value must be String, Bool, or numeric (unwrap 'T?' with '??' first)", error.TypeMismatch);
                            }
                            break :blk .{ .expr = checked };
                        },
                    };
                }
                return self.boxExpr(.{ .ty = .string_ty, .kind = .{ .string_interp = parts } });
            },
            .ident => |id| {
                const v = self.findVar(id.name) orelse {
                    return self.fail(id.span, "undefined variable", error.UndefinedSymbol);
                };
                return self.loadScopedVar(v);
            },
            .ivar => |iv| {
                const aid = self.current_agg orelse {
                    return self.fail(iv.span, "@field used outside of a struct or class method", error.UndefinedSymbol);
                };
                const fld = self.findField(aid, iv.name) orelse {
                    return self.fail(iv.span, "unknown @field on enclosing type", error.UndefinedSymbol);
                };
                const self_var = self.findVar("self").?;
                const self_ref = try self.boxExpr(.{ .ty = self_var.ty, .kind = .{ .local_ref = self_var.slot } });
                return self.boxExpr(.{ .ty = fld.ty, .kind = .{ .field_read = .{
                    .receiver = self_ref,
                    .is_ptr = self.current_is_mut_method,
                    .agg_id = aid,
                    .field_idx = fld.index,
                } } });
            },
            .fn_ref => |fr| {
                for (self.fn_sigs.items) |sig| {
                    if (std.mem.eql(u8, sig.name, fr.name)) {
                        const fti = try self.boxFnType(.{
                            .params = sig.params,
                            .ret_ty = sig.ret_ty,
                            .is_nogc = sig.is_nogc,
                        });
                        return self.boxExpr(.{ .ty = .{ .fn_ty = fti }, .kind = .{ .fn_ref = sig.name } });
                    }
                }
                for (self.extern_fns.items) |ext| {
                    if (std.mem.eql(u8, ext.name, fr.name)) {
                        if (ext.is_variadic) {
                            return self.fail(fr.span, "cannot take '&' reference to variadic extern function", error.TypeMismatch);
                        }
                        for (ext.params) |pt| {
                            if (pt == .struct_ty) {
                                return self.fail(fr.span, "cannot take '&' reference to extern function with by-value struct parameter", error.UnsupportedFeature);
                            }
                        }
                        const fti = try self.boxFnType(.{
                            .params = ext.params,
                            .ret_ty = ext.ret_ty,
                            .is_nogc = true,
                        });
                        return self.boxExpr(.{ .ty = .{ .fn_ty = fti }, .kind = .{ .fn_ref = ext.name } });
                    }
                }
                return self.fail(fr.span, "undefined function in '&fn' reference", error.UndefinedSymbol);
            },
            .deref => |d| {
                const pexpr = try self.checkExpr(d.operand);
                if (pexpr.ty != .ptr) {
                    return self.fail(d.span, "explicit '.*' dereference requires Ptr[T]", error.TypeMismatch);
                }
                return self.boxExpr(.{ .ty = pexpr.ty.ptr.*, .kind = .{ .deref = pexpr } });
            },
            .unary => |u| {
                const opd = try self.checkExpr(u.operand);
                switch (u.op) {
                    .neg => {
                        if (!opd.ty.isNumeric()) return self.fail(u.span, "unary '-' requires a numeric operand", error.TypeMismatch);
                        return self.boxExpr(.{ .ty = opd.ty, .kind = .{ .unary = .{ .op = .neg, .operand = opd } } });
                    },
                    .not => {
                        if (opd.ty != .bool_ty) return self.fail(u.span, "'!'/'not' requires non-nullable Bool", error.TypeMismatch);
                        return self.boxExpr(.{ .ty = .bool_ty, .kind = .{ .unary = .{ .op = .not, .operand = opd } } });
                    },
                }
            },
            .binary => |b| return self.checkBinary(b.op, b.lhs, b.rhs, b.span),
            .call => |c| return self.checkCall(c.callee, c.args, c.span),
            .type_call => |tc_ast| return self.checkTypeCall(tc_ast),
            .chain_call => |cc| return self.checkChainCall(cc),
        }
    }

    fn loadScopedVar(self: *TypeChecker, v: ScopedVar) SemaError!*const HExpr {
        const raw = try self.boxExpr(.{ .ty = v.ty, .kind = .{ .local_ref = v.slot } });
        if (self.narrowed.get(v.name)) |narrow_ty| {
            if (!narrow_ty.eql(v.ty) and v.ty == .optional) {
                return self.boxExpr(.{ .ty = narrow_ty, .kind = .{ .unwrap_opt = raw } });
            }
        }
        return raw;
    }

    fn checkTypeCall(self: *TypeChecker, tc_ast: anytype) SemaError!*const HExpr {
        if (std.mem.eql(u8, tc_ast.type_name, "Heap")) {
            if (std.mem.eql(u8, tc_ast.method, "alloc")) {
                const ta = tc_ast.type_arg orelse return self.fail(tc_ast.span, "Heap.alloc[T]() requires a '[Type]' argument", error.TypeMismatch);
                if (tc_ast.args.len != 0) return self.fail(tc_ast.span, "Heap.alloc[T]() expects 0 arguments", error.InvalidArgCount);
                const elem_ty = try self.resolveType(ta);
                const ptr_ty: Type = .{ .ptr = try self.boxType(elem_ty) };
                return self.boxExpr(.{ .ty = ptr_ty, .kind = .{ .heap_alloc = .{ .elem_ty = elem_ty } } });
            }
            if (std.mem.eql(u8, tc_ast.method, "free")) {
                if (tc_ast.type_arg != null) return self.fail(tc_ast.span, "Heap.free(ptr) does not take a type argument", error.TypeMismatch);
                if (tc_ast.args.len != 1) return self.fail(tc_ast.span, "Heap.free(ptr) expects 1 argument", error.InvalidArgCount);
                const pexpr = try self.checkExpr(tc_ast.args[0]);
                if (pexpr.ty != .ptr) return self.fail(tc_ast.span, "Heap.free expects Ptr[T]", error.TypeMismatch);
                return self.boxExpr(.{ .ty = .void_ty, .kind = .{ .heap_free = pexpr } });
            }
            return self.fail(tc_ast.span, "unknown static method on Heap", error.UndefinedSymbol);
        }

        const aid = self.findAggregate(tc_ast.type_name) orelse {
            return self.fail(tc_ast.span, "unknown struct or class type", error.UndefinedSymbol);
        };
        if (!std.mem.eql(u8, tc_ast.method, "new")) {
            return self.fail(tc_ast.span, "only '.new(...)' static constructor is supported", error.UndefinedSymbol);
        }
        if (tc_ast.type_arg != null) {
            return self.fail(tc_ast.span, "non-generic '.new' does not accept '[Type]'", error.TypeMismatch);
        }

        const ag = self.aggregates.items[aid];
        if (ag.kind == .class_kind) {
            // SPEC.md §3.5 #2: instantiating any `class` inside `@[nogc]` is forbidden.
            if (self.current_nogc) {
                return self.fail(tc_ast.span, "cannot instantiate GC class inside @[nogc] function", error.NoGcViolation);
            }
            if (self.findMethod(aid, "initialize")) |init_m| {
                if (tc_ast.args.len != init_m.params.len) {
                    return self.fail(tc_ast.span, "wrong number of arguments to class '.new' ('initialize')", error.InvalidArgCount);
                }
                var args = try self.allocator.alloc(*const HExpr, init_m.params.len);
                for (tc_ast.args, init_m.params, 0..) |a, pty, i| {
                    args[i] = try self.checkExprExpected(a, pty);
                }
                return self.boxExpr(.{ .ty = .{ .class_ty = aid }, .kind = .{ .construct_class = .{
                    .agg_id = aid,
                    .init_mangled = init_m.mangled,
                    .args = args,
                } } });
            }
            if (tc_ast.args.len != ag.fields.len) {
                return self.fail(tc_ast.span, "wrong number of field arguments to class '.new'", error.InvalidArgCount);
            }
            var args = try self.allocator.alloc(*const HExpr, ag.fields.len);
            for (tc_ast.args, ag.fields, 0..) |a, fld, i| {
                args[i] = try self.checkExprExpected(a, fld.ty);
            }
            return self.boxExpr(.{ .ty = .{ .class_ty = aid }, .kind = .{ .construct_class = .{
                .agg_id = aid,
                .init_mangled = null,
                .args = args,
            } } });
        }

        if (tc_ast.args.len != ag.fields.len) {
            return self.fail(tc_ast.span, "wrong number of field arguments to struct '.new'", error.InvalidArgCount);
        }
        var args = try self.allocator.alloc(*const HExpr, ag.fields.len);
        for (tc_ast.args, ag.fields, 0..) |a, fld, i| {
            args[i] = try self.checkExprExpected(a, fld.ty);
        }
        return self.boxExpr(.{ .ty = .{ .struct_ty = aid }, .kind = .{ .construct_struct = .{
            .agg_id = aid,
            .args = args,
        } } });
    }

    fn checkBinary(self: *TypeChecker, op: ast.BinaryOp, lhs_ast: *const ast.Expr, rhs_ast: *const ast.Expr, span: token.Span) SemaError!*const HExpr {
        if (op == .coalesce) {
            const lhs = try self.checkExprRawIdent(lhs_ast);
            const inner = lhs.ty.unwrapOptional() orelse {
                return self.fail(span, "'??' left operand must be a nullable 'T?' type", error.TypeMismatch);
            };
            const rhs = try self.checkExprExpected(rhs_ast, inner);
            return self.boxExpr(.{ .ty = inner, .kind = .{ .coalesce = .{ .lhs = lhs, .rhs = rhs } } });
        }

        if (op == .@"and" or op == .@"or") {
            const lhs = try self.checkExpr(lhs_ast);
            if (lhs.ty != .bool_ty) {
                return self.fail(span, "logical 'and'/'or'/'&&'/'||' requires non-nullable Bool (use '??' for Bool?)", error.TypeMismatch);
            }
            const rhs = try self.checkExpr(rhs_ast);
            if (rhs.ty != .bool_ty) {
                return self.fail(span, "logical 'and'/'or'/'&&'/'||' requires non-nullable Bool", error.TypeMismatch);
            }
            return self.boxExpr(.{ .ty = .bool_ty, .kind = .{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } } });
        }

        if ((op == .eq or op == .neq) and (lhs_ast.* == .nil_lit or rhs_ast.* == .nil_lit)) {
            const other = if (lhs_ast.* == .nil_lit) rhs_ast else lhs_ast;
            const val = try self.checkExprRawIdent(other);
            if (val.ty != .optional) {
                return self.fail(span, "only nullable 'T?' values can be compared to nil", error.TypeMismatch);
            }
            const is_some = try self.boxExpr(.{ .ty = .bool_ty, .kind = .{ .is_some = val } });
            return if (op == .neq)
                is_some
            else
                self.boxExpr(.{ .ty = .bool_ty, .kind = .{ .unary = .{ .op = .not, .operand = is_some } } });
        }

        var lhs: *const HExpr = undefined;
        var rhs: *const HExpr = undefined;
        if (isPlainNumLit(lhs_ast) and !isPlainNumLit(rhs_ast)) {
            rhs = try self.checkExpr(rhs_ast);
            lhs = try self.checkExprExpected(lhs_ast, rhs.ty);
        } else {
            lhs = try self.checkExpr(lhs_ast);
            if (isPlainNumLit(rhs_ast) and lhs.ty.isNumeric()) {
                rhs = try self.checkExprExpected(rhs_ast, lhs.ty);
            } else {
                rhs = try self.checkExpr(rhs_ast);
            }
        }

        switch (op) {
            .add, .sub, .mul, .div, .mod => {
                if (!lhs.ty.isNumeric() or !lhs.ty.eql(rhs.ty)) {
                    return self.fail(span, "arithmetic requires matching numeric types", error.TypeMismatch);
                }
                return self.boxExpr(.{ .ty = lhs.ty, .kind = .{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } } });
            },
            .eq, .neq => {
                if (!lhs.ty.eql(rhs.ty)) return self.fail(span, "equality comparison requires matching types", error.TypeMismatch);
                if (lhs.ty == .struct_ty or lhs.ty == .optional) {
                    return self.fail(span, "direct '=='/'!=' is not supported on value structs or un-narrowed optionals", error.TypeMismatch);
                }
                return self.boxExpr(.{ .ty = .bool_ty, .kind = .{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } } });
            },
            .lt, .lte, .gt, .gte => {
                if (!lhs.ty.isNumeric() or !lhs.ty.eql(rhs.ty)) {
                    return self.fail(span, "relational comparison requires matching numeric types", error.TypeMismatch);
                }
                return self.boxExpr(.{ .ty = .bool_ty, .kind = .{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } } });
            },
            else => unreachable,
        }
    }

    fn checkCall(self: *TypeChecker, callee: []const u8, args_ast: []const *const ast.Expr, span: token.Span) SemaError!*const HExpr {
        // 1. Local/parameter `Fn(...) -> R` callback invocation (`cb(args...)`, SPEC.md §3.6 & §3.5 #1)
        if (self.findVar(callee)) |v| {
            const callee_expr = try self.loadScopedVar(v);
            if (callee_expr.ty != .fn_ty) {
                return self.fail(span, "local variable is not a callable Fn(...) -> R (unwrap nullable Fn? before calling)", error.TypeMismatch);
            }
            return self.buildIndirectCall(callee_expr, callee_expr.ty.fn_ty, args_ast, span);
        }

        if (std.mem.eql(u8, callee, "puts")) {
            if (args_ast.len != 1) return self.fail(span, "puts expects 1 argument", error.InvalidArgCount);
            const arg = try self.checkExpr(args_ast[0]);
            if (arg.ty != .string_ty and !(arg.ty == .ptr and arg.ty.ptr.* == .u8_ty)) {
                return self.fail(span, "puts expects String or Ptr[U8]", error.TypeMismatch);
            }
            return self.boxExpr(.{ .ty = .i32_ty, .kind = .{ .builtin_puts = arg } });
        }

        for (self.fn_sigs.items) |sig| {
            if (std.mem.eql(u8, sig.name, callee)) {
                if (self.current_nogc and !sig.is_nogc) {
                    return self.fail(span, "@[nogc] function cannot call non-@[nogc] function", error.NoGcViolation);
                }
                if (args_ast.len != sig.params.len) return self.fail(span, "wrong number of arguments", error.InvalidArgCount);
                var args = try self.allocator.alloc(*const HExpr, args_ast.len);
                for (args_ast, sig.params, 0..) |a, pty, i| args[i] = try self.checkExprExpected(a, pty);
                return self.boxExpr(.{ .ty = sig.ret_ty, .kind = .{ .call_fn = .{
                    .name = sig.name,
                    .is_extern = false,
                    .is_mut_method = false,
                    .args = args,
                } } });
            }
        }

        for (self.extern_fns.items) |ext| {
            if (std.mem.eql(u8, ext.name, callee)) {
                if (!ext.is_variadic and args_ast.len != ext.params.len) {
                    return self.fail(span, "wrong number of arguments for extern call", error.InvalidArgCount);
                }
                if (ext.is_variadic and args_ast.len < ext.params.len) {
                    return self.fail(span, "too few arguments for variadic extern call", error.InvalidArgCount);
                }
                var args = try self.allocator.alloc(*const HExpr, args_ast.len);
                for (args_ast, 0..) |a, i| {
                    if (i < ext.params.len) {
                        args[i] = try self.checkExprExpected(a, ext.params[i]);
                    } else if (a.* == .string_lit) {
                        const u8_ptr = Type{ .ptr = try self.boxType(.u8_ty) };
                        args[i] = try self.boxExpr(.{ .ty = u8_ptr, .kind = .{ .rodata_cstr = a.string_lit.text } });
                    } else {
                        args[i] = try self.checkExpr(a);
                    }
                }
                return self.boxExpr(.{ .ty = ext.ret_ty, .kind = .{ .call_fn = .{
                    .name = ext.name,
                    .is_extern = true,
                    .is_mut_method = false,
                    .args = args,
                } } });
            }
        }

        return self.fail(span, "undefined function", error.UndefinedSymbol);
    }

    fn buildIndirectCall(
        self: *TypeChecker,
        callee_expr: *const HExpr,
        fn_info: *const FnTypeInfo,
        args_ast: []const *const ast.Expr,
        span: token.Span,
    ) SemaError!*const HExpr {
        if (self.current_nogc and !fn_info.is_nogc) {
            return self.fail(span, "@[nogc] function cannot call non-@[nogc] Fn callback", error.NoGcViolation);
        }
        if (args_ast.len != fn_info.params.len) {
            return self.fail(span, "wrong number of arguments to Fn callback", error.InvalidArgCount);
        }
        var args = try self.allocator.alloc(*const HExpr, args_ast.len);
        for (args_ast, fn_info.params, 0..) |a, pty, i| {
            args[i] = try self.checkExprExpected(a, pty);
        }
        return self.boxExpr(.{ .ty = fn_info.ret_ty, .kind = .{ .call_indirect = .{
            .callee = callee_expr,
            .fn_ty = fn_info,
            .args = args,
        } } });
    }

    fn checkChainCall(self: *TypeChecker, cc: anytype) SemaError!*const HExpr {
        const recv = try self.checkExpr(cc.receiver);

        if (cc.safe_nav) {
            const inner_ty = recv.ty.unwrapOptional() orelse {
                return self.fail(cc.span, "'&.' safe navigation requires a nullable 'T?' receiver", error.TypeMismatch);
            };
            const unwrapped_slot = try self.addTempLocal(inner_ty);
            const unwrapped_recv = try self.boxExpr(.{ .ty = inner_ty, .kind = .{ .local_ref = unwrapped_slot } });
            const body = try self.resolveChainOnReceiver(unwrapped_recv, null, cc);
            const out_ty: Type = if (body.ty.eql(.void_ty) or body.ty == .optional)
                body.ty
            else
                .{ .optional = try self.boxType(body.ty) };
            return self.boxExpr(.{ .ty = out_ty, .kind = .{ .safe_nav = .{
                .recv_opt = recv,
                .unwrapped_slot = unwrapped_slot,
                .body = body,
            } } });
        }

        return self.resolveChainOnReceiver(recv, cc.receiver, cc);
    }

    fn resolveChainOnReceiver(
        self: *TypeChecker,
        recv: *const HExpr,
        orig_receiver_ast: ?*const ast.Expr,
        cc: anytype,
    ) SemaError!*const HExpr {
        // 1a. Arena.alloc[T]()
        if (recv.ty == .arena_ty) {
            if (!std.mem.eql(u8, cc.name, "alloc")) {
                return self.fail(cc.span, "Arena only supports '.alloc[T]()'", error.UndefinedSymbol);
            }
            const ta = cc.type_arg orelse return self.fail(cc.span, "arena.alloc[T]() requires '[Type]'", error.TypeMismatch);
            if (cc.args.len != 0) return self.fail(cc.span, "arena.alloc[T]() expects 0 arguments", error.InvalidArgCount);
            const elem_ty = try self.resolveType(ta);
            const ptr_ty: Type = .{ .ptr = try self.boxType(elem_ty) };
            return self.boxExpr(.{ .ty = ptr_ty, .kind = .{ .arena_alloc = .{ .arena_expr = recv, .elem_ty = elem_ty } } });
        }

        if (cc.type_arg != null) {
            return self.fail(cc.span, "unexpected '[Type]' on non-generic call", error.TypeMismatch);
        }

        // 1b. String & numeric builtin members
        if (recv.ty == .string_ty and cc.args.len == 0) {
            if (std.mem.eql(u8, cc.name, "len")) return self.boxExpr(.{ .ty = .usize_ty, .kind = .{ .str_len = recv } });
            if (std.mem.eql(u8, cc.name, "cstr")) {
                const p_u8 = Type{ .ptr = try self.boxType(.u8_ty) };
                return self.boxExpr(.{ .ty = p_u8, .kind = .{ .str_cstr = recv } });
            }
        }
        if (recv.ty.isNumeric() and cc.args.len == 0) {
            const conv_map = std.StaticStringMap(Type).initComptime(.{
                .{ "to_i32", .i32_ty },
                .{ "to_i64", .i64_ty },
                .{ "to_u32", .u32_ty },
                .{ "to_u64", .u64_ty },
                .{ "to_usize", .usize_ty },
                .{ "to_f32", .f32_ty },
                .{ "to_f64", .f64_ty },
            });
            if (conv_map.get(cc.name)) |to_ty| {
                return self.boxExpr(.{ .ty = to_ty, .kind = .{ .cast = .{ .expr = recv, .to_ty = to_ty } } });
            }
        }

        // 2. Aggregate fields & methods (struct, class, and single-level Ptr[Struct]/Ptr[Class] auto-deref)
        const agg_target: ?struct { aid: AggregateId, recv_expr: *const HExpr, is_ptr: bool, is_class: bool } = switch (recv.ty) {
            .struct_ty => |sid| .{ .aid = sid, .recv_expr = recv, .is_ptr = false, .is_class = false },
            .class_ty => |cid| .{ .aid = cid, .recv_expr = recv, .is_ptr = true, .is_class = true },
            .ptr => |inner| switch (inner.*) {
                .struct_ty => |sid| .{ .aid = sid, .recv_expr = recv, .is_ptr = true, .is_class = false },
                .class_ty => |cid| .{
                    .aid = cid,
                    .recv_expr = try self.boxExpr(.{ .ty = inner.*, .kind = .{ .deref = recv } }),
                    .is_ptr = true,
                    .is_class = true,
                },
                else => null,
            },
            else => null,
        };

        if (agg_target) |at| {
            // Field read (`pkt.id`, `a.x`, `player.score`) or Fn-typed field call (`holder.cb(10)`)
            if (self.findField(at.aid, cc.name)) |fld| {
                const fld_expr = try self.boxExpr(.{ .ty = fld.ty, .kind = .{ .field_read = .{
                    .receiver = at.recv_expr,
                    .is_ptr = at.is_ptr,
                    .agg_id = at.aid,
                    .field_idx = fld.index,
                } } });
                if (!cc.has_parens and cc.args.len == 0) {
                    return fld_expr;
                }
                if (cc.has_parens and fld.ty == .fn_ty) {
                    return self.buildIndirectCall(fld_expr, fld.ty.fn_ty, cc.args, cc.span);
                }
            }

            // Member method (`a.dot(b)`, `a.scale(2.0)`, `player.add_score(10)`)
            for (self.aggregates.items[at.aid].methods.items) |m| {
                if (std.mem.eql(u8, m.name, cc.name) and !std.mem.eql(u8, m.name, "initialize")) {
                    if (self.current_nogc and !m.is_nogc) {
                        return self.fail(cc.span, "@[nogc] function cannot call non-@[nogc] method", error.NoGcViolation);
                    }
                    if (cc.args.len != m.params.len) {
                        return self.fail(cc.span, "wrong number of arguments to method", error.InvalidArgCount);
                    }
                    if (m.is_mut and !at.is_class and !at.is_ptr) {
                        // Value struct `mut def`: must be a mutable local variable (not const, not param, not rvalue)
                        const orig = orig_receiver_ast orelse {
                            return self.fail(cc.span, "cannot call 'mut def' method on temporary or unwrapped value", error.ImmutableMutation);
                        };
                        if (orig.* != .ident) {
                            return self.fail(cc.span, "cannot call 'mut def' method on temporary struct rvalue", error.ImmutableMutation);
                        }
                        const v = self.findVar(orig.ident.name).?;
                        if (v.is_const) {
                            return self.fail(cc.span, "cannot call 'mut def' method on immutable binding or struct parameter", error.ImmutableMutation);
                        }
                    }

                    var call_args = try self.allocator.alloc(*const HExpr, m.params.len + 1);
                    if (!at.is_class and !m.is_mut and at.is_ptr) {
                        // Auto-deref 1 level `Ptr[Struct] -> Struct` for read-only struct method
                        call_args[0] = try self.boxExpr(.{ .ty = .{ .struct_ty = at.aid }, .kind = .{ .deref = at.recv_expr } });
                    } else {
                        call_args[0] = at.recv_expr;
                    }
                    for (cc.args, m.params, 0..) |a, pty, i| {
                        call_args[i + 1] = try self.checkExprExpected(a, pty);
                    }
                    return self.boxExpr(.{ .ty = m.ret_ty, .kind = .{ .call_fn = .{
                        .name = m.mangled,
                        .is_extern = false,
                        .is_mut_method = m.is_mut,
                        .args = call_args,
                    } } });
                }
            }
        }

        // 3. UFCS free-function fallback: `recv.fn_name(extra...)` -> `fn_name(recv, extra...)`
        for (self.fn_sigs.items) |sig| {
            if (std.mem.eql(u8, sig.name, cc.name)) {
                // Do not auto-wrap `T` into `T?` silently when receiver itself is already `T?` and function expects `T`!
                if (recv.ty == .optional and sig.params.len > 0 and sig.params[0] != .optional) {
                    return self.fail(cc.span, "cannot chain '.' on nullable 'T?' value; unwrap first or use '&.'", error.TypeMismatch);
                }
                if (self.current_nogc and !sig.is_nogc) {
                    return self.fail(cc.span, "@[nogc] function cannot call non-@[nogc] function", error.NoGcViolation);
                }
                if (sig.params.len != cc.args.len + 1) {
                    return self.fail(cc.span, "wrong number of arguments in chained call", error.InvalidArgCount);
                }
                var args = try self.allocator.alloc(*const HExpr, sig.params.len);
                const recv_arg = if (recv.ty == .ptr and recv.ty.ptr.eql(sig.params[0]))
                    try self.boxExpr(.{ .ty = sig.params[0], .kind = .{ .deref = recv } })
                else
                    try self.coerceValueToType(recv, sig.params[0], cc.span);
                args[0] = recv_arg;
                for (cc.args, sig.params[1..], 0..) |a, pty, i| {
                    args[i + 1] = try self.checkExprExpected(a, pty);
                }
                return self.boxExpr(.{ .ty = sig.ret_ty, .kind = .{ .call_fn = .{
                    .name = sig.name,
                    .is_extern = false,
                    .is_mut_method = false,
                    .args = args,
                } } });
            }
        }

        if (recv.ty == .optional) {
            return self.fail(cc.span, "cannot access member with '.' on nullable 'T?' value; unwrap first or use '&.'", error.TypeMismatch);
        }
        return self.fail(cc.span, "undefined field, method, or chained function", error.UndefinedSymbol);
    }

    fn resolveType(self: *TypeChecker, te: *const ast.TypeExpr) SemaError!Type {
        return switch (te.*) {
            .named => |n| {
                const map = std.StaticStringMap(Type).initComptime(.{
                    .{ "Void", .void_ty },
                    .{ "Bool", .bool_ty },
                    .{ "I8", .i8_ty },
                    .{ "I16", .i16_ty },
                    .{ "I32", .i32_ty },
                    .{ "I64", .i64_ty },
                    .{ "U8", .u8_ty },
                    .{ "U16", .u16_ty },
                    .{ "U32", .u32_ty },
                    .{ "U64", .u64_ty },
                    .{ "Usize", .usize_ty },
                    .{ "F32", .f32_ty },
                    .{ "F64", .f64_ty },
                    .{ "String", .string_ty },
                    .{ "Arena", .arena_ty },
                });
                if (map.get(n.name)) |bt| return bt;
                if (self.findAggregate(n.name)) |aid| {
                    return if (self.aggregates.items[aid].kind == .class_kind)
                        .{ .class_ty = aid }
                    else
                        .{ .struct_ty = aid };
                }
                return self.fail(n.span, "unknown type name", error.UndefinedSymbol);
            },
            .generic => |g| {
                if (std.mem.eql(u8, g.name, "Ptr")) {
                    const inner = try self.resolveType(g.arg);
                    return .{ .ptr = try self.boxType(inner) };
                }
                return self.fail(g.span, "unsupported generic type", error.UnsupportedFeature);
            },
            .optional => |o| {
                const inner = try self.resolveType(o.inner);
                if (inner == .optional) return inner;
                return .{ .optional = try self.boxType(inner) };
            },
            .fn_type => |ft| {
                var params = try self.allocator.alloc(Type, ft.params.len);
                for (ft.params, 0..) |pt, i| params[i] = try self.resolveType(pt);
                const ret = try self.resolveType(ft.ret);
                const info = try self.boxFnType(.{
                    .params = params,
                    .ret_ty = ret,
                    .is_nogc = ft.is_nogc,
                });
                return .{ .fn_ty = info };
            },
        };
    }

    fn isBuiltinTypeName(name: []const u8) bool {
        const names = std.StaticStringMap(void).initComptime(.{
            .{ "Void", {} }, .{ "Bool", {} },   .{ "I8", {} },    .{ "I16", {} },
            .{ "I32", {} },  .{ "I64", {} },    .{ "U8", {} },    .{ "U16", {} },
            .{ "U32", {} },  .{ "U64", {} },    .{ "Usize", {} }, .{ "F32", {} },
            .{ "F64", {} },  .{ "String", {} }, .{ "Arena", {} }, .{ "Ptr", {} },
            .{ "Heap", {} }, .{ "Fn", {} },
        });
        return names.has(name);
    }

    fn findAggregate(self: *const TypeChecker, name: []const u8) ?AggregateId {
        for (self.aggregates.items) |ag| {
            if (std.mem.eql(u8, ag.name, name)) return ag.id;
        }
        return null;
    }

    fn findField(self: *const TypeChecker, aid: AggregateId, name: []const u8) ?FieldInfo {
        for (self.aggregates.items[aid].fields) |fld| {
            if (std.mem.eql(u8, fld.name, name)) return fld;
        }
        return null;
    }

    fn findMethod(self: *const TypeChecker, aid: AggregateId, name: []const u8) ?MethodSig {
        for (self.aggregates.items[aid].methods.items) |m| {
            if (std.mem.eql(u8, m.name, name)) return m;
        }
        return null;
    }

    fn findVar(self: *const TypeChecker, name: []const u8) ?ScopedVar {
        var i = self.scoped_vars.items.len;
        while (i > 0) {
            i -= 1;
            if (std.mem.eql(u8, self.scoped_vars.items[i].name, name)) return self.scoped_vars.items[i];
        }
        return null;
    }

    fn addLocal(self: *TypeChecker, name: []const u8, ty: Type, is_param: bool, is_const: bool) SemaError!u32 {
        const slot: u32 = @intCast(self.local_infos.items.len);
        try self.local_infos.append(self.allocator, .{
            .name = name,
            .ty = ty,
            .is_param = is_param,
            .is_const = is_const,
        });
        try self.scoped_vars.append(self.allocator, .{
            .slot = slot,
            .name = name,
            .ty = ty,
            .is_param = is_param,
            .is_const = is_const,
        });
        return slot;
    }

    fn addTempLocal(self: *TypeChecker, ty: Type) SemaError!u32 {
        const slot: u32 = @intCast(self.local_infos.items.len);
        try self.local_infos.append(self.allocator, .{
            .name = "safe.tmp",
            .ty = ty,
            .is_param = false,
            .is_const = true,
        });
        return slot;
    }

    fn boxType(self: *TypeChecker, ty: Type) SemaError!*const Type {
        const p = try self.allocator.create(Type);
        p.* = ty;
        return p;
    }

    fn boxFnType(self: *TypeChecker, info: FnTypeInfo) SemaError!*const FnTypeInfo {
        const p = try self.allocator.create(FnTypeInfo);
        p.* = info;
        return p;
    }

    fn boxExpr(self: *TypeChecker, ex: HExpr) SemaError!*const HExpr {
        const p = try self.allocator.create(HExpr);
        p.* = ex;
        return p;
    }

    fn isPlainNumLit(e: *const ast.Expr) bool {
        return e.* == .int_lit or e.* == .float_lit;
    }

    fn parseInt(raw: []const u8) !i64 {
        var clean: [128]u8 = undefined;
        var n: usize = 0;
        for (raw) |c| {
            if (c == '_') continue;
            if (n >= clean.len) return error.Overflow;
            clean[n] = c;
            n += 1;
        }
        return std.fmt.parseInt(i64, clean[0..n], 0);
    }

    fn parseFloat(raw: []const u8) !f64 {
        var clean: [128]u8 = undefined;
        var n: usize = 0;
        for (raw) |c| {
            if (c == '_') continue;
            if (n >= clean.len) return error.Overflow;
            clean[n] = c;
            n += 1;
        }
        return std.fmt.parseFloat(f64, clean[0..n]);
    }

    fn astSpan(e: *const ast.Expr) token.Span {
        return switch (e.*) {
            inline else => |v| v.span,
        };
    }
};
