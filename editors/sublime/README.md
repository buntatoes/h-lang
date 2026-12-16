# Sublime Text Support for H (`.hln`)

Provides `.sublime-syntax` highlighting, 2-space indentation settings, `#` line comment toggling, symbol indexing (`Goto Symbol`), and `LSP` configuration for `hl-lsp`.

## Installation

Copy or symlink `editors/sublime` into Sublime Text's `Packages/H/` directory:

- **Linux:** `~/.config/sublime-text/Packages/H`
- **macOS:** `~/Library/Application Support/Sublime Text/Packages/H`
- **Windows:** `%APPDATA%\Sublime Text\Packages\H`

## LSP Setup (`hl-lsp`)

With the Sublime `LSP` package installed, add this entry to `Preferences -> Package Settings -> LSP -> Settings`:

```json
{
  "clients": {
    "hl-lsp": {
      "enabled": true,
      "command": ["hl-lsp"],
      "selector": "source.h"
    }
  }
}
```
