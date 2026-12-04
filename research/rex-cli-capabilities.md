# What the Rex CLI can do for a Plugin

Research for [#3](https://github.com/jgarcia/kuzamil/issues/3). Investigated 2026-12-04 against
`rex 0.1.0-preview.20` (commit `e33d248`, API revision 16) and Claude Code v2.1.337 on macOS.

## Sources

- **[skill]** `rex skill show`: the agent guide Rex ships with the CLI.
- **[help]** `rex --help` and `rex <cmd> --help` for `new`, `run`, `split`, `capture`, `events`, `wait`, `send`, `focus`, `do`, `actions`, `api`.
- **[api]** `rex api list`, `rex api describe data.connect --json`, and `rex block inspect <block> --json`. The last one returns the terminal block's methods and events with their JSON Schemas.
- **[docs]** <https://www.superlogical.com/rex/docs/llms-full.txt>, mainly *Program Status Protocol* (`/build/program-status`) and *Server API Methods* (`/reference/api`).
- **[test]** Hands-on runs in a throwaway session called `kuzamil-research-tmp`, which was killed afterwards. The user's session was only read.

## Terminology

Rex uses different names from the issue: tab = **window**, pane = **block**, and the Rex app on a Mac = **client** [skill]. A **host** is another machine running a Rex server, which the CLI reaches with `-S HOST` [skill].

## Capabilities

| Need | Possible? | How | Source |
| --- | --- | --- | --- |
| List sessions | Yes, as JSON | `rex ls --json` returns `{sessions:[{session_id,label}]}` | help, test |
| List tabs and panes, with layout | Yes, as JSON | `rex session inspect S --json` gives `active_window_id`, plus each window's `focused_block_id` and layout tree. `rex window ls` and `rex block ls -s S --json` give flat lists. | skill, test |
| Identify the caller | Yes | `rex whoami --json`. Inside Rex the env vars `REX_SESSION` and `REX_BLOCK` are also set. | skill, test |
| Focus a tab or pane **within the session state** | Yes | `rex focus -s S <block\|window\|N\|direction>` | help |
| Bring a session to the front **in the Rex app** | Yes, with conditions | `rex -C CLIENT do session.select session_id=S [window_id=W]`. This needs the app's *Remote Control* setting, which is **off by default**, and the app must be open. Not exercised, so the user's view was left alone. | skill |
| Create a session | Yes | `rex new LABEL [-c DIR] [--json] [-- CMD]` returns `.session_id` and `.initial_windows[0].block_ids`. It does **not** show the session in the app. | skill, test |
| Create a pane or tab and run a command | Yes | `rex run -s S [--split=right] --label L --keep-open --focus=false --json -- CMD` returns `.block_ids[0]`. `--wait` blocks until the command exits and returns its exit code. Commands run in the login-shell environment. Add `--interactive` to also read `~/.zshrc`. | help, test |
| Type into a pane | Yes | `rex send TEXT` sends exact text. `rex send-key enter\|ctrl+c\|down…` sends keys. | help, test |
| Read a pane's output | Yes, as a **snapshot** | `rex capture -s S -b B --trim --unwrap [--format=text\|html\|vt]` returns the screen plus the whole scrollback, up to about 64 MiB. The `format` block method can also page large output (`max_bytes` and `blob_read`). | help, api, test |
| Stream output from the CLI | **No** | `rex events` sends **no output-text events**. Block events are `process_changed`, `child_exited`, `title_changed`, `program_status_changed`, `bell`, `desktop_notification`, `progress_report`, `pwd_changed`, `ports_changed`, `clipboard_written`, `url_clicked`, `size_changed`, and `selection_copied`. | api, test |
| Stream output at all | Only through the server API | `data.connect` returns a single-use ticket for a WebSocket at `/api/data` (subprotocol `rex.data.terminal.v1`). The connection must first attach with `session.attach` or `session.bootstrap`. The wire format of `rex.data.terminal.v1` is **not publicly documented**. | api, docs |
| Know when a command ends | Yes | `rex wait -s S B [--for 30s] --json` returns the exit code. The `child_exited` event and `rex block call … process` (`last_exit`) also report it. | help, test |
| Start `claude` with a prompt | Yes | `rex run -s S -c DIR --keep-open --focus=false --json -- claude 'PROMPT'`. Tested. | test |
| Know Claude's state | **Yes, structured** | Claude Code reports **OSC 7501 Program Status** itself. `rex block call -s S -b B program_status` returns `{state: idle\|working\|done\|blocked\|error, kind: permission\|question\|auth, msg, app:"claude-code"}`. Each change also arrives as a `program_status_changed` event on `rex events -s S --json`. | docs, api, test |
| Remote machines | Yes | `rex hosts check --json`, then add `-S HOST` to any command. One host (`gallifrey`) was reachable here. | skill, test |
| Scripting and events in-process | Yes | `rex do script.lua` with `rex.on` handlers runs as a long-lived listener. `rex api call METHOD JSON` reaches the full API. | help |

## Latency (local Unix socket, warm, M-series Mac)

Each measurement is the full time for one CLI process, from spawn to exit [test]:

| Call | Time |
| --- | --- |
| `rex ls --json`, `whoami --json`, `session inspect`, `block ls` | 15–22 ms |
| `rex capture --trim` (small pane) | 18–20 ms |
| `rex block call … process` / `program_status` | 18–20 ms |
| `rex new --json` | ~35 ms |
| `rex run --json` (returns after the pane is created) | ~35 ms |
| `rex run --wait -- true` (whole run) | ~35 ms |

Listing sessions on every keystroke in the Launcher is cheap. Polling `capture` and `program_status` for one pane at 2–4 Hz also costs very little.

## Observations from running Claude in a pane [test]

1. **Claude uses the alternate screen.** While it runs, `modes.screen == "alternate"`. The `capture` command then returns **only the visible grid**, with no scrollback, because the alternate screen has none [skill]. A long answer that scrolls off the screen cannot be captured.
2. **A pane with no viewer is 80×24.** A block that no client has shown has `owner: null` and defaults to 80 columns by 24 rows. The `resize` block method (`rex block call … resize '{"columns":120,"rows":50}'`) applied at once, and the capture grew to 50 lines. A larger grid is therefore one way to get more text from a capture.
3. **First run in a new directory blocks on a trust prompt.** Claude asks whether to trust the folder before doing anything. `program_status` reported this as `blocked`/`permission`/`"trust this folder"`, so a Plugin can detect the prompt and ask the user to answer it.
4. **Status transitions came through.** The observed sequence was `idle` → `working` → `done`, about 2.5 s for a trivial prompt. The `title_changed` event also carried a session title Claude generated ("Pong reply").
5. **`claude -p` works in a normal pane.** With `claude -p 'PROMPT'` (print mode), the output stays on the primary screen, so `capture` returns all of it with scrollback, and `run --wait` returns the exit code. That run is not an interactive Claude session, though.
6. **Rex hooks into Claude Code already.** Rex installs a `SessionStart` hook into Claude Code (`rex __internal session-start --agent claude`, see `rex skill status`), and Rex can resume Claude Code panes after a restart [docs].

## Limits that affect showing Claude's output in the Launcher

- **No push stream from the CLI.** Output has to be polled with `capture`. Events can tell the Plugin *when* to poll, for example on `program_status_changed`, `title_changed`, or `child_exited`.
- **Interactive `claude` captures are screen-sized.** They include the TUI chrome: banner, input box, and footer. To show the answer, the Launcher must either show the screen as it is (`--format=html` keeps styling) or remove the chrome itself, which is fragile.
- **True streaming needs the undocumented data protocol.** It would mean speaking the server's WebSocket protocol (`data.connect` and `rex.data.terminal.v1`) directly from Swift and parsing VT output, which effectively means embedding a terminal emulator.
- **Bringing Rex to the front needs Remote Control.** That setting must be turned on in the Rex app.
- **Rex is a preview release.** The skill says `rex resize` and `rex block new` are not implemented in this version, and the API may change between previews.

## Implications

A Plugin built on `Process`-spawned `rex` calls is practical. It can list, focus, create, run, send input, snapshot output, wait, and subscribe to events through a long-lived `rex events --json` process that writes newline-delimited JSON. Every one-off call takes about 20–35 ms.

For Claude, the **most reliable signal is OSC 7501 program status**, not screen text. The Launcher can show reliable state (working, needs permission, done) and the title, then a capture of the screen.

To show Claude's full answer as text, options outside Rex are worth comparing, such as `claude -p --output-format stream-json` in a Rex pane writing to a file, or reading Claude's own transcript. Screen-scraping the TUI is the weaker option.
