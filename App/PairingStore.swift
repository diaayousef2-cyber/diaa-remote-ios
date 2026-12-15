import Foundation

struct Car: Codable, Identifiable, Equatable {
  var id: String, name: String, device: String, token: String, pin: String, host: String,
    radio: String
}

struct PairingStore {
  let directory: URL?

  init(directory: URL? = nil) {
    self.directory = directory
  }

  func load() throws -> [Car] {
    let file = try folder().appendingPathComponent("pairings.json")
    do {
      return try JSONDecoder().decode([Car].self, from: Data(contentsOf: file))
    } catch CocoaError.fileReadNoSuchFile {
      return []
    }
  }

  func save(_ cars: [Car]) throws {
    let directory = try folder()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let file = directory.appendingPathComponent("pairings.json")
    #if os(iOS)
      var backupFolder = directory
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try backupFolder.setResourceValues(values)
      let options: Data.WritingOptions = [.atomic, .completeFileProtection]
    #else
      let options: Data.WritingOptions = .atomic
    #endif
    try JSONEncoder().encode(cars).write(to: file, options: options)
  }

  private func folder() throws -> URL {
    if let directory { return directory }
    guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    else { throw CocoaError(.fileNoSuchFile) }
    return support.appendingPathComponent("Pairings", isDirectory: true)
  }
}
