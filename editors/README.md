# Editor Support for H (`.hln`)

Editor integrations for the H programming language. For live diagnostics, go-to-definition, hover signatures, completion, and formatting, install `hl-lsp` and `hlfmt` via `./scripts/install.sh`.

| Editor / Tool | Directory | Highlights | Indent / Fold | LSP (`hl-lsp`) | Format (`hlfmt`) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Vim** | [`vim/`](vim/) | Native `syntax/h.vim` | `indent/h.vim` + `matchit` | `vim-lsp` / `yegappan/lsp` / `coc.nvim` | `:HFormat` |
| **Neovim** | [`neovim/`](neovim/) | Pair with `vim/` or `tree-sitter-h/` | Pair with `vim/` or `tree-sitter-h/` | Native `h.lua` (`vim.lsp.config` / `vim.lsp.start`) | `:HFormat` |
| **VS Code** | [`vscode/`](vscode/) | TextMate `h.tmLanguage.json` | Block folding & bracket pairs | Via generic LSP extension | CLI `hlfmt` |
| **Helix** | [`helix/`](helix/) | Tree-sitter `queries/h/` | Tree-sitter `indents.scm` & `folds.scm` | Built-in `languages.toml` | CLI `hlfmt` |
| **Zed** | [`zed/`](zed/) | Tree-sitter Dev Extension | Tree-sitter `indents.scm`, `brackets.scm`, `outline.scm` | Not bundled (no WASM wrapper) | CLI `hlfmt` |
| **Emacs** | [`emacs/`](emacs/) | `h-mode.el` font-lock | `h-indent-line` + Imenu + `hlc` compile regex | Automatic `eglot` hook | `M-x h-format-buffer` |
| **Sublime Text** | [`sublime/`](sublime/) | `H.sublime-syntax` | 2-space settings + Symbol List | `LSP` package config | CLI `hlfmt` |
| **GNU nano** | [`nano/`](nano/) | `h.nanorc` | 2-space `tabgives` | — | CLI `hlfmt` |
| **Kate / KDE** | [`kate/`](kate/) | KSyntaxHighlighting `h.xml` | `#` comment config | `lspclient.json` snippet | CLI `hlfmt` |
| **Micro** | [`micro/`](micro/) | `h.yaml` | — | — | CLI `hlfmt` |
| **Tree-sitter** | [`tree-sitter-h/`](tree-sitter-h/) | Shared grammar + `queries/*.scm` | `indents.scm` + `folds.scm` + `locals.scm` | — | — |
