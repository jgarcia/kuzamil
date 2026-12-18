# Kuzamil

A keyboard-driven macOS launcher that appears from the top of the screen and can be extended to reach into other applications.

## Language

**Launcher**:
The kuzamil surface the user summons, types into, and dismisses.
_Avoid_: Palette, spotlight, bar

**Reveal**:
The animation by which the **Launcher** grows out of black from its **Origin**, and the reverse when dismissed.
_Avoid_: Popup, open animation

**Origin**:
The point on a screen the **Reveal** grows from: the **Notch** on a notched screen, otherwise the top center.
_Avoid_: Anchor

**Notch**:
The camera cutout at the top center of a MacBook Pro screen.

**Island**:
The newer MacBook camera cutout design; not yet supported, so such screens use the top-center **Origin**.
_Avoid_: Nylon, Dynamic Island

**Plugin**:
An add-on that contributes commands or results to the **Launcher**; one that talks to another application (such as Rex) is still just a **Plugin**. Any Plugin can be turned off except the built-in **Kuzamil** Plugin, which carries the app's own **Commands** (settings, quit).
_Avoid_: Connector, extension, integration

**Host**:
Another machine's Rex server that the user connects to, whose sessions the Rex **Plugin** lists alongside the local ones.
_Avoid_: Remote, server, machine

**Root**:
The **Launcher** with no **Scope** entered, where every **Plugin** may contribute **Results**.

**Scope**:
A state of the **Launcher** in which a single **Plugin** answers what the user types; Scopes are entered from a **Command** or an **Action**, and stack.
_Avoid_: Mode, context

**Command**:
A named entry a **Plugin** declares, found by its name or by other words it answers to (such as "reboot" for Restart), and picked either to run at once or to enter a **Scope**. A Command may take parameters, so an **Action** of another **Plugin** can enter its **Scope** already set up.
_Avoid_: Action, verb

**Result**:
An item shown in the **Launcher** for a query, contributed by a **Plugin**.
_Avoid_: Item, row, hit

**Action**:
What picking a **Result** does: one primary Action, plus secondary Actions reached with modifier keys.
_Avoid_: Command

**Browser Tab**:
A tab open in a web browser the user is running, shown as a **Result**. Distinct from a Rex tab, which belongs to a Rex session.
_Avoid_: Page, window, site
