import Foundation
import UserNotifications
#if os(iOS)
import Flutter
import UIKit
#else
import FlutterMacOS
import AppKit
#endif

/// Keep capabilities out of the shared folder config. Only its display name
/// crosses the channel; resolving a folder requires this install's bookmark.
final class AppleServices: NSObject, UNUserNotificationCenterDelegate {
  let channel: FlutterMethodChannel
  private var scope: URL?
  private let center = UNUserNotificationCenter.current()
  private let files = FileManager.default
  private var bookmark: URL {
    files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Allium.syncBookmark")
  }

  init(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "dev.nekoium.allium/files", binaryMessenger: messenger)
    super.init()
  }

  static func failure(_ code: String = "file") -> FlutterError {
    FlutterError(code: code, message: nil, details: nil)
  }

  func select(_ url: URL, result: FlutterResult) {
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    do {
      #if os(macOS)
      let options: URL.BookmarkCreationOptions = .withSecurityScope
      #else
      let options: URL.BookmarkCreationOptions = .minimalBookmark
      #endif
      let data = try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
      try data.write(to: bookmark, options: .atomic)
      try excludeBackup(bookmark)
      result(url.lastPathComponent)
    } catch { result(Self.failure("folder")) }
  }

  private func begin(_ selection: String) throws -> String {
    #if os(macOS)
    let options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI]
    #else
    let options: URL.BookmarkResolutionOptions = []
    #endif
    var stale = false
    let url = try URL(resolvingBookmarkData: Data(contentsOf: bookmark), options: options,
                      relativeTo: nil, bookmarkDataIsStale: &stale)
    guard scope == nil, !stale, selection == url.lastPathComponent,
          url.startAccessingSecurityScopedResource() else { throw CocoaError(.fileReadNoPermission) }
    scope = url
    return url.path
  }

  private func excludeBackup(_ url: URL) throws {
    var resource = url
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try resource.setResourceValues(values)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult,
              other: () -> Void) {
    do {
      switch call.method {
      case "excludeBackup":
        try excludeBackup(URL(fileURLWithPath: call.arguments as! String))
        result(nil)
      case "availableBytes":
        let url = URL(fileURLWithPath: call.arguments as! String)
        let values = try url.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        result(values.volumeAvailableCapacity)
      case "beginFolder": result(try begin(call.arguments as! String))
      case "endFolder":
        scope?.stopAccessingSecurityScopedResource()
        scope = nil
        result(nil)
      case "initNotifications":
        center.delegate = self
        result(nil)
      case "systemState":
        center.getNotificationSettings { settings in
          let status = settings.authorizationStatus
          DispatchQueue.main.async {
            result(["notifications": status == .authorized || status == .provisional,
                    "denied": status == .denied])
          }
        }
      case "requestNotifications":
        center.requestAuthorization(options: [.alert, .sound]) { _, error in
          DispatchQueue.main.async { result(error == nil ? nil : Self.failure("notifications")) }
        }
      case "notify", "notifyPairing":
        let args = call.arguments as! [String: Any]
        center.getNotificationSettings { [center] settings in
          guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            DispatchQueue.main.async { result(nil) }
            return
          }
          let content = UNMutableNotificationContent()
          content.title = args["title"] as? String ?? "Allium"
          content.body = args["body"] as? String ?? ""
          let id = args["cardId"] as? String ?? "pairing"
          center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
            DispatchQueue.main.async { result(error == nil ? nil : Self.failure("notifications")) }
          }
        }
      case "clearPairingNotification":
        center.removeDeliveredNotifications(withIdentifiers: ["pairing"])
        center.removePendingNotificationRequests(withIdentifiers: ["pairing"])
        result(nil)
      default: other()
      }
    } catch { result(Self.failure(call.method)) }
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter,
                               didReceive response: UNNotificationResponse,
                               withCompletionHandler complete: @escaping () -> Void) {
    DispatchQueue.main.async {
      #if os(macOS)
      NSApp.activate(ignoringOtherApps: true)
      NSApp.windows.first(where: { $0 is MainFlutterWindow })?.makeKeyAndOrderFront(nil)
      #endif
      self.channel.invokeMethod("activated", arguments: response.notification.request.identifier)
      complete()
    }
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter,
                               willPresent notification: UNNotification,
                               withCompletionHandler complete: @escaping (UNNotificationPresentationOptions) -> Void) {
    complete([.banner])
  }
}
