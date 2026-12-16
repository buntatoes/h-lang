; Helix syntax highlighting queries for H (.hln)

(comment) @comment.line

(attribute) @attribute
(attribute_call name: (identifier) @attribute)

[
  "def"
  "mut"
  "end"
  "struct"
  "union"
  "class"
  "enum"
  "interface"
  "const"
  "extern"
  "type"
  "do"
  "with_arena"
  "defer"
  "fn"
  "yield"
] @keyword

[
  "import"
  "as"
] @keyword.control.import

(visibility) @keyword.storage.modifier

[
  "if"
  "elsif"
  "else"
  "unless"
  "match"
  "when"
] @keyword.control.conditional

[
  "while"
  "for"
  "in"
  (break_statement)
  (next_statement)
] @keyword.control.repeat

"return" @keyword.control.return

[
  "and"
  "or"
  "not"
] @keyword.operator

(boolean_literal) @constant.builtin.boolean
(nil) @constant.builtin
(self) @variable.builtin
(integer_literal) @constant.numeric.integer
(hex_literal) @constant.numeric.integer
(float_literal) @constant.numeric.float
(string_literal) @string
(escape_sequence) @constant.character.escape
(char_literal) @constant.character

(interpolation
  "#{" @punctuation.special
  "}" @punctuation.special)

(type_identifier) @type
((type_identifier) @type.builtin
  (#match? @type.builtin "^(I8|I16|I32|I64|Isize|U8|U16|U32|U64|Usize|F32|F64|Bool|Void|String|Array|StaticArray|Simd|Ptr|Slice|Arena|Fn|Target|Result|Map|Heap)$"))

(function_definition
  name: (identifier) @function)
(interface_method
  name: (identifier) @function)
(extern_declaration
  name: (identifier) @function)

(call_expression
  function: (identifier) @function)
(call_expression
  function: (field_expression
    field: (identifier) @function.method))

((call_expression
  function: (identifier) @function.builtin)
  (#match? @function.builtin "^(sizeof|alignof|offsetof|static_assert|bitcast|field_parent_ptr|utf16|asm|asm_intel|asm_pure|global_asm|puts|print)$"))

(field_expression
  field: (identifier) @variable.other.member)
(field_declaration
  name: (identifier) @variable.other.member)
(struct_field_init
  name: (identifier) @variable.other.member)
(parameter
  name: (identifier) @variable.parameter)
(ivar) @variable.other.member
(enum_variant
  name: (identifier) @type.enum.variant)
(enum_pattern
  variant: (identifier) @type.enum.variant)
(dot_variant
  variant: (identifier) @type.enum.variant)

[
  "=" "+=" "-=" "*=" "/=" "%=" "&=" "|=" "^=" "<<=" ">>="
  "==" "!=" "<" "<=" ">" ">="
  "+" "-" "*" "/" "%"
  "&" "|" "^" "~" "<<" ">>" "!" "&&" "||"
  "->" "??" ".." "..=" ".*" "&." "?"
] @operator

[
  "(" ")" "[" "]" "{" "}"
] @punctuation.bracket

[
  "," ":" "."
] @punctuation.delimiter
