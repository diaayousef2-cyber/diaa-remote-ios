import Foundation

/// What a link hands over, in order.
enum LinkEvent {
  /// The transport itself stands (Bluetooth: connected; the car's greeting follows).
  case opened
  case message(Row)
  case file(request: Int, offset: Int, bytes: Data)
  case closed(String)
}

/// The frames of every link but Bluetooth LE: length:u32 kind:u8 payload, big-endian.
enum Frame {
  static let maxClient = 256 * 1024
  static let maxMessage = 4 * 1024 * 1024
  static let maxMedia = 16 * 1024 * 1024
  static let chunk = 128 * 1024
  static let maxFile = 8 * 1024 * 1024 * 1024

  static func message(_ packed: Data) throws -> Data {
    guard packed.count < maxClient else { throw WireError.tooLong }
    var out = Data(capacity: packed.count + 5)
    append(UInt32(packed.count + 1), to: &out)
    out.append(1)
    out.append(packed)
    return out
  }

  static func file(_ request: Int, offset: Int, bytes: Data) throws -> Data {
    guard (1...Int(Int32.max)).contains(request), offset >= 0, (1...chunk).contains(bytes.count),
      offset <= maxFile - bytes.count
    else { throw WireError.invalid }
    var out = Data(capacity: bytes.count + 17)
    append(UInt32(bytes.count + 13), to: &out)
    out.append(3)
    append(UInt32(request), to: &out)
    append(UInt64(offset), to: &out)
    out.append(bytes)
    return out
  }

  static func voice(_ stream: Int, _ number: Int, _ piece: [UInt8]) -> Data {
    var out = Data(capacity: piece.count + 9)
    append(UInt32(piece.count + 5), to: &out)
    out.append(4)
    append(UInt16(truncatingIfNeeded: stream), to: &out)
    append(UInt16(truncatingIfNeeded: number), to: &out)
    out.append(contentsOf: piece)
    return out
  }

  private static func append<T: FixedWidthInteger>(_ value: T, to out: inout Data) {
    withUnsafeBytes(of: value.bigEndian) { out.append(contentsOf: $0) }
  }
}

/// Puts a byte stream's frames together again. Each frame's bytes are copied once, straight into
/// the frame, whatever pieces they arrive in.
struct Framer {
  enum Item {
    case message(Row)
    case media(stream: Int, flags: Int, data: Data)
    case file(request: Int, offset: Int, bytes: Data)
    case voice(stream: Int, number: Int, piece: [UInt8])
  }

  private var head = [UInt8]()
  private var body = Data()
  private var missing = 0
  private var kind: UInt8 = 0

  mutating func read(_ data: Data, _ found: (Item) throws -> Void) throws {
    var at = data.startIndex
    while at < data.endIndex {
      if missing == 0 {
        let count = min(5 - head.count, data.endIndex - at)
        head.append(contentsOf: data[at..<(at + count)])
        at += count
        guard head.count == 5 else { return }
        try begin()
      }
      let count = min(missing, data.endIndex - at)
      guard count > 0 else { return }
      body.append(data[at..<(at + count)])
      at += count
      missing -= count
      if missing == 0 {
        let whole = body
        body = Data()
        try found(finish(whole))
      }
    }
  }

  private mutating func begin() throws {
    let size = Int(head[0]) << 24 | Int(head[1]) << 16 | Int(head[2]) << 8 | Int(head[3])
    kind = head[4]
    head.removeAll(keepingCapacity: true)
    let allowed: ClosedRange<Int>
    switch kind {
    case 1, 5: allowed = 2...(Frame.maxMessage + 1)
    case 2: allowed = 14...Frame.maxMedia
    case 3: allowed = 14...(13 + Frame.chunk)
    // A piece of another size is dropped where it is heard, not the link.
    case 4: allowed = 5...4096
    default: throw WireError.invalid
    }
    guard allowed.contains(size) else { throw WireError.invalid }
    missing = size - 1
    // A stated length alone reserves little; a long frame grows as it really arrives.
    body = Data(capacity: min(missing, 256 * 1024))
  }

  private func finish(_ body: Data) throws -> Item {
    let start = body.startIndex
    func number(_ from: Int, _ count: Int) -> UInt64 {
      body[(start + from)..<(start + from + count)].reduce(0) { $0 << 8 | UInt64($1) }
    }
    switch kind {
    case 2:
      return .media(stream: Int(number(0, 2)), flags: Int(body[start + 2]), data: body[(start + 12)...])
    case 3:
      let request = Int(number(0, 4)), offset = number(4, 8)
      guard (1...Int(Int32.max)).contains(request), offset <= UInt64(Frame.maxFile - (body.count - 12))
      else { throw WireError.invalid }
      return .file(request: request, offset: Int(offset), bytes: body[(start + 12)...])
    case 4: return .voice(stream: Int(number(0, 2)), number: Int(number(2, 2)), piece: [UInt8](body[(start + 4)...]))
    default:
      let row = kind == 1
        ? try Pack.decode(body) : try body.withUnsafeBytes { try Inflate.message($0, limit: Frame.maxMessage) }
      guard !row.str("type").isEmpty else { throw WireError.invalid }
      return .message(row)
    }
  }
}
