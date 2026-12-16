[
  (function_definition)
  (if_statement)
  (unless_statement)
  (while_statement)
  (for_statement)
  (when_clause)
  (with_arena_statement)
  (do_block)
  (closure_expression)
] @local.scope

(parameter
  name: (identifier) @local.definition)

(typed_binding
  name: (identifier) @local.definition)

(const_declaration
  name: (identifier) @local.definition)

(for_statement
  variable: (identifier) @local.definition)

(identifier) @local.reference
