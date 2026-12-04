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
An add-on that contributes commands or results to the **Launcher**; one that talks to another application (such as Rex) is still just a **Plugin**.
_Avoid_: Connector, extension, integration
