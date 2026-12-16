# Vim Support for H (`.hln`)

Full Vim 8/9 and Neovim runtime plugin providing `.hln` filetype detection, syntax highlighting, block indentation, `matchit` (`%`) navigation, `:HFormat` via `hlfmt`, and `:compiler hlc` quickfix integration.

## Installation

### Native Vim 8+ packages

```sh
mkdir -p ~/.vim/pack/plugins/start
ln -s /path/to/h-lang/editors/vim ~/.vim/pack/plugins/start/h.vim
```

### vim-plug

```vim
Plug '/path/to/h-lang/editors/vim'
```

### Neovim (`~/.config/nvim`)

Link into `~/.config/nvim/pack/plugins/start/h.vim` for syntax, indentation, `:HFormat`, and `:compiler hlc`, and pair with `editors/neovim/h.lua` for native `hl-lsp` setup.

## Usage

- `:HFormat` formats the current `.hln` file in place using `hlfmt --write`.
- `:HProjView [mode]` opens a read-only vertical scratch split (`q` to close) showing the file in `outline` (default), `tree`, `table`, `source`, or `json` projection mode via `hlproj`.
- `:HProjEdit` opens the interactive `hlproj edit` TUI (in a Vim `:terminal` split when supported, or in the foreground shell) and reloads the buffer when done.
- `:HProjApply <op> [node] [arg]` applies a projectional edit in place via `hlproj` and reloads the buffer.
- `:compiler hlc` followed by `:make` compiles the current file and populates the quickfix list (`:copen`) with `hlc` diagnostics.

## LSP Setup (`hl-lsp`)

Install `hl-lsp` via `./scripts/install.sh`, then wire it into your Vim LSP client.

### Vim 9 (`yegappan/lsp`)

```vim
call LspAddServer([#{
      \ name: 'hl-lsp',
      \ filetype: ['h'],
      \ path: 'hl-lsp',
      \ args: [],
      \ }])
```

### `prabirshrestha/vim-lsp`

```vim
if executable('hl-lsp')
  au User lsp_setup call lsp#register_server({
        \ 'name': 'hl-lsp',
        \ 'cmd': {server_info->['hl-lsp']},
        \ 'allowlist': ['h'],
        \ })
endif
```

### `coc.nvim` (`:CocConfig`)

```json
{
  "languageserver": {
    "h": {
      "command": "hl-lsp",
      "filetypes": ["h"],
      "rootPatterns": ["h.toml", ".git"]
    }
  }
}
```
