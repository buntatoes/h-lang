/// <reference types="tree-sitter-cli/dsl" />
// Tree-sitter grammar for H (.hln)

const PREC = {
  ASSIGN: 1,
  OR: 2,
  AND: 3,
  COALESCE: 4,
  RANGE: 5,
  EQUALITY: 6,
  COMPARE: 7,
  BIT_OR: 8,
  BIT_XOR: 9,
  BIT_AND: 10,
  SHIFT: 11,
  ADD: 12,
  MUL: 13,
  UNARY: 14,
  POSTFIX: 15,
};

module.exports = grammar({
  name: "h",

  extras: ($) => [/[ \t\r]/, $.comment, /\\\r?\n/],

  word: ($) => $.identifier,

  conflicts: ($) => [
    [$.type, $.primary_expression],
    [$.qualified_type, $.primary_expression],
  ],

  rules: {
    source_file: ($) => repeat($._top_item),

    _sep: () => choice("\n", ";"),

    _top_item: ($) =>
      choice(
        $._sep,
        $.attribute,
        $.import_statement,
        $.extern_declaration,
        $.type_alias,
        $.struct_definition,
        $.union_definition,
        $.class_definition,
        $.enum_definition,
        $.interface_definition,
        $.function_definition,
        $._statement
      ),

    comment: () => token(prec(-1, seq("#", optional(/[^{\n][^\n]*/)))),

    attribute: ($) =>
      seq(
        "@[",
        optional(commaSep1($._attr_arg)),
        "]"
      ),

    _attr_arg: ($) =>
      choice(
        $.attribute_call,
        $.attribute_pair,
        $.identifier,
        $.type_identifier,
        $.string_literal,
        $.integer_literal
      ),

    attribute_call: ($) =>
      seq(
        field("name", $.identifier),
        "(",
        optional(commaSep1($._attr_arg)),
        ")"
      ),

    attribute_pair: ($) =>
      seq(
        field("key", $.identifier),
        "=",
        field("value", choice($.string_literal, $.integer_literal, $.identifier, $.boolean_literal))
      ),

    visibility: () => "priv",

    import_statement: ($) =>
      seq(
        "import",
        field("path", choice($.string_literal, $.module_path)),
        optional(seq("as", field("alias", $.identifier)))
      ),

    module_path: ($) =>
      seq($.identifier, repeat(seq("/", $.identifier))),

    type_alias: ($) =>
      seq(
        optional($.visibility),
        "type",
        field("name", $.type_identifier),
        optional($.type_parameters),
        "=",
        field("target", $.type)
      ),

    const_declaration: ($) =>
      seq(
        optional($.visibility),
        "const",
        field("name", $.identifier),
        optional(seq(":", field("type", $.type))),
        "=",
        field("value", $._expression)
      ),

    extern_declaration: ($) =>
      seq(
        optional($.visibility),
        "extern",
        optional($.string_literal),
        choice(
          seq(
            "def",
            field("name", $.identifier),
            optional($.type_parameters),
            $.parameter_list,
            optional(seq("->", field("return_type", $.type))),
            optional(seq("=", field("symbol", $.string_literal)))
          ),
          seq(
            field("name", $.identifier),
            ":",
            field("type", $.type),
            optional(seq("=", field("symbol", $.string_literal)))
          )
        )
      ),

    struct_definition: ($) =>
      seq(
        optional($.visibility),
        "struct",
        field("name", $.type_identifier),
        optional($.type_parameters),
        optional(seq("<", commaSep1($.type))),
        repeat($._aggregate_member),
        "end"
      ),

    union_definition: ($) =>
      seq(
        optional($.visibility),
        "union",
        field("name", $.type_identifier),
        optional($.type_parameters),
        repeat($._aggregate_member),
        "end"
      ),

    class_definition: ($) =>
      seq(
        optional($.visibility),
        "class",
        field("name", $.type_identifier),
        optional($.type_parameters),
        optional(seq("<", commaSep1($.type))),
        repeat($._aggregate_member),
        "end"
      ),

    _aggregate_member: ($) =>
      choice(
        $._sep,
        $.attribute,
        $.function_definition,
        $.field_declaration,
        $.const_declaration
      ),

    field_declaration: ($) =>
      prec.right(
        seq(
          optional($.visibility),
          optional(field("name", $.identifier)),
          ":",
          field("type", $.type),
          optional(seq(":", field("bitfield_width", $._expression)))
        )
      ),

    enum_definition: ($) =>
      seq(
        optional($.visibility),
        "enum",
        field("name", $.type_identifier),
        optional($.type_parameters),
        optional(seq("<", commaSep1($.type))),
        repeat($._enum_member),
        "end"
      ),

    _enum_member: ($) =>
      choice(
        $._sep,
        $.attribute,
        $.function_definition,
        $.enum_variant
      ),

    enum_variant: ($) =>
      seq(
        field("name", $.identifier),
        optional(
          choice(
            seq("(", optional(commaSep1($.type)), ")"),
            seq("=", field("discriminant", $._expression))
          )
        )
      ),

    interface_definition: ($) =>
      seq(
        optional($.visibility),
        "interface",
        field("name", $.type_identifier),
        optional($.type_parameters),
        repeat(choice($._sep, $.attribute, $.interface_method)),
        "end"
      ),

    interface_method: ($) =>
      seq(
        optional("mut"),
        "def",
        field("name", choice($.identifier, $.operator_name)),
        optional($.type_parameters),
        $.parameter_list,
        optional(seq("->", field("return_type", $.type)))
      ),

    function_definition: ($) =>
      seq(
        optional($.visibility),
        optional("mut"),
        "def",
        field("name", choice($.identifier, $.operator_name)),
        optional($.type_parameters),
        $.parameter_list,
        optional(seq("->", field("return_type", $.type))),
        repeat($._block_item),
        "end"
      ),

    operator_name: () =>
      choice(
        "[]=",
        "[]",
        "==",
        "!=",
        "<=",
        ">=",
        "<<",
        ">>",
        "+",
        "-",
        "*",
        "/",
        "%",
        "&",
        "|",
        "^",
        "~",
        "<",
        ">"
      ),

    type_parameters: ($) =>
      seq("[", commaSep1($.type_parameter), "]"),

    type_parameter: ($) =>
      seq(
        field("name", $.type_identifier),
        optional(seq(":", field("bound", $.type)))
      ),

    parameter_list: ($) =>
      seq(
        "(",
        optional(
          seq(
            repeat("\n"),
            $.parameter,
            repeat(seq(",", repeat("\n"), $.parameter)),
            optional(","),
            repeat("\n")
          )
        ),
        ")"
      ),

    parameter: ($) =>
      choice(
        "...",
        seq(
          optional("mut"),
          field("name", choice($.identifier, $.ivar)),
          optional(seq(":", field("type", $.type))),
          optional(seq("=", field("default", $._expression)))
        )
      ),

    type: ($) =>
      prec.left(
        seq(
          choice(
            $.function_type,
            $.generic_type,
            $.qualified_type,
            $.type_identifier
          ),
          optional("?")
        )
      ),

    qualified_type: ($) =>
      seq(
        field("module", $.identifier),
        ".",
        field("name", $.type_identifier)
      ),

    generic_type: ($) =>
      prec(
        2,
        seq(
          field("name", choice($.qualified_type, $.type_identifier)),
          token.immediate("["),
          commaSep1($._type_arg),
          "]"
        )
      ),

    _type_arg: ($) => choice($.type, $._expression),

    function_type: ($) =>
      seq(
        optional($.attribute),
        "Fn",
        "(",
        optional(commaSep1($.type)),
        ")",
        optional(seq("->", $.type))
      ),

    _block_item: ($) => choice($._sep, $.attribute, $._statement),

    _statement: ($) =>
      choice(
        $.const_declaration,
        $.typed_binding,
        $.if_statement,
        $.unless_statement,
        $.while_statement,
        $.for_statement,
        $.match_statement,
        $.with_arena_statement,
        $.defer_statement,
        $.return_statement,
        $.break_statement,
        $.next_statement,
        $.yield_statement,
        $._expression
      ),

    typed_binding: ($) =>
      seq(
        optional($.visibility),
        field("name", $.identifier),
        ":",
        field("type", $.type),
        optional(seq("=", field("value", $._expression)))
      ),

    if_statement: ($) =>
      seq(
        "if",
        field("condition", $._expression),
        repeat($._block_item),
        repeat($.elsif_clause),
        optional($.else_clause),
        "end"
      ),

    elsif_clause: ($) =>
      seq(
        "elsif",
        field("condition", $._expression),
        repeat($._block_item)
      ),

    else_clause: ($) =>
      seq(
        "else",
        repeat($._block_item)
      ),

    unless_statement: ($) =>
      seq(
        "unless",
        field("condition", $._expression),
        repeat($._block_item),
        optional($.else_clause),
        "end"
      ),

    while_statement: ($) =>
      seq(
        "while",
        field("condition", $._expression),
        repeat($._block_item),
        "end"
      ),

    for_statement: ($) =>
      seq(
        "for",
        field("variable", $.identifier),
        "in",
        field("iterable", $._expression),
        repeat($._block_item),
        "end"
      ),

    match_statement: ($) =>
      seq(
        "match",
        field("value", $._expression),
        repeat($._sep),
        repeat($.when_clause),
        optional($.else_clause),
        "end"
      ),

    when_clause: ($) =>
      seq(
        "when",
        $._pattern,
        repeat(seq(",", $._pattern)),
        $._sep,
        repeat($._block_item)
      ),

    _pattern: ($) =>
      choice(
        $.enum_pattern,
        $._expression
      ),

    enum_pattern: ($) =>
      seq(
        ".",
        field("variant", $.identifier),
        optional(seq("(", optional(commaSep1($.identifier)), ")"))
      ),

    with_arena_statement: ($) =>
      seq(
        "with_arena",
        "(",
        optional(commaSep1($._expression)),
        ")",
        optional("do"),
        optional(seq("|", commaSep1($.identifier), "|")),
        repeat($._block_item),
        "end"
      ),

    defer_statement: ($) =>
      seq("defer", $._expression),

    return_statement: ($) =>
      prec.right(seq("return", optional($._expression))),

    break_statement: () => "break",
    next_statement: () => "next",

    yield_statement: ($) =>
      prec.right(seq("yield", optional($._expression))),

    _expression: ($) =>
      choice(
        $.assignment_expression,
        $.binary_expression,
        $.unary_expression,
        $.range_expression,
        $.coalesce_expression,
        $.try_expression,
        $.deref_expression,
        $.call_expression,
        $.block_call_expression,
        $.field_expression,
        $.index_expression,
        $.closure_expression,
        $.primary_expression
      ),

    assignment_expression: ($) =>
      prec.right(
        PREC.ASSIGN,
        seq(
          field("left", $._expression),
          field("operator", choice("=", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "<<=", ">>=")),
          field("right", $._expression)
        )
      ),

    binary_expression: ($) =>
      choice(
        prec.left(PREC.OR, seq($._expression, choice("or", "||"), $._expression)),
        prec.left(PREC.AND, seq($._expression, choice("and", "&&"), $._expression)),
        prec.left(PREC.EQUALITY, seq($._expression, choice("==", "!="), $._expression)),
        prec.left(PREC.COMPARE, seq($._expression, choice("<", "<=", ">", ">="), $._expression)),
        prec.left(PREC.BIT_OR, seq($._expression, "|", $._expression)),
        prec.left(PREC.BIT_XOR, seq($._expression, "^", $._expression)),
        prec.left(PREC.BIT_AND, seq($._expression, "&", $._expression)),
        prec.left(PREC.SHIFT, seq($._expression, choice("<<", ">>"), $._expression)),
        prec.left(PREC.ADD, seq($._expression, choice("+", "-"), $._expression)),
        prec.left(PREC.MUL, seq($._expression, choice("*", "/", "%"), $._expression))
      ),

    coalesce_expression: ($) =>
      prec.right(PREC.COALESCE, seq($._expression, "??", $._expression)),

    range_expression: ($) =>
      prec.left(PREC.RANGE, seq($._expression, choice("..", "..="), $._expression)),

    unary_expression: ($) =>
      prec.right(
        PREC.UNARY,
        seq(choice("-", "!", "not", "~", "&"), $._expression)
      ),

    try_expression: ($) =>
      prec.left(PREC.POSTFIX, seq($._expression, "?")),

    deref_expression: ($) =>
      prec.left(PREC.POSTFIX, seq($._expression, ".*")),

    field_expression: ($) =>
      prec.left(
        PREC.POSTFIX,
        seq(
          field("object", $._expression),
          choice(".", "&.", /\r?\n[ \t]*\./, /\r?\n[ \t]*&\./),
          field("field", $.identifier)
        )
      ),

    index_expression: ($) =>
      prec.left(
        PREC.POSTFIX,
        seq(
          field("object", $._expression),
          token.immediate("["),
          commaSep1($._expression),
          "]"
        )
      ),

    call_expression: ($) =>
      prec.left(
        PREC.POSTFIX,
        seq(
          field("function", $._expression),
          optional(seq(token.immediate("["), commaSep1($._type_arg), "]")),
          token.immediate("("),
          optional(
            seq(
              repeat("\n"),
              $._expression,
              repeat(seq(",", repeat("\n"), $._expression)),
              optional(","),
              repeat("\n")
            )
          ),
          ")",
          optional($.do_block)
        )
      ),

    block_call_expression: ($) =>
      prec.left(
        PREC.POSTFIX,
        seq(
          field("function", $._expression),
          $.do_block
        )
      ),

    do_block: ($) =>
      seq(
        "do",
        optional(seq("|", commaSep1($.identifier), "|")),
        repeat($._block_item),
        "end"
      ),

    closure_expression: ($) =>
      seq(
        "fn",
        $.parameter_list,
        optional(seq("->", $.type)),
        "do",
        repeat($._block_item),
        "end"
      ),

    primary_expression: ($) =>
      choice(
        $.identifier,
        $.generic_type,
        $.qualified_type,
        $.type_identifier,
        $.struct_literal,
        $.ivar,
        $.self,
        $.nil,
        $.boolean_literal,
        $.hex_literal,
        $.float_literal,
        $.integer_literal,
        $.char_literal,
        $.string_literal,
        $.array_literal,
        $.parenthesized_expression,
        $.dot_variant
      ),

    struct_literal: ($) =>
      seq(
        field("type", choice($.generic_type, $.type_identifier)),
        "{",
        optional(
          seq(
            repeat("\n"),
            $.struct_field_init,
            repeat(seq(",", repeat("\n"), $.struct_field_init)),
            optional(","),
            repeat("\n")
          )
        ),
        "}"
      ),

    struct_field_init: ($) =>
      seq(
        field("name", $.identifier),
        ":",
        field("value", $._expression)
      ),

    dot_variant: ($) =>
      prec(
        1,
        seq(".", field("variant", $.identifier))
      ),

    array_literal: ($) =>
      seq(
        "[",
        optional(
          seq(
            repeat("\n"),
            $._expression,
            repeat(seq(",", repeat("\n"), $._expression)),
            optional(","),
            repeat("\n")
          )
        ),
        "]"
      ),

    parenthesized_expression: ($) =>
      seq(
        "(",
        $._expression,
        optional(seq(":", $.type)),
        ")"
      ),

    string_literal: ($) =>
      seq(
        '"',
        repeat(
          choice(
            $.string_content,
            $.escape_sequence,
            $.interpolation
          )
        ),
        '"'
      ),

    string_content: () => token.immediate(prec(1, /[^"\\#]+|#/)),

    escape_sequence: () =>
      token.immediate(prec(2, seq("\\", choice(/x[0-9a-fA-F]{2}/, /u\{[0-9a-fA-F]+\}/, /./)))),

    interpolation: ($) => seq(token.immediate(prec(2, "#{")), $._expression, "}"),

    char_literal: () => token(seq("'", choice(seq("\\", /./), /[^'\\]/), "'")),

    hex_literal: () => token(/0[xX][0-9a-fA-F][0-9a-fA-F_]*/),

    float_literal: () =>
      token(
        choice(
          /[0-9][0-9_]*\.[0-9][0-9_]*([eE][+-]?[0-9][0-9_]*)?/,
          /[0-9][0-9_]*[eE][+-]?[0-9][0-9_]*/
        )
      ),

    integer_literal: () => token(/[0-9][0-9_]*/),

    boolean_literal: () => choice("true", "false"),
    nil: () => "nil",
    self: () => "self",

    ivar: () => token(/@[a-z_][A-Za-z0-9_]*/),
    type_identifier: () => token(/[A-Z][A-Za-z0-9_]*/),
    identifier: () => token(/[a-z_][A-Za-z0-9_]*/),
  },
});

function commaSep1(rule) {
  return seq(rule, repeat(seq(",", rule)), optional(","));
}
