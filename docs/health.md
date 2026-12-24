# Health

What `:checkhealth docmap` asks, and why the interesting half is not the
dependency list.

```vim
:checkhealth docmap
```

Checks the dependencies (a missing ui.nvim is a warning: only `:DocBrowse` and
the fallback list of `:DocMap pick` need it) and the treesitter Lua parser, and
then the part worth running it for: the configuration a `:DocMap` issued right
now would act on — the resolved root, the auto-detected `source`, how many `.lua` files are
actually under it, and whether the committed map has fallen behind the sources.

It closes with the external tools declared in
[`docs/install.json`](install.json) — here just `lua-language-server`,
which the opt-in `luals` enrichment pass shells out to. `:Lib deps show
docmap.nvim` reports the same thing on its own, and `:Lib deps install
docmap.nvim` offers to install what is missing, via
[lib.nvim.deps](https://github.com/WKDSteve/lib.nvim/blob/main/lua/lib/nvim/deps/README.md)
— which asks before it installs anything. A popup shows this once, the first
time `setup()` runs after installing; `vim.g.lib_nvim_deps_disable_first_run =
true` (every plugin) or `vim.g.lib_nvim_deps_disabled_plugins = {
"docmap.nvim" }` (just this one) turns it off.

With no `root` set, `:DocMap` resolves one from the current buffer, so "it
mapped the wrong repository" and "it says my tree has one module" are the same
mistake seen from two angles. The command's report names the repository it
acted on; this check shows the same answer before anything is written.
