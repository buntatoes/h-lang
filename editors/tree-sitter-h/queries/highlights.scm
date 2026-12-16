; Comments
(comment) @comment

; Attributes
(attribute) @attribute
(attribute_call name: (identifier) @attribute)

; Keywords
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
  "do"
  "with_arena"
  "defer"
  "fn"
  "yield"
] @keyword

(visibility) @keyword.modifier

[
  "if"
  "elsif"
  "else"
  "unless"
  "match"
  "when"
] @keyword.conditional

[
  "while"
  "for"
  "in"
  (break_statement)
  (next_statement)
] @keyword.repeat

"return" @keyword.return

[
  "and"
  "or"
  "not"
] @keyword.operator

; Literals & constants
(boolean_literal) @boolean
(nil) @constant.builtin
(self) @variable.builtin
(integer_literal) @number
(hex_literal) @number
(float_literal) @number.float
(string_literal) @string
(escape_sequence) @string.escape
(char_literal) @character

; Interpolation
(interpolation
  "#{" @punctuation.special
  "}" @punctuation.special)

; Types
(type_identifier) @type
((type_identifier) @type.builtin
  (#match? @type.builtin "^(I8|I16|I32|I64|Isize|U8|U16|U32|U64|Usize|F32|F64|Bool|Void|String|Array|StaticArray|Simd|Ptr|Slice|Arena|Fn|Target|Result|Map|Heap)$"))

; Declarations
(function_definition
  name: (identifier) @function)
(interface_method
  name: (identifier) @function)
(extern_declaration
  name: (identifier) @function)
(struct_definition
  name: (type_identifier) @type.definition)
(union_definition
  name: (type_identifier) @type.definition)
(class_definition
  name: (type_identifier) @type.definition)
(enum_definition
  name: (type_identifier) @type.definition)
(interface_definition
  name: (type_identifier) @type.definition)
(type_alias
  name: (type_identifier) @type.definition)

; Calls & fields
(call_expression
  function: (identifier) @function.call)
(call_expression
  function: (field_expression
    field: (identifier) @function.method.call))
(field_expression
  field: (identifier) @property)
(field_declaration
  name: (identifier) @property)
(parameter
  name: (identifier) @variable.parameter)
(ivar) @variable.member
(enum_variant
  name: (identifier) @constant)
(enum_pattern
  variant: (identifier) @constant)
(dot_variant
  variant: (identifier) @constant)

; Builtin intrinsics
((call_expression
  function: (identifier) @function.builtin)
  (#match? @function.builtin "^(sizeof|alignof|offsetof|static_assert|bitcast|field_parent_ptr|utf16|asm|asm_intel|asm_pure|global_asm|puts|print)$"))

; Operators & punctuation
[
  "=" "+=" "-=" "*=" "/=" "%=" "&=" "|=" "^=" "<<=" ">>="
  "==" "!=" "<" "<=" ">" ">="
  "+" "-" "*" "/" "%"
  "&" "|" "^" "~" "<<" ">>" "!" "&&" "||"
  "->" "??" ".." "..=" ".*" "&." "?"
] @operator

[
  "(" ")" "[" "]"
] @punctuation.bracket

[
  "," ":" "."
] @punctuation.delimiter
