# Coding standards

Judgement calls for review. Mechanical rules (KuzamilCore stays headless, real adapters live in the app) are enforced by `scripts/check.sh`; don't restate them here.

## Plugins

- **Cross-Plugin ids come from their owner.** A Plugin that hands off to another references the target's Plugin id, Command ids and parameter names through the target's own constants (`RexPlugin.pluginID`, `RexPlugin.runInRexCommandID`), never as copied string literals. A rename in the owner must break the build, not the handoff.
- **One concern per file.** A Plugin with several Scopes or flows splits into `Plugin+Concern.swift` extensions (see `Plugins/Rex/`) before its main file passes ~300 lines.
- **Plugin state goes through its type's API.** UI binds through the owning type (`PluginSettings.isTurnedOn` / `setTurnedOn`), not through the storage key underneath it, so each default lives in one place.

## Tests

- **Public interface only.** Tests `import KuzamilCore` without `@testable` and assert on observable behaviour: visible Results and their order, the selection, the breadcrumb, outcomes, the exact external calls made. A refactor that keeps behaviour must not break a test.
- **Two seams.** Engine behaviour is tested through the Launcher with fake Plugins implementing the real `Plugin` protocol. Each real Plugin is tested through the `Plugin` protocol with only its outside dependency faked (the `rex` runner, the Spotlight query, the app catalog).
- **A third seam: adapter logic.** When a real adapter holds logic worth testing (filtering, parsing, dedupe), pull that logic into `KuzamilCore` as a Foundation-only function and test it directly against real inputs, e.g. a scratch folder on disk (`AppFolderScan`). The adapter keeps only the untestable glue: AppKit calls, fixed system paths, caching.
- **Named in glossary terms.** One test per user-visible behaviour, named with `GLOSSARY.md` vocabulary (`aTurnedOffPluginContributesNoResultsAndNoCommands`).

## Hand-checked behaviour

The Reveal, panel and window behaviour, focus return, the hotkey and the settings window UI have no automated check. A change touching `RevealView`, `LauncherWindowController` or `LauncherView` should say in its PR what to check by hand.

A new or changed real adapter in `Sources/Kuzamil` (such as `LoginWindowSystemPower`) has no automated check either; its PR should say how to check it by hand.
