# Kate / KDE Support for H (`.hln`)

Provides a KSyntaxHighlighting XML definition (`h.xml`) for Kate, KWrite, and KDevelop, plus an LSP Client configuration snippet for `hl-lsp`.

## Installation

1. Copy or symlink `h.xml` into your local KSyntaxHighlighting directory:

   ```sh
   mkdir -p ~/.local/share/org.kde.syntax-highlighting/syntax
   ln -s /path/to/h-lang/editors/kate/h.xml ~/.local/share/org.kde.syntax-highlighting/syntax/h.xml
   ```

2. Restart Kate.
3. For LSP support (`hl-lsp`), enable the **LSP Client** plugin and merge `editors/kate/lspclient.json` into **Settings -> Configure Kate -> LSP Client -> User Server Settings**.
