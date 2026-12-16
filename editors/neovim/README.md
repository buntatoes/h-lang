# Neovim Setup for H (`.hln`)

Provides `.hln` filetype detection, native `hl-lsp` integration (Neovim 0.11+ `vim.lsp.config` with automatic fallback to `vim.lsp.start` on Neovim 0.9/0.10), and `:HFormat` via `hlfmt`.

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
