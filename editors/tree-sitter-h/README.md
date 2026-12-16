# Tree-sitter Grammar for H (`.hln`)

Shared Tree-sitter grammar and queries (`highlights.scm`, `indents.scm`, `folds.scm`, `locals.scm`) for H, used by Helix, Zed, and Neovim (`nvim-treesitter`).

## Building and Testing

Requires `tree-sitter-cli`:

```sh
cd editors/tree-sitter-h
tree-sitter generate
tree-sitter test
tree-sitter parse ../../examples/hello.hln
```
