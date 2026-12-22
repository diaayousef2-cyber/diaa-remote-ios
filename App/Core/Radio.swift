import Foundation

/// Messages over Bluetooth LE: a packet is one header byte and a part of a message.
enum RadioHeader {
  static let data: UInt8 = 0x80, first: UInt8 = 0x40, last: UInt8 = 0x20, deflated: UInt8 = 0x10
  static let credit: UInt8 = 0x08, number: UInt8 = 0x07
  /// Data packets taken before credit is given back (the car stops at 12).
  static let creditEvery = 6
  static let maxPacket = 244, minPacket = 20
  static let maxBody = 1024 * 1024
}

/// Puts one direction's packets together again, each channel by itself.
struct RadioJoiner {
  private struct Part {
    var bytes: Data
    let deflated: Bool
  }

  private var parts: [Part?] = [nil, nil]
  private var numbers: [UInt8] = [0, 0]
  /// Data packets taken since credit was last given back.
  private(set) var owed = 0

  mutating func paid() { owed = 0 }

  /// The message this packet completes, or nil. Lost and broken packets are errors: the link starts again.
  mutating func add(_ packet: Data) throws -> Row? {
    guard packet.count >= 2, let header = packet.first else { throw WireError.invalid }
    if header & RadioHeader.credit != 0 {
      guard header == RadioHeader.credit, packet.count == 2 else { throw WireError.invalid }
      return nil
    }
    let channel = Int(header >> 7)
    guard header & RadioHeader.number == numbers[channel] else { throw WireError.lost }
    numbers[channel] = (numbers[channel] + 1) & RadioHeader.number
    if channel == 1 { owed += 1 }
    let payload = packet.dropFirst()
    let deflated = header & RadioHeader.deflated != 0
    if header & RadioHeader.first != 0 {
      guard parts[channel] == nil else { throw WireError.lost }
      parts[channel] = Part(bytes: Data(payload), deflated: deflated)
    } else {
      guard parts[channel] != nil, !deflated else { throw WireError.lost }
      guard parts[channel]!.bytes.count + payload.count <= RadioHeader.maxBody else { throw WireError.tooLong }
      parts[channel]!.bytes.append(payload)
    }
    guard header & RadioHeader.last != 0, let part = parts[channel] else { return nil }
    parts[channel] = nil
    let row = part.deflated
      ? try part.bytes.withUnsafeBytes { try Inflate.message($0, limit: Frame.maxMessage) }
      : try Pack.decode(part.bytes)
    guard !row.str("type").isEmpty else { throw WireError.invalid }
    return row
  }
}

/// How a message may be treated while it waits for the radio.
enum Rank: Equatable {
  case normal
  /// Goes before everything that waits (an answer to a ping).
  case urgent
  /// A finger's move: a newer one takes its place, and it is dropped when the radio is behind.
  case move(Int)
  /// A finger down or up: moves after it never take the place of moves before it.
  case touch(Int)
}

/// One message being cut into packets, numbered as they go.
struct RadioCutter {
  private let body: Data
  private let flags: UInt8
  private var at: Int

  init(_ body: Data, data: Bool = false, deflated: Bool = false) {
    self.body = body
    at = body.startIndex
    flags = (data ? RadioHeader.data : 0) | (deflated ? RadioHeader.deflated : 0)
  }

  var started: Bool { at > body.startIndex }
  var done: Bool { at >= body.endIndex }
  var left: Int { body.endIndex - at }

  mutating func next(size: Int, number: UInt8) -> Data {
    let end = min(body.endIndex, at + size - 1)
    var header = flags & RadioHeader.data | number & RadioHeader.number
    if !started { header |= RadioHeader.first | flags & RadioHeader.deflated }
    if end == body.endIndex { header |= RadioHeader.last }
    var packet = Data(capacity: end - at + 1)
    packet.append(header)
    packet.append(body[at..<end])
    at = end
    return packet
  }
}

/// What waits for the radio, in order. Whole messages may pass each other, never their parts.
struct RadioQueue {
  static let maxWaiting = 64 * 1024

  private struct Entry {
    var body: Data
    let rank: Rank
  }

  private var entries = [Entry]()
  private var current: RadioCutter?
  private var number: UInt8 = 0
  private var credit = 0
  private(set) var waiting = 0

  var isEmpty: Bool { entries.isEmpty && current == nil && credit == 0 }

  mutating func give(credit count: Int) { credit += count }

  /// False when the message had to be refused: the radio is far behind.
  mutating func push(_ body: Data, _ rank: Rank) -> Bool {
    guard !body.isEmpty else { return false }
    if case .move(let finger) = rank, !isEmpty {
      for i in entries.indices.reversed() {
        if entries[i].rank == .touch(finger) { break }
        if entries[i].rank == rank {
          waiting += body.count - entries[i].body.count
          entries[i].body = body
          return true
        }
      }
      if entries.count >= 8 { return true }
    }
    guard waiting + body.count <= Self.maxWaiting || rank == .urgent else { return false }
    waiting += body.count
    if rank == .urgent {
      entries.insert(Entry(body: body, rank: rank), at: 0)
    } else {
      entries.append(Entry(body: body, rank: rank))
    }
    return true
  }

  /// The next packet, and whether it is all of its message (which may go without a response).
  mutating func next(size: Int) -> (packet: Data, single: Bool)? {
    if credit > 0 {
      let count = min(credit, 255)
      credit -= count
      return (Data([RadioHeader.credit, UInt8(count)]), true)
    }
    if current == nil {
      guard !entries.isEmpty else { return nil }
      current = RadioCutter(entries.removeFirst().body)
    }
    guard var cutter = current else { return nil }
    let before = cutter.left, fresh = !cutter.started
    let packet = cutter.next(size: size, number: number)
    number = (number + 1) & RadioHeader.number
    waiting -= before - cutter.left
    current = cutter.done ? nil : cutter
    return (packet, fresh && cutter.done)
  }
}
