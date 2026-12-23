import Cocoa
import Carbon.HIToolbox
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSDraggingDestination {
  private var services: AppleServices!
  private var status: NSStatusItem?
  private var hotKey: EventHotKeyRef?
  private var handler: EventHandlerRef?
  private var sharing: NSSharingServicePicker?

  #if ALLIUM_SMOKE
  override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
    super.order(.out, relativeTo: otherWin)
  }
  #endif

  override func awakeFromNib() {
    #if ALLIUM_SMOKE
    NSApp.setActivationPolicy(.prohibited)
    NSLog("ALLIUM_HEADLESS")
    #endif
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
    #if ALLIUM_SMOKE
    // Flutter starts its engine on viewWillAppear, which ordering out skips.
    controller.viewWillAppear()
    #endif
  }

  private func installMenu() {
    if status != nil { return }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let icon = NSApp.applicationIconImage.copy() as? NSImage
    icon?.size = NSSize(width: 18, height: 18)
    item.button?.image = icon
    item.button?.toolTip = "Allium"
    item.button?.target = self
    item.button?.action = #selector(toggleInbox)
    status = item
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let installed = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
      guard let context, let event else { return OSStatus(eventNotHandledErr) }
      var id = EventHotKeyID()
      let error = GetEventParameter(event, EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
      guard error == noErr, id.signature == 0x414C4C49 else { return OSStatus(eventNotHandledErr) }
      Unmanaged<MainFlutterWindow>.fromOpaque(context).takeUnretainedValue().toggleInbox()
      return noErr
    }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    if installed == noErr, RegisterEventHotKey(UInt32(kVK_ANSI_Q), UInt32(controlKey | optionKey),
        EventHotKeyID(signature: 0x414C4C49, id: 1), GetApplicationEventTarget(), 0, &hotKey) == noErr {
      item.button?.toolTip = "Allium  ⌃⌥Q"
    }
  }

  deinit {
    if let handler { RemoveEventHandler(handler) }
    if let hotKey { UnregisterEventHotKey(hotKey) }
    if let status { NSStatusBar.system.removeStatusItem(status) }
  }

  @objc private func toggleInbox() {
    guard attachedSheet == nil else { return }
    if isKeyWindow && isVisible { orderOut(nil) } else {
      NSApp.activate(ignoringOtherApps: true)
      makeKeyAndOrderFront(nil)
    }
  }

  private func paths(_ board: NSPasteboard) -> [String] {
    let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    return urls.filter { $0.isFileURL }.map(\.path)
  }

  func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    paths(sender.draggingPasteboard).isEmpty ? [] : .copy
  }

  func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    let files = paths(sender.draggingPasteboard)
    if files.isEmpty { return false }
    services.channel.invokeMethod("droppedFiles", arguments: files)
    return true
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "deviceName": result(Host.current().localizedName ?? "Mac")
    case "initImports": installMenu(); result(nil)
    case "openSettings":
      NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
      result(nil)
    case "chooseFolder":
      let panel = NSOpenPanel()
      panel.canChooseDirectories = true
      panel.canCreateDirectories = true
      panel.canChooseFiles = false
      panel.beginSheetModal(for: self) { response in
        guard response == .OK, let url = panel.url else { result(nil); return }
        self.services.select(url, result: result)
      }
    case "clipboardFiles": result(paths(.general))
    case "clipboardSequence": result(NSPasteboard.general.changeCount)
    case "copyFile":
      let board = NSPasteboard.general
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
      guard let view = contentView, let args = call.arguments as? [String: String] else {
        result(AppleServices.failure("share")); return
      }
      var items: [Any] = []
      if let path = args["path"] { items.append(URL(fileURLWithPath: path)) }
      if let text = args["text"] { items.append(text) }
      sharing = NSSharingServicePicker(items: items)
      sharing?.show(relativeTo: view.bounds, of: view, preferredEdge: .maxX)
      result(nil)
    case "openDownload":
      NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: call.arguments as! String)])
      result(nil)
    default: result(FlutterMethodNotImplemented)
    }
  }
}
