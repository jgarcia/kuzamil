import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // agent app: no Dock icon, no menu bar icon
let delegate = AppDelegate()
app.delegate = delegate
app.run()
