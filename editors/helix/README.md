# Helix Setup for H (`.hln`)

Provides Tree-sitter syntax highlighting, indentation, folding, locals, and `hl-lsp` integration for Helix.

## Installation

1. Append `editors/helix/languages.toml` to `~/.config/helix/languages.toml`.
   If using a local checkout instead of GitHub, replace the `[[grammar]]` `source` line with:

   ```toml
   source = { path = "/path/to/h-lang/editors/tree-sitter-h" }
   ```

2. Copy or symlink the query files into Helix's runtime directory:

   ```sh
   mkdir -p ~/.config/helix/runtime/queries
   ln -s /path/to/h-lang/editors/helix/queries/h ~/.config/helix/runtime/queries/h
   ```

3. Build the Tree-sitter grammar and verify Helix detects H and `hl-lsp`:

   ```sh
   hx --grammar fetch
   hx --grammar build
   hx --health h
   ```
