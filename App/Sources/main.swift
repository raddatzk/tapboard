import AppKit

// A menu bar app without a Dock icon (LSUIElement in project.yml).
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
