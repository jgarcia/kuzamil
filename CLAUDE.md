## Agent skills

### Issue tracker

Issues live in GitHub Issues for `jgarcia/kuzamil` (via the `gh` CLI). Read `docs/agents/issue-tracker.md` before the first `gh` call: plain `gh issue view` prints nothing useful off a terminal.

### Triage labels

Default vocabulary: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Other apps' scripting

Before stating what a scriptable app (Safari, Chrome, Finder…) can do over Apple Events, read its dictionary: `sdef /Applications/<App>.app`.

### Domain docs

Single-context: one `GLOSSARY.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.
