// PROTOTYPE — throwaway. Three Reveal variants from the Notch, switchable from the HUD panel at the bottom of the screen.
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // agent app: no Dock icon, never activates
let delegate = AppDelegate()
app.delegate = delegate
app.run()
