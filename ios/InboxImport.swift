import Foundation
import UniformTypeIdentifiers

/// The extension never edits the inbox or starts Flutter. Publish one immutable
/// directory per item, atomically, after the provider's temporary URL is copied.
struct InboxImport: Codable {
  let started: Double
  let name: String
  let sourceName: String?
  let image: Bool
  let text: String?

  static var shared: URL? {
    let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.dev.nekoium.allium")
    #if ALLIUM_SMOKE && targetEnvironment(simulator)
    // Unsigned simulators may not provision App Groups. Never use this
    // fallback in a shipping build or count it as interprocess evidence.
    if group == nil { return FileManager.default.temporaryDirectory.appendingPathComponent("MockGroup") }
    #endif
    return group?.appendingPathComponent("Incoming", isDirectory: true)
  }

  static func load(_ provider: NSItemProvider, into root: URL, completion: @escaping (URL?) -> Void) {
    let started = Date().timeIntervalSince1970 * 1000
    let files = FileManager.default
    let id = UUID().uuidString
    let staging = root.appendingPathComponent(".\(id)")
    let ready = root.appendingPathComponent(id)
    func save(_ file: URL?, _ text: String?, _ type: UTType) {
      do {
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        var url = staging
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try url.setResourceValues(flags)
        var name = ""
        if let file {
          let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
          let volume = try staging.resourceValues(forKeys: [.volumeAvailableCapacityKey])
          if let free = volume.volumeAvailableCapacity, let size = values.fileSize, size > free {
            throw CocoaError(.fileWriteOutOfSpace)
          }
          guard values.isRegularFile == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadUnsupportedScheme) }
          try files.copyItem(at: file, to: staging.appendingPathComponent("payload"))
          name = provider.suggestedName ?? file.lastPathComponent
          if (name as NSString).pathExtension.isEmpty, let ext = type.preferredFilenameExtension { name += ".\(ext)" }
        } else if text?.isEmpty != false { throw CocoaError(.fileReadUnknown) }
        // The provider's temporary URL and any inferred extension are not source metadata.
        let metadata = InboxImport(started: started, name: name, sourceName: provider.suggestedName,
                                   image: type.conforms(to: .image), text: text)
        try JSONEncoder().encode(metadata).write(to: staging.appendingPathComponent("metadata"))
        try files.moveItem(at: staging, to: ready)
        completion(ready)
      } catch { try? files.removeItem(at: staging); completion(nil) }
    }
    if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
       !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
      provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
        guard let url = item as? URL, !url.isFileURL else { completion(nil); return }
        save(nil, url.absoluteString, .url)
      }
    } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
              !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier), provider.suggestedName == nil {
      // An NSString-backed provider can advertise public.utf8-plain-text
      // but reject a legacy loadItem request for its parent public.plain-text.
      func legacyText() {
        provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
          save(nil, item as? String, .plainText)
        }
      }
      if provider.canLoadObject(ofClass: NSString.self) {
        provider.loadObject(ofClass: NSString.self) { item, _ in
          if let text = item as? String { save(nil, text, .plainText) }
          else { legacyText() }
        }
      } else { legacyText() }
    } else if let type = provider.registeredTypeIdentifiers.compactMap({ UTType($0) }).first(where: {
      $0.conforms(to: .data) && !$0.conforms(to: .url)
    }) {
      provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { file, _ in save(file, nil, type) }
    } else { completion(nil) }
  }
}
