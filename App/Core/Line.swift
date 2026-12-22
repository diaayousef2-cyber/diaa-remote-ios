import Foundation

/// One logged-in link: its requests, each answered exactly once.
final class Line {
  typealias Answer = (Result<Row, RemoteError>) -> Void

  let transport: Transport
  let welcome: Row
  let allowed: Set<String>
  let video: Bool
  var kind: LinkKind { transport.kind }

  /// Messages nobody asked for.
  var event: ((Row) -> Void)?
  var lost: ((String) -> Void)?
  /// The last request was answered (a link being left is closed then).
  var idle: (() -> Void)?

  private struct Request {
    let type: String
    let sentAt: Double
    let deadline: Double
    let heard: Int
    let answer: Answer
  }

  private let timers: Timers
  private var waiting = [Int: Request]()
  /// Ids whose answer never came: it still may, so they are not used again on this link.
  private var spent = Set<Int>()
  private var last = 0
  private var timer: Ticket?
  private var due = Double.infinity
  private var heardAt: Double
  private var heardBytes = 0
  private var closed = false

  init(_ transport: Transport, welcome: Row, timers: Timers) {
    self.transport = transport
    self.welcome = welcome
    self.timers = timers
    allowed = Set(welcome.texts("allows"))
    video = welcome.flag("video") && transport.kind == .wifi
    heardAt = timers.now
    transport.onEvent = { [weak self] in self?.handle($0) }
    schedule()
  }

  var isIdle: Bool { waiting.isEmpty }

  /// Whether one of these is still unanswered.
  func waits(for prefix: String) -> Bool { waiting.values.contains { $0.type.hasPrefix(prefix) } }

  // MARK: asking

  func post(_ row: Row, rank: Rank = .normal) -> Bool {
    guard !closed, let packed = try? Pack.encode(row) else { return false }
    return transport.send(packed, rank)
  }

  func ask(_ row: Row, within seconds: Double, starting: ((Int) -> Void)? = nil, _ answer: @escaping Answer) {
    var row = row
    reserve(row.str("type"), seconds, answer) { id in
      row["id"] = id
      starting?(id)
      return post(row)
    }
  }

  func sendFile(offset: Int, bytes: Data, within seconds: Double, _ answer: @escaping Answer) {
    reserve("files.write", seconds, answer) { transport.sendFile($0, offset: offset, bytes: bytes) }
  }

  private func reserve(_ type: String, _ seconds: Double, _ answer: @escaping Answer, send: (Int) -> Bool) {
    guard !closed else { return answer(.failure(RemoteError(code: Session.gone, message: "The connection ended."))) }
    guard waiting.count < 96 else {
      return answer(.failure(RemoteError(code: "busy", message: "The car is still busy with earlier requests.")))
    }
    // Small numbers are one byte on the wire: they go around, skipping those still in use.
    var id = last
    let limit = waiting.count + spent.count < 48 ? 63 : 1_000_000
    repeat { id = id >= limit ? 1 : id + 1 } while waiting[id] != nil || spent.contains(id)
    last = id
    waiting[id] = Request(
      type: type, sentAt: timers.now, deadline: timers.now + seconds, heard: transport.traffic.now.received, answer: answer)
    guard send(id) else {
      if waiting.removeValue(forKey: id) != nil {
        answer(.failure(RemoteError(code: "busy", message: "The connection is too slow for this right now.")))
      }
      return
    }
    schedule()
  }

  // MARK: hearing

  private func handle(_ incoming: LinkEvent) {
    guard !closed else { return }
    heardAt = timers.now
    heardBytes = transport.traffic.now.received
    switch incoming {
    case .opened: break
    case .closed(let reason): lose(reason)
    case .file(let id, let offset, let bytes):
      guard let request = take(id) else { return }
      request.answer(.success(["type": "files.chunk", "offset": offset, "bytes": bytes]))
      answered()
    case .message(let row):
      if row["re"] != nil {
        if let request = take(row.int("re")) {
          request.answer(row.str("type") == "error" ? .failure(RemoteError(row)) : .success(row))
          answered()
        } else {
          spent.remove(row.int("re"))
          // A picture opened after we stopped waiting for it would run on for nobody.
          if row.str("type") == "stream.opened" { _ = post(["type": "stream.stop", "stream": row.int("stream")]) }
        }
      } else if row.str("type") == "hello" {
        lose("The car began a new session")
      } else if row.str("type") == "bye" {
        let reason = row.str("reason")
        lose(reason.isEmpty ? "The car ended the connection" : reason)
      } else {
        event?(row)
      }
    }
  }

  private func take(_ id: Int) -> Request? { waiting.removeValue(forKey: id) }

  private func answered() {
    if waiting.isEmpty, !closed { idle?() }
  }

  // MARK: time

  /// How long a link may be silent before it is asked once whether it still lives. Over Wi-Fi the
  /// car speaks every 15 s (30 s while it sleeps); over Bluetooth a session can end in the car
  /// without the phone hearing of it. Nothing is sent while anything arrives.
  private var quiet: Double { kind == .wifi ? 40 : 25 }
  private static let patience = 8.0

  private func schedule() {
    guard !closed else { return }
    var next = waiting.values.reduce(Double.infinity) { min($0, $1.deadline) }
    next = min(next, waits(for: "ping") ? .infinity : heardAt + quiet)
    guard next < .infinity else {
      timer?.cancel()
      timer = nil
      return
    }
    if timer != nil && due <= next { return }
    timer?.cancel()
    due = next
    timer = timers.after(max(0.01, next - timers.now)) { [weak self] in self?.tick() }
  }

  private func tick() {
    timer = nil
    let now = timers.now, bytes = transport.traffic.now.received
    if bytes != heardBytes {
      heardBytes = bytes
      heardAt = now
    }
    for (id, request) in waiting where request.deadline <= now {
      guard waiting.removeValue(forKey: id) != nil else { continue }
      spent.insert(id)
      let silent = bytes == request.heard
      request.answer(.failure(RemoteError(code: "timeout", message: "The car did not answer in time.")))
      guard !closed else { return }
      // Not a byte since it was asked: the link is dead, whatever the system still believes.
      if silent { return lose("The car stopped answering") }
    }
    if now - heardAt >= quiet, !waits(for: "ping") {
      ask(["type": "ping", "time": 0], within: Self.patience) { _ in }
    }
    if waiting.isEmpty { answered() }
    schedule()
  }

  // MARK: the end

  private func lose(_ reason: String) {
    let lost = lost
    close()
    lost?(reason)
  }

  /// Ends the link; every open request fails now.
  func close() {
    guard !closed else { return }
    closed = true
    timer?.cancel()
    timer = nil
    event = nil
    lost = nil
    idle = nil
    transport.close()
    let open = waiting.values.sorted { $0.sentAt < $1.sentAt }
    waiting.removeAll()
    for request in open {
      request.answer(.failure(RemoteError(code: Session.gone, message: "The connection ended before the car answered.")))
    }
  }
}
