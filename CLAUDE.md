# mdview.nvim

Markdown preview for Neovim in the browser: Lua plugin (`lua/`), Go relay (`native/server/`), Rust/WASM renderer
(`native/wasm-render/`), TypeScript client (`src/client/`).

## Web platform

- Browser Support: Baseline Widely available (`.mwgrc`, `browserslist`). Newer features only behind feature
  detection with a fallback; polyfills only via dynamic `import()`.
- Before writing or changing HTML, CSS or client-side JS, use the `modern-web-guidance` skill
  (`search` → `retrieve` → verify). Not for Rust, backend, CI or build config.
- For open-ended modernisation: `npx -y modern-web-guidance@latest legacy-scan src/client --json`, check each finding
  against `keepWhen`/`dropWhen`.
- `npm run lint:legacy` (a CI gate, job `node`): the scan of the pinned scanner (exact devDependency) finds nothing
  beyond `lint/legacy-scan.baseline.json`. A new finding is fixed, or goes there with its reason; a new version of the
  scanner renews the file in the same commit.
- Rules: rules-vault ruleset `web` (plus the app rules `WEB-*` in ruleset `native`).
