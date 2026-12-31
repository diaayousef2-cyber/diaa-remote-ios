import Foundation
import Observation

/// What the phone and the car hand each other: the clipboard, text files, files, photos and
/// recordings. Used on the main thread; files are read and written on a queue of their own.
@Observable final class CompanionClient {
  struct TextItem {
    let id: String
    let text: String
  }

  /// Cars with something still to be sent to them.
  private(set) var queued = Set<String>()
  private(set) var inbox = ""
  var message = ""
  private(set) var installMessage = ""
  private(set) var offers = [CompanionItem]()
  private(set) var remoteItems = [CompanionItem]()
  private(set) var localItems = [URL]()
  /// 0 to 1 while a file is on its way.
  private(set) var progress: Double?
  private(set) var capturing = false
  private(set) var dvrConfigured = false
  private(set) var customFolder = false
  private(set) var loading = false
  /// Why the car's list did not come.
  private(set) var listProblem = ""
  private(set) var nextPage = 0
  private(set) var currentPage = 0
  private(set) var textFileNeedsRetry = false

  /// Puts text on the phone's clipboard.
  @ObservationIgnored var writeClipboard: ((String) -> Void)?
  @ObservationIgnored private weak var session: Session?
  @ObservationIgnored private var connected = false
  @ObservationIgnored private var sending: TextItem?
  @ObservationIgnored private var outgoing = [String: TextItem]()
  @ObservationIgnored private var outgoingFiles = [String: [TextItem]]()
  @ObservationIgnored private var sendingFile: TextItem?
  @ObservationIgnored private var received = [String: String]()
  @ObservationIgnored private var incoming: TextItem?
  @ObservationIgnored private var incomingFile: TextItem?
  @ObservationIgnored private var importingFile = false
  @ObservationIgnored private var fileTask: Task<Void, Never>?
  @ObservationIgnored private var listRequest = 0
  @ObservationIgnored private var lastProgress = Date.distantPast

  static let maxText = 8192

  func attach(_ session: Session) { self.session = session }

  // MARK: the session's side

  func begin() {
    connected = true
    guard let session, session.can("clipboard") else { return }
    // Nothing more is said until the car has something for this phone.
    session.send("clipboard.ready", ["textFiles": session.can("textFiles")])
    flush()
  }

  func end() {
    connected = false
    sending = nil
    sendingFile = nil
    incoming = nil
    incomingFile = nil
    textFileNeedsRetry = false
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

  func event(_ row: Row) {
    switch row.str("type") {
    case "clipboard.incoming":
      guard let item = text(row) else { return }
      incoming = item
      deliver()
    case "clipboard.file.incoming":
      guard let item = text(row), session?.can("textFiles") == true else { return }
      incomingFile = item
      importTextFile()
    case "files.offers":
      offers = row.rows("rows").prefix(8).compactMap(CompanionItem.init)
    case "files.install":
      installMessage = row.str("message")
    case "capture.finished":
      capturing = false
      message = row.str("message")
      if let file = CompanionItem(row.obj("item")) { download(file) }
    default: break
    }
  }

  private func text(_ row: Row) -> TextItem? {
    let token = row.str("item"), text = row.str("text")
    guard UUID(uuidString: token)?.uuidString.lowercased() == token, (1...Self.maxText).contains(text.utf8.count)
    else { return nil }
    return TextItem(id: token, text: text)
  }

  // MARK: text to the car

  func sendClipboard(_ text: String, car: String) {
    guard !car.isEmpty, (1...Self.maxText).contains(text.utf8.count) else {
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
    guard !car.isEmpty, (1...Self.maxText).contains(text.utf8.count) else {
      message = "Choose a car and enter up to 8 KB of text."
      return false
    }
    guard outgoingFiles[car, default: []].count < 8 else {
      message = "This car already has eight text files waiting."
      return false
    }
    outgoingFiles[car, default: []].append(TextItem(id: UUID().uuidString.lowercased(), text: text))
    updateQueued()
    message = "Text file ready to send"
    flush()
    return true
  }

  func forget(_ car: String) {
    outgoing.removeValue(forKey: car)
    outgoingFiles.removeValue(forKey: car)
    received.removeValue(forKey: car)
    updateQueued()
  }

  private func updateQueued() {
    let now = Set(outgoing.keys).union(outgoingFiles.keys)
    if queued != now { queued = now }
  }

  /// Sends what waits. A piece keeps its id until the car has it, so one sent twice arrives once.
  func flush() {
    flushClipboard()
    flushFile()
  }

  private func flushClipboard() {
    guard connected, let session, let car = session.car?.id, session.can("clipboard"), sending == nil,
      let item = outgoing[car]
    else { return }
    let epoch = session.epoch
    sending = item
    session.ask("clipboard.send", ["item": item.id, "text": item.text]) { [weak self, weak session] result in
      guard let self, let session, session.epoch == epoch else { return }
      self.sending = nil
      switch result {
      case .failure(let error):
        self.message = error.message
        if self.outgoing[car]?.id != item.id { self.flushClipboard() }
      case .success:
        if self.outgoing[car]?.id == item.id {
          self.outgoing.removeValue(forKey: car)
          self.updateQueued()
          self.message = "Clipboard sent"
        }
        self.flushClipboard()
      }
    }
  }

  private func flushFile() {
    guard connected, let session, let car = session.car?.id, session.can("textFiles"), sendingFile == nil,
      let item = outgoingFiles[car]?.first
    else { return }
    let epoch = session.epoch
    sendingFile = item
    session.ask("clipboard.file.send", ["item": item.id, "text": item.text]) { [weak self, weak session] result in
      guard let self, let session, session.epoch == epoch else { return }
      self.sendingFile = nil
      switch result {
      case .failure(let error): self.message = error.message
      case .success(let row):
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
  }

  // MARK: text from the car

  private func deliver() {
    guard connected, let session, let car = session.car?.id, let item = incoming, let writeClipboard else { return }
    if received[car] != item.id {
      writeClipboard(item.text)
      received[car] = item.id
      inbox = item.text
      message = "Clipboard received"
      session.toast("Clipboard received from the car", .success)
    }
    incoming = nil
    session.send("clipboard.ack", ["item": item.id])
  }

  func importTextFile() {
    guard connected, let session, let item = incomingFile, !importingFile else { return }
    let epoch = session.epoch
    importingFile = true
    textFileNeedsRetry = false
    Task { @MainActor [weak self, weak session] in
      let result = await Self.attempt { try CompanionStorage.saveText(item.text, item: item.id) }
      guard let self else { return }
      self.importingFile = false
      switch result {
      case .success(let url):
        if !self.localItems.contains(url) { self.localItems.insert(url, at: 0) }
        if self.incomingFile?.id == item.id { self.incomingFile = nil }
        self.message = "Saved \(url.lastPathComponent)"
        if let session, session.epoch == epoch, self.connected { session.send("clipboard.file.ack", ["item": item.id]) }
        self.importTextFile()
      case .failure(let error):
        if self.incomingFile?.id == item.id {
          self.textFileNeedsRetry = true
          self.message = error.localizedDescription
        } else {
          self.importTextFile()
        }
      }
    }
  }

  @MainActor private static func attempt<T>(_ work: @escaping () throws -> T) async -> Result<T, Error> {
    do { return .success(try await CompanionStorage.work(work)) } catch { return .failure(error) }
  }

  // MARK: files on the car

  func settings() {
    session?.ask("files.settings") { [weak self] result in
      guard case .success(let row) = result else { return }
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
    if !listProblem.isEmpty { listProblem = "" }
    session.ask("files.list", ["source": dvr ? "dvr" : "captures", "offset": offset]) { [weak self] result in
      guard let self, self.listRequest == request else { return }
      self.loading = false
      switch result {
      case .failure(let error): self.listProblem = error.message
      case .success(let row):
        let page = row.obj("result")
        if dvr { self.dvrConfigured = page.flag("configured") }
        self.nextPage = page.int("next")
        self.remoteItems = page.rows("rows").compactMap(CompanionItem.init)
      }
    }
  }

  func releaseList() { session?.send("files.list.release") }

  func dismiss(_ item: CompanionItem) {
    offers.removeAll { $0.id == item.id }
    session?.send("files.offer.dismiss", ["item": item.id])
  }

  // MARK: files on the phone

  func refreshLibrary() {
    Task { @MainActor [weak self] in
      switch await Self.attempt({ try CompanionStorage.library() }) {
      case .success(let files): if self?.localItems != files { self?.localItems = files }
      case .failure(let error): self?.message = error.localizedDescription
      }
    }
  }

  func delete(_ file: URL) {
    Task { @MainActor [weak self] in
      if case .failure(let error) = await Self.attempt({ try CompanionStorage.remove(file) }) {
        self?.message = error.localizedDescription
      }
      self?.refreshLibrary()
    }
  }

  // MARK: photos and recordings

  func capture(_ source: String, photo: Bool) {
    guard let session, !capturing, fileTask == nil else { return }
    capturing = true
    message = photo ? "Taking photo…" : "Starting recording…"
    session.ask("capture.start", ["source": source, "photo": photo]) { [weak self] result in
      if case .failure(let error) = result {
        self?.capturing = false
        self?.message = error.message
      } else if !photo, self?.capturing == true {
        self?.message = "Recording"
      }
    }
  }

  func stopCapture() {
    session?.ask("capture.stop") { [weak self] result in
      if case .failure(let error) = result {
        self?.message = error.message
      } else if self?.capturing == true {
        self?.message = "Finalizing capture…"
      }
    }
  }

  // MARK: transfers

  func cancelFile() { fileTask?.cancel() }

  func upload(_ url: URL, apk: Bool, downloads: Bool) {
    transfer("Sending file…") { client, session, epoch in
      let reader = try await CompanionStorage.work { try CompanionStorage.Reader(url) }
      if apk { client.installMessage = "" }
      _ = try await client.request(session, epoch, "files.upload.begin",
        ["name": reader.name, "size": reader.count, "apk": apk, "downloads": downloads])
      var offset = 0
      while offset < reader.count {
        let count = min(Frame.chunk, reader.count - offset)
        let bytes = try await CompanionStorage.work { try reader.read(count) }
        try client.verify(session, epoch)
        let at = offset
        _ = try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Row, Error>) in
          session.sendChunk(offset: at, bytes: bytes) { reply.resume(with: $0.mapError { $0 as Error }) }
        }
        offset += bytes.count
        client.update(offset, reader.count)
      }
      let result = try await client.request(session, epoch, "files.upload.finish")
      client.message = result.obj("result").str("message")
    }
  }

  func download(_ item: CompanionItem) {
    guard fileTask == nil else {
      message = "Finish the current transfer first. This file is still on the car."
      return
    }
    transfer("Receiving \(item.name)…") { client, session, epoch in
      let reply = try await client.request(session, epoch, "files.download.begin", ["item": item.id])
      guard item.isStill(CompanionItem(reply.obj("result"))) else { throw CompanionFailure("The source file changed") }
      let writer = try await CompanionStorage.work { try CompanionStorage.Writer(item.name) }
      var offset = 0
      while offset < item.size {
        let chunk = try await client.request(session, epoch, "files.read", ["offset": offset])
        guard chunk.str("type") == "files.chunk", chunk.int("offset") == offset, let bytes = chunk["bytes"] as? Data,
          bytes.count == min(Frame.chunk, item.size - offset)
        else { throw CompanionFailure("Invalid data from the car") }
        try await CompanionStorage.work { try writer.write(bytes) }
        offset += bytes.count
        client.update(offset, item.size)
      }
      try client.verify(session, epoch)
      let file = try await CompanionStorage.work { try writer.finish() }
      client.localItems.insert(file, at: 0)
      client.message = "Saved \(item.name)"
      if client.offers.contains(where: { $0.id == item.id }), session.epoch == epoch {
        client.offers.removeAll { $0.id == item.id }
        session.send("files.offer.ack", ["item": item.id])
      }
    }
  }

  private func transfer(
    _ title: String, _ operation: @escaping @MainActor (CompanionClient, Session, Int) async throws -> Void
  ) {
    guard fileTask == nil, !capturing, let session, session.can("files") else {
      message = "Connect over Wi-Fi and finish any capture or transfer first."
      return
    }
    let epoch = session.epoch
    progress = 0
    lastProgress = .distantPast
    message = title
    fileTask = Task { @MainActor [weak self, weak session] in
      guard let self, let session else { return }
      defer {
        self.fileTask = nil
        self.progress = nil
      }
      do { try await operation(self, session, epoch) } catch {
        if session.epoch == epoch { session.send("files.cancel") }
        self.message = error is CancellationError ? "Transfer canceled" : error.localizedDescription
      }
    }
  }

  private func update(_ position: Int, _ total: Int) {
    let now = Date()
    guard position == total || now.timeIntervalSince(lastProgress) >= 0.12 else { return }
    lastProgress = now
    progress = Double(position) / Double(max(1, total))
  }

  private func verify(_ session: Session, _ epoch: Int) throws {
    try Task.checkCancellation()
    guard connected, session.epoch == epoch else { throw CompanionFailure("Wi-Fi disconnected") }
  }

  @MainActor private func request(_ session: Session, _ epoch: Int, _ type: String, _ body: Row = [:]) async throws -> Row {
    try verify(session, epoch)
    return try await session.request(type, body)
  }
}
