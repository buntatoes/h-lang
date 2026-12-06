# VS Code Setup for H (`.hln`)

1. Copy or symlink this folder (`editors/vscode`) into `~/.vscode/extensions/h-language/`.
2. Reload VS Code to enable `.hln` syntax highlighting and block folding.
3. For live diagnostics, go-to-definition, hover signatures, and completion, install `hl-lsp` via `./scripts/install.sh` and connect it with any generic LSP extension pointing to `hl-lsp` over stdio for language ID `h`.
