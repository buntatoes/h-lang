; Zed syntax highlighting queries for H (.hln)

(comment) @comment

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
  "import"
  "as"
  "type"
  "if"
  "elsif"
  "else"
  "unless"
  "while"
  "for"
  "in"
  "match"
  "when"
  (break_statement)
  (next_statement)
  "return"
  "do"
  "with_arena"
  "defer"
  "fn"
  "yield"
  "and"
  "or"
  "not"
] @keyword

(visibility) @keyword

(boolean_literal) @boolean
(nil) @constant
(self) @variable.special
(integer_literal) @number
(hex_literal) @number
(float_literal) @number
(string_literal) @string
(escape_sequence) @string.escape
(char_literal) @string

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

(field_expression
  field: (identifier) @property)
(field_declaration
  name: (identifier) @property)
(struct_field_init
  name: (identifier) @property)
(parameter
  name: (identifier) @variable.parameter)
(ivar) @property
(enum_variant
  name: (identifier) @constant)
(enum_pattern
  variant: (identifier) @constant)
(dot_variant
  variant: (identifier) @constant)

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
