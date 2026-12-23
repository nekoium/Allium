import Cocoa

// Separate process so the inbox genuinely loses application and key focus.
// Never post system input or address any other app/window.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 210, height: 90),
                      styleMask: [.titled], backing: .buffered, defer: false)
window.title = "Allium Focus Fixture"
DispatchQueue.main.async {
  app.activate(ignoringOtherApps: true)
  window.makeKeyAndOrderFront(nil)
}
Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
  if app.isActive && window.isKeyWindow {
    FileHandle.standardOutput.write(Data("key\n".utf8))
    timer.invalidate()
  }
}
Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { _ in app.terminate(nil) }
app.run()
