import Foundation

/// One link to a car, not logged in yet. Used on the main thread; reads, unpacks and frames on its
/// own queue, and hands finished events to the main thread in order.
protocol Transport: AnyObject {
  var kind: LinkKind { get }
  /// Wi-Fi: the address reached (the real one once connected). Bluetooth: the peripheral's id.
  var address: String { get }
  /// SHA-256 of the car's certificate, known before the first message; "" over Bluetooth.
  var pin: String { get }
  var traffic: Traffic { get }
  /// Called on the main thread; nothing comes after `close`.
  var onEvent: ((LinkEvent) -> Void)? { get set }
  /// Takes video and stream messages on the link's queue.
  var router: VideoRouter? { get set }
  func open()
  /// A packed message; false when it could not be queued.
  func send(_ packed: Data, _ rank: Rank) -> Bool
  func sendFile(_ request: Int, offset: Int, bytes: Data) -> Bool
  /// Takes the car's voice on the link's queue.
  var ear: VoiceEar? { get set }
  /// From any thread. Voice never waits: what the link cannot take now is lost.
  func sendVoice(_ stream: Int, _ number: Int, _ piece: [UInt8])
  func close()
}

/// Bytes of a link so far, counted on its queue and read from the main thread.
final class Traffic: @unchecked Sendable {
  private let lock = NSLock()
  private var inside = 0, outside = 0

  func add(received: Int = 0, sent: Int = 0) {
    lock.lock()
    inside += received
    outside += sent
    lock.unlock()
  }

  var now: (received: Int, sent: Int) {
    lock.lock()
    defer { lock.unlock() }
    return (inside, outside)
  }
}

enum MainThread {
  static func run(_ work: @escaping () -> Void) { DispatchQueue.main.async(execute: work) }
}

/// Bytes both ways, as the platform moves them (TLS over TCP). Everything happens on `queue`.
protocol BytePort: AnyObject {
  var queue: DispatchQueue { get }
  /// `ready` gives the certificate's hash and the address reached.
  func open(ready: @escaping (String, String) -> Void, data: @escaping (Data) -> Void, closed: @escaping (String) -> Void)
  func write(_ bytes: Data)
  /// Bytes written that the system has not taken yet.
  var waiting: Int { get }
  func close()
}

/// The stream links: Wi-Fi, a hotspot.
final class StreamLink: Transport {
  let kind = LinkKind.wifi
  private(set) var address: String
  private(set) var pin = ""
  let traffic = Traffic()
  var onEvent: ((LinkEvent) -> Void)?
  var router: VideoRouter? {
    didSet {
      let router = router
      router?.attach(port.queue)
      port.queue.async { [weak self] in self?.video = router }
    }
  }

  var ear: VoiceEar? {
    didSet {
      let ear = ear
      port.queue.async { [weak self] in self?.listener = ear }
    }
  }

  private let port: BytePort
  // On the port's queue.
  private var listener: VoiceEar?
  private var framer = Framer()
  private var video: VideoRouter?
  private var ended = false

  init(_ port: BytePort, address: String) {
    self.port = port
    self.address = address
  }

  deinit { port.close() }

  func open() {
    port.open(
      ready: { [weak self] pin, address in
        MainThread.run {
          guard let self, self.onEvent != nil else { return }
          self.pin = pin
          if !address.isEmpty { self.address = address }
          self.onEvent?(.opened)
        }
      },
      data: { [weak self] in self?.received($0) },
      closed: { [weak self] in self?.finish($0) })
  }

  private func received(_ data: Data) {
    guard !ended else { return }
    traffic.add(received: data.count)
    var events = [LinkEvent]()
    var broken = false
    do {
      try framer.read(data) { item in
        switch item {
        case .media(let stream, let flags, let data): video?.frame(stream, flags: flags, data)
        case .file(let request, let offset, let bytes): events.append(.file(request: request, offset: offset, bytes: bytes))
        case .voice(let stream, let number, let piece): listener?.hear(stream, number, piece)
        case .message(let row):
          if row.str("type") == "ping" {
            // Answered here: the car measures the link's delay with it.
            if let pong = try? Pack.encode(["type": "pong", "time": row["time"] ?? 0]) { write(pong) }
          } else {
            video?.message(row)
            events.append(.message(row))
          }
        }
      }
    } catch { broken = true }
    deliver(events)
    if broken { finish("The car sent something this app cannot read") }
  }

  private func deliver(_ events: [LinkEvent]) {
    guard !events.isEmpty else { return }
    MainThread.run { [weak self] in
      for event in events { self?.onEvent?(event) }
    }
  }

  private func finish(_ reason: String) {
    guard !ended else { return }
    ended = true
    deliver([.closed(reason)])
  }

  private func write(_ packed: Data) {
    guard let frame = try? Frame.message(packed) else { return }
    traffic.add(sent: frame.count)
    port.write(frame)
  }

  func send(_ packed: Data, _ rank: Rank) -> Bool {
    guard packed.count < Frame.maxClient else { return false }
    port.queue.async { [weak self] in self?.write(packed) }
    return true
  }

  func sendFile(_ request: Int, offset: Int, bytes: Data) -> Bool {
    guard let frame = try? Frame.file(request, offset: offset, bytes: bytes) else { return false }
    port.queue.async { [weak self] in
      self?.traffic.add(sent: frame.count)
      self?.port.write(frame)
    }
    return true
  }

  func sendVoice(_ stream: Int, _ number: Int, _ piece: [UInt8]) {
    port.queue.async { [weak self] in
      guard let self, self.port.waiting < Self.voiceRoom else { return }
      let frame = Frame.voice(stream, number, piece)
      self.traffic.add(sent: frame.count)
      self.port.write(frame)
    }
  }

  /// A quarter of a second of voice.
  private static let voiceRoom = 2_200

  func close() {
    onEvent = nil
    router = nil
    ear = nil
    port.close()
  }
}

/// Bluetooth LE packets both ways, as the platform moves them. Everything happens on `queue`.
protocol PacketPort: AnyObject {
  var queue: DispatchQueue { get }
  /// The largest packet the radio takes now.
  var packetSize: Int { get }
  /// Whether a write without a response would be taken now.
  var canWriteNow: Bool { get }
  /// `connected`: the phone holds the car. `subscribed`: the car begins a session (each time).
  /// `answered`: it took the write that wanted a response; the next may go.
  func open(
    connected: @escaping () -> Void, subscribed: @escaping () -> Void, answered: @escaping () -> Void,
    packet: @escaping (Data) -> Void,
    closed: @escaping (String) -> Void)
  /// With a response `answered` follows once the car took it.
  func write(_ packet: Data, response: Bool)
  func close()
}

/// Bluetooth LE: as little on the air as possible.
final class RadioLink: Transport {
  let kind = LinkKind.bluetooth
  let address: String
  let pin = ""
  let traffic = Traffic()
  var onEvent: ((LinkEvent) -> Void)?
  var router: VideoRouter?

  private let port: PacketPort
  // On the port's queue.
  private var joiner = RadioJoiner()
  private var waiting = RadioQueue()
  private var subscribed = false
  private var answering = false
  private var ended = false
  /// Bytes accepted for the queue but not in it yet.
  private let budget = Traffic()

  init(_ port: PacketPort, address: String) {
    self.port = port
    self.address = address
  }

  deinit { port.close() }

  func open() {
    port.open(
      connected: { [weak self] in self?.deliver(.opened) },
      subscribed: { [weak self] in self?.begin() },
      answered: { [weak self] in
        self?.answering = false
        self?.pump()
      },
      packet: { [weak self] in self?.received($0) },
      closed: { [weak self] in self?.finish($0) })
  }

  /// Every subscription is a new session in the car: numbers, parts and credit start again.
  private func begin() {
    if subscribed {
      joiner = RadioJoiner()
      waiting = RadioQueue()
    }
    subscribed = true
    answering = false
    pump()
  }

  private func received(_ packet: Data) {
    guard !ended else { return }
    traffic.add(received: packet.count)
    do {
      let row = try joiner.add(packet)
      if joiner.owed >= RadioHeader.creditEvery {
        waiting.give(credit: joiner.owed)
        joiner.paid()
      }
      if let row {
        if row.str("type") == "ping" {
          if let pong = try? Pack.encode(["type": "pong", "time": row["time"] ?? 0]) { _ = waiting.push(pong, .urgent) }
        } else {
          deliver(.message(row))
        }
      }
      pump()
    } catch {
      finish("Bluetooth lost a part of a message")
    }
  }

  private func pump() {
    while subscribed, !answering, !ended, !waiting.isEmpty {
      let size = min(port.packetSize, RadioHeader.maxPacket)
      guard size >= RadioHeader.minPacket else { return finish("Bluetooth is not ready to send") }
      guard let (packet, single) = waiting.next(size: size) else { return }
      traffic.add(sent: packet.count)
      // Without room for one more, the response itself says when the radio is free again.
      answering = !single || !port.canWriteNow
      port.write(packet, response: answering)
    }
  }

  private func deliver(_ event: LinkEvent) {
    MainThread.run { [weak self] in self?.onEvent?(event) }
  }

  private func finish(_ reason: String) {
    guard !ended else { return }
    ended = true
    deliver(.closed(reason))
  }

  func send(_ packed: Data, _ rank: Rank) -> Bool {
    let queued = budget.now
    guard queued.received - queued.sent + packed.count <= RadioQueue.maxWaiting else { return false }
    budget.add(received: packed.count)
    port.queue.async { [weak self] in
      guard let self else { return }
      self.budget.add(sent: packed.count)
      if !self.waiting.push(packed, rank) { return self.finish("Bluetooth is too slow right now") }
      self.pump()
    }
    return true
  }

  func sendFile(_ request: Int, offset: Int, bytes: Data) -> Bool { false }

  var ear: VoiceEar?
  func sendVoice(_ stream: Int, _ number: Int, _ piece: [UInt8]) {}

  func close() {
    onEvent = nil
    port.close()
  }
}
