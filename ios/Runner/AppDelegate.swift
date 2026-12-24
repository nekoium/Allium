import Flutter
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate,
                         UIDocumentPickerDelegate, UIDropInteractionDelegate {
  private var services: AppleServices!
  private var picker: (method: String, result: FlutterResult)?
  private var ready = false
  private var presenter: UIViewController? {
    UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
  }

  func didInitializeImplicitFlutterEngine(_ bridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: bridge.pluginRegistry)
    services = AppleServices(bridge.applicationRegistrar.messenger())
    services.channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      self.services.handle(call, result: result) { self.handle(call, result: result) }
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    #if ALLIUM_ACCEPTANCE && targetEnvironment(simulator)
    case "acceptanceCheck": result(false)
    #endif
    #if ALLIUM_SMOKE && targetEnvironment(simulator)
    case "smokeReady": result(true)
    case "smokeEvents":
      guard let path = call.arguments as? String, let owner = presenter else {
        result(AppleServices.failure("owner")); return
      }
      // Present the production picker in the isolated virtual display. Only
      // the chosen URL is injected; it must be a disposable picker copy.
      handle(FlutterMethodCall(methodName: "pickFiles", arguments: nil)) { response in
        if let error = response as? FlutterError { result(error); return }
        let text = NSItemProvider(object: "Share fixture" as NSString)
        text.suggestedName = nil
        let file = NSItemProvider()
        file.suggestedName = "shared.bin"
        file.registerDataRepresentation(forTypeIdentifier: UTType.data.identifier, visibility: .all) { done in
          done(Data("Shared payload".utf8), nil)
          return nil
        }
        let legacy = NSItemProvider(item: "Legacy text" as NSString, typeIdentifier: UTType.plainText.identifier)
        let share = ShareViewController()
        share.submitFixture([text, legacy, file]) { [share] ok in
          _ = share
          guard ok else { result(AppleServices.failure("provider")); return }
          self.drainShares()
          self.drainShares()
          let location = InboxImport.shared?.lastPathComponent == "MockGroup" ? "temporary" : "group-url"
          result("ALLIUM_PICKER_OK presented delegate-injected share-controller Add \(location)")
        }
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        guard let sheet = owner.presentedViewController as? UIDocumentPickerViewController,
              sheet.viewIfLoaded?.window != nil, sheet.allowsMultipleSelection else {
          let pending = self.picker
          self.picker = nil
          pending?.result(AppleServices.failure("picker")); return
        }
        sheet.dismiss(animated: false) {
          self.documentPicker(sheet, didPickDocumentsAt: [URL(fileURLWithPath: path)])
        }
      }
    #endif
    case "deviceName": result(UIDevice.current.model)
    case "initImports":
      ready = true
      presenter?.view.addInteraction(UIDropInteraction(delegate: self))
      drainShares()
      result(nil)
    case "openSettings":
      UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
      result(nil)
    case "share", "download", "pickFiles", "chooseFolder":
      guard picker == nil, let owner = presenter, owner.presentedViewController == nil else {
        result(AppleServices.failure("busy")); return
      }
      let args = call.arguments as? [String: String]
      let file = args?["path"].map { URL(fileURLWithPath: $0) }
      let sheet: UIDocumentPickerViewController
      switch call.method {
      case "share":
        var items: [Any] = []
        if let text = args?["text"] { items.append(text) }
        if let file { items.append(file) }
        let share = UIActivityViewController(activityItems: items, applicationActivities: nil)
        share.popoverPresentationController?.sourceView = owner.view
        share.popoverPresentationController?.sourceRect = CGRect(x: owner.view.bounds.midX,
          y: owner.view.bounds.midY, width: 1, height: 1)
        owner.present(share, animated: true) { result(nil) }
        return
      case "download":
        guard let file else { result(AppleServices.failure()); return }
        sheet = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
      case "chooseFolder": sheet = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
      default:
        sheet = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: true)
        sheet.allowsMultipleSelection = true
      }
      picker = (call.method, result)
      sheet.delegate = self
      owner.present(sheet, animated: true)
    default: result(FlutterMethodNotImplemented)
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    picker?.result(nil)
    picker = nil
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let pending = picker else { return }
    picker = nil
    guard let first = urls.first else { pending.result(nil); return }
    switch pending.method {
    case "chooseFolder": services.select(first, result: pending.result)
    case "download": pending.result("saved")
    default:
      // Only asCopy picker URLs may be passed to the destructive staging API.
      services.channel.invokeMethod("importFiles", arguments: urls.map {
        ["path": $0.path, "name": $0.lastPathComponent]
      })
      pending.result(nil)
    }
  }

  func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
    session.hasItemsConforming(toTypeIdentifiers: [UTType.data.identifier, UTType.url.identifier])
  }

  func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
    UIDropProposal(operation: .copy)
  }

  func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
    for item in session.items {
      InboxImport.load(item.itemProvider, into: FileManager.default.temporaryDirectory) { entry in
        DispatchQueue.main.async { self.deliver(entry) }
      }
    }
  }

  func drainShares() {
    guard ready, let root = InboxImport.shared else { return }
    let files = FileManager.default
    for entry in (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
      guard UUID(uuidString: entry.lastPathComponent) != nil else { continue }
      let target = files.temporaryDirectory.appendingPathComponent(entry.lastPathComponent)
      do {
        try files.moveItem(at: entry, to: target)
        deliver(target)
      } catch { services.channel.invokeMethod("importError", arguments: nil) }
    }
  }

  private func deliver(_ directory: URL?) {
    guard let directory else { services.channel.invokeMethod("importError", arguments: nil); return }
    let files = FileManager.default
    let cleanup: FlutterResult = { _ in try? files.removeItem(at: directory) }
    do {
      let metadata = try JSONDecoder().decode(InboxImport.self,
        from: Data(contentsOf: directory.appendingPathComponent("metadata")))
      guard Date().timeIntervalSince1970 * 1000 - metadata.started < 86400000 else { cleanup(nil); return }
      if let text = metadata.text {
        services.channel.invokeMethod("importSharedText", arguments: ["text": text, "started": metadata.started], result: cleanup)
      } else {
        let path = directory.appendingPathComponent("payload").path
        services.channel.invokeMethod("importFiles", arguments: [["path": path, "name": metadata.name,
          "started": metadata.started, "image": metadata.image, "sourceName": metadata.sourceName ?? ""]], result: cleanup)
      }
    } catch { cleanup(nil); services.channel.invokeMethod("importError", arguments: nil) }
  }
}
