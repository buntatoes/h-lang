const std = @import("std");
const ast = @import("ast.zig");
const token = @import("token.zig");

pub const SemaError = error{
    UndefinedSymbol,
    DuplicateSymbol,
    AmbiguousSymbol,
    NonExhaustiveMatch,
    TypeMismatch,
    ConstReassign,
    ImmutableMutation,
    NoGcViolation,
    InvalidArgCount,
    UnsupportedFeature,
    OutOfMemory,
};

pub const AggregateId = u32;
pub const EnumId = u32;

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

pub const StaticArrayInfo = struct {
    elem: *const Type,
    len: u64,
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
    enum_ty: EnumId,
    fn_ty: *const FnTypeInfo,
    array_ty: *const Type, // GC-managed growable Array[T]
    slice_ty: *const Type, // { ptr: Ptr[T], len: Usize } view
    static_array: StaticArrayInfo, // Inline unboxed StaticArray[T, N]
    ptr: *const Type,
    optional: *const Type,

    pub fn eql(a: Type, b: Type) bool {
        if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
        return switch (a) {
            .struct_ty => |sa| sa == b.struct_ty,
            .class_ty => |ca| ca == b.class_ty,
            .enum_ty => |ea| ea == b.enum_ty,
            .fn_ty => |fa| fa.is_nogc == b.fn_ty.is_nogc and fa.sameSignature(b.fn_ty.*),
            .array_ty => |ea| ea.eql(b.array_ty.*),
            .slice_ty => |sa| sa.eql(b.slice_ty.*),
            .static_array => |sa| sa.len == b.static_array.len and sa.elem.eql(b.static_array.elem.*),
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

pub const EnumVariantInfo = struct {
    name: []const u8,
    tag: u32,
    payload: []const Type,
};

pub const EnumInfo = struct {
    id: EnumId,
    name: []const u8,
    has_payload: bool,
    variants: []const EnumVariantInfo,
};

pub const LocalInfo = struct {
    name: []const u8,
    ty: Type,
    is_param: bool,
    is_const: bool,
};

pub const ExternFnInfo = struct {
    name: []const u8,
    link_name: []const u8,
    params: []const Type,
    ret_ty: Type,
    is_variadic: bool,
};

pub const FnInfo = struct {
    name: []const u8,
    is_entry_main: bool = false,
    owner_agg: ?AggregateId = null,
    is_mut_method: bool = false,
    has_env_param: bool = false,
    is_nogc: bool,
    param_count: u32,
    locals: []const LocalInfo,
    ret_ty: Type,
    body: []const HStmt,
};

pub const HProgram = struct {
    aggregates: []const AggregateInfo,
    enums: []const EnumInfo,
    extern_fns: []const ExternFnInfo,
    functions: []const FnInfo,
};

pub const HStmt = union(enum) {
    assign: struct {
        slot: u32,
        value: *const HExpr,
    },
    field_store: struct {
        base_target: *const HExpr,
        is_ptr: bool,
        agg_id: AggregateId,
        field_idx: u32,
        value: *const HExpr,
    },
    deref_store: struct {
        ptr_expr: *const HExpr,
        value: *const HExpr,
    },
    index_store: struct {
        target: *const HExpr,
        is_ptr: bool,
        index: *const HExpr,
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
        step: []const HStmt = &.{},
    },
    with_arena: struct {
        arena_slot: u32,
        size_expr: *const HExpr,
        body: []const HStmt,
    },
    defer_stmt: *const HExpr,
    break_stmt,
    next_stmt,
    return_stmt: ?*const HExpr,
    expr_stmt: *const HExpr,
};

pub const HStringPart = union(enum) {
    literal: []const u8,
    expr: *const HExpr,
};

pub const HMatchArm = struct {
    cond: *const HExpr,
    body: []const HStmt,
    result: ?*const HExpr,
};

pub const HExpr = struct {
    ty: Type,
    kind: Kind,

    pub const Kind = union(enum) {
        int_lit: i64,
        float_lit: f64,
        bool_lit: bool,
        nil_lit,
        zero_init,
        rodata_cstr: []const u8,
        string_lit: []const u8,
        string_interp: []const HStringPart,
        str_concat: struct {
            lhs: *const HExpr,
            rhs: *const HExpr,
        },
        array_lit: []const *const HExpr,
        static_array_lit: []const *const HExpr,
        local_ref: u32,
        fn_ref: []const u8,
        box_fn: struct {
            raw_fn: *const HExpr,
            fn_ty: *const FnTypeInfo,
        },
        make_closure: struct {
            fn_name: []const u8,
            env_agg_id: AggregateId,
            captures: []const *const HExpr,
        },
        capture_read: struct {
            env_agg_id: AggregateId,
            field_idx: u32,
        },
        block_expr: struct {
            stmts: []const HStmt,
            result: ?*const HExpr,
        },
        construct_enum: struct {
            enum_id: EnumId,
            tag: u32,
            args: []const *const HExpr,
        },
        enum_tag: *const HExpr,
        enum_payload_read: struct {
            slot: u32,
            enum_id: EnumId,
            tag: u32,
            field_idx: u32,
        },
        match_expr: struct {
            setup: *const HStmt,
            arms: []const HMatchArm,
            else_body: []const HStmt,
            else_result: ?*const HExpr,
        },
        deref: *const HExpr,
        ptr_cast: *const HExpr,
        int_to_ptr: *const HExpr,
        ptr_offset: struct {
            ptr_expr: *const HExpr,
            offset: *const HExpr,
            elem_ty: Type,
        },
        index_read: struct {
            target: *const HExpr,
            is_ptr: bool,
            index: *const HExpr,
        },
        str_len: *const HExpr,
        str_cstr: *const HExpr,
        str_from_cstr: *const HExpr,
        str_from_bytes: struct {
            ptr: *const HExpr,
            len: *const HExpr,
        },
        slice_len: *const HExpr,
        slice_ptr: *const HExpr,
        slice_range: struct {
            recv: *const HExpr,
            start: *const HExpr,
            stop: *const HExpr,
            elem_ty: Type,
        },
        slice_to_string: *const HExpr,
        array_len: *const HExpr,
        array_cap: *const HExpr,
        array_as_slice: *const HExpr,
        array_push: struct {
            arr: *const HExpr,
            value: *const HExpr,
        },
        array_pop: *const HExpr,
        static_array_len: struct {
            recv: *const HExpr,
            len: u64,
        },
        static_array_as_slice: struct {
            target: *const HExpr,
            is_ptr: bool,
            len: u64,
        },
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
        arena_alloc_slice: struct {
            arena_expr: *const HExpr,
            elem_ty: Type,
            count: *const HExpr,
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
    owner_mod: u32,
    is_mut: bool,
    is_nogc: bool,
    uses_yield: bool,
    params: []const Type,
    ret_ty: Type,
    ast_decl: ast.FnDecl,
};

const AggregateEntry = struct {
    id: AggregateId,
    owner_mod: u32,
    kind: ast.AggregateKind,
    short_name: []const u8,
    llvm_name: []const u8,
    repr_c: bool,
    fields: []FieldInfo,
    methods: std.ArrayList(MethodSig) = .empty,
};

const EnumEntry = struct {
    id: EnumId,
    owner_mod: u32,
    short_name: []const u8,
    llvm_name: []const u8,
    has_payload: bool,
    variants: []EnumVariantInfo,
};

const ExternEntry = struct {
    owner_mod: u32,
    info: ExternFnInfo,
};

const FnSig = struct {
    short_name: []const u8,
    mangled: []const u8,
    owner_mod: u32,
    is_entry_main: bool,
    is_nogc: bool,
    uses_yield: bool,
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

const CaptureItem = struct {
    name: []const u8,
    ty: Type,
    outer_expr: *const HExpr,
    field_idx: u32,
};

const OuterClosureFrame = struct {
    parent: ?*OuterClosureFrame,
    scoped_vars: []const ScopedVar,
    narrowed: *std.StringHashMap(Type),
    captures: ?*std.ArrayList(CaptureItem),
    env_agg_id: ?AggregateId,
};

const ActiveYield = struct {
    block: ast.DoBlock,
    caller_mod: u32,
    caller_vars: []const ScopedVar,
    caller_agg: ?AggregateId,
    caller_is_mut: bool,
    caller_yield: ?*const ActiveYield,
};

pub const TypeChecker = struct {
    allocator: std.mem.Allocator,
    modules: []const ast.Module = &.{},
    aggregates: std.ArrayList(AggregateEntry) = .empty,
    enums: std.ArrayList(EnumEntry) = .empty,
    extern_entries: std.ArrayList(ExternEntry) = .empty,
    fn_sigs: std.ArrayList(FnSig) = .empty,
    extra_fns: std.ArrayList(FnInfo) = .empty,
    closure_counter: u32 = 0,
    diag_msg: ?[]const u8 = null,
    diag_span: ?token.Span = null,
    diag_mod: ?u32 = null,

    // Per-function / per-module active state
    current_mod: u32 = 0,
    scoped_vars: std.ArrayList(ScopedVar) = .empty,
    local_infos: std.ArrayList(LocalInfo) = .empty,
    narrowed: std.StringHashMap(Type),
    current_ret: Type = .void_ty,
    current_nogc: bool = false,
    saw_gc_op: bool = false,
    current_agg: ?AggregateId = null,
    current_is_mut_method: bool = false,
    outer_frame: ?*OuterClosureFrame = null,
    active_captures: ?*std.ArrayList(CaptureItem) = null,
    active_env_agg_id: ?AggregateId = null,
    active_yield: ?*const ActiveYield = null,
    inline_depth: u32 = 0,
    loop_depth: u32 = 0,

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
            self.diag_mod = self.current_mod;
        }
        return err;
    }

    fn markGcOp(self: *TypeChecker, span: token.Span, msg: []const u8) SemaError!void {
        self.saw_gc_op = true;
        if (self.current_nogc) {
            return self.fail(span, msg, error.NoGcViolation);
        }
    }

    pub fn check(self: *TypeChecker, prog: ast.Program) SemaError!HProgram {
        self.modules = prog.modules;

        // Pass 1a: register all struct, class, and enum names per module.
        for (prog.modules) |mod| {
            self.current_mod = mod.id;
            for (mod.decls) |decl| {
                switch (decl) {
                    .aggregate_decl => |ad| {
                        if (self.typeNameExistsInMod(mod.id, ad.name) or isBuiltinTypeName(ad.name)) {
                            return self.fail(ad.span, "duplicate or reserved type name", error.DuplicateSymbol);
                        }
                        const id: AggregateId = @intCast(self.aggregates.items.len);
                        const llvm_name = if (mod.is_entry)
                            ad.name
                        else
                            try std.fmt.allocPrint(self.allocator, "{s}__{s}", .{ mod.name, ad.name });
                        try self.aggregates.append(self.allocator, .{
                            .id = id,
                            .owner_mod = mod.id,
                            .kind = ad.kind,
                            .short_name = ad.name,
                            .llvm_name = llvm_name,
                            .repr_c = ad.repr_c,
                            .fields = &.{},
                        });
                    },
                    .enum_decl => |ed| {
                        if (self.typeNameExistsInMod(mod.id, ed.name) or isBuiltinTypeName(ed.name)) {
                            return self.fail(ed.span, "duplicate or reserved enum name", error.DuplicateSymbol);
                        }
                        if (ed.variants.len == 0) {
                            return self.fail(ed.span, "enum must declare at least one variant", error.TypeMismatch);
                        }
                        const id: EnumId = @intCast(self.enums.items.len);
                        const llvm_name = if (mod.is_entry)
                            ed.name
                        else
                            try std.fmt.allocPrint(self.allocator, "{s}__{s}", .{ mod.name, ed.name });
                        try self.enums.append(self.allocator, .{
                            .id = id,
                            .owner_mod = mod.id,
                            .short_name = ed.name,
                            .llvm_name = llvm_name,
                            .has_payload = false,
                            .variants = &.{},
                        });
                    },
                    else => {},
                }
            }
        }

        // Pass 1b: resolve aggregate members, enum variants, extern fns, and top-level fn signatures.
        for (prog.modules) |mod| {
            self.current_mod = mod.id;
            for (mod.decls) |decl| {
                switch (decl) {
                    .aggregate_decl => |ad| try self.registerAggregateMembers(mod, ad),
                    .enum_decl => |ed| try self.registerEnumVariants(mod, ed),
                    .extern_fn => |ext| {
                        if (!std.mem.eql(u8, ext.abi, "C")) {
                            return self.fail(ext.span, "only extern \"C\" ABI is supported", error.UnsupportedFeature);
                        }
                        var params = try self.allocator.alloc(Type, ext.params.len);
                        for (ext.params, 0..) |p, i| {
                            var pty = try self.resolveType(p.type_ann.?);
                            if (pty == .fn_ty and !pty.fn_ty.is_nogc) {
                                pty = .{ .fn_ty = try self.boxFnType(.{
                                    .params = pty.fn_ty.params,
                                    .ret_ty = pty.fn_ty.ret_ty,
                                    .is_nogc = true,
                                }) };
                            }
                            params[i] = pty;
                        }
                        const ret = if (ext.ret_type) |rt| try self.resolveType(rt) else Type.void_ty;
                        try self.extern_entries.append(self.allocator, .{
                            .owner_mod = mod.id,
                            .info = .{
                                .name = ext.name,
                                .link_name = ext.link_name orelse ext.name,
                                .params = params,
                                .ret_ty = ret,
                                .is_variadic = ext.is_variadic,
                            },
                        });
                    },
                    .fn_decl => |f| {
                        for (self.fn_sigs.items) |existing| {
                            if (existing.owner_mod == mod.id and std.mem.eql(u8, existing.short_name, f.name)) {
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
                        const is_entry_main = mod.is_entry and std.mem.eql(u8, f.name, "main");
                        const mangled = if (mod.is_entry)
                            f.name
                        else
                            try std.fmt.allocPrint(self.allocator, "{s}__{s}", .{ mod.name, f.name });
                        try self.fn_sigs.append(self.allocator, .{
                            .short_name = f.name,
                            .mangled = mangled,
                            .owner_mod = mod.id,
                            .is_entry_main = is_entry_main,
                            .is_nogc = f.is_nogc,
                            .uses_yield = stmtsContainYield(f.body),
                            .params = params,
                            .ret_ty = ret,
                            .ast_decl = f,
                        });
                    },
                }
            }
        }

        // Pass 2: check all non-yield top-level functions and struct/class methods.
        var hir_fns: std.ArrayList(FnInfo) = .empty;
        for (self.fn_sigs.items) |sig| {
            if (sig.uses_yield) continue;
            try hir_fns.append(self.allocator, try self.checkTopFn(sig));
        }
        const user_agg_count = self.aggregates.items.len;
        for (0..user_agg_count) |ai| {
            const ag = self.aggregates.items[ai];
            for (ag.methods.items) |msig| {
                if (msig.uses_yield) continue;
                try hir_fns.append(self.allocator, try self.checkAggregateMethod(ag, msig));
            }
        }

        try hir_fns.appendSlice(self.allocator, self.extra_fns.items);

        var dedup_externs: std.ArrayList(ExternFnInfo) = .empty;
        for (self.extern_entries.items) |ee| {
            var seen = false;
            for (dedup_externs.items) |d| {
                if (std.mem.eql(u8, d.name, ee.info.name) and std.mem.eql(u8, d.link_name, ee.info.link_name)) {
                    seen = true;
                    break;
                }
            }
            if (!seen) try dedup_externs.append(self.allocator, ee.info);
        }

        var hir_aggs = try self.allocator.alloc(AggregateInfo, self.aggregates.items.len);
        for (self.aggregates.items, 0..) |ag, i| {
            hir_aggs[i] = .{
                .id = ag.id,
                .kind = ag.kind,
                .name = ag.llvm_name,
                .repr_c = ag.repr_c,
                .fields = ag.fields,
            };
        }

        var hir_enums = try self.allocator.alloc(EnumInfo, self.enums.items.len);
        for (self.enums.items, 0..) |en, i| {
            hir_enums[i] = .{
                .id = en.id,
                .name = en.llvm_name,
                .has_payload = en.has_payload,
                .variants = en.variants,
            };
        }

        return .{
            .aggregates = hir_aggs,
            .enums = hir_enums,
            .extern_fns = try dedup_externs.toOwnedSlice(self.allocator),
            .functions = try hir_fns.toOwnedSlice(self.allocator),
        };
    }

    fn registerEnumVariants(self: *TypeChecker, mod: ast.Module, ed: ast.EnumDecl) SemaError!void {
        const eid = self.findEnumInMod(mod.id, ed.name).?;
        var variants = try self.allocator.alloc(EnumVariantInfo, ed.variants.len);
        var has_payload = false;
        for (ed.variants, 0..) |v, i| {
            for (ed.variants[0..i]) |prev| {
                if (std.mem.eql(u8, prev.name, v.name)) {
                    return self.fail(v.span, "duplicate variant in enum", error.DuplicateSymbol);
                }
            }
            var ptys = try self.allocator.alloc(Type, v.payload.len);
            for (v.payload, 0..) |pt, pi| {
                ptys[pi] = try self.resolveType(pt);
            }
            if (ptys.len > 0) has_payload = true;
            variants[i] = .{
                .name = v.name,
                .tag = @intCast(i),
                .payload = ptys,
            };
        }
        self.enums.items[eid].variants = variants;
        self.enums.items[eid].has_payload = has_payload;
    }

    fn registerAggregateMembers(self: *TypeChecker, mod: ast.Module, ad: ast.AggregateDecl) SemaError!void {
        const aid = self.findAggregateInMod(mod.id, ad.name).?;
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

            const llvm_owner = self.aggregates.items[aid].llvm_name;
            const mangled = try std.fmt.allocPrint(self.allocator, "{s}__{s}", .{ llvm_owner, m.name });
            try self.aggregates.items[aid].methods.append(self.allocator, .{
                .name = m.name,
                .mangled = mangled,
                .owner_agg = aid,
                .owner_mod = mod.id,
                .is_mut = m.is_mut,
                .is_nogc = m.is_nogc,
                .uses_yield = stmtsContainYield(m.body),
                .params = params,
                .ret_ty = ret,
                .ast_decl = m,
            });
        }
    }

    fn checkTopFn(self: *TypeChecker, sig: FnSig) SemaError!FnInfo {
        self.current_mod = sig.owner_mod;
        self.resetFnState(sig.ret_ty, sig.is_nogc, null, false);
        for (sig.ast_decl.params, sig.params) |p, pty| {
            _ = try self.addLocal(p.name, pty, true, true);
        }
        var body = try self.checkBlock(sig.ast_decl.body);
        body = try self.applyImplicitReturn(body, sig.ret_ty, sig.ast_decl.span);
        return .{
            .name = sig.mangled,
            .is_entry_main = sig.is_entry_main,
            .owner_agg = null,
            .is_mut_method = false,
            .has_env_param = false,
            .is_nogc = sig.is_nogc,
            .param_count = @intCast(sig.params.len),
            .locals = try self.local_infos.toOwnedSlice(self.allocator),
            .ret_ty = sig.ret_ty,
            .body = body,
        };
    }

    fn checkAggregateMethod(self: *TypeChecker, ag: AggregateEntry, msig: MethodSig) SemaError!FnInfo {
        self.current_mod = ag.owner_mod;
        const is_class = (ag.kind == .class_kind);
        self.resetFnState(msig.ret_ty, msig.is_nogc, ag.id, msig.is_mut or is_class);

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
            .is_entry_main = false,
            .owner_agg = ag.id,
            .is_mut_method = msig.is_mut,
            .has_env_param = false,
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
        self.saw_gc_op = false;
        self.current_agg = owner_agg;
        self.current_is_mut_method = can_mutate_self;
        self.outer_frame = null;
        self.active_captures = null;
        self.active_env_agg_id = null;
        self.active_yield = null;
        self.loop_depth = 0;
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
                if (std.mem.eql(u8, va.name, "_") and !va.is_const) {
                    const val = if (va.type_ann) |ta|
                        try self.checkExprExpected(va.value, try self.resolveType(ta))
                    else
                        try self.checkExpr(va.value);
                    return .{ .expr_stmt = val };
                }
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

                if (self.outer_frame != null and self.findVarInOuterFrames(va.name)) {
                    return self.fail(va.span, "cannot reassign captured outer variable inside 'fn' closure (use an inlined 'do |...|' block or class/Array reference)", error.ConstReassign);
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
                if (ma.target.* == .ident) {
                    if (self.findVar(ma.target.ident.name)) |v| {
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
                }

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
                if (pexpr.ty.ptr.* == .void_ty) {
                    return self.fail(da.span, "cannot dereference Ptr[Void] (cast with '.as_ptr[T]()' first)", error.TypeMismatch);
                }
                const val = try self.checkExprExpected(da.value, pexpr.ty.ptr.*);
                return .{ .deref_store = .{ .ptr_expr = pexpr, .value = val } };
            },
            .index_assign => |ia| return self.checkIndexAssign(ia),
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
                self.loop_depth += 1;
                defer self.loop_depth -= 1;
                const body = try self.checkBlockWithNarrow(w.body, cond_res.narrow_then);
                return .{ .while_stmt = .{ .cond = cond_res.expr, .body = body, .step = &.{} } };
            },
            .with_arena => |wa| {
                const sz = try self.checkIndexToUsize(wa.size_expr, wa.span);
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
            .yield_stmt => |ys| return self.checkYieldStmt(ys),
            .break_stmt => |bs| {
                if (self.loop_depth == 0) {
                    return self.fail(bs.span, "'break' used outside of a loop", error.UnsupportedFeature);
                }
                return .break_stmt;
            },
            .next_stmt => |ns| {
                if (self.loop_depth == 0) {
                    return self.fail(ns.span, "'next' used outside of a loop", error.UnsupportedFeature);
                }
                return .next_stmt;
            },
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

    fn checkYieldStmt(self: *TypeChecker, ys: anytype) SemaError!HStmt {
        const ay = self.active_yield orelse {
            return self.fail(ys.span, "'yield' used outside of a block-accepting call", error.UnsupportedFeature);
        };
        if (ys.args.len != ay.block.params.len) {
            return self.fail(ys.span, "wrong number of arguments passed to 'yield' for do |...| block", error.InvalidArgCount);
        }

        var eval_args = try self.allocator.alloc(*const HExpr, ys.args.len);
        for (ys.args, 0..) |a, i| eval_args[i] = try self.checkExpr(a);

        const saved_vars = self.scoped_vars;
        const saved_mod = self.current_mod;
        const saved_agg = self.current_agg;
        const saved_mut = self.current_is_mut_method;
        const saved_yield = self.active_yield;

        var block_scope: std.ArrayList(ScopedVar) = .empty;
        try block_scope.appendSlice(self.allocator, ay.caller_vars);
        self.scoped_vars = block_scope;
        self.current_mod = ay.caller_mod;
        self.current_agg = ay.caller_agg;
        self.current_is_mut_method = ay.caller_is_mut;
        self.active_yield = ay.caller_yield;
        defer {
            self.scoped_vars = saved_vars;
            self.current_mod = saved_mod;
            self.current_agg = saved_agg;
            self.current_is_mut_method = saved_mut;
            self.active_yield = saved_yield;
        }

        var stmts: std.ArrayList(HStmt) = .empty;
        for (ay.block.params, eval_args) |pname, aval| {
            const pslot = try self.addLocal(pname, aval.ty, false, true);
            try stmts.append(self.allocator, .{ .assign = .{ .slot = pslot, .value = aval } });
        }
        const checked_block = try self.checkBlock(ay.block.body);
        try stmts.appendSlice(self.allocator, checked_block);

        const blk_ex = try self.boxExpr(.{ .ty = .void_ty, .kind = .{ .block_expr = .{
            .stmts = try stmts.toOwnedSlice(self.allocator),
            .result = null,
        } } });
        return .{ .expr_stmt = blk_ex };
    }

    fn checkIndexAssign(self: *TypeChecker, ia: anytype) SemaError!HStmt {
        const target = try self.checkExpr(ia.target);
        const idx = try self.checkIndexToUsize(ia.index, ia.span);

        switch (target.ty) {
            .string_ty => return self.fail(ia.span, "String is immutable and cannot be assigned by index", error.ImmutableMutation),
            .slice_ty => |elem_ty| {
                const val = try self.checkExprExpected(ia.value, elem_ty.*);
                return .{ .index_store = .{ .target = target, .is_ptr = false, .index = idx, .value = val } };
            },
            .array_ty => |elem_ty| {
                if (ia.target.* == .ident) {
                    if (self.findVar(ia.target.ident.name)) |v| {
                        if (v.is_const and !v.is_param) {
                            return self.fail(ia.span, "cannot mutate element of 'const' Array binding", error.ImmutableMutation);
                        }
                    }
                }
                const val = try self.checkExprExpected(ia.value, elem_ty.*);
                return .{ .index_store = .{ .target = target, .is_ptr = false, .index = idx, .value = val } };
            },
            .static_array => |sa| {
                if (!self.isMutableAddressable(ia.target, target)) {
                    return self.fail(ia.span, "cannot mutate element of immutable or temporary StaticArray", error.ImmutableMutation);
                }
                const val = try self.checkExprExpected(ia.value, sa.elem.*);
                return .{ .index_store = .{ .target = target, .is_ptr = false, .index = idx, .value = val } };
            },
            .ptr => |inner| {
                if (inner.* == .static_array) {
                    const val = try self.checkExprExpected(ia.value, inner.static_array.elem.*);
                    return .{ .index_store = .{ .target = target, .is_ptr = true, .index = idx, .value = val } };
                }
                if (inner.* != .void_ty) {
                    const val = try self.checkExprExpected(ia.value, inner.*);
                    return .{ .index_store = .{ .target = target, .is_ptr = true, .index = idx, .value = val } };
                }
                return self.fail(ia.span, "cannot index Ptr[Void] (cast with '.as_ptr[T]()' first)", error.TypeMismatch);
            },
            else => return self.fail(ia.span, "index assignment requires Array[T], Slice[T], mutable StaticArray[T, N], or Ptr[T]", error.TypeMismatch),
        }
    }

    fn isMutableAddressable(self: *const TypeChecker, expr_ast: *const ast.Expr, hir: *const HExpr) bool {
        return switch (hir.kind) {
            .local_ref => if (expr_ast.* == .ident) blk: {
                const v = self.findVar(expr_ast.ident.name) orelse break :blk false;
                break :blk !v.is_const;
            } else false,
            .deref => true,
            .field_read => |fr| blk: {
                if (fr.is_ptr) {
                    if (expr_ast.* == .ivar) break :blk self.current_is_mut_method;
                    break :blk true;
                }
                if (expr_ast.* == .chain_call) break :blk self.isMutableAddressable(expr_ast.chain_call.receiver, fr.receiver);
                break :blk false;
            },
            .index_read => |ir| blk: {
                if (ir.is_ptr or ir.target.ty == .slice_ty or ir.target.ty == .array_ty) break :blk true;
                if (expr_ast.* == .index) break :blk self.isMutableAddressable(expr_ast.index.target, ir.target);
                break :blk false;
            },
            else => false,
        };
    }

    fn isAddressable(hir: *const HExpr) bool {
        return switch (hir.kind) {
            .local_ref, .deref, .field_read, .index_read => true,
            else => false,
        };
    }

    fn checkIndexToUsize(self: *TypeChecker, expr_ast: *const ast.Expr, span: token.Span) SemaError!*const HExpr {
        if (expr_ast.* == .int_lit) {
            return self.checkExprExpected(expr_ast, .usize_ty);
        }
        const ex = try self.checkExpr(expr_ast);
        if (!ex.ty.isInt()) {
            return self.fail(span, "index or length must be an integer", error.TypeMismatch);
        }
        if (ex.ty == .usize_ty) return ex;
        return self.boxExpr(.{ .ty = .usize_ty, .kind = .{ .cast = .{ .expr = ex, .to_ty = .usize_ty } } });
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
            if (self.findVar(expr_ast.ident.name)) |v| {
                return self.boxExpr(.{ .ty = v.ty, .kind = .{ .local_ref = v.slot } });
            }
        }
        return self.checkExpr(expr_ast);
    }

    fn checkExprExpected(self: *TypeChecker, expr_ast: *const ast.Expr, expected: Type) SemaError!*const HExpr {
        if (expr_ast.* == .match_expr) {
            return self.checkMatch(expr_ast.match_expr, expected);
        }

        if (expr_ast.* == .nil_lit) {
            if (expected != .optional) {
                return self.fail(expr_ast.nil_lit.span, "nil is only assignable to a nullable 'T?' type", error.TypeMismatch);
            }
            return self.boxExpr(.{ .ty = expected, .kind = .nil_lit });
        }

        if (expr_ast.* == .string_lit and expected == .ptr and expected.ptr.* == .u8_ty) {
            return self.boxExpr(.{ .ty = expected, .kind = .{ .rodata_cstr = expr_ast.string_lit.text } });
        }

        const inner_target = if (expected.unwrapOptional()) |inner| inner else expected;

        if (expr_ast.* == .array_lit) {
            const al = expr_ast.array_lit;
            if (inner_target == .static_array) {
                const sa = inner_target.static_array;
                if (al.elems.len != sa.len) {
                    return self.fail(al.span, "StaticArray literal length does not match declared size N", error.InvalidArgCount);
                }
                var elems = try self.allocator.alloc(*const HExpr, al.elems.len);
                for (al.elems, 0..) |e, i| elems[i] = try self.checkExprExpected(e, sa.elem.*);
                const base = try self.boxExpr(.{ .ty = inner_target, .kind = .{ .static_array_lit = elems } });
                return if (expected == .optional)
                    self.boxExpr(.{ .ty = expected, .kind = .{ .wrap_opt = base } })
                else
                    base;
            }
            if (inner_target == .array_ty) {
                try self.markGcOp(al.span, "GC Array literal allocates on the GC heap and is forbidden in @[nogc] (use StaticArray[T, N] or arena.alloc_slice[T](n))");
                var elems = try self.allocator.alloc(*const HExpr, al.elems.len);
                for (al.elems, 0..) |e, i| elems[i] = try self.checkExprExpected(e, inner_target.array_ty.*);
                const base = try self.boxExpr(.{ .ty = inner_target, .kind = .{ .array_lit = elems } });
                return if (expected == .optional)
                    self.boxExpr(.{ .ty = expected, .kind = .{ .wrap_opt = base } })
                else
                    base;
            }
        }

        if (expr_ast.* == .int_lit and inner_target.isInt()) {
            const n = parseInt(expr_ast.int_lit.raw) catch {
                return self.fail(expr_ast.int_lit.span, "invalid integer literal", error.TypeMismatch);
            };
            const base = try self.boxExpr(.{ .ty = inner_target, .kind = .{ .int_lit = n } });
            return if (expected == .optional)
                self.boxExpr(.{ .ty = expected, .kind = .{ .wrap_opt = base } })
            else
                base;
        }
        if (expr_ast.* == .float_lit and inner_target.isFloat()) {
            const f = parseFloat(expr_ast.float_lit.raw) catch {
                return self.fail(expr_ast.float_lit.span, "invalid float literal", error.TypeMismatch);
            };
            const base = try self.boxExpr(.{ .ty = inner_target, .kind = .{ .float_lit = f } });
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

        if (checked.kind == .match_expr) {
            const me = checked.kind.match_expr;
            var new_arms = try self.allocator.alloc(HMatchArm, me.arms.len);
            for (me.arms, 0..) |arm, i| {
                new_arms[i] = .{
                    .cond = arm.cond,
                    .body = arm.body,
                    .result = if (arm.result) |r| try self.coerceValueToType(r, expected, span) else null,
                };
            }
            const new_else = if (me.else_result) |er| try self.coerceValueToType(er, expected, span) else null;
            return self.boxExpr(.{ .ty = expected, .kind = .{ .match_expr = .{
                .setup = me.setup,
                .arms = new_arms,
                .else_body = me.else_body,
                .else_result = new_else,
            } } });
        }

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
        if (checked.kind == .unary and checked.kind.unary.op == .neg) {
            const opd = checked.kind.unary.operand;
            if ((opd.kind == .int_lit and inner_target.isInt()) or (opd.kind == .float_lit and inner_target.isFloat())) {
                const adapted_opd = try self.boxExpr(.{ .ty = inner_target, .kind = opd.kind });
                const adapted = try self.boxExpr(.{ .ty = inner_target, .kind = .{ .unary = .{ .op = .neg, .operand = adapted_opd } } });
                return if (expected == .optional)
                    self.boxExpr(.{ .ty = expected, .kind = .{ .wrap_opt = adapted } })
                else
                    adapted;
            }
        }

        if (checked.ty == .fn_ty and inner_target == .fn_ty and checked.ty.fn_ty.sameSignature(inner_target.fn_ty.*)) {
            if (checked.ty.fn_ty.is_nogc and !inner_target.fn_ty.is_nogc) {
                const boxed = try self.boxExpr(.{ .ty = inner_target, .kind = .{ .box_fn = .{
                    .raw_fn = checked,
                    .fn_ty = inner_target.fn_ty,
                } } });
                return if (expected == .optional)
                    self.boxExpr(.{ .ty = expected, .kind = .{ .wrap_opt = boxed } })
                else
                    boxed;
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
            .char_lit => |cl| return self.boxExpr(.{ .ty = .u8_ty, .kind = .{ .int_lit = @as(i64, cl.byte) } }),
            .float_lit => |fl| {
                const f = parseFloat(fl.raw) catch return self.fail(fl.span, "invalid float literal", error.TypeMismatch);
                return self.boxExpr(.{ .ty = .f64_ty, .kind = .{ .float_lit = f } });
            },
            .bool_lit => |bl| return self.boxExpr(.{ .ty = .bool_ty, .kind = .{ .bool_lit = bl.value } }),
            .nil_lit => return self.boxExpr(.{ .ty = .nil_ty, .kind = .nil_lit }),
            .string_lit => |sl| return self.boxExpr(.{ .ty = .string_ty, .kind = .{ .string_lit = sl.text } }),
            .string_interp => |si| {
                try self.markGcOp(si.span, "interpolated strings allocate on the GC heap and are forbidden in @[nogc]");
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
            .array_lit => |al| {
                try self.markGcOp(al.span, "GC Array literal allocates on the GC heap and is forbidden in @[nogc] (use StaticArray[T, N] or arena.alloc_slice[T](n))");
                if (al.elems.len == 0) {
                    return self.fail(al.span, "empty array literal '[]' requires an explicit Array[T] type annotation", error.TypeMismatch);
                }
                const first = try self.checkExpr(al.elems[0]);
                if (first.ty == .nil_ty or first.ty == .void_ty) {
                    return self.fail(al.span, "cannot infer Array element type from nil/Void without explicit annotation", error.TypeMismatch);
                }
                var elems = try self.allocator.alloc(*const HExpr, al.elems.len);
                elems[0] = first;
                for (al.elems[1..], 1..) |e, i| {
                    elems[i] = try self.checkExprExpected(e, first.ty);
                }
                return self.boxExpr(.{
                    .ty = .{ .array_ty = try self.boxType(first.ty) },
                    .kind = .{ .array_lit = elems },
                });
            },
            .ident => |id| {
                if (self.findVar(id.name)) |v| {
                    return self.loadScopedVar(v);
                }
                if (try self.captureFromOuter(id.name)) |cap_expr| {
                    return cap_expr;
                }
                return self.fail(id.span, "undefined variable", error.UndefinedSymbol);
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
            .fn_ref => |fr| return self.checkFnRef(fr.module_alias, fr.name, fr.span, false),
            .closure => |cl| return self.checkClosure(cl),
            .match_expr => |me| return self.checkMatch(me, null),
            .deref => |d| {
                const pexpr = try self.checkExpr(d.operand);
                if (pexpr.ty != .ptr) {
                    return self.fail(d.span, "explicit '.*' dereference requires Ptr[T]", error.TypeMismatch);
                }
                if (pexpr.ty.ptr.* == .void_ty) {
                    return self.fail(d.span, "cannot dereference Ptr[Void] (cast with '.as_ptr[T]()' first)", error.TypeMismatch);
                }
                return self.boxExpr(.{ .ty = pexpr.ty.ptr.*, .kind = .{ .deref = pexpr } });
            },
            .index => |ix| {
                const target = try self.checkExpr(ix.target);
                const idx = try self.checkIndexToUsize(ix.index, ix.span);
                return switch (target.ty) {
                    .string_ty => self.boxExpr(.{ .ty = .u8_ty, .kind = .{ .index_read = .{ .target = target, .is_ptr = false, .index = idx } } }),
                    .slice_ty => |et| self.boxExpr(.{ .ty = et.*, .kind = .{ .index_read = .{ .target = target, .is_ptr = false, .index = idx } } }),
                    .array_ty => |et| self.boxExpr(.{ .ty = et.*, .kind = .{ .index_read = .{ .target = target, .is_ptr = false, .index = idx } } }),
                    .static_array => |sa| self.boxExpr(.{ .ty = sa.elem.*, .kind = .{ .index_read = .{ .target = target, .is_ptr = false, .index = idx } } }),
                    .ptr => |inner| if (inner.* == .static_array)
                        self.boxExpr(.{ .ty = inner.static_array.elem.*, .kind = .{ .index_read = .{ .target = target, .is_ptr = true, .index = idx } } })
                    else if (inner.* != .void_ty)
                        self.boxExpr(.{ .ty = inner.*, .kind = .{ .index_read = .{ .target = target, .is_ptr = true, .index = idx } } })
                    else
                        self.fail(ix.span, "cannot index Ptr[Void] (cast with '.as_ptr[T]()' first)", error.TypeMismatch),
                    else => self.fail(ix.span, "indexing '[i]' requires Array[T], Slice[T], StaticArray[T, N], String, or Ptr[T]", error.TypeMismatch),
                };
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
                    .bit_not => {
                        if (!opd.ty.isInt()) return self.fail(u.span, "bitwise '~' requires an integer operand", error.TypeMismatch);
                        return self.boxExpr(.{ .ty = opd.ty, .kind = .{ .unary = .{ .op = .bit_not, .operand = opd } } });
                    },
                }
            },
            .binary => |b| return self.checkBinary(b.op, b.lhs, b.rhs, b.span),
            .call => |c| return self.checkCall(c.callee, c.args, c.block, c.span),
            .type_call => |tc_ast| return self.checkTypeCall(tc_ast),
            .chain_call => |cc| return self.checkChainCall(cc),
        }
    }

    fn checkMatch(self: *TypeChecker, me: anytype, expected_opt: ?Type) SemaError!*const HExpr {
        const scrut = try self.checkExpr(me.scrutinee);
        const scrut_slot = try self.addTempLocal(scrut.ty);
        const setup_stmt = try self.boxStmt(.{ .assign = .{ .slot = scrut_slot, .value = scrut } });
        const scrut_ref = try self.boxExpr(.{ .ty = scrut.ty, .kind = .{ .local_ref = scrut_slot } });

        var covered: []bool = &.{};
        if (scrut.ty == .enum_ty) {
            const en = self.enums.items[scrut.ty.enum_ty];
            covered = try self.allocator.alloc(bool, en.variants.len);
            @memset(covered, false);
        }

        const RawArm = struct {
            cond: *const HExpr,
            stmts: []const HStmt,
            span: token.Span,
        };
        var raw_arms = try self.allocator.alloc(RawArm, me.arms.len);

        for (me.arms, 0..) |arm, ai| {
            var cond_opt: ?*const HExpr = null;
            var bind_variant: ?struct { eid: EnumId, tag: u32, payload: []const Type, names: []const []const u8 } = null;

            for (arm.patterns) |pat| {
                const pat_cond: *const HExpr = switch (pat) {
                    .enum_pat => |ep| blk: {
                        if (scrut.ty != .enum_ty) {
                            return self.fail(ep.span, "enum variant pattern requires an enum scrutinee", error.TypeMismatch);
                        }
                        const eid = scrut.ty.enum_ty;
                        const en = self.enums.items[eid];
                        if (ep.enum_name) |ename| {
                            const resolved_eid = (try self.findVisibleEnum(ename, ep.span)) orelse {
                                return self.fail(ep.span, "unknown enum type in when pattern", error.UndefinedSymbol);
                            };
                            if (resolved_eid != eid) {
                                return self.fail(ep.span, "enum pattern type does not match match scrutinee", error.TypeMismatch);
                            }
                        }
                        const vinfo = findEnumVariant(en, ep.variant) orelse {
                            return self.fail(ep.span, "unknown variant on enum", error.UndefinedSymbol);
                        };
                        if (covered[vinfo.tag]) {
                            return self.fail(ep.span, "duplicate enum variant in match", error.DuplicateSymbol);
                        }
                        covered[vinfo.tag] = true;

                        if (ep.bindings.len > 0) {
                            if (arm.patterns.len > 1) {
                                return self.fail(ep.span, "cannot bind payload variables across multi-pattern 'when'", error.TypeMismatch);
                            }
                            if (ep.bindings.len != vinfo.payload.len) {
                                return self.fail(ep.span, "wrong number of payload bindings for enum variant", error.InvalidArgCount);
                            }
                            bind_variant = .{ .eid = eid, .tag = vinfo.tag, .payload = vinfo.payload, .names = ep.bindings };
                        }

                        const tag_expr = try self.boxExpr(.{ .ty = .i32_ty, .kind = .{ .enum_tag = scrut_ref } });
                        const tag_lit = try self.boxExpr(.{ .ty = .i32_ty, .kind = .{ .int_lit = @intCast(vinfo.tag) } });
                        break :blk try self.boxExpr(.{ .ty = .bool_ty, .kind = .{ .binary = .{ .op = .eq, .lhs = tag_expr, .rhs = tag_lit } } });
                    },
                    .expr_pat => |pe| blk: {
                        if (scrut.ty == .enum_ty and self.enums.items[scrut.ty.enum_ty].has_payload) {
                            return self.fail(astSpan(pe), "use '.variant(...)' patterns for enums with payloads", error.TypeMismatch);
                        }
                        const pv = try self.checkExprExpected(pe, scrut.ty);
                        break :blk try self.boxExpr(.{ .ty = .bool_ty, .kind = .{ .binary = .{ .op = .eq, .lhs = scrut_ref, .rhs = pv } } });
                    },
                };

                cond_opt = if (cond_opt) |prev|
                    try self.boxExpr(.{ .ty = .bool_ty, .kind = .{ .binary = .{ .op = .@"or", .lhs = prev, .rhs = pat_cond } } })
                else
                    pat_cond;
            }

            const saved_scope = self.scoped_vars.items.len;
            defer self.scoped_vars.shrinkRetainingCapacity(saved_scope);

            var arm_stmts: std.ArrayList(HStmt) = .empty;
            if (bind_variant) |bv| {
                for (bv.names, bv.payload, 0..) |bname, bty, fi| {
                    if (std.mem.eql(u8, bname, "_")) continue;
                    const read_ex = try self.boxExpr(.{ .ty = bty, .kind = .{ .enum_payload_read = .{
                        .slot = scrut_slot,
                        .enum_id = bv.eid,
                        .tag = bv.tag,
                        .field_idx = @intCast(fi),
                    } } });
                    const bslot = try self.addLocal(bname, bty, false, true);
                    try arm_stmts.append(self.allocator, .{ .assign = .{ .slot = bslot, .value = read_ex } });
                }
            }

            const body_stmts = try self.checkBlock(arm.body);
            try arm_stmts.appendSlice(self.allocator, body_stmts);
            raw_arms[ai] = .{
                .cond = cond_opt.?,
                .stmts = try arm_stmts.toOwnedSlice(self.allocator),
                .span = arm.span,
            };
        }

        // Exhaustiveness check for enum matches without `else`.
        if (scrut.ty == .enum_ty and me.else_body == null) {
            for (covered) |c| {
                if (!c) {
                    return self.fail(me.span, "non-exhaustive match on enum (cover all variants or add an 'else' arm)", error.NonExhaustiveMatch);
                }
            }
        }

        const checked_else: []const HStmt = if (me.else_body) |eb| try self.checkBlock(eb) else &.{};

        // Determine if this `match` produces a value or is a Void statement.
        const is_exhaustive = (scrut.ty == .enum_ty) or (me.else_body != null);
        var res_ty: Type = .void_ty;
        if (expected_opt) |exp| {
            if (!exp.eql(.void_ty)) {
                if (!is_exhaustive) {
                    return self.fail(me.span, "match expression returning a value requires an 'else' arm", error.NonExhaustiveMatch);
                }
                res_ty = exp;
            }
        } else if (is_exhaustive) {
            // Infer expression type if every non-terminating arm ends with a non-Void expression.
            var all_exprs = true;
            var inferred: ?Type = null;
            for (raw_arms) |ra| {
                if (ra.stmts.len == 0) {
                    all_exprs = false;
                    break;
                }
                switch (ra.stmts[ra.stmts.len - 1]) {
                    .return_stmt, .break_stmt, .next_stmt => {},
                    .expr_stmt => |ex| {
                        if (ex.ty.eql(.void_ty)) {
                            all_exprs = false;
                            break;
                        }
                        if (inferred == null and ex.ty != .nil_ty) inferred = ex.ty;
                    },
                    else => {
                        all_exprs = false;
                        break;
                    },
                }
            }
            if (all_exprs and me.else_body != null) {
                if (checked_else.len == 0) {
                    all_exprs = false;
                } else switch (checked_else[checked_else.len - 1]) {
                    .return_stmt, .break_stmt, .next_stmt => {},
                    .expr_stmt => |ex| {
                        if (ex.ty.eql(.void_ty)) {
                            all_exprs = false;
                        } else if (inferred == null and ex.ty != .nil_ty) {
                            inferred = ex.ty;
                        }
                    },
                    else => all_exprs = false,
                }
            }
            if (all_exprs) {
                if (inferred) |ity| res_ty = ity;
            }
        }

        var final_arms = try self.allocator.alloc(HMatchArm, raw_arms.len);
        for (raw_arms, 0..) |ra, i| {
            if (res_ty.eql(.void_ty)) {
                final_arms[i] = .{ .cond = ra.cond, .body = ra.stmts, .result = null };
            } else {
                if (ra.stmts.len == 0) {
                    return self.fail(ra.span, "match arm must produce a value", error.TypeMismatch);
                }
                const last = ra.stmts[ra.stmts.len - 1];
                if (last == .return_stmt or last == .break_stmt or last == .next_stmt) {
                    final_arms[i] = .{ .cond = ra.cond, .body = ra.stmts, .result = null };
                } else if (last == .expr_stmt) {
                    const rv = try self.coerceValueToType(last.expr_stmt, res_ty, ra.span);
                    final_arms[i] = .{ .cond = ra.cond, .body = ra.stmts[0 .. ra.stmts.len - 1], .result = rv };
                } else {
                    return self.fail(ra.span, "match arm must end with a value expression", error.TypeMismatch);
                }
            }
        }

        var else_body_out: []const HStmt = checked_else;
        var else_result: ?*const HExpr = null;
        if (!res_ty.eql(.void_ty) and me.else_body != null) {
            if (checked_else.len == 0) {
                return self.fail(me.span, "match 'else' arm must produce a value", error.TypeMismatch);
            }
            const last = checked_else[checked_else.len - 1];
            if (last == .return_stmt or last == .break_stmt or last == .next_stmt) {
                else_body_out = checked_else;
            } else if (last == .expr_stmt) {
                else_body_out = checked_else[0 .. checked_else.len - 1];
                else_result = try self.coerceValueToType(last.expr_stmt, res_ty, me.span);
            } else {
                return self.fail(me.span, "match 'else' arm must end with a value expression", error.TypeMismatch);
            }
        }

        return self.boxExpr(.{ .ty = res_ty, .kind = .{ .match_expr = .{
            .setup = setup_stmt,
            .arms = final_arms,
            .else_body = else_body_out,
            .else_result = else_result,
        } } });
    }

    fn checkFnRef(self: *TypeChecker, mod_alias: ?[]const u8, name: []const u8, span: token.Span, raw_for_c: bool) SemaError!*const HExpr {
        if (mod_alias) |alias| {
            const target_mod = self.findImportByAlias(alias) orelse {
                return self.fail(span, "unknown imported module alias in '&module.fn'", error.UndefinedSymbol);
            };
            const sig = self.findFnInMod(target_mod, name) orelse {
                return self.fail(span, "undefined function in imported module", error.UndefinedSymbol);
            };
            if (sig.uses_yield) {
                return self.fail(span, "cannot take '&' reference to a block-accepting 'yield' function", error.TypeMismatch);
            }
            return self.makeFnRefExpr(sig.mangled, sig.params, sig.ret_ty, sig.is_nogc or raw_for_c);
        }

        if (try self.findVisibleFn(name, span)) |sig| {
            if (sig.uses_yield) {
                return self.fail(span, "cannot take '&' reference to a block-accepting 'yield' function", error.TypeMismatch);
            }
            return self.makeFnRefExpr(sig.mangled, sig.params, sig.ret_ty, sig.is_nogc or raw_for_c);
        }

        if (self.findVisibleExtern(name)) |ext| {
            if (ext.is_variadic) {
                return self.fail(span, "cannot take '&' reference to variadic extern function", error.TypeMismatch);
            }
            for (ext.params) |pt| {
                if (pt == .struct_ty or pt == .static_array) {
                    return self.fail(span, "cannot take '&' reference to extern function with by-value aggregate parameter", error.UnsupportedFeature);
                }
            }
            return self.makeFnRefExpr(ext.name, ext.params, ext.ret_ty, true);
        }
        return self.fail(span, "undefined function in '&fn' reference", error.UndefinedSymbol);
    }

    fn makeFnRefExpr(self: *TypeChecker, sym_name: []const u8, params: []const Type, ret_ty: Type, is_raw_nogc: bool) SemaError!*const HExpr {
        const raw_fti = try self.boxFnType(.{
            .params = params,
            .ret_ty = ret_ty,
            .is_nogc = true,
        });
        const raw_expr = try self.boxExpr(.{ .ty = .{ .fn_ty = raw_fti }, .kind = .{ .fn_ref = sym_name } });
        if (is_raw_nogc) return raw_expr;

        const fat_fti = try self.boxFnType(.{
            .params = params,
            .ret_ty = ret_ty,
            .is_nogc = false,
        });
        return self.boxExpr(.{ .ty = .{ .fn_ty = fat_fti }, .kind = .{ .box_fn = .{
            .raw_fn = raw_expr,
            .fn_ty = fat_fti,
        } } });
    }

    fn checkClosure(self: *TypeChecker, cl: anytype) SemaError!*const HExpr {
        var params = try self.allocator.alloc(Type, cl.params.len);
        for (cl.params, 0..) |p, i| {
            params[i] = try self.resolveType(p.type_ann.?);
        }
        const ret_ty = if (cl.ret_type) |rt| try self.resolveType(rt) else Type.void_ty;

        const cid = self.closure_counter;
        self.closure_counter += 1;

        const env_agg_id: AggregateId = @intCast(self.aggregates.items.len);
        const env_name = try std.fmt.allocPrint(self.allocator, "__hl_env_{d}", .{cid});
        try self.aggregates.append(self.allocator, .{
            .id = env_agg_id,
            .owner_mod = self.current_mod,
            .kind = .struct_kind,
            .short_name = env_name,
            .llvm_name = env_name,
            .repr_c = false,
            .fields = &.{},
        });

        var captures: std.ArrayList(CaptureItem) = .empty;
        var parent_frame = OuterClosureFrame{
            .parent = self.outer_frame,
            .scoped_vars = self.scoped_vars.items,
            .narrowed = &self.narrowed,
            .captures = self.active_captures,
            .env_agg_id = self.active_env_agg_id,
        };

        const saved_vars = self.scoped_vars;
        const saved_locals = self.local_infos;
        const saved_narrowed = self.narrowed;
        const saved_ret = self.current_ret;
        const saved_nogc = self.current_nogc;
        const saved_saw_gc = self.saw_gc_op;
        const saved_agg = self.current_agg;
        const saved_mut = self.current_is_mut_method;
        const saved_outer = self.outer_frame;
        const saved_caps = self.active_captures;
        const saved_env = self.active_env_agg_id;
        const saved_yield = self.active_yield;
        const saved_loop = self.loop_depth;

        self.scoped_vars = .empty;
        self.local_infos = .empty;
        self.narrowed = std.StringHashMap(Type).init(self.allocator);
        self.current_ret = ret_ty;
        self.current_nogc = cl.require_nogc;
        self.saw_gc_op = false;
        self.current_agg = null;
        self.current_is_mut_method = false;
        self.outer_frame = &parent_frame;
        self.active_captures = &captures;
        self.active_env_agg_id = env_agg_id;
        self.active_yield = null;
        self.loop_depth = 0;

        var out_saw_gc = saved_saw_gc;
        defer {
            self.scoped_vars = saved_vars;
            self.local_infos = saved_locals;
            self.narrowed = saved_narrowed;
            self.current_ret = saved_ret;
            self.current_nogc = saved_nogc;
            self.saw_gc_op = out_saw_gc;
            self.current_agg = saved_agg;
            self.current_is_mut_method = saved_mut;
            self.outer_frame = saved_outer;
            self.active_captures = saved_caps;
            self.active_env_agg_id = saved_env;
            self.active_yield = saved_yield;
            self.loop_depth = saved_loop;
        }

        for (cl.params, params) |p, pty| {
            _ = try self.addLocal(p.name, pty, true, true);
        }

        var body = try self.checkBlock(cl.body);
        body = try self.applyImplicitReturn(body, ret_ty, cl.span);
        const closure_locals = try self.local_infos.toOwnedSlice(self.allocator);
        const body_saw_gc = self.saw_gc_op;

        self.current_nogc = saved_nogc;

        if (captures.items.len > 0) {
            if (cl.require_nogc) {
                return self.fail(cl.span, "@[nogc] closure cannot capture outer variables on the GC heap", error.NoGcViolation);
            }
            out_saw_gc = true;
            try self.markGcOp(cl.span, "capturing closure allocates on the GC heap and is forbidden in @[nogc] (use an inlined 'do |...|' block or stateless fn)");

            var env_fields = try self.allocator.alloc(FieldInfo, captures.items.len);
            var cap_exprs = try self.allocator.alloc(*const HExpr, captures.items.len);
            for (captures.items, 0..) |cap, idx| {
                env_fields[idx] = .{ .name = cap.name, .ty = cap.ty, .index = @intCast(idx) };
                cap_exprs[idx] = cap.outer_expr;
            }
            self.aggregates.items[env_agg_id].fields = env_fields;

            const fn_name = try std.fmt.allocPrint(self.allocator, "__hl_closure_{d}", .{cid});
            try self.extra_fns.append(self.allocator, .{
                .name = fn_name,
                .is_entry_main = false,
                .owner_agg = null,
                .is_mut_method = false,
                .has_env_param = true,
                .is_nogc = false,
                .param_count = @intCast(params.len),
                .locals = closure_locals,
                .ret_ty = ret_ty,
                .body = body,
            });
            const fti = try self.boxFnType(.{ .params = params, .ret_ty = ret_ty, .is_nogc = false });
            return self.boxExpr(.{ .ty = .{ .fn_ty = fti }, .kind = .{ .make_closure = .{
                .fn_name = fn_name,
                .env_agg_id = env_agg_id,
                .captures = cap_exprs,
            } } });
        }

        const is_nogc = !body_saw_gc;
        const fn_name = try std.fmt.allocPrint(self.allocator, "__hl_fn_{d}", .{cid});
        try self.extra_fns.append(self.allocator, .{
            .name = fn_name,
            .is_entry_main = false,
            .owner_agg = null,
            .is_mut_method = false,
            .has_env_param = false,
            .is_nogc = is_nogc,
            .param_count = @intCast(params.len),
            .locals = closure_locals,
            .ret_ty = ret_ty,
            .body = body,
        });
        return self.makeFnRefExpr(fn_name, params, ret_ty, is_nogc);
    }

    fn findVarInOuterFrames(self: *const TypeChecker, name: []const u8) bool {
        var cur = self.outer_frame;
        while (cur) |frame| {
            var i = frame.scoped_vars.len;
            while (i > 0) {
                i -= 1;
                if (std.mem.eql(u8, frame.scoped_vars[i].name, name)) return true;
            }
            cur = frame.parent;
        }
        return false;
    }

    fn captureFromOuter(self: *TypeChecker, name: []const u8) SemaError!?*const HExpr {
        const caps = self.active_captures orelse return null;
        const env_id = self.active_env_agg_id orelse return null;

        for (caps.items) |existing| {
            if (std.mem.eql(u8, existing.name, name)) {
                return try self.boxExpr(.{ .ty = existing.ty, .kind = .{ .capture_read = .{
                    .env_agg_id = env_id,
                    .field_idx = existing.field_idx,
                } } });
            }
        }

        const outer_expr = (try self.resolveInFrame(self.outer_frame, name)) orelse return null;
        const idx: u32 = @intCast(caps.items.len);
        try caps.append(self.allocator, .{
            .name = name,
            .ty = outer_expr.ty,
            .outer_expr = outer_expr,
            .field_idx = idx,
        });
        return try self.boxExpr(.{ .ty = outer_expr.ty, .kind = .{ .capture_read = .{
            .env_agg_id = env_id,
            .field_idx = idx,
        } } });
    }

    fn resolveInFrame(self: *TypeChecker, frame_opt: ?*OuterClosureFrame, name: []const u8) SemaError!?*const HExpr {
        const frame = frame_opt orelse return null;
        var i = frame.scoped_vars.len;
        while (i > 0) {
            i -= 1;
            const v = frame.scoped_vars[i];
            if (std.mem.eql(u8, v.name, name)) {
                const raw = try self.boxExpr(.{ .ty = v.ty, .kind = .{ .local_ref = v.slot } });
                if (frame.narrowed.get(v.name)) |narrow_ty| {
                    if (!narrow_ty.eql(v.ty) and v.ty == .optional) {
                        return try self.boxExpr(.{ .ty = narrow_ty, .kind = .{ .unwrap_opt = raw } });
                    }
                }
                return raw;
            }
        }
        if (frame.captures) |fcaps| {
            const fenv = frame.env_agg_id.?;
            for (fcaps.items) |ex| {
                if (std.mem.eql(u8, ex.name, name)) {
                    return try self.boxExpr(.{ .ty = ex.ty, .kind = .{ .capture_read = .{
                        .env_agg_id = fenv,
                        .field_idx = ex.field_idx,
                    } } });
                }
            }
            const grand = (try self.resolveInFrame(frame.parent, name)) orelse return null;
            const idx: u32 = @intCast(fcaps.items.len);
            try fcaps.append(self.allocator, .{
                .name = name,
                .ty = grand.ty,
                .outer_expr = grand,
                .field_idx = idx,
            });
            return try self.boxExpr(.{ .ty = grand.ty, .kind = .{ .capture_read = .{
                .env_agg_id = fenv,
                .field_idx = idx,
            } } });
        }
        return null;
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
        if (tc_ast.recv_type) |rt| {
            if (!tc_ast.has_parens) return self.fail(tc_ast.span, "expected '()' on static method call", error.TypeMismatch);
            const resolved = try self.resolveType(rt);
            if (tc_ast.type_arg != null) {
                return self.fail(tc_ast.span, "unexpected extra '[Type]' on static method call", error.TypeMismatch);
            }
            if (resolved == .static_array) {
                if (std.mem.eql(u8, tc_ast.method, "zero")) {
                    if (tc_ast.args.len != 0) return self.fail(tc_ast.span, "StaticArray[T, N].zero() expects 0 arguments", error.InvalidArgCount);
                    return self.boxExpr(.{ .ty = resolved, .kind = .zero_init });
                }
                return self.fail(tc_ast.span, "unknown static method on StaticArray (expected '.zero()')", error.UndefinedSymbol);
            }
            if (resolved == .array_ty) {
                if (std.mem.eql(u8, tc_ast.method, "new")) {
                    try self.markGcOp(tc_ast.span, "Array[T].new() allocates on the GC heap and is forbidden in @[nogc]");
                    if (tc_ast.args.len != 0) return self.fail(tc_ast.span, "Array[T].new() expects 0 arguments", error.InvalidArgCount);
                    return self.boxExpr(.{ .ty = resolved, .kind = .{ .array_lit = &.{} } });
                }
                return self.fail(tc_ast.span, "unknown static method on Array (expected '.new()')", error.UndefinedSymbol);
            }
            return self.fail(tc_ast.span, "unsupported static call on generic type", error.UnsupportedFeature);
        }

        if (std.mem.eql(u8, tc_ast.type_name, "String")) {
            if (!tc_ast.has_parens) return self.fail(tc_ast.span, "expected '()' on String static method", error.TypeMismatch);
            if (tc_ast.type_arg != null) return self.fail(tc_ast.span, "String static methods do not accept '[Type]'", error.TypeMismatch);
            if (std.mem.eql(u8, tc_ast.method, "from_cstr")) {
                try self.markGcOp(tc_ast.span, "String.from_cstr allocates on the GC heap and is forbidden in @[nogc]");
                if (tc_ast.args.len != 1) return self.fail(tc_ast.span, "String.from_cstr(ptr) expects 1 argument", error.InvalidArgCount);
                const p_u8 = Type{ .ptr = try self.boxType(.u8_ty) };
                const p = try self.checkExprExpected(tc_ast.args[0], p_u8);
                return self.boxExpr(.{ .ty = .string_ty, .kind = .{ .str_from_cstr = p } });
            }
            if (std.mem.eql(u8, tc_ast.method, "from_bytes")) {
                try self.markGcOp(tc_ast.span, "String.from_bytes allocates on the GC heap and is forbidden in @[nogc]");
                if (tc_ast.args.len != 2) return self.fail(tc_ast.span, "String.from_bytes(ptr, len) expects 2 arguments", error.InvalidArgCount);
                const p_u8 = Type{ .ptr = try self.boxType(.u8_ty) };
                const p = try self.checkExprExpected(tc_ast.args[0], p_u8);
                const len = try self.checkIndexToUsize(tc_ast.args[1], tc_ast.span);
                return self.boxExpr(.{ .ty = .string_ty, .kind = .{ .str_from_bytes = .{ .ptr = p, .len = len } } });
            }
            return self.fail(tc_ast.span, "unknown static method on String (expected 'from_cstr' or 'from_bytes')", error.UndefinedSymbol);
        }

        if (std.mem.eql(u8, tc_ast.type_name, "Heap")) {
            if (!tc_ast.has_parens) return self.fail(tc_ast.span, "expected '()' on Heap static call", error.TypeMismatch);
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

        // Enum variant construction: `EnumType.variant` or `EnumType.variant(arg1, ...)`
        if (try self.findVisibleEnum(tc_ast.type_name, tc_ast.span)) |eid| {
            if (tc_ast.type_arg != null) {
                return self.fail(tc_ast.span, "non-generic enum variant does not accept '[Type]'", error.TypeMismatch);
            }
            const en = self.enums.items[eid];
            const vinfo = findEnumVariant(en, tc_ast.method) orelse {
                return self.fail(tc_ast.span, "unknown variant on enum", error.UndefinedSymbol);
            };
            if (tc_ast.args.len != vinfo.payload.len) {
                return self.fail(tc_ast.span, "wrong number of payload arguments for enum variant", error.InvalidArgCount);
            }
            var args = try self.allocator.alloc(*const HExpr, vinfo.payload.len);
            for (tc_ast.args, vinfo.payload, 0..) |a, pty, i| {
                args[i] = try self.checkExprExpected(a, pty);
            }
            return self.boxExpr(.{ .ty = .{ .enum_ty = eid }, .kind = .{ .construct_enum = .{
                .enum_id = eid,
                .tag = vinfo.tag,
                .args = args,
            } } });
        }

        const aid = (try self.findVisibleAggregate(tc_ast.type_name, tc_ast.span)) orelse {
            return self.fail(tc_ast.span, "unknown struct, class, or enum type", error.UndefinedSymbol);
        };
        if (!std.mem.eql(u8, tc_ast.method, "new") or !tc_ast.has_parens) {
            return self.fail(tc_ast.span, "only '.new(...)' static constructor is supported", error.UndefinedSymbol);
        }
        if (tc_ast.type_arg != null) {
            return self.fail(tc_ast.span, "non-generic '.new' does not accept '[Type]'", error.TypeMismatch);
        }

        const ag = self.aggregates.items[aid];
        if (ag.kind == .class_kind) {
            try self.markGcOp(tc_ast.span, "cannot instantiate GC class inside @[nogc] function");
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

        if (op == .add and lhs.ty == .string_ty and rhs.ty == .string_ty) {
            try self.markGcOp(span, "String concatenation '+' allocates on the GC heap and is forbidden in @[nogc]");
            return self.boxExpr(.{ .ty = .string_ty, .kind = .{ .str_concat = .{ .lhs = lhs, .rhs = rhs } } });
        }

        switch (op) {
            .add, .sub, .mul, .div, .mod => {
                if (!lhs.ty.isNumeric() or !lhs.ty.eql(rhs.ty)) {
                    return self.fail(span, "arithmetic requires matching numeric types", error.TypeMismatch);
                }
                return self.boxExpr(.{ .ty = lhs.ty, .kind = .{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } } });
            },
            .shl, .shr, .bit_and, .bit_xor, .bit_or => {
                if (!lhs.ty.isInt() or !lhs.ty.eql(rhs.ty)) {
                    return self.fail(span, "bitwise and shift operators require matching integer types", error.TypeMismatch);
                }
                return self.boxExpr(.{ .ty = lhs.ty, .kind = .{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } } });
            },
            .eq, .neq => {
                if (!lhs.ty.eql(rhs.ty)) return self.fail(span, "equality comparison requires matching types", error.TypeMismatch);
                if (lhs.ty == .enum_ty and self.enums.items[lhs.ty.enum_ty].has_payload) {
                    return self.fail(span, "use 'match' to compare enums that carry payloads", error.TypeMismatch);
                }
                if (lhs.ty == .struct_ty or lhs.ty == .static_array or lhs.ty == .slice_ty or lhs.ty == .optional or (lhs.ty == .fn_ty and !lhs.ty.fn_ty.is_nogc)) {
                    return self.fail(span, "direct '=='/'!=' is not supported on value aggregates, slices, fat closures, or un-narrowed optionals", error.TypeMismatch);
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

    fn checkCall(self: *TypeChecker, callee: []const u8, args_ast: []const *const ast.Expr, block_opt: ?ast.DoBlock, span: token.Span) SemaError!*const HExpr {
        if (self.findVar(callee)) |v| {
            if (block_opt != null) return self.fail(span, "Fn variable call does not accept a 'do' block", error.TypeMismatch);
            const callee_expr = try self.loadScopedVar(v);
            if (callee_expr.ty != .fn_ty) {
                return self.fail(span, "local variable is not a callable Fn(...) -> R (unwrap nullable Fn? before calling)", error.TypeMismatch);
            }
            return self.buildIndirectCall(callee_expr, callee_expr.ty.fn_ty, args_ast, span);
        }
        if (try self.captureFromOuter(callee)) |cap_expr| {
            if (block_opt != null) return self.fail(span, "Fn variable call does not accept a 'do' block", error.TypeMismatch);
            if (cap_expr.ty != .fn_ty) {
                return self.fail(span, "captured variable is not a callable Fn(...) -> R", error.TypeMismatch);
            }
            return self.buildIndirectCall(cap_expr, cap_expr.ty.fn_ty, args_ast, span);
        }

        if (std.mem.eql(u8, callee, "puts")) {
            if (block_opt != null) return self.fail(span, "puts does not accept a 'do' block", error.TypeMismatch);
            if (args_ast.len != 1) return self.fail(span, "puts expects 1 argument", error.InvalidArgCount);
            const arg = try self.checkExpr(args_ast[0]);
            if (arg.ty != .string_ty and !(arg.ty == .ptr and arg.ty.ptr.* == .u8_ty)) {
                return self.fail(span, "puts expects String or Ptr[U8]", error.TypeMismatch);
            }
            return self.boxExpr(.{ .ty = .i32_ty, .kind = .{ .builtin_puts = arg } });
        }

        if (try self.findVisibleFn(callee, span)) |sig| {
            return self.invokeFnSig(sig, args_ast, block_opt, span);
        }

        if (self.findVisibleExtern(callee)) |ext| {
            if (block_opt != null) return self.fail(span, "extern \"C\" call does not accept a 'do' block", error.TypeMismatch);
            return self.invokeExternFn(ext, args_ast, span);
        }

        return self.fail(span, "undefined function", error.UndefinedSymbol);
    }

    fn invokeFnSig(self: *TypeChecker, sig: FnSig, args_ast: []const *const ast.Expr, block_opt: ?ast.DoBlock, span: token.Span) SemaError!*const HExpr {
        if (!sig.is_nogc) {
            try self.markGcOp(span, "@[nogc] function cannot call non-@[nogc] function");
        }
        if (args_ast.len != sig.params.len) return self.fail(span, "wrong number of arguments", error.InvalidArgCount);

        if (sig.uses_yield) {
            const blk = block_opt orelse {
                return self.fail(span, "function contains 'yield' and requires a 'do |...| ... end' block", error.TypeMismatch);
            };
            var args = try self.allocator.alloc(*const HExpr, args_ast.len);
            for (args_ast, sig.params, 0..) |a, pty, i| args[i] = try self.checkExprExpected(a, pty);
            return self.inlineYieldFn(sig.owner_mod, null, false, null, sig.ast_decl, sig.params, sig.ret_ty, args, blk, span);
        }
        if (block_opt != null) {
            return self.fail(span, "unexpected 'do' block passed to function without 'yield'", error.TypeMismatch);
        }

        var args = try self.allocator.alloc(*const HExpr, args_ast.len);
        for (args_ast, sig.params, 0..) |a, pty, i| args[i] = try self.checkExprExpected(a, pty);
        return self.boxExpr(.{ .ty = sig.ret_ty, .kind = .{ .call_fn = .{
            .name = sig.mangled,
            .is_extern = false,
            .is_mut_method = false,
            .args = args,
        } } });
    }

    fn invokeExternFn(self: *TypeChecker, ext: ExternFnInfo, args_ast: []const *const ast.Expr, span: token.Span) SemaError!*const HExpr {
        if (!ext.is_variadic and args_ast.len != ext.params.len) {
            return self.fail(span, "wrong number of arguments for extern call", error.InvalidArgCount);
        }
        if (ext.is_variadic and args_ast.len < ext.params.len) {
            return self.fail(span, "too few arguments for variadic extern call", error.InvalidArgCount);
        }
        var args = try self.allocator.alloc(*const HExpr, args_ast.len);
        for (args_ast, 0..) |a, i| {
            if (i < ext.params.len) {
                if (ext.params[i] == .fn_ty and a.* == .fn_ref) {
                    const raw_ref = try self.checkFnRef(a.fn_ref.module_alias, a.fn_ref.name, a.fn_ref.span, !self.current_nogc);
                    args[i] = try self.coerceValueToType(raw_ref, ext.params[i], a.fn_ref.span);
                } else {
                    args[i] = try self.checkExprExpected(a, ext.params[i]);
                }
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

    fn inlineYieldFn(
        self: *TypeChecker,
        callee_mod: u32,
        callee_agg: ?AggregateId,
        callee_can_mut: bool,
        self_arg: ?*const HExpr,
        fn_decl: ast.FnDecl,
        param_tys: []const Type,
        ret_ty: Type,
        arg_exprs: []const *const HExpr,
        block: ast.DoBlock,
        span: token.Span,
    ) SemaError!*const HExpr {
        if (self.inline_depth >= 16) {
            return self.fail(span, "maximum block inlining depth exceeded (recursive yield)", error.UnsupportedFeature);
        }
        self.inline_depth += 1;
        defer self.inline_depth -= 1;

        const caller_vars = try self.allocator.dupe(ScopedVar, self.scoped_vars.items);
        const yield_ctx = ActiveYield{
            .block = block,
            .caller_mod = self.current_mod,
            .caller_vars = caller_vars,
            .caller_agg = self.current_agg,
            .caller_is_mut = self.current_is_mut_method,
            .caller_yield = self.active_yield,
        };

        const saved_vars = self.scoped_vars;
        const saved_mod = self.current_mod;
        const saved_agg = self.current_agg;
        const saved_mut = self.current_is_mut_method;
        const saved_yield = self.active_yield;

        self.scoped_vars = .empty;
        self.current_mod = callee_mod;
        self.current_agg = callee_agg;
        self.current_is_mut_method = callee_can_mut;
        self.active_yield = &yield_ctx;
        defer {
            self.scoped_vars = saved_vars;
            self.current_mod = saved_mod;
            self.current_agg = saved_agg;
            self.current_is_mut_method = saved_mut;
            self.active_yield = saved_yield;
        }

        var stmts: std.ArrayList(HStmt) = .empty;
        if (self_arg) |sa| {
            const sslot = try self.addLocal("self", sa.ty, false, !callee_can_mut);
            try stmts.append(self.allocator, .{ .assign = .{ .slot = sslot, .value = sa } });
        }
        for (fn_decl.params, param_tys, arg_exprs) |p, pty, aval| {
            const pslot = try self.addLocal(p.name, pty, false, true);
            try stmts.append(self.allocator, .{ .assign = .{ .slot = pslot, .value = aval } });
        }

        const checked_body = try self.checkBlock(fn_decl.body);
        var result: ?*const HExpr = null;

        if (!ret_ty.eql(.void_ty)) {
            if (checked_body.len == 0 or checked_body[checked_body.len - 1] != .expr_stmt) {
                return self.fail(span, "non-Void yield function must end with a result expression", error.TypeMismatch);
            }
            try stmts.appendSlice(self.allocator, checked_body[0 .. checked_body.len - 1]);
            result = try self.coerceValueToType(checked_body[checked_body.len - 1].expr_stmt, ret_ty, span);
        } else {
            try stmts.appendSlice(self.allocator, checked_body);
        }

        return self.boxExpr(.{ .ty = ret_ty, .kind = .{ .block_expr = .{
            .stmts = try stmts.toOwnedSlice(self.allocator),
            .result = result,
        } } });
    }

    fn buildIndirectCall(
        self: *TypeChecker,
        callee_expr: *const HExpr,
        fn_info: *const FnTypeInfo,
        args_ast: []const *const ast.Expr,
        span: token.Span,
    ) SemaError!*const HExpr {
        if (!fn_info.is_nogc) {
            try self.markGcOp(span, "@[nogc] function cannot call non-@[nogc] Fn callback");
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
        if (!cc.safe_nav and cc.receiver.* == .ident and self.findVar(cc.receiver.ident.name) == null and !self.findVarInOuterFrames(cc.receiver.ident.name)) {
            if (self.findImportByAlias(cc.receiver.ident.name)) |target_mod| {
                if (cc.type_arg != null) {
                    return self.fail(cc.span, "unexpected '[Type]' on module function call", error.TypeMismatch);
                }
                if (self.findFnInMod(target_mod, cc.name)) |sig| {
                    return self.invokeFnSig(sig, cc.args, cc.block, cc.span);
                }
                if (self.findExternInMod(target_mod, cc.name)) |ext| {
                    if (cc.block != null) return self.fail(cc.span, "extern \"C\" call does not accept a 'do' block", error.TypeMismatch);
                    return self.invokeExternFn(ext, cc.args, cc.span);
                }
                return self.fail(cc.span, "undefined function in imported module", error.UndefinedSymbol);
            }
        }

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
        // 0. Built-in inlined `do |...| ... end` iterators
        if (cc.block) |blk| {
            if (std.mem.eql(u8, cc.name, "times") and recv.ty.isInt() and cc.args.len == 0) {
                return self.lowerTimesBlock(recv, blk, cc.span);
            }
            if ((std.mem.eql(u8, cc.name, "each") or std.mem.eql(u8, cc.name, "each_with_index")) and cc.args.len == 0) {
                const with_idx = std.mem.eql(u8, cc.name, "each_with_index");
                if (recv.ty == .array_ty or recv.ty == .slice_ty or recv.ty == .static_array or (recv.ty == .ptr and recv.ty.ptr.* == .static_array)) {
                    return self.lowerEachBlock(recv, blk, with_idx, cc.span);
                }
            }
        }

        // 1a. Arena.alloc[T]() and Arena.alloc_slice[T](n)
        if (recv.ty == .arena_ty) {
            if (cc.block != null) return self.fail(cc.span, "Arena methods do not accept a 'do' block", error.TypeMismatch);
            if (std.mem.eql(u8, cc.name, "alloc")) {
                const ta = cc.type_arg orelse return self.fail(cc.span, "arena.alloc[T]() requires '[Type]'", error.TypeMismatch);
                if (cc.args.len != 0) return self.fail(cc.span, "arena.alloc[T]() expects 0 arguments", error.InvalidArgCount);
                const elem_ty = try self.resolveType(ta);
                const ptr_ty: Type = .{ .ptr = try self.boxType(elem_ty) };
                return self.boxExpr(.{ .ty = ptr_ty, .kind = .{ .arena_alloc = .{ .arena_expr = recv, .elem_ty = elem_ty } } });
            }
            if (std.mem.eql(u8, cc.name, "alloc_slice")) {
                const ta = cc.type_arg orelse return self.fail(cc.span, "arena.alloc_slice[T](n) requires '[Type]'", error.TypeMismatch);
                if (cc.args.len != 1) return self.fail(cc.span, "arena.alloc_slice[T](n) expects 1 length argument", error.InvalidArgCount);
                const elem_ty = try self.resolveType(ta);
                const count = try self.checkIndexToUsize(cc.args[0], cc.span);
                const slice_ty: Type = .{ .slice_ty = try self.boxType(elem_ty) };
                return self.boxExpr(.{ .ty = slice_ty, .kind = .{ .arena_alloc_slice = .{
                    .arena_expr = recv,
                    .elem_ty = elem_ty,
                    .count = count,
                } } });
            }
            return self.fail(cc.span, "Arena supports '.alloc[T]()' and '.alloc_slice[T](n)'", error.UndefinedSymbol);
        }

        // 1a2. Ptr[T] C interop helpers: `.as_ptr[U]()` and `.offset(n)`
        if (recv.ty == .ptr and cc.block == null) {
            if (std.mem.eql(u8, cc.name, "as_ptr")) {
                const ta = cc.type_arg orelse return self.fail(cc.span, "ptr.as_ptr[T]() requires '[Type]'", error.TypeMismatch);
                if (cc.args.len != 0) return self.fail(cc.span, "ptr.as_ptr[T]() expects 0 arguments", error.InvalidArgCount);
                const to_inner = try self.resolveType(ta);
                const to_ptr: Type = .{ .ptr = try self.boxType(to_inner) };
                return self.boxExpr(.{ .ty = to_ptr, .kind = .{ .ptr_cast = recv } });
            }
            if (std.mem.eql(u8, cc.name, "as_fn")) {
                const ta = cc.type_arg orelse return self.fail(cc.span, "ptr.as_fn[@[nogc] Fn(...)]() requires '[Type]'", error.TypeMismatch);
                if (cc.args.len != 0) return self.fail(cc.span, "ptr.as_fn[T]() expects 0 arguments", error.InvalidArgCount);
                const to_fn = try self.resolveType(ta);
                if (to_fn != .fn_ty or !to_fn.fn_ty.is_nogc) {
                    return self.fail(cc.span, "ptr.as_fn requires '@[nogc] Fn(...) -> R'", error.TypeMismatch);
                }
                return self.boxExpr(.{ .ty = to_fn, .kind = .{ .ptr_cast = recv } });
            }
            if (std.mem.eql(u8, cc.name, "offset") and cc.type_arg == null) {
                if (recv.ty.ptr.* == .void_ty) {
                    return self.fail(cc.span, "cannot compute '.offset' on Ptr[Void] (cast with '.as_ptr[T]()' first)", error.TypeMismatch);
                }
                if (cc.args.len != 1) return self.fail(cc.span, "ptr.offset(n) expects 1 integer argument", error.InvalidArgCount);
                const off = try self.checkExprExpected(cc.args[0], .i64_ty);
                return self.boxExpr(.{ .ty = recv.ty, .kind = .{ .ptr_offset = .{
                    .ptr_expr = recv,
                    .offset = off,
                    .elem_ty = recv.ty.ptr.*,
                } } });
            }
        }

        if (recv.ty == .fn_ty and recv.ty.fn_ty.is_nogc and cc.block == null and std.mem.eql(u8, cc.name, "as_ptr")) {
            const ta = cc.type_arg orelse return self.fail(cc.span, "fn.as_ptr[T]() requires '[Type]'", error.TypeMismatch);
            if (cc.args.len != 0) return self.fail(cc.span, "fn.as_ptr[T]() expects 0 arguments", error.InvalidArgCount);
            const to_inner = try self.resolveType(ta);
            const to_ptr: Type = .{ .ptr = try self.boxType(to_inner) };
            return self.boxExpr(.{ .ty = to_ptr, .kind = .{ .ptr_cast = recv } });
        }

        if (recv.ty.isInt() and cc.block == null and std.mem.eql(u8, cc.name, "as_ptr")) {
            const ta = cc.type_arg orelse return self.fail(cc.span, "int.as_ptr[T]() requires '[Type]'", error.TypeMismatch);
            if (cc.args.len != 0) return self.fail(cc.span, "int.as_ptr[T]() expects 0 arguments", error.InvalidArgCount);
            const to_inner = try self.resolveType(ta);
            const to_ptr: Type = .{ .ptr = try self.boxType(to_inner) };
            return self.boxExpr(.{ .ty = to_ptr, .kind = .{ .int_to_ptr = recv } });
        }

        if (cc.type_arg != null) {
            return self.fail(cc.span, "unexpected '[Type]' on non-generic call", error.TypeMismatch);
        }

        // 1b. String builtin members
        if (recv.ty == .string_ty and cc.block == null) {
            if (cc.args.len == 0) {
                if (std.mem.eql(u8, cc.name, "len")) return self.boxExpr(.{ .ty = .usize_ty, .kind = .{ .str_len = recv } });
                if (std.mem.eql(u8, cc.name, "cstr")) {
                    const p_u8 = Type{ .ptr = try self.boxType(.u8_ty) };
                    return self.boxExpr(.{ .ty = p_u8, .kind = .{ .str_cstr = recv } });
                }
            }
            if (std.mem.eql(u8, cc.name, "slice")) {
                if (cc.args.len != 2) return self.fail(cc.span, "String.slice(start, stop) expects 2 arguments", error.InvalidArgCount);
                const start = try self.checkIndexToUsize(cc.args[0], cc.span);
                const stop = try self.checkIndexToUsize(cc.args[1], cc.span);
                const u8_slice: Type = .{ .slice_ty = try self.boxType(.u8_ty) };
                return self.boxExpr(.{ .ty = u8_slice, .kind = .{ .slice_range = .{
                    .recv = recv,
                    .start = start,
                    .stop = stop,
                    .elem_ty = .u8_ty,
                } } });
            }
        }

        // 1c. Slice[T] builtin members
        if (recv.ty == .slice_ty and cc.block == null) {
            const elem_ty = recv.ty.slice_ty.*;
            if (cc.args.len == 0) {
                if (std.mem.eql(u8, cc.name, "len")) return self.boxExpr(.{ .ty = .usize_ty, .kind = .{ .slice_len = recv } });
                if (std.mem.eql(u8, cc.name, "ptr")) {
                    const p_ty: Type = .{ .ptr = recv.ty.slice_ty };
                    return self.boxExpr(.{ .ty = p_ty, .kind = .{ .slice_ptr = recv } });
                }
                if (std.mem.eql(u8, cc.name, "to_string") and elem_ty == .u8_ty) {
                    try self.markGcOp(cc.span, "Slice[U8].to_string allocates a GC String and is forbidden in @[nogc]");
                    return self.boxExpr(.{ .ty = .string_ty, .kind = .{ .slice_to_string = recv } });
                }
            }
            if (std.mem.eql(u8, cc.name, "slice")) {
                if (cc.args.len != 2) return self.fail(cc.span, "Slice.slice(start, stop) expects 2 arguments", error.InvalidArgCount);
                const start = try self.checkIndexToUsize(cc.args[0], cc.span);
                const stop = try self.checkIndexToUsize(cc.args[1], cc.span);
                return self.boxExpr(.{ .ty = recv.ty, .kind = .{ .slice_range = .{
                    .recv = recv,
                    .start = start,
                    .stop = stop,
                    .elem_ty = elem_ty,
                } } });
            }
        }

        // 1d. Array[T] builtin members
        if (recv.ty == .array_ty and cc.block == null) {
            const elem_ty = recv.ty.array_ty.*;
            if (cc.args.len == 0) {
                if (std.mem.eql(u8, cc.name, "len")) return self.boxExpr(.{ .ty = .usize_ty, .kind = .{ .array_len = recv } });
                if (std.mem.eql(u8, cc.name, "cap")) return self.boxExpr(.{ .ty = .usize_ty, .kind = .{ .array_cap = recv } });
                if (std.mem.eql(u8, cc.name, "as_slice")) {
                    const sl_ty: Type = .{ .slice_ty = recv.ty.array_ty };
                    return self.boxExpr(.{ .ty = sl_ty, .kind = .{ .array_as_slice = recv } });
                }
                if (std.mem.eql(u8, cc.name, "pop")) {
                    if (orig_receiver_ast) |orig| {
                        if (orig.* == .ident) {
                            if (self.findVar(orig.ident.name)) |v| {
                                if (v.is_const and !v.is_param) {
                                    return self.fail(cc.span, "cannot call 'pop' on 'const' Array binding", error.ImmutableMutation);
                                }
                            }
                        }
                    }
                    const opt_ty: Type = if (elem_ty == .optional) elem_ty else .{ .optional = recv.ty.array_ty };
                    return self.boxExpr(.{ .ty = opt_ty, .kind = .{ .array_pop = recv } });
                }
            }
            if (std.mem.eql(u8, cc.name, "push")) {
                try self.markGcOp(cc.span, "Array.push may allocate on the GC heap and is forbidden in @[nogc]");
                if (orig_receiver_ast) |orig| {
                    if (orig.* == .ident) {
                        if (self.findVar(orig.ident.name)) |v| {
                            if (v.is_const and !v.is_param) {
                                return self.fail(cc.span, "cannot call 'push' on 'const' Array binding", error.ImmutableMutation);
                            }
                        }
                    }
                }
                if (cc.args.len != 1) return self.fail(cc.span, "Array.push(val) expects 1 argument", error.InvalidArgCount);
                const val = try self.checkExprExpected(cc.args[0], elem_ty);
                return self.boxExpr(.{ .ty = .void_ty, .kind = .{ .array_push = .{ .arr = recv, .value = val } } });
            }
        }

        // 1e. StaticArray[T, N] builtin members
        const sa_target: ?struct { sa: StaticArrayInfo, is_ptr: bool } = if (recv.ty == .static_array)
            .{ .sa = recv.ty.static_array, .is_ptr = false }
        else if (recv.ty == .ptr and recv.ty.ptr.* == .static_array)
            .{ .sa = recv.ty.ptr.static_array, .is_ptr = true }
        else
            null;
        if (sa_target) |sat| {
            if (cc.args.len == 0 and cc.block == null) {
                if (std.mem.eql(u8, cc.name, "len")) {
                    return self.boxExpr(.{ .ty = .usize_ty, .kind = .{ .static_array_len = .{ .recv = recv, .len = sat.sa.len } } });
                }
                if (std.mem.eql(u8, cc.name, "as_slice")) {
                    if (!sat.is_ptr and !isAddressable(recv)) {
                        return self.fail(cc.span, "cannot take '.as_slice' of a temporary StaticArray rvalue", error.ImmutableMutation);
                    }
                    const sl_ty: Type = .{ .slice_ty = sat.sa.elem };
                    return self.boxExpr(.{ .ty = sl_ty, .kind = .{ .static_array_as_slice = .{
                        .target = recv,
                        .is_ptr = sat.is_ptr,
                        .len = sat.sa.len,
                    } } });
                }
            }
        }

        // 1f. Numeric casts
        if (recv.ty.isNumeric() and cc.args.len == 0 and cc.block == null) {
            const conv_map = std.StaticStringMap(Type).initComptime(.{
                .{ "to_i8", .i8_ty },
                .{ "to_i16", .i16_ty },
                .{ "to_i32", .i32_ty },
                .{ "to_i64", .i64_ty },
                .{ "to_u8", .u8_ty },
                .{ "to_u16", .u16_ty },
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

        // 2. Aggregate fields & methods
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
            if (self.findField(at.aid, cc.name)) |fld| {
                const fld_expr = try self.boxExpr(.{ .ty = fld.ty, .kind = .{ .field_read = .{
                    .receiver = at.recv_expr,
                    .is_ptr = at.is_ptr,
                    .agg_id = at.aid,
                    .field_idx = fld.index,
                } } });
                if (!cc.has_parens and cc.args.len == 0 and cc.block == null) {
                    return fld_expr;
                }
                if (cc.has_parens and fld.ty == .fn_ty and cc.block == null) {
                    return self.buildIndirectCall(fld_expr, fld.ty.fn_ty, cc.args, cc.span);
                }
            }

            for (self.aggregates.items[at.aid].methods.items) |m| {
                if (std.mem.eql(u8, m.name, cc.name) and !std.mem.eql(u8, m.name, "initialize")) {
                    if (!m.is_nogc) {
                        try self.markGcOp(cc.span, "@[nogc] function cannot call non-@[nogc] method");
                    }
                    if (cc.args.len != m.params.len) {
                        return self.fail(cc.span, "wrong number of arguments to method", error.InvalidArgCount);
                    }
                    if (m.is_mut and !at.is_class and !at.is_ptr) {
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

                    const self_arg = if (!at.is_class and !m.is_mut and at.is_ptr)
                        try self.boxExpr(.{ .ty = .{ .struct_ty = at.aid }, .kind = .{ .deref = at.recv_expr } })
                    else
                        at.recv_expr;

                    if (m.uses_yield) {
                        const blk = cc.block orelse return self.fail(cc.span, "method contains 'yield' and requires a 'do' block", error.TypeMismatch);
                        var m_args = try self.allocator.alloc(*const HExpr, m.params.len);
                        for (cc.args, m.params, 0..) |a, pty, i| m_args[i] = try self.checkExprExpected(a, pty);
                        return self.inlineYieldFn(m.owner_mod, at.aid, m.is_mut or at.is_class, self_arg, m.ast_decl, m.params, m.ret_ty, m_args, blk, cc.span);
                    }
                    if (cc.block != null) return self.fail(cc.span, "unexpected 'do' block on method without 'yield'", error.TypeMismatch);

                    var call_args = try self.allocator.alloc(*const HExpr, m.params.len + 1);
                    call_args[0] = self_arg;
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

        // 3. UFCS free-function fallback
        if (try self.findVisibleFn(cc.name, cc.span)) |sig| {
            if (recv.ty == .optional and sig.params.len > 0 and sig.params[0] != .optional) {
                return self.fail(cc.span, "cannot chain '.' on nullable 'T?' value; unwrap first or use '&.'", error.TypeMismatch);
            }
            if (!sig.is_nogc) {
                try self.markGcOp(cc.span, "@[nogc] function cannot call non-@[nogc] function");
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
            if (sig.uses_yield) {
                const blk = cc.block orelse return self.fail(cc.span, "function contains 'yield' and requires a 'do' block", error.TypeMismatch);
                return self.inlineYieldFn(sig.owner_mod, null, false, null, sig.ast_decl, sig.params, sig.ret_ty, args, blk, cc.span);
            }
            if (cc.block != null) return self.fail(cc.span, "unexpected 'do' block on function without 'yield'", error.TypeMismatch);
            return self.boxExpr(.{ .ty = sig.ret_ty, .kind = .{ .call_fn = .{
                .name = sig.mangled,
                .is_extern = false,
                .is_mut_method = false,
                .args = args,
            } } });
        }

        if (recv.ty == .optional) {
            return self.fail(cc.span, "cannot access member with '.' on nullable 'T?' value; unwrap first or use '&.'", error.TypeMismatch);
        }
        return self.fail(cc.span, "undefined field, method, or chained function", error.UndefinedSymbol);
    }

    fn lowerTimesBlock(self: *TypeChecker, count_expr: *const HExpr, blk: ast.DoBlock, span: token.Span) SemaError!*const HExpr {
        if (blk.params.len > 1) {
            return self.fail(span, "'times' do block accepts at most 1 parameter (|i|)", error.InvalidArgCount);
        }
        const int_ty = count_expr.ty;
        const limit_slot = try self.addTempLocal(int_ty);
        const idx_slot = try self.addTempLocal(int_ty);

        const limit_ref = try self.boxExpr(.{ .ty = int_ty, .kind = .{ .local_ref = limit_slot } });
        const idx_ref = try self.boxExpr(.{ .ty = int_ty, .kind = .{ .local_ref = idx_slot } });
        const zero = try self.boxExpr(.{ .ty = int_ty, .kind = .{ .int_lit = 0 } });
        const one = try self.boxExpr(.{ .ty = int_ty, .kind = .{ .int_lit = 1 } });
        const cond = try self.boxExpr(.{ .ty = .bool_ty, .kind = .{ .binary = .{ .op = .lt, .lhs = idx_ref, .rhs = limit_ref } } });

        const saved = self.scoped_vars.items.len;
        defer self.scoped_vars.shrinkRetainingCapacity(saved);

        self.loop_depth += 1;
        defer self.loop_depth -= 1;

        var loop_stmts: std.ArrayList(HStmt) = .empty;
        if (blk.params.len == 1) {
            const pslot = try self.addLocal(blk.params[0], int_ty, false, true);
            try loop_stmts.append(self.allocator, .{ .assign = .{ .slot = pslot, .value = idx_ref } });
        }
        const user_stmts = try self.checkBlock(blk.body);
        try loop_stmts.appendSlice(self.allocator, user_stmts);

        const inc = try self.boxExpr(.{ .ty = int_ty, .kind = .{ .binary = .{ .op = .add, .lhs = idx_ref, .rhs = one } } });
        var step_stmts = try self.allocator.alloc(HStmt, 1);
        step_stmts[0] = .{ .assign = .{ .slot = idx_slot, .value = inc } };

        var stmts = try self.allocator.alloc(HStmt, 3);
        stmts[0] = .{ .assign = .{ .slot = limit_slot, .value = count_expr } };
        stmts[1] = .{ .assign = .{ .slot = idx_slot, .value = zero } };
        stmts[2] = .{ .while_stmt = .{ .cond = cond, .body = try loop_stmts.toOwnedSlice(self.allocator), .step = step_stmts } };
        return self.boxExpr(.{ .ty = .void_ty, .kind = .{ .block_expr = .{ .stmts = stmts, .result = null } } });
    }

    fn lowerEachBlock(self: *TypeChecker, recv: *const HExpr, blk: ast.DoBlock, with_idx: bool, span: token.Span) SemaError!*const HExpr {
        const expected_params: usize = if (with_idx) 2 else 1;
        if (blk.params.len != expected_params) {
            return self.fail(span, if (with_idx) "'each_with_index' requires 2 block parameters (|elem, i|)" else "'each' requires 1 block parameter (|elem|)", error.InvalidArgCount);
        }

        var setup_stmts: std.ArrayList(HStmt) = .empty;
        var target_expr: *const HExpr = undefined;
        var is_ptr = false;
        var elem_ty: Type = undefined;
        var len_expr: *const HExpr = undefined;

        switch (recv.ty) {
            .array_ty => |et| {
                const rslot = try self.addTempLocal(recv.ty);
                try setup_stmts.append(self.allocator, .{ .assign = .{ .slot = rslot, .value = recv } });
                target_expr = try self.boxExpr(.{ .ty = recv.ty, .kind = .{ .local_ref = rslot } });
                elem_ty = et.*;
                len_expr = try self.boxExpr(.{ .ty = .usize_ty, .kind = .{ .array_len = target_expr } });
            },
            .slice_ty => |et| {
                const rslot = try self.addTempLocal(recv.ty);
                try setup_stmts.append(self.allocator, .{ .assign = .{ .slot = rslot, .value = recv } });
                target_expr = try self.boxExpr(.{ .ty = recv.ty, .kind = .{ .local_ref = rslot } });
                elem_ty = et.*;
                len_expr = try self.boxExpr(.{ .ty = .usize_ty, .kind = .{ .slice_len = target_expr } });
            },
            .static_array => |sa| {
                if (recv.kind == .local_ref) {
                    target_expr = recv;
                } else {
                    const rslot = try self.addTempLocal(recv.ty);
                    try setup_stmts.append(self.allocator, .{ .assign = .{ .slot = rslot, .value = recv } });
                    target_expr = try self.boxExpr(.{ .ty = recv.ty, .kind = .{ .local_ref = rslot } });
                }
                elem_ty = sa.elem.*;
                len_expr = try self.boxExpr(.{ .ty = .usize_ty, .kind = .{ .int_lit = @intCast(sa.len) } });
            },
            .ptr => |inner| {
                const sa = inner.static_array;
                const rslot = try self.addTempLocal(recv.ty);
                try setup_stmts.append(self.allocator, .{ .assign = .{ .slot = rslot, .value = recv } });
                target_expr = try self.boxExpr(.{ .ty = recv.ty, .kind = .{ .local_ref = rslot } });
                is_ptr = true;
                elem_ty = sa.elem.*;
                len_expr = try self.boxExpr(.{ .ty = .usize_ty, .kind = .{ .int_lit = @intCast(sa.len) } });
            },
            else => unreachable,
        }

        const idx_slot = try self.addTempLocal(.usize_ty);
        const len_slot = try self.addTempLocal(.usize_ty);
        const idx_ref = try self.boxExpr(.{ .ty = .usize_ty, .kind = .{ .local_ref = idx_slot } });
        const len_ref = try self.boxExpr(.{ .ty = .usize_ty, .kind = .{ .local_ref = len_slot } });
        const zero = try self.boxExpr(.{ .ty = .usize_ty, .kind = .{ .int_lit = 0 } });
        const one = try self.boxExpr(.{ .ty = .usize_ty, .kind = .{ .int_lit = 1 } });

        try setup_stmts.append(self.allocator, .{ .assign = .{ .slot = len_slot, .value = len_expr } });
        try setup_stmts.append(self.allocator, .{ .assign = .{ .slot = idx_slot, .value = zero } });

        const cond = try self.boxExpr(.{ .ty = .bool_ty, .kind = .{ .binary = .{ .op = .lt, .lhs = idx_ref, .rhs = len_ref } } });
        const elt_expr = try self.boxExpr(.{ .ty = elem_ty, .kind = .{ .index_read = .{
            .target = target_expr,
            .is_ptr = is_ptr,
            .index = idx_ref,
        } } });

        const saved = self.scoped_vars.items.len;
        defer self.scoped_vars.shrinkRetainingCapacity(saved);

        self.loop_depth += 1;
        defer self.loop_depth -= 1;

        var loop_stmts: std.ArrayList(HStmt) = .empty;
        const elem_slot = try self.addLocal(blk.params[0], elem_ty, false, true);
        try loop_stmts.append(self.allocator, .{ .assign = .{ .slot = elem_slot, .value = elt_expr } });
        if (with_idx) {
            const p_idx_slot = try self.addLocal(blk.params[1], .usize_ty, false, true);
            try loop_stmts.append(self.allocator, .{ .assign = .{ .slot = p_idx_slot, .value = idx_ref } });
        }
        const user_stmts = try self.checkBlock(blk.body);
        try loop_stmts.appendSlice(self.allocator, user_stmts);

        const inc = try self.boxExpr(.{ .ty = .usize_ty, .kind = .{ .binary = .{ .op = .add, .lhs = idx_ref, .rhs = one } } });
        var step_stmts = try self.allocator.alloc(HStmt, 1);
        step_stmts[0] = .{ .assign = .{ .slot = idx_slot, .value = inc } };

        try setup_stmts.append(self.allocator, .{ .while_stmt = .{
            .cond = cond,
            .body = try loop_stmts.toOwnedSlice(self.allocator),
            .step = step_stmts,
        } });
        return self.boxExpr(.{ .ty = .void_ty, .kind = .{ .block_expr = .{
            .stmts = try setup_stmts.toOwnedSlice(self.allocator),
            .result = null,
        } } });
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
                if (try self.findVisibleAggregate(n.name, n.span)) |aid| {
                    return if (self.aggregates.items[aid].kind == .class_kind)
                        .{ .class_ty = aid }
                    else
                        .{ .struct_ty = aid };
                }
                if (try self.findVisibleEnum(n.name, n.span)) |eid| {
                    return .{ .enum_ty = eid };
                }
                return self.fail(n.span, "unknown type name", error.UndefinedSymbol);
            },
            .generic => |g| {
                const inner = try self.resolveType(g.arg);
                if (std.mem.eql(u8, g.name, "Ptr")) {
                    return .{ .ptr = try self.boxType(inner) };
                }
                if (std.mem.eql(u8, g.name, "Array")) {
                    return .{ .array_ty = try self.boxType(inner) };
                }
                if (std.mem.eql(u8, g.name, "Slice")) {
                    return .{ .slice_ty = try self.boxType(inner) };
                }
                return self.fail(g.span, "unsupported generic type", error.UnsupportedFeature);
            },
            .static_array => |sa| {
                const n_i64 = parseInt(sa.len_raw) catch {
                    return self.fail(sa.span, "invalid StaticArray length", error.TypeMismatch);
                };
                if (n_i64 < 0) {
                    return self.fail(sa.span, "StaticArray length must be non-negative", error.TypeMismatch);
                }
                const elem = try self.resolveType(sa.elem);
                return .{ .static_array = .{ .elem = try self.boxType(elem), .len = @intCast(n_i64) } };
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
            .{ "Void", {} },        .{ "Bool", {} },  .{ "I8", {} },          .{ "I16", {} },
            .{ "I32", {} },         .{ "I64", {} },   .{ "U8", {} },          .{ "U16", {} },
            .{ "U32", {} },         .{ "U64", {} },   .{ "Usize", {} },       .{ "F32", {} },
            .{ "F64", {} },         .{ "String", {} }, .{ "Arena", {} },      .{ "Ptr", {} },
            .{ "Heap", {} },        .{ "Fn", {} },    .{ "Array", {} },       .{ "Slice", {} },
            .{ "StaticArray", {} },
        });
        return names.has(name);
    }

    fn typeNameExistsInMod(self: *const TypeChecker, mod_id: u32, name: []const u8) bool {
        return self.findAggregateInMod(mod_id, name) != null or self.findEnumInMod(mod_id, name) != null;
    }

    fn findImportByAlias(self: *const TypeChecker, alias: []const u8) ?u32 {
        const mod = self.modules[self.current_mod];
        for (mod.imports) |imp| {
            if (std.mem.eql(u8, imp.alias, alias)) return imp.target_mod;
        }
        return null;
    }

    fn findAggregateInMod(self: *const TypeChecker, mod_id: u32, name: []const u8) ?AggregateId {
        for (self.aggregates.items) |ag| {
            if (ag.owner_mod == mod_id and std.mem.eql(u8, ag.short_name, name)) return ag.id;
        }
        return null;
    }

    fn findEnumInMod(self: *const TypeChecker, mod_id: u32, name: []const u8) ?EnumId {
        for (self.enums.items) |en| {
            if (en.owner_mod == mod_id and std.mem.eql(u8, en.short_name, name)) return en.id;
        }
        return null;
    }

    fn findVisibleAggregate(self: *TypeChecker, name: []const u8, span: token.Span) SemaError!?AggregateId {
        if (self.findAggregateInMod(self.current_mod, name)) |aid| return aid;
        const mod = self.modules[self.current_mod];
        var found: ?AggregateId = null;
        for (mod.imports) |imp| {
            if (self.findAggregateInMod(imp.target_mod, name)) |aid| {
                if (found != null and found.? != aid) {
                    return self.fail(span, "ambiguous type name matches multiple imported modules", error.AmbiguousSymbol);
                }
                found = aid;
            }
        }
        return found;
    }

    fn findVisibleEnum(self: *TypeChecker, name: []const u8, span: token.Span) SemaError!?EnumId {
        if (self.findEnumInMod(self.current_mod, name)) |eid| return eid;
        const mod = self.modules[self.current_mod];
        var found: ?EnumId = null;
        for (mod.imports) |imp| {
            if (self.findEnumInMod(imp.target_mod, name)) |eid| {
                if (found != null and found.? != eid) {
                    return self.fail(span, "ambiguous enum name matches multiple imported modules", error.AmbiguousSymbol);
                }
                found = eid;
            }
        }
        return found;
    }

    fn findEnumVariant(en: EnumEntry, name: []const u8) ?EnumVariantInfo {
        for (en.variants) |v| {
            if (std.mem.eql(u8, v.name, name)) return v;
        }
        return null;
    }

    fn findFnInMod(self: *const TypeChecker, mod_id: u32, name: []const u8) ?FnSig {
        for (self.fn_sigs.items) |sig| {
            if (sig.owner_mod == mod_id and std.mem.eql(u8, sig.short_name, name)) return sig;
        }
        return null;
    }

    fn findVisibleFn(self: *TypeChecker, name: []const u8, span: token.Span) SemaError!?FnSig {
        if (self.findFnInMod(self.current_mod, name)) |sig| return sig;
        const mod = self.modules[self.current_mod];
        var found: ?FnSig = null;
        for (mod.imports) |imp| {
            if (self.findFnInMod(imp.target_mod, name)) |sig| {
                if (found != null and !std.mem.eql(u8, found.?.mangled, sig.mangled)) {
                    return self.fail(span, "ambiguous function matches multiple imported modules; qualify with 'module.name(...)'", error.AmbiguousSymbol);
                }
                found = sig;
            }
        }
        return found;
    }

    fn findExternInMod(self: *const TypeChecker, mod_id: u32, name: []const u8) ?ExternFnInfo {
        for (self.extern_entries.items) |ee| {
            if (ee.owner_mod == mod_id and std.mem.eql(u8, ee.info.name, name)) return ee.info;
        }
        return null;
    }

    fn findVisibleExtern(self: *const TypeChecker, name: []const u8) ?ExternFnInfo {
        if (self.findExternInMod(self.current_mod, name)) |e| return e;
        const mod = self.modules[self.current_mod];
        for (mod.imports) |imp| {
            if (self.findExternInMod(imp.target_mod, name)) |e| return e;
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
            .name = "tmp",
            .ty = ty,
            .is_param = false,
            .is_const = false,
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

    fn boxStmt(self: *TypeChecker, st: HStmt) SemaError!*const HStmt {
        const p = try self.allocator.create(HStmt);
        p.* = st;
        return p;
    }

    fn stmtsContainYield(stmts: []const ast.Stmt) bool {
        for (stmts) |s| {
            switch (s) {
                .yield_stmt => return true,
                .if_stmt => |ifs| {
                    if (stmtsContainYield(ifs.then_body)) return true;
                    for (ifs.elsifs) |e| if (stmtsContainYield(e.body)) return true;
                    if (ifs.else_body) |eb| if (stmtsContainYield(eb)) return true;
                },
                .unless_stmt => |u| {
                    if (stmtsContainYield(u.then_body)) return true;
                    if (u.else_body) |eb| if (stmtsContainYield(eb)) return true;
                },
                .while_stmt => |w| if (stmtsContainYield(w.body)) return true,
                .with_arena => |wa| if (stmtsContainYield(wa.body)) return true,
                else => {},
            }
        }
        return false;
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
        const u = try std.fmt.parseInt(u64, clean[0..n], 0);
        return @bitCast(u);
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
