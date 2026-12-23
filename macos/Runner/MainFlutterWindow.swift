import Cocoa
import Carbon.HIToolbox
import FlutterMacOS

#if ALLIUM_SMOKE
private final class EventProbe: NSView {
  var clicks = 0
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) { clicks += 1 }
  override func mouseUp(with event: NSEvent) {}
}
#endif

class MainFlutterWindow: NSWindow, NSDraggingDestination, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
  private var services: AppleServices!
  private var status: NSStatusItem?
  private var hotKey: EventHotKeyRef?
  private var handler: EventHandlerRef?
  private var sharing: NSSharingServicePicker?
  private var service: NSSharingService?
  private var mouseDownEvent: NSEvent?
  private var focusGeneration = 0
  private var statusMenuOpen = false

  #if ALLIUM_SMOKE || ALLIUM_ACCEPTANCE
  private let board = NSPasteboard.withUniqueName()
  private var testToggles = 0
  private var hiddenRun: Bool {
    #if ALLIUM_SMOKE
    return true
    #else
    return ProcessInfo.processInfo.environment["ALLIUM_CHECK_LAUNCH"] == "1"
    #endif
  }
  override var canBecomeKey: Bool { !hiddenRun && super.canBecomeKey }
  override var canBecomeMain: Bool { !hiddenRun && super.canBecomeMain }
  override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
    super.order(hiddenRun ? .out : place, relativeTo: otherWin)
  }
  #else
  private var hiddenRun: Bool { false }
  private var board: NSPasteboard { .general }
  #endif

  override func awakeFromNib() {
    #if ALLIUM_SMOKE || ALLIUM_ACCEPTANCE
    if hiddenRun {
      NSApp.setActivationPolicy(.prohibited)
      guard NSApp.activationPolicy() == .prohibited, !NSApp.isActive else { exit(3) }
      FileHandle.standardError.write(Data("ALLIUM_HEADLESS_ORDER_SUPPRESSED\n".utf8))
    }
    #endif
    styleMask.insert(.fullSizeContentView)
    styleMask.remove(.miniaturizable)
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    titlebarSeparatorStyle = .none
    for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      standardWindowButton(button)?.isHidden = true
    }
    hasShadow = true
    level = .floating
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    isReleasedWhenClosed = false
    let controller = FlutterViewController()
    contentViewController = controller
    setContentSize(NSSize(width: 380, height: 548))
    contentMinSize = NSSize(width: 340, height: 400)
    center()
    title = "Allium"
    RegisterGeneratedPlugins(registry: controller)
    services = AppleServices(controller.engine.binaryMessenger)
    services.channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      self.services.handle(call, result: result) { self.handle(call, result: result) }
    }
    registerForDraggedTypes([.fileURL])
    super.awakeFromNib()
    #if ALLIUM_SMOKE || ALLIUM_ACCEPTANCE
    // Flutter starts its engine on viewWillAppear, which ordering out skips.
    if hiddenRun { controller.viewWillAppear() }
    #endif
  }

  private static func menuBarIcon() -> NSImage {
    // Draw one petal from assets/allium-black.svg six times around its center.
    let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
      guard let context = NSGraphicsContext.current?.cgContext else { return false }
      context.saveGState()
      defer { context.restoreGState() }
      context.translateBy(x: rect.midX, y: rect.midY)
      context.scaleBy(x: rect.width / 256, y: rect.height / 256)
      context.setFillColor(NSColor.black.cgColor)
      context.fillEllipse(in: CGRect(x: -22, y: -22, width: 44, height: 44))
      for _ in 0..<6 {
        context.move(to: CGPoint(x: 0, y: 35))
        context.addCurve(to: CGPoint(x: 0, y: 115),
                         control1: CGPoint(x: 37, y: 63), control2: CGPoint(x: 35, y: 96))
        context.addCurve(to: CGPoint(x: 0, y: 35),
                         control1: CGPoint(x: -35, y: 96), control2: CGPoint(x: -37, y: 63))
        context.fillPath()
        context.rotate(by: .pi / 3)
      }
      return true
    }
    icon.isTemplate = true
    return icon
  }

  private func installMenu() {
    if status != nil { return }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = Self.menuBarIcon()
    item.button?.toolTip = "Allium"
    item.button?.target = self
    item.button?.action = #selector(statusPressed(_:))
    item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
    status = item
    if installHandler(), RegisterEventHotKey(UInt32(kVK_ANSI_Q), UInt32(controlKey | optionKey),
        EventHotKeyID(signature: 0x414C4C49, id: 1), GetApplicationEventTarget(), 0, &hotKey) == noErr {
      item.button?.toolTip = "Allium  ⌃⌥Q"
    }
  }

  private func installHandler() -> Bool {
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let installed = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
      guard let context, let event else { return OSStatus(eventNotHandledErr) }
      var id = EventHotKeyID()
      let error = GetEventParameter(event, EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
      guard error == noErr, id.signature == 0x414C4C49, id.id == 1 else { return OSStatus(eventNotHandledErr) }
      Unmanaged<MainFlutterWindow>.fromOpaque(context).takeUnretainedValue().toggleInbox()
      return noErr
    }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    return installed == noErr
  }

  deinit {
    #if ALLIUM_SMOKE || ALLIUM_ACCEPTANCE
    board.releaseGlobally()
    #endif
    if let handler { RemoveEventHandler(handler) }
    if let hotKey { UnregisterEventHotKey(hotKey) }
    if let status { NSStatusBar.system.removeStatusItem(status) }
  }

  @objc private func statusPressed(_ button: NSStatusBarButton) {
    guard NSApp.currentEvent?.type == .rightMouseDown else { toggleInbox(); return }
    statusMenuOpen = true
    defer { statusMenuOpen = false }
    let menu = NSMenu()
    menu.addItem(withTitle: "Quit Allium", action: #selector(NSApplication.terminate(_:)),
                 keyEquivalent: "q").target = NSApp
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
  }

  private var presenting: Bool {
    attachedSheet != nil || NSApp.modalWindow != nil || sharing != nil || service != nil || statusMenuOpen
  }

  func showInbox() {
    guard !hiddenRun else { return }
    focusGeneration &+= 1
    NSApp.activate(ignoringOtherApps: true)
    if let panel = attachedSheet ?? NSApp.modalWindow {
      panel.makeKeyAndOrderFront(nil)
      return
    }
    makeKeyAndOrderFront(nil)
    // Keep an existing Flutter text responder (including composition) intact.
    if firstResponder == nil || firstResponder === self {
      makeFirstResponder(contentViewController)
    }
  }

  private func hideInbox() {
    guard !presenting else { return }
    focusGeneration &+= 1
    orderOut(nil)
  }

  private func toggleInbox() {
    guard !presenting else { return }
    #if ALLIUM_SMOKE || ALLIUM_ACCEPTANCE
    if hiddenRun { testToggles += 1; orderOut(nil); return }
    #endif
    if isKeyWindow && isVisible { hideInbox() } else { showInbox() }
  }

  override func becomeKey() {
    focusGeneration &+= 1
    super.becomeKey()
  }

  override func resignKey() {
    super.resignKey()
    guard !hiddenRun, isVisible, !presenting, let services else { return }
    focusGeneration &+= 1
    let generation = focusGeneration
    services.channel.invokeMethod("canHideOnBlur", arguments: nil) { [weak self] answer in
      guard let self, answer as? Bool == true, self.focusGeneration == generation,
            self.isVisible, !self.isKeyWindow, NSApp.keyWindow == nil else { return }
      self.hideInbox()
    }
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
       event.charactersIgnoringModifiers?.lowercased() == "w", !presenting {
      hideInbox()
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  override func close() { hideInbox() }
  override func performClose(_ sender: Any?) { hideInbox() }

  override func sendEvent(_ event: NSEvent) {
    if event.type == .leftMouseDown { mouseDownEvent = event }
    if event.type == .leftMouseUp { mouseDownEvent = nil }
    super.sendEvent(event)
  }

  func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
    sharing = nil
    self.service = service
  }

  func sharingServicePicker(_ picker: NSSharingServicePicker,
                            delegateFor service: NSSharingService) -> NSSharingServiceDelegate? { self }

  func sharingService(_ sender: NSSharingService, didShareItems items: [Any]) { service = nil }
  func sharingService(_ sender: NSSharingService, didFailToShareItems items: [Any], error: Error) {
    service = nil
  }

  private func paths(_ board: NSPasteboard) -> [String] {
    let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    return urls.filter { $0.isFileURL }.map(\.path)
  }

  func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    paths(sender.draggingPasteboard).isEmpty ? [] : .copy
  }

  func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    importDrop(sender.draggingPasteboard)
  }

  private func importDrop(_ source: NSPasteboard) -> Bool {
    let files = paths(source)
    if files.isEmpty { return false }
    services.channel.invokeMethod("droppedFiles", arguments: files)
    return true
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "deviceName": result(Host.current().localizedName ?? "Mac")
    case "initImports":
      if !hiddenRun { installMenu() }
      result(nil)
    case "showFloatingWindow": showInbox(); result(nil)
    case "toggleFloatingWindow": toggleInbox(); result(nil)
    case "hideFloatingWindow": hideInbox(); result(nil)
    case "dragFloatingWindow":
      if !hiddenRun, !presenting, let event = mouseDownEvent {
        mouseDownEvent = nil
        performDrag(with: event)
      }
      result(nil)
    #if ALLIUM_ACCEPTANCE
    case "acceptanceCheck":
      guard Bundle.main.bundleIdentifier?.hasPrefix("dev.nekoium.allium.acceptance.") == true,
            !hiddenRun || (!isVisible && !isKeyWindow) else { result(AppleServices.failure("profile")); return }
      result(hiddenRun)
    #endif
    #if ALLIUM_SMOKE
    case "smokeReady": result(hiddenRun && !isVisible && !isKeyWindow)
    case "smokeEvents":
      guard hiddenRun, NSApp.activationPolicy() == .prohibited, !NSApp.isActive,
            status == nil, hotKey == nil, handler == nil, hasShadow, level == .floating,
            titleVisibility == .hidden, styleMask.contains(.fullSizeContentView),
            collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]),
            let commandW = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: windowNumber, context: nil,
              characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: UInt16(kVK_ANSI_W)),
            performKeyEquivalent(with: commandW) else { result(AppleServices.failure("panel")); return }
      close()
      showInbox()
      let previous = frame
      setContentSize(NSSize(width: 434, height: 600))
      guard frame != previous, !isVisible, !isKeyWindow, installHandler(),
            let path = call.arguments as? String else { result(AppleServices.failure("window")); return }
      setFrame(previous, display: false)
      let probe = EventProbe(frame: NSRect(x: 10, y: 10, width: 32, height: 32))
      contentView?.addSubview(probe)
      defer { probe.removeFromSuperview() }
      var route = "sendEvent"
      for kind: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
        guard let mouse = NSEvent.mouseEvent(with: kind, location: probe.convert(NSPoint(x: 4, y: 4), to: nil),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1) else {
          result(AppleServices.failure("mouse")); return
        }
        sendEvent(mouse)
        // AppKit can discard mouse events for ordered-out windows. Keep the
        // window hidden and explicitly exercise hit testing and the responder.
        if kind == .leftMouseDown && probe.clicks == 0 {
          guard let hit = contentView?.hitTest(mouse.locationInWindow), hit === probe else {
            result(AppleServices.failure("hitTest")); return
          }
          route = "hitTest-responder"
          hit.mouseDown(with: mouse)
        } else if kind == .leftMouseUp && route == "hitTest-responder" {
          probe.mouseUp(with: mouse)
        }
      }
      guard probe.clicks == 1, !isVisible, !isKeyWindow, !NSApp.isActive else { result(AppleServices.failure("click")); return }
      var event: EventRef?
      var token = EventHotKeyID(signature: 0x414C4C49, id: 1)
      guard CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed),
                        GetCurrentEventTime(), 0, &event) == noErr, let event else {
        result(AppleServices.failure("event")); return
      }
      defer { ReleaseEvent(event) }
      let drop = NSPasteboard.withUniqueName()
      defer { drop.releaseGlobally() }
      guard SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              MemoryLayout<EventHotKeyID>.size, &token) == noErr,
            SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr,
            testToggles == 1, !isVisible, !isKeyWindow, !importDrop(drop),
            drop.writeObjects([URL(fileURLWithPath: path) as NSURL]), importDrop(drop) else {
        result(AppleServices.failure("events")); return
      }
      result("ALLIUM_WINDOW_OK hidden floating spaces shadow cmd-w close resize mouse=\(route) Carbon-local drop-board")
    #endif
    case "openSettings":
      guard !hiddenRun else { result(AppleServices.failure("hidden")); return }
      NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
      result(nil)
    case "chooseFolder":
      guard !hiddenRun else { result(AppleServices.failure("hidden")); return }
      let panel = NSOpenPanel()
      panel.canChooseDirectories = true
      panel.canCreateDirectories = true
      panel.canChooseFiles = false
      panel.beginSheetModal(for: self) { response in
        guard response == .OK, let url = panel.url else { result(nil); return }
        self.services.select(url, result: result)
      }
    case "clipboardFiles": result(paths(board))
    case "clipboardSequence": result(board.changeCount)
    case "copyFile":
      guard let args = call.arguments as? [String: Any], let path = args["path"] as? String,
            args["sequence"] as? Int == board.changeCount else {
        result(AppleServices.failure("clipboard")); return
      }
      let url = URL(fileURLWithPath: path)
      let writer: NSPasteboardWriting
      if args["image"] as? Bool == true, let image = NSImage(contentsOf: url) { writer = image }
      else { writer = url as NSURL }
      board.clearContents()
      result(board.writeObjects([writer]) ? nil : AppleServices.failure("clipboard"))
    case "share":
      guard !hiddenRun, !presenting, let view = contentView, let args = call.arguments as? [String: String] else {
        result(AppleServices.failure("share")); return
      }
      var items: [Any] = []
      if let path = args["path"] { items.append(URL(fileURLWithPath: path)) }
      if let text = args["text"] { items.append(text) }
      sharing = NSSharingServicePicker(items: items)
      sharing?.delegate = self
      sharing?.show(relativeTo: view.bounds, of: view, preferredEdge: .maxX)
      result(nil)
    case "openDownload":
      guard !hiddenRun else { result(AppleServices.failure("hidden")); return }
      NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: call.arguments as! String)])
      result(nil)
    default: result(FlutterMethodNotImplemented)
    }
  }
}
