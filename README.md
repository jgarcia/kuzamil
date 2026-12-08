# Kuzamil

A keyboard-driven macOS launcher that appears from the top of the screen. See `GLOSSARY.md` for the vocabulary and `docs/adr/` for decisions.

## Layout

- `Sources/KuzamilCore`: headless and testable. The Plugin protocol, `Result`, the Plugin registry, the Launcher engine and the built-in Plugins. Doesn't import AppKit or SwiftUI.
- `Sources/Kuzamil`: the app. Panel, view, hotkey, and the real adapters Plugins depend on (such as the app catalog).

## Build, run, test

Building and testing need Xcode's toolchain. If `xcode-select` points at the Command Line Tools, prefix commands with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` (Claude Code sessions get it from `.claude/settings.json`).

```sh
git config core.hooksPath .githooks   # once per clone: run scripts/check.sh before each commit
scripts/check.sh             # layering rules, build, and tests
swift test                   # engine and Plugin tests
scripts/build-app.sh         # build/Kuzamil.app (agent app, no Dock icon)
open build/Kuzamil.app       # then press ⌥Space
```

Summon and dismiss are logged under the `kuzamil` subsystem: `log stream --predicate 'subsystem == "kuzamil"'`.
