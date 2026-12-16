# VS Code Setup for H (`.hln`)

1. Copy or symlink this folder (`editors/vscode`) into `~/.vscode/extensions/h-language/`.
2. Reload VS Code to enable `.hln` syntax highlighting, block folding, and `hlproj` task/command definitions.
3. For live diagnostics, go-to-definition, hover signatures, completion, smart selection ranges, and projectional code actions, install `hl-lsp` and `hlproj` via `./scripts/install.sh` and connect `hl-lsp` over stdio for language ID `h` with any generic LSP client extension.

## Projectional Editing (`hlproj` + `hl-lsp`)

`hl-lsp` advertises standard LSP `textDocument/selectionRange`, `textDocument/codeAction`, and `workspace/executeCommand` (`h.projectionalEdit`), plus custom requests `h/projectionalView`, `h/projectionalTree`, `h/projectionalHoles`, and `h/projectionalEdit`.

You can also run `hlproj` directly from VS Code tasks by adding entries like these to `.vscode/tasks.json`:

```json
{
  "version": "2.0.0",
  "tasks": [
    {
      "label": "H: Projectional Outline",
      "type": "shell",
      "command": "hlproj",
      "args": ["view", "--mode", "outline", "--ids", "${file}"]
    },
    {
      "label": "H: Interactive Projectional Editor",
      "type": "shell",
      "command": "hlproj",
      "args": ["edit", "${file}"]
    },
    {
      "label": "H: List Projectional Holes",
      "type": "shell",
      "command": "hlproj",
      "args": ["view", "--mode", "json", "--holes", "${file}"]
    },
    {
      "label": "H: Check No Unresolved Holes",
      "type": "shell",
      "command": "hlproj",
      "args": ["check", "${file}"]
    }
  ]
}
```
