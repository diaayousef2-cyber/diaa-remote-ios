import Foundation

/// Time and files as the app really uses them (the same on every platform).
final class LiveTimers: Timers {
  private final class Work: Ticket {
    let source: DispatchSourceTimer
    init(_ source: DispatchSourceTimer) { self.source = source }
    func cancel() { source.cancel() }
  }

  var now: Double { ProcessInfo.processInfo.systemUptime }

  func after(_ seconds: Double, _ work: @escaping () -> Void) -> Ticket {
    let source = DispatchSource.makeTimerSource(queue: .main)
    // Room to join other work: long waits need no precision.
    let leeway = min(1000, max(1, Int(seconds * 50)))
    source.schedule(deadline: .now() + max(0, seconds), leeway: .milliseconds(leeway))
    source.setEventHandler {
      source.cancel()
      work()
    }
    source.resume()
    return Work(source)
  }
}

/// One folder of small files: protected with the phone, in no backup.
final class FileStorage: Storage {
  private let folder: URL
  private let queue = DispatchQueue(label: "com.diaa.remote.storage", qos: .utility)

  init(_ folder: URL? = nil) {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    self.folder = folder ?? support.appendingPathComponent("Remote", isDirectory: true)
  }

  func read(_ name: String) -> Data? {
    // After what is still being written.
    queue.sync { try? Data(contentsOf: folder.appendingPathComponent(name)) }
  }

  func write(_ name: String, _ data: Data?) {
    let folder = folder
    queue.async {
      let file = folder.appendingPathComponent(name)
      guard let data else {
        try? FileManager.default.removeItem(at: file)
        return
      }
      if !FileManager.default.fileExists(atPath: folder.path) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(iOS)
          var unsaved = folder
          var values = URLResourceValues()
          values.isExcludedFromBackup = true
          try? unsaved.setResourceValues(values)
        #endif
      }
      #if os(iOS)
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      #else
        try? data.write(to: file, options: .atomic)
      #endif
    }
  }
}
