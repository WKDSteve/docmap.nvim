# What you get

docmap.nvim writes a map of a repository: which modules exist, what requires
what, and what is documented. The map is a file that can be committed, opened
offline and diffed.

The map is generated, not rendered live. A tab added in a later release
therefore reaches an existing map only when it is *regenerated*, not by
updating the plugin alone.

This repository maps itself with the same tool and publishes the result:
**<https://wkdsteve.github.io/docmap.nvim/>**.
[docs/map/overview.md](map/overview.md) is the same tree as Markdown,
rendered straight on GitHub.

The published copy is honest about what it can answer: Hierarchy, Index,
Analysis, Notes, Quicks and Compare need no server and work fully; History,
Telemetry and Loaded are computed on demand from git and from runtime data on
the machine that ran the scan, and say so when opened elsewhere. See
[reuse.md § Linking to your own map from your README](reuse.md#linking-to-your-own-map-from-your-readme)
to do the same in a plugin that depends on this one.

It grew inside [lib.nvim](https://github.com/WKDSteve/lib.nvim) as
`lib.nvim.docmap` and was extracted once it had nothing left to do with
lib.nvim — see
[pipeline.md § Why this is its own plugin](pipeline.md#why-this-is-its-own-plugin).

## What it produces

| Artifact | What it is |
| --- | --- |
| `docs/map/index.html` | The interactive map: **Hierarchy**, **Index** (Tree / Functions / Modules), **Analysis**, **Compare**, **Features**, **Quicks**, **Notes**, **History** and **Findings** tabs. Self-contained — no CDN, no build step |
| `docs/map/overview.md` | The same tree as Markdown, so it renders on GitHub |
| `docs/map/module_map.json` | The IR, byte-deterministic. What `--check` compares and what `:DocMap diff` reads out of old commits |
| `docs/map/coverage.svg` | Optional (`opts.badge`): a doc-coverage badge, hand-rolled, no network call |
| `docs/map/overview.pdf` | Optional (`opts.pdf`): the same content as `overview.md`, via [pdfport.nvim](https://github.com/WKDSteve/pdfport.nvim) |

**Every one of these is a snapshot of the version that wrote it.** The tour
of what each tab shows, and why, is [tabs.md](tabs.md); how each one is
computed is [pipeline.md](pipeline.md).
