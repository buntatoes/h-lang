# Emacs Support for H (`.hln`)

`h-mode.el` provides syntax highlighting, block indentation, Imenu navigation, `hlc` compilation error matching, `M-x h-format-buffer` (`C-c C-f`) via `hlfmt`, projectional editing commands via `hlproj`, and automatic Eglot registration for `hl-lsp`.

## Installation

Add `editors/emacs` to your `load-path` in `~/.emacs.d/init.el`:

```elisp
(add-to-list 'load-path "/path/to/h-lang/editors/emacs")
(require 'h-mode)
```

## Projectional Editing (`hlproj`)

- `C-c C-p v` (`M-x h-proj-view`): Select a projection mode (`outline`, `tree`, `table`, `source`, or `json`) and open the rendered view in a read-only `*H-Projection*` buffer (`q` to close).
- `C-c C-p a` (`M-x h-proj-apply`): Prompt for a projectional operation, optional node ID, and optional argument, apply it in place via `hlproj`, and revert the buffer.
- `C-c C-p h` (`M-x h-proj-next-hole`): Jump point to the next unresolved projectional hole in the buffer (wrapping around at EOF).

## LSP (`eglot`)

Install `hl-lsp` via `./scripts/install.sh`. `h-mode` registers `hl-lsp` with `eglot` automatically; enable Eglot on `.hln` buffers with:

```elisp
(add-hook 'h-mode-hook #'eglot-ensure)
```
