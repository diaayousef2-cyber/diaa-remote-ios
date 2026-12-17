import Foundation
#if canImport(Combine)
  import Combine
#endif

struct CompanionFailure: LocalizedError {
  let detail: String
  init(_ detail: String) { self.detail = detail }
  var errorDescription: String? { detail }
}

struct CompanionItem: Identifiable, Equatable {
  let id: String
  let name: String
  let size: Int

  init?(_ row: Row) {
    let token = row.str("item")
    let name = row.str("name")
    guard UUID(uuidString: token)?.uuidString.lowercased() == token,
      CompanionStorage.validName(name), let number = row["size"] as? NSNumber,
      number.doubleValue == Double(number.intValue), (0...Wire.fileLimit).contains(number.intValue)
    else { return nil }
    id = token
    self.name = name
    size = number.intValue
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
          (0...Wire.fileLimit).contains(count)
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

/// Session callbacks and view actions are serialized on the main queue.
final class CompanionClient: ObservableObject {
  struct TextItem {
    let id: String
    let text: String
  }

  @Published private(set) var queued = Set<String>()
  @Published private(set) var inbox = ""
  @Published var message = ""
  @Published private(set) var installMessage = ""
  @Published private(set) var offers = [CompanionItem]()
  @Published private(set) var remoteItems = [CompanionItem]()
  @Published private(set) var localItems = [URL]()
  @Published private(set) var progress: Double?
  @Published private(set) var capturing = false
  @Published private(set) var dvrConfigured = false
  @Published private(set) var customFolder = false
  @Published private(set) var loading = false
  @Published private(set) var nextPage = 0
  @Published private(set) var currentPage = 0
  @Published private(set) var textFileNeedsRetry = false
  var writeClipboard: ((String) -> Void)?
  private weak var session: Session?
  private var sending: TextItem?
  private var outgoing = [String: TextItem]()
  private var outgoingFiles = [String: [TextItem]]()
  private var sendingFile: TextItem?
  private var received = [String: String]()
  private var incoming: TextItem?
  private var incomingFile: TextItem?
  private var importingFile = false
  private var visible = false
  private var announced = false
  private var fileTask: Task<Void, Never>?
  private var listRequest = 0
  private var lastProgress = Date.distantPast

  func connect(_ session: Session) {
    self.session = session
    announce()
  }

  func disconnect() {
    session = nil
    sending = nil
    sendingFile = nil
    incoming = nil
    incomingFile = nil
    textFileNeedsRetry = false
    announced = false
    offers = []
    remoteItems = []
    capturing = false
    loading = false
    nextPage = 0
    currentPage = 0
    listRequest += 1
    dvrConfigured = false
    customFolder = false
    fileTask?.cancel()
  }

  func foreground(_ active: Bool) {
    visible = active
    if active { announce() }
  }

  private var canUseInbox: Bool {
    guard visible, let session else { return false }
    return !session.ble || session.page == .companion
  }

  func pageChanged() {
    guard let session, session.ble else { return }
    if session.page == .companion {
      announce()
    } else if announced {
      announced = false
      session.send("clipboard.ready", ["active": false])
    }
  }

  private func announce() {
    guard canUseInbox, let session, session.access.permits("clipboard.ready") else { return }
    if !announced {
      announced = true
      session.send("clipboard.ready", ["textFiles": session.access.permits("clipboard.file.send")]) { [weak self, weak session] reply in
        if reply.str("type") == "error", self?.session === session { self?.announced = false }
      }
    }
    deliver()
    importTextFile()
    flush()
  }

  func sendClipboard(_ text: String, car: String) {
    guard !car.isEmpty, (1...8192).contains(text.utf8.count) else {
      message = "Choose a car and paste up to 8 KB of text."
      return
    }
    outgoing[car] = TextItem(id: UUID().uuidString.lowercased(), text: text)
    updateQueued()
    message = "Clipboard ready to send"
    flush()
  }

  @discardableResult
  func sendTextFile(_ text: String, car: String) -> Bool {
    guard !car.isEmpty, (1...8192).contains(text.utf8.count) else {
      message = "Choose a car and enter up to 8 KB of text."
      return false
    }
    if let session, session.active?.id == car, !session.access.permits("clipboard.file.send") {
      message = "Update DiaaTool on this car to send text files."
      return false
    }
    guard outgoingFiles[car, default: []].count < 8 else {
      message = "This car already has eight text files waiting."
      return false
    }
    outgoingFiles[car, default: []].append(TextItem(id: UUID().uuidString.lowercased(), text: text))
    updateQueued()
    message = "Text file ready to send"
    flushFile()
    return true
  }

  func forget(_ car: String) {
    outgoing.removeValue(forKey: car)
    outgoingFiles.removeValue(forKey: car)
    received.removeValue(forKey: car)
    updateQueued()
  }

  private func updateQueued() { queued = Set(outgoing.keys).union(outgoingFiles.keys) }

  func flush() {
    flushClipboard()
    flushFile()
  }

  private func flushClipboard() {
    guard canUseInbox, let session, let car = session.active?.id, session.access.permits("clipboard.send"),
      sending == nil, let item = outgoing[car]
    else { return }
    let epoch = session.generation
    sending = item
    session.send("clipboard.send", ["item": item.id, "text": item.text]) { [weak self, weak session] row in
      guard let self, let session, self.session === session, session.generation == epoch else { return }
      self.sending = nil
      if row.str("type") == "error" {
        self.message = row.str("message")
        if self.outgoing[car]?.id != item.id { self.flushClipboard() }
        return
      }
      if self.outgoing[car]?.id == item.id {
        self.outgoing.removeValue(forKey: car)
        self.updateQueued()
        self.message = "Clipboard sent"
      }
      self.flushClipboard()
    }
  }

  private func flushFile() {
    guard canUseInbox, let session, let car = session.active?.id, session.access.permits("clipboard.file.send"),
      sendingFile == nil, let item = outgoingFiles[car]?.first
    else { return }
    let epoch = session.generation
    sendingFile = item
    session.send("clipboard.file.send", ["item": item.id, "text": item.text]) { [weak self, weak session] row in
      guard let self, let session, self.session === session, session.generation == epoch else { return }
      self.sendingFile = nil
      if row.str("type") == "error" {
        self.message = row.str("message")
        return
      }
      if self.outgoingFiles[car]?.first?.id == item.id {
        self.outgoingFiles[car]?.removeFirst()
        if self.outgoingFiles[car]?.isEmpty == true { self.outgoingFiles[car] = nil }
        self.updateQueued()
        let name = row.obj("result").str("name")
        self.message = name.isEmpty ? "Text file sent" : "Saved on the car as \(name)"
      }
      self.flushFile()
    }
  }

  private func deliver() {
    guard canUseInbox, let session, let car = session.active?.id, let item = incoming,
      let writeClipboard
    else { return }
    if received[car] != item.id {
      writeClipboard(item.text)
      received[car] = item.id
      inbox = item.text
      message = "Clipboard received"
    }
    incoming = nil
    session.send("clipboard.ack", ["item": item.id])
  }

  func importTextFile() {
    guard canUseInbox, let link = session, link.access.permits("clipboard.file.ack"),
      let item = incomingFile, !importingFile
    else { return }
    let epoch = link.generation
    importingFile = true
    textFileNeedsRetry = false
    Task { @MainActor in
      do {
        let url = try await CompanionStorage.work { try CompanionStorage.saveText(item.text, item: item.id) }
        if !localItems.contains(url) { localItems.insert(url, at: 0) }
        if session === link, link.generation == epoch, incomingFile?.id == item.id {
          incomingFile = nil
          message = "Saved \(url.lastPathComponent)"
          link.send("clipboard.file.ack", ["item": item.id])
        }
        importingFile = false
        importTextFile()
      } catch {
        importingFile = false
        if incomingFile?.id == item.id {
          textFileNeedsRetry = true
          message = error.localizedDescription
        } else {
          importTextFile()
        }
      }
    }
  }

  func event(_ row: Row) {
    switch row.str("type") {
    case "clipboard.incoming":
      let token = row.str("item"), text = row.str("text")
      guard UUID(uuidString: token)?.uuidString.lowercased() == token,
        (1...8192).contains(text.utf8.count)
      else { return }
      incoming = TextItem(id: token, text: text)
      deliver()
    case "clipboard.file.incoming":
      let token = row.str("item"), text = row.str("text")
      guard session?.access.permits("clipboard.file.ack") == true,
        UUID(uuidString: token)?.uuidString.lowercased() == token, (1...8192).contains(text.utf8.count)
      else { return }
      incomingFile = TextItem(id: token, text: text)
      importTextFile()
    case "files.offers":
      offers = row.rows("rows").prefix(8).compactMap(CompanionItem.init)
    case "files.install":
      installMessage = row.str("message")
    case "capture.finished":
      capturing = false
      message = row.str("message")
      if let file = CompanionItem(row.obj("item")), visible { download(file) }
    default: break
    }
  }

  func settings() {
    session?.send("files.settings") { [weak self] row in
      guard row.str("type") != "error" else { return }
      self?.customFolder = row.obj("result").flag("folder")
      self?.dvrConfigured = row.obj("result").flag("dvr")
    }
  }

  func list(dvr: Bool, offset: Int = 0) {
    guard let session else { return }
    listRequest += 1
    let request = listRequest
    remoteItems = []
    nextPage = 0
    currentPage = offset
    loading = true
    session.send("files.list", ["source": dvr ? "dvr" : "captures", "offset": offset]) { [weak self] row in
      guard let self, self.listRequest == request else { return }
      self.loading = false
      if row.str("type") == "error" { self.message = row.str("message"); return }
      let result = row.obj("result")
      if dvr { self.dvrConfigured = result.flag("configured") }
      self.nextPage = result.int("next")
      self.remoteItems = result.rows("rows").compactMap(CompanionItem.init)
    }
  }

  func releaseList() { session?.send("files.list.release") }

  func dismiss(_ item: CompanionItem) { session?.send("files.offer.dismiss", ["item": item.id]) }

  func refreshLibrary() {
    Task { @MainActor in
      do { localItems = try await CompanionStorage.work { try CompanionStorage.library() } }
      catch { message = error.localizedDescription }
    }
  }

  func delete(_ file: URL) {
    Task { @MainActor in
      do { try await CompanionStorage.work { try CompanionStorage.remove(file) }; refreshLibrary() }
      catch { message = error.localizedDescription }
    }
  }

  func capture(_ source: String, photo: Bool) {
    guard let session, !capturing, fileTask == nil else { return }
    capturing = true
    message = photo ? "Taking photo…" : "Starting recording…"
    session.send("capture.start", ["source": source, "photo": photo]) { [weak self] row in
      if row.str("type") == "error" {
        self?.capturing = false
        self?.message = row.str("message")
      }
    }
  }

  func stopCapture() {
    session?.send("capture.stop") { [weak self] row in
      if row.str("type") == "error" { self?.message = row.str("message") }
      else if self?.capturing == true { self?.message = "Finalizing capture…" }
    }
  }

  func cancelFile() { fileTask?.cancel() }

  func upload(_ url: URL, apk: Bool, downloads: Bool) {
    fileOperation("Sending file…") { [self] link, epoch in
      let reader = try await CompanionStorage.work { try CompanionStorage.Reader(url) }
      if apk { installMessage = "" }
      _ = try await request(link, epoch, "files.upload.begin",
        ["name": reader.name, "size": reader.count, "apk": apk, "downloads": downloads])
      var offset = 0
      while offset < reader.count {
        let count = min(Wire.chunk, reader.count - offset)
        let bytes = try await CompanionStorage.work { try reader.read(count) }
        try verify(link, epoch)
        let reply = await withCheckedContinuation { continuation in
          link.uploadChunk(offset: offset, bytes: bytes) { continuation.resume(returning: $0) }
        }
        try check(reply)
        offset += bytes.count
        update(offset, reader.count)
      }
      let result = try await request(link, epoch, "files.upload.finish")
      message = result.obj("result").str("message")
    }
  }

  func download(_ item: CompanionItem) {
    if fileTask != nil {
      message = "Finish the current transfer first. This file is still on the car."
      return
    }
    fileOperation("Receiving \(item.name)…") { [self] link, epoch in
      let reply = try await request(link, epoch, "files.download.begin", ["item": item.id])
      guard CompanionItem(reply.obj("result")) == item else { throw CompanionFailure("The source file changed") }
      let writer = try await CompanionStorage.work { try CompanionStorage.Writer(item.name) }
      var offset = 0
      while offset < item.size {
        let chunk = try await request(link, epoch, "files.read", ["offset": offset])
        guard chunk.str("type") == "files.chunk", chunk.int("offset") == offset,
          let bytes = chunk["bytes"] as? Data, bytes.count == min(Wire.chunk, item.size - offset)
        else { throw CompanionFailure("Invalid data from the car") }
        try await CompanionStorage.work { try writer.write(bytes) }
        offset += bytes.count
        update(offset, item.size)
      }
      try verify(link, epoch)
      let file = try await CompanionStorage.work { try writer.finish() }
      localItems.insert(file, at: 0)
      message = "Saved \(item.name)"
      if offers.contains(where: { $0.id == item.id }), link.generation == epoch {
        link.send("files.offer.ack", ["item": item.id])
      }
    }
  }

  private func fileOperation(
    _ title: String, _ operation: @escaping @MainActor (Session, Int) async throws -> Void
  ) {
    guard fileTask == nil, !capturing, let session, session.access.permits("files.read") else {
      message = "Connect over Wi-Fi and finish any capture or transfer first."
      return
    }
    let epoch = session.generation
    progress = 0
    lastProgress = .distantPast
    message = title
    fileTask = Task { @MainActor in
      defer { fileTask = nil; progress = nil }
      do { try await operation(session, epoch) }
      catch {
        if session.generation == epoch { session.send("files.cancel") }
        message = error is CancellationError ? "Transfer canceled" : error.localizedDescription
      }
    }
  }

  private func update(_ position: Int, _ total: Int) {
    let now = Date()
    if position == total || now.timeIntervalSince(lastProgress) >= 0.12 {
      lastProgress = now
      progress = Double(position) / Double(max(1, total))
    }
  }

  private func verify(_ link: Session, _ epoch: Int) throws {
    try Task.checkCancellation()
    guard session === link, link.generation == epoch, link.ready
    else { throw CompanionFailure("Wi-Fi disconnected") }
  }

  private func check(_ row: Row) throws {
    if row.str("type") == "error" { throw CompanionFailure(row.str("message")) }
  }

  @MainActor private func request(_ link: Session, _ epoch: Int, _ type: String, _ body: Row = [:])
    async throws -> Row
  {
    try verify(link, epoch)
    let result = await withCheckedContinuation { continuation in
      link.send(type, body) { continuation.resume(returning: $0) }
    }
    try check(result)
    return result
  }
}
