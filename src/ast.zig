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

pub const ExternFnDecl = struct {
    abi: []const u8,
    name: []const u8,
    params: []const Param,
    ret_type: ?*const TypeExpr,
    is_variadic: bool = false,
    span: Span,
};

pub const Decl = union(enum) {
    fn_decl: FnDecl,
    aggregate_decl: AggregateDecl,
    extern_fn: ExternFnDecl,
};

pub const Program = struct {
    decls: []const Decl,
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
};

pub const BinaryOp = enum {
    add,
    sub,
    mul,
    div,
    mod,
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

pub const StringPart = union(enum) {
    literal: []const u8,
    expr: *const Expr,
};

pub const Expr = union(enum) {
    int_lit: struct {
        raw: []const u8,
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
    ident: struct {
        name: []const u8,
        span: Span,
    },
    ivar: struct {
        name: []const u8,
        span: Span,
    },
    fn_ref: struct {
        name: []const u8,
        span: Span,
    },
    deref: struct {
        operand: *const Expr,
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
        span: Span,
    },
    type_call: struct {
        type_name: []const u8,
        method: []const u8,
        type_arg: ?*const TypeExpr,
        args: []const *const Expr,
        span: Span,
    },
    chain_call: struct {
        receiver: *const Expr,
        name: []const u8,
        type_arg: ?*const TypeExpr,
        has_parens: bool,
        safe_nav: bool = false,
        args: []const *const Expr,
        span: Span,
    },
};
