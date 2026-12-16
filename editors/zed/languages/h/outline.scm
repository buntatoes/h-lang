(struct_definition
  "struct" @context
  name: (type_identifier) @name) @item

(union_definition
  "union" @context
  name: (type_identifier) @name) @item

(class_definition
  "class" @context
  name: (type_identifier) @name) @item

(enum_definition
  "enum" @context
  name: (type_identifier) @name) @item

(interface_definition
  "interface" @context
  name: (type_identifier) @name) @item

(type_alias
  "type" @context
  name: (type_identifier) @name) @item

(function_definition
  "def" @context
  name: (_) @name) @item

(interface_method
  "def" @context
  name: (_) @name) @item
