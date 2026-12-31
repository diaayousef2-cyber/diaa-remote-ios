import Foundation

struct CompanionFailure: LocalizedError {
  let detail: String
  init(_ detail: String) { self.detail = detail }
  var errorDescription: String? { detail }
}

struct CompanionItem: Identifiable, Equatable {
  let id: String
  let name: String
  let size: Int
  /// Milliseconds since 1970; 0 when the car did not say.
  let modified: Int

  init?(_ row: Row) {
    let token = row.str("item")
    let name = row.str("name")
    guard UUID(uuidString: token)?.uuidString.lowercased() == token,
      CompanionStorage.validName(name), let size = row["size"] as? Int, (0...Frame.maxFile).contains(size)
    else { return nil }
    id = token
    self.name = name
    self.size = size
    modified = max(0, row.int("modified"))
  }

  /// The same content as when it was listed. A time counts only when both sides know it.
  func isStill(_ other: CompanionItem?) -> Bool {
    guard let other, id == other.id, name == other.name, size == other.size else { return false }
    return modified == 0 || other.modified == 0 || modified == other.modified
  }
}

enum CompanionStorage {
  private static let io = DispatchQueue(label: "com.diaa.remote.files", qos: .userInitiated)

  static func work<T>(_ operation: @escaping () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
      io.async { continuation.resume(with: Result(catching: operation)) }
    }
  }

  static func validName(_ name: String) -> Bool {
    !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !name.hasPrefix(".")
      && name.utf16.count <= 180 && name.utf8.count <= 240
      && !name.unicodeScalars.contains {
        $0 == "/" || $0 == "\\" || $0 == ":" || $0.properties.generalCategory == .control
          || $0.properties.generalCategory == .format
      }
  }

  private static func root() throws -> URL {
    guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    else { throw CompanionFailure("App storage is unavailable") }
    return support.appendingPathComponent("Companion", isDirectory: true)
  }

  static func library() throws -> [URL] {
    let root = try root()
    let fm = FileManager.default
    let folderKeys: Set<URLResourceKey> = [.isDirectoryKey, .contentModificationDateKey]
    guard fm.fileExists(atPath: root.path) else { return [] }
    let entries = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(folderKeys))
    var files = [(URL, Date)]()
    for entry in entries {
      if entry.lastPathComponent.hasPrefix(".incoming-") {
        // Only interrupted imports from earlier runs. Active writers are fresh.
        let date = try? entry.resourceValues(forKeys: folderKeys).contentModificationDate
        if let date, Date().timeIntervalSince(date) > 24 * 3600 { try? fm.removeItem(at: entry) }
        continue
      }
      guard UUID(uuidString: entry.lastPathComponent) != nil,
        let file = try fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil).first,
        let attributes = try? file.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
        attributes.isRegularFile == true
      else { continue }
      files.append((file, attributes.contentModificationDate ?? .distantPast))
    }
    return files.sorted {
      if $0.1 != $1.1 { return $0.1 > $1.1 }
      return $0.0.path < $1.0.path
    }.map(\.0)
  }

  static func remove(_ url: URL) throws {
    let parent = url.deletingLastPathComponent()
    guard parent.deletingLastPathComponent().standardizedFileURL == (try root()).standardizedFileURL,
      UUID(uuidString: parent.lastPathComponent) != nil
    else { throw CompanionFailure("Invalid library file") }
    try FileManager.default.removeItem(at: parent)
  }

  static func saveText(_ text: String, item: String, in folder: URL? = nil) throws -> URL {
    guard UUID(uuidString: item)?.uuidString.lowercased() == item else {
      throw CompanionFailure("Invalid text file ID")
    }
    let name = "Text-" + String(item.prefix(8)) + ".txt"
    let root = try folder ?? Self.root()
    let existing = root.appendingPathComponent(item, isDirectory: true)
      .appendingPathComponent(name, isDirectory: false)
    if FileManager.default.fileExists(atPath: existing.path) { return existing }
    let writer = try Writer(name, item: item, in: root)
    try writer.write(Data(text.utf8))
    return try writer.finish()
  }

  final class Reader {
    let name: String
    let count: Int
    private let url: URL
    private let stream: FileHandle
    private let scoped: Bool

    init(_ url: URL) throws {
      self.url = url
      #if os(iOS)
        scoped = url.startAccessingSecurityScopedResource()
      #else
        scoped = false
      #endif
      do {
        name = url.lastPathComponent
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard CompanionStorage.validName(name), values.isRegularFile == true, let count = values.fileSize,
          (0...Frame.maxFile).contains(count)
        else { throw CompanionFailure("Choose a regular file up to 8 GiB with a valid name") }
        self.count = count
        stream = try FileHandle(forReadingFrom: url)
      } catch {
        #if os(iOS)
          if scoped { url.stopAccessingSecurityScopedResource() }
        #endif
        throw error
      }
    }

    func read(_ count: Int) throws -> Data {
      var bytes = Data()
      while bytes.count < count {
        guard let next = try stream.read(upToCount: count - bytes.count), !next.isEmpty
        else { throw CompanionFailure("The source file ended early") }
        bytes.append(next)
      }
      return bytes
    }

    deinit {
      try? stream.close()
      #if os(iOS)
        if scoped { url.stopAccessingSecurityScopedResource() }
      #endif
    }
  }

  final class Writer {
    private let folder: URL
    private let destination: URL
    private let file: URL
    private let stream: FileHandle
    private var finished = false

    init(_ name: String, item: String? = nil, in library: URL? = nil) throws {
      guard CompanionStorage.validName(name) else { throw CompanionFailure("Invalid file name") }
      let root = try library ?? CompanionStorage.root()
      let id = UUID().uuidString
      folder = root.appendingPathComponent(".incoming-" + id, isDirectory: true)
      destination = root.appendingPathComponent(item ?? id, isDirectory: true)
      file = folder.appendingPathComponent(name, isDirectory: false)
      let fm = FileManager.default
      do {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        guard fm.createFile(atPath: file.path, contents: nil) else {
          throw CompanionFailure("Could not create the local file")
        }
        stream = try FileHandle(forWritingTo: file)
      } catch {
        try? fm.removeItem(at: folder)
        throw error
      }
    }

    func write(_ bytes: Data) throws { try stream.write(contentsOf: bytes) }

    func finish() throws -> URL {
      try stream.close()
      try FileManager.default.moveItem(at: folder, to: destination)
      finished = true
      return destination.appendingPathComponent(file.lastPathComponent)
    }

    deinit {
      if !finished {
        try? stream.close()
        try? FileManager.default.removeItem(at: folder)
      }
    }
  }
}
