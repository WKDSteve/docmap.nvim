# Requirements

| | |
| --- | --- |
| Neovim | **0.11+** — `lib.nvim` calls the positional `vim.validate` |
| [lib.nvim](https://github.com/WKDSteve/lib.nvim) | required — `notify`, `fs.*`, `usercmd`, `map`, `debounce`, `autocmd`, `cross.uv.spawn_capture` |
| A Treesitter parser per language | required for that language's backend; a missing grammar costs precision, not the map — see [languages.md](languages.md) |

Optional, each detected at runtime and degrading to nothing when absent:

| | |
| --- | --- |
| `git` | The History tab, `:DocMap diff` and `:DocMap churn` |
| [runtime-analysis.nvim](https://github.com/WKDSteve/runtime-analysis.nvim) | The Telemetry and Loaded tabs |
| [pdfport.nvim](https://github.com/WKDSteve/pdfport.nvim) | `opts.pdf` — `overview.md` rendered to PDF |
| [hover.nvim](https://github.com/WKDSteve/hover.nvim) | The hover preview of a module name under the cursor |
| [mdview.nvim](https://github.com/WKDSteve/mdview.nvim) | `opts.mdview` — the map pushed live into the browser preview |
| [ui.nvim](https://github.com/WKDSteve/ui.nvim) | `ui.kit`/`ui.contextmenu` back `:DocBrowse` (the editor-side map navigator) and its picker/context menu -- lazily required, so nothing on the generate/check path needs it. Without it, or with one too old to have them, `:DocBrowse` says what is missing and opens nothing |

The full list of declared external tools, including how `lib.nvim.deps`
offers to install what is missing, is in [health.md](health.md).
