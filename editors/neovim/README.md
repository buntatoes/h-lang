# Neovim Setup for H (`.hln`)

Provides `.hln` filetype detection, native `hl-lsp` integration (Neovim 0.11+ `vim.lsp.config` with automatic fallback to `vim.lsp.start` on Neovim 0.9/0.10), `:HFormat` via `hlfmt`, and projectional editing commands via `hl-lsp` and `hlproj`.

## Installation

1. Copy or symlink `editors/neovim/h.lua` into `~/.config/nvim/after/plugin/h.lua`:

   ```sh
   mkdir -p ~/.config/nvim/after/plugin
   ln -s /path/to/h-lang/editors/neovim/h.lua ~/.config/nvim/after/plugin/h.lua
   ```

2. For Vim syntax highlighting, indentation, `matchit`, and `:compiler hlc`, also link `editors/vim` into your Neovim packages directory:

   ```sh
   mkdir -p ~/.config/nvim/pack/plugins/start
   ln -s /path/to/h-lang/editors/vim ~/.config/nvim/pack/plugins/start/h.vim
   ```

3. For Tree-sitter highlighting and folding, build the grammar in `editors/tree-sitter-h` and copy `editors/tree-sitter-h/queries/*.scm` into `~/.config/nvim/queries/h/`.

## Commands

- `:HFormat` — Format the current `.hln` buffer in place using `hlfmt --write`.
- `:HProjView [mode]` — Open a read-only vertical scratch split (`q` to close) showing the file in `outline` (default), `tree`, `table`, `source`, or `json` projection mode. Uses `hl-lsp` (`h/projectionalView`) when attached and falls back to `hlproj`.
- `:HProjEdit` — Launch the interactive `hlproj edit` TUI in a terminal split and reload the buffer automatically when the session exits.
- `:HProjWrap <if|while|arena|match>` — Wrap the AST node at the cursor in an `if`, `while`, `with_arena`, or `match` block via `hl-lsp` (`h/projectionalEdit`) or `hlproj`.
- `:HProjUnwrap` — Unwrap the enclosing block at the cursor via `hl-lsp` or `hlproj`.
- `:HProjNextHole` — Jump the cursor to the next projectional hole in the buffer (wrapping around at EOF) via `hl-lsp` (`h/projectionalHoles`) or `hlproj`.
