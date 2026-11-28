## Repo layout & verification

- **Modules:** `Sources/OpenQuikCore/` (session, wire protocol, renderers, DSP); `Sources/OpenQuikApp/{App,MainWindow,MenuBar,Panels,Platform,Shared}/` (SwiftUI/AppKit shell & macOS adapters); `Tests/OpenQuikCoreTests/` (`OpenQuikSession` seam tests).
- **Checks & packaging:** Run `make check` (or `./scripts/check.sh`) for mechanical invariants and `-warnings-as-errors` `swift test`; `make test-quiet` for concise test summaries; `make app` / `make run` (or `./scripts/build-app.sh`) to build/sign `dist/OpenQuik.app` (pass `CODESIGN_IDENTITY="..."` or use a local Keychain Code Signing cert so macOS retains Screen/Audio TCC permissions across rebuilds).
- **Code review:** Read `CODING_STANDARDS.md` during review for judgement rules; mechanical checks live in `scripts/check.sh`.

## Agent skills

### Issue tracker

Local markdown files under `.scratch/<feature-slug>/`. See `docs/agents/issue-tracker.md`.

### Triage labels

Default five canonical roles (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context (`GLOSSARY.md` and `docs/adr/` at the repo root). See `docs/agents/domain.md`.
