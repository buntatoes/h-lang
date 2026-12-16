# Emacs Support for H (`.hln`)

`h-mode.el` provides syntax highlighting, block indentation, Imenu navigation, `hlc` compilation error matching, `M-x h-format-buffer` (`C-c C-f`) via `hlfmt`, and automatic Eglot registration for `hl-lsp`.

## Installation

Add `editors/emacs` to your `load-path` in `~/.emacs.d/init.el`:

```elisp
(add-to-list 'load-path "/path/to/h-lang/editors/emacs")
(require 'h-mode)
```

## LSP (`eglot`)

Install `hl-lsp` via `./scripts/install.sh`. `h-mode` registers `hl-lsp` with `eglot` automatically; enable Eglot on `.hln` buffers with:

```elisp
(add-hook 'h-mode-hook #'eglot-ensure)
```
