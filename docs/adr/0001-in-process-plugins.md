# Plugins run in-process for v1

Kuzamil's **Plugins** are Swift types compiled into the app and implement an async, cancellable `Plugin` protocol, rather than running as child processes that speak JSON over stdio as Raycast and Ulauncher do. v1 has three Plugins (apps, Rex, files), all written by the same person in Swift. A process boundary would bring a protocol to version, processes to supervise and IPC to debug, all for crash isolation and language freedom that v1 doesn't need. App launching is itself a built-in Plugin, so the protocol is tested from day one.

## Considered Options

- **Long-lived child process speaking JSON (Raycast, Ulauncher)**: this was the original leaning. Rejected for v1 because of the protocol and lifecycle cost.
- **Spawn a process per query and read JSON from stdout (Alfred, Flow)**: kept as a future path. `Result` is a `Codable` struct shaped like Alfred items, so an adapter Plugin that runs an executable and decodes `{"items":[…]}` can be added later without changing the model.
