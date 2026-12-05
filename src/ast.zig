const token = @import("token.zig");
pub const Span = token.Span;

pub const TypeExpr = union(enum) {
    named: struct {
        name: []const u8,
        span: Span,
    },
    generic: struct {
        name: []const u8,
        arg: *const TypeExpr,
        span: Span,
    },
    static_array: struct {
        elem: *const TypeExpr,
        len_raw: []const u8,
        span: Span,
    },
    optional: struct {
        inner: *const TypeExpr,
        span: Span,
    },
    fn_type: struct {
        params: []const *const TypeExpr,
        ret: *const TypeExpr,
        is_nogc: bool = false,
        span: Span,
    },
};

pub const Param = struct {
    name: []const u8,
    is_ivar: bool = false, // `@name: Type` shorthand in class `initialize`
    type_ann: ?*const TypeExpr,
    span: Span,
};

pub const FieldDecl = struct {
    name: []const u8,
    type_ann: *const TypeExpr,
    span: Span,
};

pub const FnDecl = struct {
    name: []const u8,
    params: []const Param,
    ret_type: ?*const TypeExpr,
    body: []const Stmt,
    is_nogc: bool = false,
    is_mut: bool = false,
    span: Span,
};

pub const AggregateKind = enum {
    struct_kind,
    class_kind,
};

pub const AggregateDecl = struct {
    kind: AggregateKind,
    name: []const u8,
    repr_c: bool = false,
    fields: []const FieldDecl,
    methods: []const FnDecl,
    span: Span,
};

pub const EnumVariantDecl = struct {
    name: []const u8,
    payload: []const *const TypeExpr,
    span: Span,
};

pub const EnumDecl = struct {
    name: []const u8,
    variants: []const EnumVariantDecl,
    span: Span,
};

pub const ExternFnDecl = struct {
    abi: []const u8,
    name: []const u8,
    link_name: ?[]const u8 = null,
    params: []const Param,
    ret_type: ?*const TypeExpr,
    is_variadic: bool = false,
    span: Span,
};

pub const ImportDecl = struct {
    path: []const u8,
    alias: []const u8,
    is_path_str: bool,
    span: Span,
};

pub const Decl = union(enum) {
    fn_decl: FnDecl,
    aggregate_decl: AggregateDecl,
    enum_decl: EnumDecl,
    extern_fn: ExternFnDecl,
};

pub const ParsedFile = struct {
    imports: []const ImportDecl,
    decls: []const Decl,
};

pub const Module = struct {
    id: u32,
    name: []const u8,
    file_path: []const u8 = "",
    is_entry: bool,
    imports: []const ResolvedImport,
    decls: []const Decl,
};

pub const ResolvedImport = struct {
    alias: []const u8,
    target_mod: u32,
    span: Span,
};

pub const Program = struct {
    modules: []const Module,
};

pub const DoBlock = struct {
    params: []const []const u8,
    body: []const Stmt,
    span: Span,
};

pub const ElseIfBranch = struct {
    cond: *const Expr,
    body: []const Stmt,
    span: Span,
};

pub const Stmt = union(enum) {
    var_assign: struct {
        name: []const u8,
        is_const: bool,
        type_ann: ?*const TypeExpr,
        value: *const Expr,
        span: Span,
    },
    ivar_assign: struct {
        field: []const u8,
        value: *const Expr,
        span: Span,
    },
    member_assign: struct {
        target: *const Expr,
        field: []const u8,
        value: *const Expr,
        span: Span,
    },
    deref_assign: struct {
        ptr_expr: *const Expr,
        value: *const Expr,
        span: Span,
    },
    index_assign: struct {
        target: *const Expr,
        index: *const Expr,
        value: *const Expr,
        span: Span,
    },
    if_stmt: struct {
        cond: *const Expr,
        then_body: []const Stmt,
        elsifs: []const ElseIfBranch,
        else_body: ?[]const Stmt,
        span: Span,
    },
    unless_stmt: struct {
        cond: *const Expr,
        then_body: []const Stmt,
        else_body: ?[]const Stmt,
        span: Span,
    },
    while_stmt: struct {
        cond: *const Expr,
        body: []const Stmt,
        span: Span,
    },
    with_arena: struct {
        size_expr: *const Expr,
        binding: []const u8,
        body: []const Stmt,
        span: Span,
    },
    defer_stmt: struct {
        expr: *const Expr,
        span: Span,
    },
    yield_stmt: struct {
        args: []const *const Expr,
        span: Span,
    },
    break_stmt: struct {
        span: Span,
    },
    next_stmt: struct {
        span: Span,
    },
    return_stmt: struct {
        value: ?*const Expr,
        span: Span,
    },
    expr_stmt: struct {
        expr: *const Expr,
        span: Span,
    },
};

pub const UnaryOp = enum {
    neg,
    not,
    bit_not,
};

pub const BinaryOp = enum {
    add,
    sub,
    mul,
    div,
    mod,
    shl,
    shr,
    bit_and,
    bit_xor,
    bit_or,
    eq,
    neq,
    lt,
    lte,
    gt,
    gte,
    @"and",
    @"or",
    coalesce,
};

pub const MatchPattern = union(enum) {
    enum_pat: struct {
        enum_name: ?[]const u8, // null for `.variant` shorthand
        variant: []const u8,
        bindings: []const []const u8,
        span: Span,
    },
    expr_pat: *const Expr,
};

pub const MatchArm = struct {
    patterns: []const MatchPattern,
    body: []const Stmt,
    span: Span,
};

pub const StringPart = union(enum) {
    literal: []const u8,
    expr: *const Expr,
};

pub const Expr = union(enum) {
    int_lit: struct {
        raw: []const u8,
        span: Span,
    },
    char_lit: struct {
        byte: u8,
        span: Span,
    },
    float_lit: struct {
        raw: []const u8,
        span: Span,
    },
    bool_lit: struct {
        value: bool,
        span: Span,
    },
    nil_lit: struct {
        span: Span,
    },
    string_lit: struct {
        text: []const u8,
        span: Span,
    },
    string_interp: struct {
        parts: []const StringPart,
        span: Span,
    },
    array_lit: struct {
        elems: []const *const Expr,
        span: Span,
    },
    ident: struct {
        name: []const u8,
        span: Span,
    },
    ivar: struct {
        name: []const u8,
        span: Span,
    },
    fn_ref: struct {
        module_alias: ?[]const u8 = null,
        name: []const u8,
        span: Span,
    },
    closure: struct {
        params: []const Param,
        ret_type: ?*const TypeExpr,
        body: []const Stmt,
        require_nogc: bool = false,
        span: Span,
    },
    deref: struct {
        operand: *const Expr,
        span: Span,
    },
    index: struct {
        target: *const Expr,
        index: *const Expr,
        span: Span,
    },
    unary: struct {
        op: UnaryOp,
        operand: *const Expr,
        span: Span,
    },
    binary: struct {
        op: BinaryOp,
        lhs: *const Expr,
        rhs: *const Expr,
        span: Span,
    },
    call: struct {
        callee: []const u8,
        args: []const *const Expr,
        block: ?DoBlock = null,
        span: Span,
    },
    type_call: struct {
        type_name: []const u8,
        recv_type: ?*const TypeExpr = null,
        method: []const u8,
        type_arg: ?*const TypeExpr,
        has_parens: bool = true,
        args: []const *const Expr,
        span: Span,
    },
    match_expr: struct {
        scrutinee: *const Expr,
        arms: []const MatchArm,
        else_body: ?[]const Stmt,
        span: Span,
    },
    chain_call: struct {
        receiver: *const Expr,
        name: []const u8,
        type_arg: ?*const TypeExpr,
        has_parens: bool,
        safe_nav: bool = false,
        args: []const *const Expr,
        block: ?DoBlock = null,
        span: Span,
    },
};
