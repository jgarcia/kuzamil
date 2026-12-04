# Launcher Plugin designs: survey and trade-offs for kuzamil

Researched 2026-12-04. Primary sources only. Each claim links to the doc page or source file it came from. Anything marked *unverified* could not be confirmed from a primary source.

## Question

How do existing launchers (Raycast, Alfred, Ulauncher, Sol, and a few other notable ones) design their plugin systems? For each one:

- Does a plugin run in-process or as a separate process?
- What languages can plugins be written in?
- How do the plugin and the launcher communicate?
- How are results returned and ranked?
- How are plugins discovered, installed and configured?
- What are the known pain points?

And what are the trade-offs for kuzamil, a personal Swift Launcher whose first Plugin shells out to the `rex` CLI?

## TL;DR

- **Two main designs.** One is a long-lived out-of-process runtime that speaks JSON-RPC or JSON lines (Raycast, Ulauncher, PowerToys Command Palette over COM). The other spawns a process per query, passes the query in argv, and reads JSON from stdout (Alfred Script Filter, Flow Launcher executable plugins). Albert is the main in-process design: C++ shared libraries plus embedded Python.
- **The best small protocol is Alfred's Script Filter JSON.** It is a flat `items` array with `uid/title/subtitle/arg/autocomplete/valid`, plus optional `rerun`, `cache` and `skipknowledge`. Flow Launcher's executable-plugin protocol is nearly the same idea, with an explicit `Score` field.
- **Ranking is nearly always owned by the Launcher.** Plugins return candidates. The Launcher applies fuzzy matching and learned usage on a stable ID. Examples: Alfred `uid`, Raycast per-query frecency, Sol selection counts gated by match tier, Albert's `RankedQueryHandler`, PowerToys "selected item weight". A plugin can opt out (Alfred `skipknowledge`, Raycast `keepSectionOrder`) or influence the order (Flow `Score`).
- **No launcher lets plugins draw arbitrary UI.** They all use a fixed set of native views: lists, detail views, forms, and toast/HUD output.
- **Recommendation for kuzamil:** use an in-process Swift `Plugin` protocol for v1, and build the Rex Plugin as a Swift module that runs `rex … --json` through `Process`. Shape the protocol's result type like Script Filter JSON so it is `Codable`. That keeps open a later "external executable" Plugin adapter for very little cost. Details below.

## Comparison

| Launcher | Process model | Plugin languages | Protocol | Results / ranking | Discovery / install / config |
|---|---|---|---|---|---|
| **Raycast** extensions | One Node process, one worker thread (V8 isolate) per extension ([blog][rc-blog]) | TypeScript/React ([FAQ][rc-faq]) | JSON-RPC over stdio. Render tree as JSON, diffed with JSON Patch ([blog][rc-blog]) | `List.Item` with built-in fuzzy filter on title and keywords, or `filtering={false}` ([List][rc-list]). Root search: alias, then fuzzy score, then per-query frecency ([manual][rc-manual]) | `package.json` manifest with commands, modes, preferences and arguments ([manifest][rc-manifest]). Store via PR to `raycast/extensions` plus review ([publish][rc-publish]) |
| **Raycast** script commands | Process per run | Any language with a shebang (bash, Python, Swift, Ruby, AppleScript, JS, PHP, C# templates) ([templates][rc-sc-templates]) | `# @raycast.*` comment metadata. Output is stdout text, not items ([README][rc-sc-readme], [modes][rc-sc-modes]) | No result list. Output modes are `fullOutput`, `compact`, `silent`, `inline` | You add a "Script Directory" in preferences ([README][rc-sc-readme]) |
| **Alfred** workflows (Script Filter) | Process per keystroke, or once with "Alfred filters results" ([Script Filter][al-sf]) | Built-in macOS interpreters, or "External Script" with any shebang ([Script Filter][al-sf]) | Query in argv. JSON on stdout ([JSON][al-json]) | Alfred learns per `uid`. `skipknowledge` keeps script order ([JSON][al-json]) | `.alfredworkflow` import, Gallery. Needs the Powerpack ([Workflows][al-wf]) |
| **Ulauncher** | Separate long-lived process per extension, not sandboxed ([IPC][ul-ipc]) | Python (`ulauncher.api`) ([tutorial][ul-tut]) | Newline-delimited JSON over a Unix `socketpair`, bidirectional, streaming ([IPC][ul-ipc]) | `Result` items. Optional fuzzy `search_score` when `searchable` ([result.py][ul-result]) | `manifest.json` with keyword and preferences. `versions.json` maps API version to git ref ([tutorial][ul-tut]) |
| **Sol** | No plugin API. Built-in features plus Script Runner ([README][sol-readme]) | `.sh`, `.applescript` only ([scripts.store][sol-scripts]) | Fire-and-forget. `# name:` / `# icon:` comments | One item per script. Ranking is match tier, then selection count, then recency ([ui.store][sol-ui]) | Folder-watched `~/.config/sol/scripts` ([scripts.store][sol-scripts]) |
| **Flow Launcher** (Windows) | Subprocess per call for executables ([executable][fl-exe]). C#/F# plugins load as a `.dll` ([plugin.json][fl-pj]), presumably in-process (*unverified*) | C#/F#, Python, JS/TS, any binary ([plugin.json][fl-pj]) | JSON-RPC: request in argv[1], response on stdout ([executable][fl-exe], [JSON-RPC][fl-rpc]) | Plugin sets `Score` ("higher is ranked higher") ([executable][fl-exe]) | `plugin.json` manifest with `ActionKeyword` ([plugin.json][fl-pj]) |
| **PowerToys Command Palette** (Windows) | Out-of-process COM server, one per extension ([overview][cp-ext]) | .NET (WinRT API) ([overview][cp-ext]) | WinRT interfaces marshalled over COM ([overview][cp-ext]) | List, detail, form, markdown and grid pages ([overview][cp-ext]) | MSIX `appExtension` named `com.microsoft.commandpalette` ([overview][cp-ext]) |
| **Albert** (Linux/macOS) | In-process: C++ plugins, plus Python through PyBind11 ([extension][ab-ext], [python][ab-py]) | C++/Qt, Python ([extension][ab-ext]) | Direct API calls (`PluginInstance`, query handlers) | `RankedQueryHandler` is "usage-ranked". `IndexQueryHandler` matches in C++ ([extension][ab-ext]) | Plugin directories, e.g. `~/Library/Application Support/Albert/python/plugins` ([python][ab-py]) |
| **Vicinae** (Linux) | Runs Raycast-compatible extensions and script commands ([README][vc-readme]) | TS/React, scripts | Raycast-compatible. `@vicinae.*` directives, including `@vicinae.exec` ([scripts][vc-scripts]) | Not researched | Script directories scanned at startup and every 15 minutes ([scripts][vc-scripts]) |

## Raycast

**Process model.** Raycast installs a Node runtime and runs each extension in a Node worker thread. Workers are "essentially v8 isolates". Per-heap memory limits apply, and "the Node process can crash without crashing Raycast itself" ([blog][rc-blog]). The team rejected one Node process per extension as "expensive". Instead of sandboxing, they rely on all extensions being "reviewed and open source" ([blog][rc-blog]). A command is unloaded "entirely from memory" when the user pops back to root search. Going over the memory limit terminates it with an error ([lifecycle][rc-lifecycle]).

**Protocol.** JSON-RPC over "streams on the standard file descriptors", read with DispatchIO on the Swift side. Only registered messages such as `render` and `setClipboard` are allowed. A custom React reconciler serialises components into a JSON render tree. Each render is diffed with JSON Patch, gzipped above a size threshold, and mapped onto Swift view models and then AppKit ([blog][rc-blog]). The exact schema is not published (*unverified*).

**Results and ranking.** `List.Item`s are fuzzy-matched on `title` and `keywords` by default. `onSearchTextChange` implies `filtering={false}`, which hands filtering to the extension, and `throttle` debounces it ([List][rc-list]). Root search order is: exact alias, alias prefix, title fuzzy score, subtitle and keywords, then frecency learned per query. "Reset Ranking" clears it ([manual][rc-manual]). Extensions can reuse the same idea through `useFrecencySorting` ([hook][rc-frecency]).

**UI limits.** "Everything is rendered natively… There isn't any HTML or CSS involved" ([FAQ][rc-faq]).

**Discovery, install, config.** The manifest is `package.json` with `commands[]`. Each command has a `mode` of `view`, `no-view` or `menu-bar`, plus `preferences`, `arguments`, and a background `interval` (minimum one minute) ([manifest][rc-manifest]). Publishing opens a PR against `raycast/extensions`, which is reviewed before going to the Store ([publish][rc-publish]).

**Script commands (the lightweight path).** Example header from the official template ([template][rc-sc-template]):

```bash
#!/bin/bash
# @raycast.schemaVersion 1
# @raycast.title My First Script
# @raycast.mode fullOutput
# @raycast.packageName Raycast Scripts
# @raycast.icon 🤖
```

Optional `@raycast.argument1…3` add up to three inputs ([README][rc-sc-readme]); the exact argument syntax is not reproduced here. There are four output modes ([modes][rc-sc-modes]):

- `fullOutput` shows a terminal-like view.
- `compact` shows the last line in a toast.
- `silent` shows the last line in a HUD after the window closes.
- `inline` shows the first line in the item. It needs `refreshTime`, with a minimum of 10 seconds, and only the first 10 inline commands auto-refresh ([README][rc-sc-readme]).

Long-running output that produces lots of partial data is "not supported" in the non-`fullOutput` modes ([modes][rc-sc-modes]).

**A script command cannot return a list of results.** That is the main gap between script commands and extensions ([FAQ][rc-faq]).

## Alfred

**Process model and languages.** A Workflow is a graph of Triggers, Inputs, Actions and Outputs, and it requires the Powerpack ([Workflows][al-wf]). The Script Filter input runs a script for each query. You can pick a bundled interpreter, or choose "External Script" and point it at any executable with a shebang ([Script Filter][al-sf]). The query is passed "as argv", which Alfred recommends because it "doesn't require escaping". **Queue mode** either waits for the current run or terminates it on each keystroke. **Queue delay** debounces. **"Alfred filters results"** runs the script once and lets Alfred filter its output, which is "highly efficient" ([Script Filter][al-sf]).

**Message shape** ([JSON][al-json]):

```json
{
  "rerun": 1.0,
  "skipknowledge": false,
  "cache": { "seconds": 30, "loosereload": true },
  "variables": { "session": "abc" },
  "items": [{
    "uid": "rex-session-work",
    "title": "work",
    "subtitle": "3 windows · attached",
    "arg": "work",
    "autocomplete": "work",
    "valid": true,
    "match": "work rex session",
    "icon": { "path": "icon.png" },
    "mods": { "cmd": { "arg": "kill:work", "subtitle": "Kill session" } },
    "text": { "copy": "work", "largetype": "work" },
    "quicklookurl": null
  }]
}
```

Field notes from the same page:

- `rerun` can be 0.1 to 5 seconds.
- `cache.seconds` can be 5 to 86400.
- `valid:false` makes an item non-actionable.
- `type` can be `file` or `file:skipcheck`.
- `action` overrides the Universal Action input.

**Ranking.** Alfred orders results "using what it has learned about each `uid`", so the displayed order "can differ from your script's output". To keep your own order, omit `uid` or set `skipknowledge: true`. Even then, previously learned knowledge is kept ([JSON][al-json]).

**Install and config.** You import an `.alfredworkflow` file. The import sheet shows configuration options and hotkeys. Sources are the Gallery, the forum and GitHub ([Workflows][al-wf]).

## Ulauncher

**Process model and protocol.** "Extensions run in **separate processes** as the same user as Ulauncher (not sandboxed)". They talk over a `socketpair()` whose file descriptor is passed in an environment variable. The protocol is "JSON objects separated by newlines" in both directions ([IPC][ul-ipc]). Flow: the Launcher sends the query, the extension returns items, the Launcher sends the selection event, and the extension may send new results. A handler can *yield* to stream batches that share a request id, with `append` and `final` flags. "Stale batches (a newer query has superseded this one) are dropped on both ends" ([IPC][ul-ipc]).

**Results.** `Result` has `name`, `description`, `icon`, `compact`, `wrap`, `highlightable`, `searchable` and a per-result `actions` dict ([result.py][ul-result]). `search_score` returns 0 unless `searchable` is set, in which case it fuzzy-scores `name` (weight 1.0) and `description` (weight 0.8) ([result.py][ul-result]). It is *unverified* whether results that aren't searchable keep the extension's order. That is what the code suggests. The stable docs show the older v5 API: `KeywordQueryEvent` returning `RenderResultListAction([ExtensionResultItem(...)])` ([tutorial][ul-tut]).

**Install and config.** An extension is a directory under `~/.local/share/ulauncher/extensions/` containing `manifest.json` (`required_api_version`, `preferences` with at least one `keyword`, and `options.query_debounce`, default 0.05s) and `versions.json`, which maps API versions to git branches or commits ([tutorial][ul-tut]).

**Pain point.** API versions are pinned through `versions.json`, so authors have to maintain one branch per API. The main branch's legacy shims (`warn_legacy_api`) show active API churn ([ExtensionResultItem.py][ul-legacy]).

## Sol

Sol has **no plugin API**. Features are built into a React Native macOS app with Swift native modules ([README][sol-readme]). Its "Script Runner" reads `~/.config/sol/scripts`, watches the folder, and accepts only `.sh` and `.applescript` files (wider extensions are commented out). It parses `# name:` and `# icon:` comments, and runs each script fire-and-forget, showing errors as a toast ([scripts.store][sol-scripts]).

Ranking in [ui.store][sol-ui] uses MiniSearch with a name boost, prefix and fuzzy matching. It then sorts by:

1. Match tier: exact, prefix, word-prefix, substring, fuzzy. The comment says usage history "can only reorder items of comparable match quality".
2. Whether the item was ever selected.
3. Score.
4. Last-selected timestamp.
5. Selection count.

This is a simple, directly reusable ranking design for a Swift Launcher.

## Other notable launchers

**Flow Launcher.** The cleanest JSON-over-process protocol. For an executable plugin, Flow passes `{"method":"query","parameters":["search text"]}` as **argv[1]**, reads `{"result":[{"Title","SubTitle","IcoPath","Score","JsonRPCAction":{"method","parameters","dontHideAfterAction"},"ContextData"}]}` from stdout, and the process "runs when called and then exits" ([executable][fl-exe]). If the action method doesn't start with `Flow.Launcher.`, it is sent back to the plugin as a new call. `context_menu` takes `ContextData`. "Only write JSON-RPC responses to stdout… Flow can treat output on **stderr** as an error" ([executable][fl-exe]). The plugin can call back into the host with methods such as `Flow.Launcher.ChangeQuery` ([JSON-RPC][fl-rpc]).

**PowerToys Command Palette.** PowerToys Run's successor ([Run][pt-run]) moved to extensions as "standalone .NET applications… Each extension runs in its own process", served as out-of-process COM and discovered through the package catalog ([overview][cp-ext]). PowerToys Run documents a user-tunable "Selected item weight" for usage ranking, and warns that some activation characters conflict between plugins ([Run][pt-run]).

**Albert.** Plugins are C++ or Python, and the Python API is "a limited subset of the native API". Python is bound with PyBind11 and limited by the GIL. The docs warn "Do not block" in `handleGlobalQuery` and recommend `IndexQueryHandler`, which runs in C++ ([python][ab-py], [extension][ab-ext]). This is the in-process risk in practice: a slow plugin lags the whole Launcher.

**Vicinae.** Shows that a protocol can become an ecosystem. It runs Raycast-compatible React extensions, including from the Raycast store, and "mostly compatible" script commands. It adds `@vicinae.exec` for a custom command line ([README][vc-readme], [scripts][vc-scripts]).

## Cross-cutting pain points

1. **Per-keystroke process spawning.** Every spawn-per-query design adds debounce or cancellation knobs: Alfred queue mode and delay ([Script Filter][al-sf]), Ulauncher `query_debounce` ([tutorial][ul-tut]), Raycast `throttle` ([List][rc-list]), and Ulauncher's stale-batch dropping ([IPC][ul-ipc]).
2. **Learned ranking surprises authors.** Alfred documents that `uid` learning reorders output and persists even with `skipknowledge` ([JSON][al-json]). Raycast ships "Reset Ranking" ([manual][rc-manual]). Sol limits usage reordering to items in the same match tier ([ui.store][sol-ui]).
3. **Isolation versus cost.** Raycast weighed per-process isolation against expense and chose worker threads plus review ([blog][rc-blog]). Microsoft went fully out-of-process ([overview][cp-ext]). Albert's in-process Python can stall the UI ([python][ab-py]).
4. **stdout hygiene.** Stray output breaks the protocol (Flow's stderr warning, [executable][fl-exe]). Raycast notes chatty tools like `zip` break non-`fullOutput` modes ([modes][rc-sc-modes]).
5. **API churn and versioning.** Ulauncher's `versions.json` and its legacy shims ([tutorial][ul-tut], [legacy][ul-legacy]). Raycast's ESM migration ([FAQ][rc-faq]).
6. **Script-only systems can't return lists.** Raycast script commands and Sol scripts have no result items. Alfred and Flow do.

## Trade-offs for kuzamil

Context: kuzamil is a personal Launcher. Its UI is a Reveal that grows out of an Origin at the Notch, and that animation must not stutter. The first Plugin wraps `rex`. `rex` already emits machine-readable output: `rex ls --json` lists sessions, `rex events --json` streams "one line per event… flushed after every event", and `rex api list|describe|call` exposes a typed control API (verified locally with `rex --help`, `rex ls --help`, `rex events --help` and `rex api --help`).

**Option A: in-process Swift `Plugin` protocol.** A protocol along the lines of `func results(for query: Query) async throws -> [PluginResult]` and `func perform(_ action: PluginAction) async throws`. The Rex Plugin would be a Swift module that runs `rex ls --json` through `Process` and decodes the output with `Codable`.

- Pros:
  - No IPC layer or manifest format to design.
  - Type-checked results.
  - Structured concurrency gives cancellation for free: cancel the query's `Task` and terminate the `Process`. That is the same idea as Alfred's "terminate previous" and Ulauncher's stale-batch drop.
  - Easy to unit-test with a fake `rex` runner.
  - The Launcher keeps ranking: fuzzy match tier, then usage keyed by a stable ID, as in Sol and Alfred.
- Cons:
  - Adding a Plugin means recompiling.
  - A Plugin that blocks the main actor could stall the Reveal (Albert's warning).
  - A crash takes down the Launcher.
- For one author and one Plugin, the cost of adding a Plugin is close to zero. The crash risk is mostly in the `rex` process, which is already out-of-process.

**Option B: external executable protocol (Alfred Script Filter / Flow executable style).** The Launcher spawns `kuzamil-rex <query>` and reads `{"items":[…]}` from stdout.

- Pros:
  - Plugins in any language, hot-addable from a folder (Sol and Raycast script directories).
  - Crash isolation.
  - Proven, tiny message shape.
- Cons:
  - The Rex Plugin would be a process spawning another process (`rex`), which doubles spawn latency on every keystroke.
  - You need a manifest, discovery, stdout hygiene, timeouts and debounce knobs (pain points 1 and 4).
  - Actions need either a second call convention (Flow's `JsonRPCAction` round-trip) or a set of built-in verbs.
  - Error reporting is harder.
- Its advantages pay off mainly once there are third-party or non-Swift authors, which a personal Launcher doesn't have yet.

**Option C: long-lived JSON-lines child process (Ulauncher / Raycast style).** This gives the best latency and streaming among the external designs, but it means building a process supervisor and a bidirectional protocol. That is overkill for v1.

**Recommended direction.** Choose **Option A for v1**, with three choices that keep Option B cheap later:

1. Make `PluginResult` a `Codable` struct shaped like Script Filter items: `id` (like `uid`), `title`, `subtitle`, `autocomplete`, `isActionable` (like `valid`), `icon`, an optional `matchText` (like `match`), and per-modifier alternate actions (like `mods`). Then a future `ExternalExecutablePlugin: Plugin` adapter only has to decode `{"items":[…]}` from stdout.
2. Keep ranking in the Launcher, not in Plugins. Apply fuzzy match tiers, then usage learned on `PluginResult.id`, scoped per query like Raycast's. Add an opt-out flag equivalent to `skipknowledge` for Plugins whose order is meaningful.
3. Plugins run off the main actor. Each query gets a cancellable `Task`, and the Rex Plugin terminates its `Process` on cancellation. The Launcher applies a short debounce and never blocks the Reveal on a Plugin.

## Possible follow-ups

- **Call the Rex server API directly.** `rex api` and `rex events --json` suggest the Rex Plugin could keep a live session list by subscribing to events instead of spawning `rex ls` on every keystroke. It could even talk to the server's control API without the CLI. Worth a spike.
- **Usage-learning store.** Decide how to key it (`Plugin` ID plus result ID) and whether to scope it per query.

## Sources

- [rc-blog]: https://www.raycast.com/blog/how-raycast-api-extensions-work
- [rc-lifecycle]: https://developers.raycast.com/information/lifecycle
- [rc-manifest]: https://developers.raycast.com/information/manifest
- [rc-list]: https://developers.raycast.com/api-reference/user-interface/list
- [rc-frecency]: https://developers.raycast.com/utilities/react-hooks/usefrecencysorting
- [rc-faq]: https://developers.raycast.com/faq
- [rc-publish]: https://developers.raycast.com/basics/publish-an-extension
- [rc-manual]: https://manual.raycast.com/search-bar
- [rc-sc-readme]: https://github.com/raycast/script-commands/blob/master/README.md
- [rc-sc-modes]: https://github.com/raycast/script-commands/blob/master/documentation/OUTPUTMODES.md
- [rc-sc-templates]: https://github.com/raycast/script-commands/tree/master/templates
- [rc-sc-template]: https://github.com/raycast/script-commands/blob/master/templates/script-command.template.sh
- [al-wf]: https://www.alfredapp.com/help/workflows/
- [al-sf]: https://www.alfredapp.com/help/workflows/inputs/script-filter/
- [al-json]: https://www.alfredapp.com/help/workflows/inputs/script-filter/json/
- [ul-ipc]: https://github.com/Ulauncher/Ulauncher/blob/main/docs/architecture/extension-ipc.md
- [ul-result]: https://github.com/Ulauncher/Ulauncher/blob/main/ulauncher/internals/result.py
- [ul-legacy]: https://github.com/Ulauncher/Ulauncher/blob/main/ulauncher/api/shared/item/ExtensionResultItem.py
- [ul-tut]: https://docs.ulauncher.io/en/stable/extensions/tutorial.html
- [sol-readme]: https://github.com/ospfranco/sol/blob/main/README.md
- [sol-scripts]: https://github.com/ospfranco/sol/blob/main/src/stores/scripts.store.tsx
- [sol-ui]: https://github.com/ospfranco/sol/blob/main/src/stores/ui.store.tsx
- [fl-exe]: https://github.com/Flow-Launcher/docs/blob/main/develop-executable-plugins.md
- [fl-rpc]: https://github.com/Flow-Launcher/docs/blob/main/json-rpc.md
- [fl-pj]: https://github.com/Flow-Launcher/docs/blob/main/plugin.json.md
- [cp-ext]: https://learn.microsoft.com/en-us/windows/powertoys/command-palette/extensibility-overview
- [pt-run]: https://learn.microsoft.com/en-us/windows/powertoys/run
- [ab-ext]: https://albertlauncher.github.io/extension/
- [ab-py]: https://albertlauncher.github.io/extension/python/
- [vc-readme]: https://github.com/vicinaehq/vicinae/blob/main/README.md
- [vc-scripts]: https://docs.vicinae.com/scripts/getting-started

[rc-blog]: https://www.raycast.com/blog/how-raycast-api-extensions-work
[rc-lifecycle]: https://developers.raycast.com/information/lifecycle
[rc-manifest]: https://developers.raycast.com/information/manifest
[rc-list]: https://developers.raycast.com/api-reference/user-interface/list
[rc-frecency]: https://developers.raycast.com/utilities/react-hooks/usefrecencysorting
[rc-faq]: https://developers.raycast.com/faq
[rc-publish]: https://developers.raycast.com/basics/publish-an-extension
[rc-manual]: https://manual.raycast.com/search-bar
[rc-sc-readme]: https://github.com/raycast/script-commands/blob/master/README.md
[rc-sc-modes]: https://github.com/raycast/script-commands/blob/master/documentation/OUTPUTMODES.md
[rc-sc-templates]: https://github.com/raycast/script-commands/tree/master/templates
[rc-sc-template]: https://github.com/raycast/script-commands/blob/master/templates/script-command.template.sh
[al-wf]: https://www.alfredapp.com/help/workflows/
[al-sf]: https://www.alfredapp.com/help/workflows/inputs/script-filter/
[al-json]: https://www.alfredapp.com/help/workflows/inputs/script-filter/json/
[ul-ipc]: https://github.com/Ulauncher/Ulauncher/blob/main/docs/architecture/extension-ipc.md
[ul-result]: https://github.com/Ulauncher/Ulauncher/blob/main/ulauncher/internals/result.py
[ul-legacy]: https://github.com/Ulauncher/Ulauncher/blob/main/ulauncher/api/shared/item/ExtensionResultItem.py
[ul-tut]: https://docs.ulauncher.io/en/stable/extensions/tutorial.html
[sol-readme]: https://github.com/ospfranco/sol/blob/main/README.md
[sol-scripts]: https://github.com/ospfranco/sol/blob/main/src/stores/scripts.store.tsx
[sol-ui]: https://github.com/ospfranco/sol/blob/main/src/stores/ui.store.tsx
[fl-exe]: https://github.com/Flow-Launcher/docs/blob/main/develop-executable-plugins.md
[fl-rpc]: https://github.com/Flow-Launcher/docs/blob/main/json-rpc.md
[fl-pj]: https://github.com/Flow-Launcher/docs/blob/main/plugin.json.md
[cp-ext]: https://learn.microsoft.com/en-us/windows/powertoys/command-palette/extensibility-overview
[pt-run]: https://learn.microsoft.com/en-us/windows/powertoys/run
[ab-ext]: https://albertlauncher.github.io/extension/
[ab-py]: https://albertlauncher.github.io/extension/python/
[vc-readme]: https://github.com/vicinaehq/vicinae/blob/main/README.md
[vc-scripts]: https://docs.vicinae.com/scripts/getting-started
