# Glossary

The words this repository uses, explained as far as they matter here. It is not
a manual: each entry says what the term means in docmap.nvim and where to read
more. The subcommands are listed in [commands.md](commands.md).

- [The map](#the-map)
- [Findings and verification](#findings-and-verification)
- [In the editor](#in-the-editor)
- [For other tools](#for-other-tools)
- [Family libraries](#family-libraries)

## The map

| Term | Meaning here | More |
| --- | --- | --- |
| **Map** | What `:DocMap` writes about a repository into `docs/map/`: which modules exist, what requires what, what is documented. | [what-you-get.md](what-you-get.md) |
| **Artifacts** | `index.html`, `overview.md`, `module_map.json` and optionally `coverage.svg`. They can be committed and diffed. | [what-you-get.md](what-you-get.md#what-it-produces) |
| **`module_map.json`** | The data behind the page: the same tree always gives the same bytes. `:DocBrowse`, `diff` and the MCP server read it. | [what-you-get.md](what-you-get.md#what-it-produces) |
| **Root** | The repository a command acts on: the one of the current buffer, unless `opts.root` pins it. | [commands.md](commands.md#which-repository-do-they-act-on) |
| **`.docmap.json`** | Options a repository states about itself; the editor, the CI and other hosts all read it. | [configuration.md](configuration.md#docmapjson--options-the-repository-states-about-itself) |
| **Module header** (`---@module`) | The annotation naming a Lua file. `:DocMap annotate` scaffolds it where it is missing. | [annotation_tags.md](annotation_tags.md) |
| **Backend** / **grammar** | A backend reads one language. Without its Tree-sitter grammar you get the module tree but no function data. | [languages.md](languages.md#what-a-missing-grammar-costs) |

## Findings and verification

| Term | Meaning here | More |
| --- | --- | --- |
| **Drift check** / **findings** | A check compares documentation with code; what it reports is a finding with a grade. Checks can be switched off or re-graded. | [pipeline.md](pipeline.md#drift-checks) |
| **`check`** | `:DocMap check` regenerates in memory and compares byte for byte with what is committed. | [commands.md](commands.md#docmap-check) |
| **Doc coverage** | The share of functions that are documented; `coverage.svg` is the badge. | [pipeline.md](pipeline.md#documentation-coverage-optsbadge-r4) |
| **Checklist** | A hand-verified ledger in `docs/CHECKLIST/`; an item goes **stale** when the file it cites changes after its verification date. | [checklist_format.md](checklist_format.md) |
| **Feature docs** | Pages in `docs/FEATURES/` in a fixed shape, shown in the page's Features tab. | [features_format.md](features_format.md) |
| **Impact** | What a change radiates to: the changed functions and their call sites. | [commands.md](commands.md#docmap-impact-ref) |
| **Churn** | Modules that change often and are complex, ranked. | [commands.md](commands.md#docmap-churn-rev-range) |
| **Consumers** | Which sibling projects use this library, joined from their maps. | [commands.md](commands.md#docmap-consumers-dir) |

## In the editor

| Term | Meaning here | More |
| --- | --- | --- |
| **`:DocMap` / `:DocBrowse`** | `:DocMap` writes or verifies; `:DocBrowse` only reads: a navigator over the map inside Neovim. | [commands.md](commands.md) |
| **Trail** | Positions you pin in `:DocBrowse` to get back to; saved across restarts. | [commands.md](commands.md#keys) |
| **Serve** | `:DocMap serve` starts a local server, which the page's History tab needs. | [commands.md](commands.md#docmap-serve--docmap-serve-stop) |
| **Call hierarchy** | Opt-in: incoming and outgoing calls in Neovim's LSP UI. | [call_hierarchy.md](call_hierarchy.md) |

## For other tools

| Term | Meaning here | More |
| --- | --- | --- |
| **MCP server** | Read-only tools over stdio that let a coding agent query the map. | [mcp.md](mcp.md) |
| **Testing contract** | `affected_specs` answers which specs a change touches, and says what it could not work out. | [testing-contract.md](testing-contract.md) |
| **Hover** | With hover.nvim, resting on a module name shows what the map says about it. | [hover.md](hover.md) |

## Family libraries

| Term | Meaning here | More |
| --- | --- | --- |
| **lib.nvim** | Shared base of the plugins of this family: command layer, notifications, file writes, progress. | [lib.nvim](https://github.com/WKDSteve/lib.nvim) |
| **ui.nvim** | Draws `:DocBrowse` (lists, prompts, float panels, context menu) and the fallback list of `:DocMap pick`. Generating and checking the map need none of it. | [ui.nvim](https://github.com/WKDSteve/ui.nvim) |
| **testing.nvim** | Test runner of this family; runs the specs headless. | [testing.nvim](https://github.com/WKDSteve/testing.nvim) |
