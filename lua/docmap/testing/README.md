# `docmap.testing`

The provider side of the affected-selection contract: which specs does a change
touch, which modules have specs, and what their last result was. The user-facing description is
[`docs/testing-contract.md`](../../../docs/testing-contract.md); this page is
the map of the code.

| File | Does |
|---|---|
| [`init.lua`](init.lua) | `affected_specs(opts)`, `spec_state(opts)` and `export_state(opts)` (the route `testing/state`); loads and sanitises the map, builds the spec coverage, the gaps, the cross-repository section. |
| [`specs.lua`](specs.lua) | Finds spec files (`TESTS/**/*_spec.lua` plus `spec_roots`, path-validated) and reads which modules each one requires, including computed requires. |
| [`freshness.lua`](freshness.lua) | `generated_at`, `commit`, `stale`: read from git, because the map itself carries no timestamp; for a map that is not committed, from its file and the reflog. |
| [`checkouts.lua`](checkouts.lua) | The folders of a directory of sibling checkouts, with a limit that is said when it cuts. |
| [`refresh.lua`](refresh.lua) | `scripts/refresh_maps.lua`: writes the local maps of the checkouts again where they are stale, only where git ignores them. |
| [`git.lua`](git.lua) | The few read-only git queries, argv only, revisions validated. |
| [`status.lua`](status.lua) | The last run of the specs (a testing.nvim Result-IR, run history or `testing-export/1` repository document), read as untrusted input. |
| [`@types/`](@types/init.lua) | The shapes of the answer. |

## Rules of this directory

- **No test runner is required, ever.** The answer's shapes are the contract;
  a runner that is missing is its caller's concern. Nothing here may
  `require("testing")`.
- **An unknown is a gap, never "unaffected".** Every branch that cannot decide
  adds a `gap` or marks the graph stale; a narrowed selection is only trusted
  when `complete` says so.
- **Everything from outside is untrusted.** Changed paths, `spec_roots`,
  `since`, the map's own fields, a consumer's map, the status file: validated
  where they enter, never used as a shell string, a pattern or an unchecked
  path.
- **Not part of the pipeline.** `core/` stays free of git and process calls; this
  directory shells out (git) and is only reached by an explicit call, by the
  opt-in `spec_state` option or by the route `testing/state`, which runs no
  program. It is part of the standalone build.
