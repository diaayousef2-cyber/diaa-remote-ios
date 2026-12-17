// Keep frame boundaries intact even when the MTU changes between acknowledgements.
// A pong can pass queued work, but never the unfinished bytes of another frame.
import Foundation
#if canImport(CoreGraphics)
  import CoreGraphics
#endif

// Numeric text fields use a separate draft so an empty or incomplete value never
// silently becomes zero. Optional trip costs and capacity accept explicit null.

typealias Row = [String: Any]

func mergeControl(_ current: Row, _ patch: Row) -> Row {
  var merged = current.merging(patch) { _, latest in latest }
  if let live = patch["live"] as? Row {
    merged["live"] = current.obj("live").merging(live) { _, latest in latest }
  }
  return merged
}
extension Dictionary where Key == String, Value == Any {
  func str(_ key: String) -> String { self[key] as? String ?? "" }
  func int(_ key: String) -> Int { (self[key] as? NSNumber)?.intValue ?? 0 }
  func flag(_ key: String) -> Bool { self[key] as? Bool ?? false }
  func rows(_ key: String) -> [Row] { self[key] as? [Row] ?? [] }
  func obj(_ key: String) -> Row { self[key] as? Row ?? [:] }
  func label(_ key: String) -> String {
    guard let v = self[key], !(v is NSNull) else { return "—" }
    if let n = v as? NSNumber {
      if String(cString: n.objCType) == "c" { return n.boolValue ? "On" : "Off" }
      return n.doubleValue.formatted(.number.precision(.fractionLength(0...2)))
    }
    return String(describing: v)
  }
}
enum WireError: Error { case invalid, tooLarge }
enum Packet {
  case message(Row)
  case video(Int, Int, Data)
  case file(Int, Int, Data)
}
struct Wire {
  static let chunk = 128 * 1024
  static let fileLimit = 8 * 1024 * 1024 * 1024
  static let blePayload = 192
  var allowBLEFragments = false
  private var buffer = Data()
  private var bleMessage: Data?
  var hasPartialFrame: Bool { !buffer.isEmpty }
  static func encode(_ row: Row) throws -> Data {
    guard JSONSerialization.isValidJSONObject(row) else { throw WireError.invalid }
    let bytes = try JSONSerialization.data(withJSONObject: row)
    guard bytes.count < 262144 else { throw WireError.tooLarge }
    var length = UInt32(bytes.count + 1).bigEndian
    var output = withUnsafeBytes(of: &length) { Data($0) }
    output.append(1)
    output.append(bytes)
    return output
  }
  static func file(_ request: Int, offset: Int, bytes: Data) throws -> Data {
    guard (1...Int(Int32.max)).contains(request), offset >= 0, (1...chunk).contains(bytes.count),
      offset <= fileLimit - bytes.count
    else { throw WireError.invalid }
    var length = UInt32(bytes.count + 13).bigEndian
    var id = UInt32(request).bigEndian
    var position = UInt64(offset).bigEndian
    var data = Data(capacity: bytes.count + 17)
    withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
    data.append(3)
    withUnsafeBytes(of: &id) { data.append(contentsOf: $0) }
    withUnsafeBytes(of: &position) { data.append(contentsOf: $0) }
    data.append(bytes)
    return data
  }

  static func bluetoothFrames(_ data: Data) -> [Data] {
    guard data.count > blePayload else { return [data] }
    return stride(from: data.startIndex, to: data.endIndex, by: blePayload).map { start in
      let end = min(start + blePayload, data.endIndex)
      var length = UInt32(end - start + 2).bigEndian
      var frame = withUnsafeBytes(of: &length) { Data($0) }
      frame.append(4)
      frame.append((start == data.startIndex ? 1 : 0) | (end == data.endIndex ? 2 : 0))
      frame.append(data[start..<end])
      return frame
    }
  }
  mutating func read(_ data: Data) throws -> [Packet] {
    buffer.append(data)
    var result = [Packet]()
    while buffer.count >= 5 {
      let i = buffer.startIndex
      let size = buffer.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
      let kind = buffer[i + 4]
      guard
        (kind == 1 && (2...4_194_304).contains(size))
          || (kind == 2 && (14...16_777_216).contains(size))
          || (kind == 3 && (14...(13 + Self.chunk)).contains(size))
          || (allowBLEFragments && kind == 4 && (3...194).contains(size))
      else { throw WireError.invalid }
      guard buffer.count >= size + 4 else { break }
      let end = i + 4 + size
      if kind == 1 {
        guard let row = try JSONSerialization.jsonObject(with: buffer[i + 5..<end]) as? Row,
          !row.str("type").isEmpty
        else { throw WireError.invalid }
        result.append(.message(row))
      } else if kind == 2 {
        result.append(
          .video(
            Int(buffer[i + 5]) * 256 + Int(buffer[i + 6]), Int(buffer[i + 7]), buffer[i + 17..<end])
        )
      } else if kind == 3 {
        let request = buffer[i + 5..<i + 9].reduce(0) { ($0 << 8) | Int($1) }
        let offset = buffer[i + 9..<i + 17].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        guard (1...Int(Int32.max)).contains(request), offset <= UInt64(Self.fileLimit - (size - 13))
        else { throw WireError.invalid }
        result.append(.file(request, Int(offset), buffer[i + 17..<end]))
      } else {
        let flags = buffer[i + 5]
        guard flags & ~UInt8(3) == 0 else { throw WireError.invalid }
        if flags & 1 != 0 { bleMessage = Data() }
        guard let count = bleMessage?.count, count <= 4_194_308 - (size - 2) else {
          throw WireError.invalid
        }
        bleMessage?.append(buffer[i + 6..<end])
        if flags & 2 != 0 {
          guard let bytes = bleMessage, bytes.count >= 5, bytes[bytes.startIndex + 4] == 1 else {
            throw WireError.invalid
          }
          bleMessage = nil
          var decoder = Wire()
          let complete = try decoder.read(bytes)
          guard complete.count == 1, !decoder.hasPartialFrame else { throw WireError.invalid }
          result.append(contentsOf: complete)
        }
      }
      buffer.removeFirst(size + 4)
    }
    return result
  }
}
struct Access {
  var allowed = Set<String>()
  var video = false
  init(_ welcome: Row = [:], ble: Bool = false) {
    allowed = Set(welcome["allows"] as? [String] ?? [])
    video = !ble && welcome.flag("video")
  }
  func permits(_ command: String) -> Bool {
    switch command.split(separator: ".").first {
    case "camera": return video && allowed.contains("cameras")
    case "screen": return allowed.contains("screen") && (command == "screen.power" || video)
    case "wifi": return command == "wifi.endpoints"
    case "stream": return video
    case "input": return allowed.contains("screen")
    case "controls", "control": return allowed.contains("controls")
    case "statuscenter": return allowed.contains("status")
    case "charge": return allowed.contains("charging")
    case "clipboard":
      return allowed.contains("clipboard")
        && (!command.hasPrefix("clipboard.file.") || allowed.contains("textFiles"))
    case "files", "capture": return video && allowed.contains("files")
    case "trips", "automations", "charging", "logs", "restart":
      return allowed.contains(String(command.prefix(while: { $0 != "." })))
    default: return ["ping", "pong", "unpair", "status.get", "bye"].contains(command)
    }
  }
}
struct Annex {
  // Annex B start codes can be three or four bytes. Retain slices until conversion.
  static func units(_ data: Data) -> [Data] {
    var output = [Data]()
    var zeros = 0
    var start: Int?
    for i in data.indices {
      if data[i] == 0 {
        zeros += 1
        continue
      }
      if data[i] == 1 && zeros >= 2 {
        if let start, i - zeros > start { output.append(data[start..<i - zeros]) }
        start = i + 1
        if output.count > 512 { return [] }
      }
      zeros = 0
    }
    if let start, data.endIndex - zeros > start {
      output.append(data[start..<(data.endIndex - zeros)])
    }
    return output
  }
}
func csv(_ rows: [Row]) -> String {
  let keys = Set(rows.flatMap(\.keys)).sorted()
  func quote(_ s: String) -> String {
    let protect =
      s.trimmingCharacters(in: .whitespacesAndNewlines).first.map { "=+-@".contains($0) } ?? false
    return "\"" + (protect ? "'" : "") + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
  }
  return
    ([keys.map(quote).joined(separator: ",")]
    + rows.map { row in
      keys.map { k in
        guard let v = row[k], !(v is NSNull) else { return "" }
        return (v as? NSNumber)?.stringValue ?? quote(String(describing: v))
      }.joined(separator: ",")
    }).joined(separator: "\r\n")
}
struct RadioQueue {
  private var frames = [Data]()
  private var commands = [Data]()
  private var heartbeat: Data?
  private var active = Data()
  private(set) var writing = false
  private(set) var bytes = 0
  mutating func push(_ data: Data, priority: Bool = false, command: Bool = false) throws {
    try push([data], priority: priority, command: command)
  }
  mutating func push(_ parts: [Data], priority: Bool, command: Bool) throws {
    guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty }) else { throw WireError.invalid }
    if priority {
      guard parts.count == 1 else { throw WireError.invalid }
      let data = parts[0]
      bytes += data.count - (heartbeat?.count ?? 0)
      heartbeat = data
      return
    }
    let added = parts.reduce(0) { $0 + $1.count }
    guard bytes + added <= (command ? 25 * 1024 : 24 * 1024),
      frames.count + commands.count + parts.count <= (command ? 136 : 132)
    else {
      throw WireError.tooLarge
    }
    if command { commands.append(contentsOf: parts) } else { frames.append(contentsOf: parts) }
    bytes += added
  }
  mutating func next(mtu: Int, holdOrdinary: Bool = false) -> Data? {
    guard !writing, mtu > 0, bytes > 0 else { return nil }
    if active.isEmpty {
      if let heartbeat {
        active = heartbeat
        self.heartbeat = nil
      } else {
        if holdOrdinary && commands.isEmpty { return nil }
        active = commands.isEmpty ? frames.removeFirst() : commands.removeFirst()
      }
    }
    let count = min(mtu, 180, active.count)
    let chunk = active.prefix(count)
    active.removeFirst(count)
    bytes -= count
    writing = true
    return chunk
  }
  mutating func acknowledge() { writing = false }
}
struct InvalidField: Error { let key: String }
func changedSettings(_ fields: Row, original: Row, numbers: [String: String], all: Bool) throws
  -> Row
{
  var changes = Row()
  for (key, var value) in fields {
    let number = value as? NSNumber
    if value is NSNull || number.map({ String(cString: $0.objCType) != "c" }) == true {
      let raw = (numbers[key] ?? number?.stringValue ?? "").trimmingCharacters(
        in: .whitespacesAndNewlines)
      let decimal = raw.replacingOccurrences(of: ",", with: ".")
      if raw.isEmpty && ["fuel_price", "elec_price", "capacity_kwh", "tank_l"].contains(key) {
        value = NSNull()
      } else if let i = Int(raw) {
        value = i
      } else if let d = Double(decimal), d.isFinite {
        value = d
      } else {
        throw InvalidField(key: key)
      }
    }
    if all || !((value as? NSObject)?.isEqual(original[key]) ?? false) { changes[key] = value }
  }
  return changes
}
enum TouchMap {
  static func image(in bounds: CGRect, aspect: CGFloat) -> CGRect {
    guard bounds.width > 0, bounds.height > 0, aspect.isFinite, aspect > 0 else { return .zero }
    let w = min(bounds.width, bounds.height * aspect)
    let h = min(bounds.height, bounds.width / aspect)
    return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
  }
  static func normalized(_ p: CGPoint, in area: CGRect, starting: Bool) -> CGPoint? {
    guard area.width > 0, area.height > 0, p.x.isFinite, p.y.isFinite, !starting || area.contains(p)
    else { return nil }
    return CGPoint(
      x: min(1, max(0, (p.x - area.minX) / area.width)),
      y: min(1, max(0, (p.y - area.minY) / area.height)))
  }
}

struct CameraZoom {
  private(set) var scale: CGFloat = 1
  private(set) var offset = CGPoint.zero

  mutating func change(by factor: CGFloat, from start: CGPoint, to end: CGPoint, in image: CGRect) {
    guard factor.isFinite, factor > 0, start.x.isFinite, start.y.isFinite, end.x.isFinite,
      end.y.isFinite, !image.isEmpty
    else { return }
    let zoom = min(5, max(1, scale * factor))
    let ratio = zoom / scale
    offset = CGPoint(
      x: end.x - image.midX - (start.x - image.midX - offset.x) * ratio,
      y: end.y - image.midY - (start.y - image.midY - offset.y) * ratio)
    scale = zoom
  }

  mutating func constrain(image: CGRect, viewport: CGRect) {
    let x = image.width * (scale - 1) / 2
    let y = image.height * (scale - 1) / 2
    let limitX = min(x, max(0, (image.width * scale - viewport.width) / 2))
    let limitY = min(y, max(0, (image.height * scale - viewport.height) / 2))
    offset = CGPoint(x: min(limitX, max(-limitX, offset.x)), y: min(limitY, max(-limitY, offset.y)))
  }
}
