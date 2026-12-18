# Working notes for Claude sessions

General working rules come from the user's global `~/.claude/CLAUDE.md`; this file only adds what a session in this
repository must not miss.

## Git

- In a cloud session (`CLAUDE_CODE_REMOTE` is set) never push to `main`; push only to your own `claude/...` branch. A
  local session lands that branch by rebase, and the device key signs the commits while doing so. Pushing straight to
  `main` is for local sessions only.
- Commits are signed and carry no Claude co-author trailer.

## Web platform

- The generated page (`lua/docmap/core/render/html*`) is Browser UI. Browser Support: Baseline Widely available
  (`.mwgrc`; there is no `package.json`, so no `browserslist`). Newer features only behind feature detection with a
  fallback.
- Before writing or changing HTML, CSS or client-side JS, use the `modern-web-guidance` skill
  (`npx -y modern-web-guidance@latest search "<topic>"` → `retrieve` → verify). Not for Lua, CI or build config.
- Scan the generated page with `legacy-scan <directory> --json`, never a single file: the scanner applies the
  `.gitignore` of the project to a file named on its own, and `TESTS/sheets/out/` is ignored, so a file there reads as
  `scannedFileCount: 0` and "0 findings". `TESTS/legacy_scan_spec.lua` pins the pinned version (positive control, the page
  is read) and prints the number of findings of the page; it is informative, not a gate on that number yet.
- Rules: rules-vault ruleset `web`.
