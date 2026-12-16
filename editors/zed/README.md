# Zed Extension for H (`.hln`)

Provides Tree-sitter syntax highlighting, auto-indentation, bracket matching, and symbol outline for H (`.hln`) in Zed.

## Installation (Dev Extension)

1. Open Zed and run `zed: install dev extension` from the command palette.
2. Select the `editors/zed` directory in your `h-lang` checkout.

## Formatting Note

Formatting is available via `hlfmt --write <file.hln>` from the terminal or a Zed task. A WASM language server wrapper for `hl-lsp` is not bundled in this extension yet.
