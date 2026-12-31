import Foundation

enum WireError: Error { case invalid, tooLong, lost }

/// The protocol's message encoding: JSON's values in a fraction of the bytes. Words the protocol uses
/// all the time are one or two bytes (the list is part of the protocol), and so are small numbers.
enum Pack {
  static let maxDepth = 32

  static let words: [String] = """
    type id re ok control controls items item live v s name value state center status changed values watch panel
    panel.watch panel.changed control.press control.select control.step control.slide direction result error
    code message ping pong time on off hash have catalog icons groups group color kind art states names icon lit
    unit min max step decimals corner button slider stepper gauge stroke fill text door_fl door_fr door_rl
    door_rr hood trunk lock win_fl win_fr win_rl win_rr roof sunshade p_fl p_fr p_rl p_rr t_fl t_fr t_rl t_rr
    level range charging hours minutes speed gear power fan inside outside set ac low high side fog rear_fog
    turn fl flm frm fr l r rl rr driver passenger rm volt amp heat_d vent_d heat_p vent_p wheel ev fuel total
    margin slope accelerator brake automations charge soc charge.watch plug plugged stateName limit limitOn
    latched paused car asleep limitStopped scheduled target fullHours fullMinutes detailsAt planStart planEnd
    enabled inverted onRelease hideName follows placed input.touch input.key input.text input.scroll action down
    move up cancel pointer x y h key press long screen.start screen.power camera.start camera.list cameras
    camera codecs h264 h265 stream stream.stop stream.quality stream.keyframe stream.opened stream.format
    stream.stats stream.ended quality auto fixed maxSize bitRate fps kbps width height rotation codec source
    screen reason levels measuredKbps video.paused video.resumed delayMillis hello welcome auth pair paired
    denied bye unpair protocol server version nonce transport video wifi bluetooth ble device token proof
    platform ios windows allows display lastSeen pairedAt process boot links addresses fingerprint port
    links.get links.result links.changed status.get stats sentBytes droppedFrames inputDropped clipboard
    clipboard.ready clipboard.send clipboard.incoming clipboard.ack clipboard.file.send clipboard.file.incoming
    clipboard.file.ack textFiles active files size modified offset note rows next energy_flow tyres battery
    climate lights parking belts seats air pedals dial car.place car.place.result lat lon at parked whole
    """.split(whereSeparator: \.isWhitespace).map(String.init)

  private static let codes = Dictionary(uniqueKeysWithValues: words.enumerated().map { ($1, $0) })
  private static let powers = [1.0, 10, 100, 1000, 10000]

  // MARK: writing

  /// An object whose keys are written in this order.
  struct Pairs { let list: [(String, Any)] }

  static func encode(_ value: Any) throws -> Data {
    var out = [UInt8]()
    out.reserveCapacity(128)
    try write(value, 0, &out)
    return Data(out)
  }

  private static func write(_ value: Any, _ depth: Int, _ out: inout [UInt8]) throws {
    guard depth <= maxDepth else { throw WireError.invalid }
    if type(of: value) == Bool.self {
      out.append(value as? Bool == true ? 0xF2 : 0xF1)
    } else if let value = value as? String {
      text(value, &out)
    } else if let value = value as? Int {
      whole(value, &out)
    } else if let value = value as? Double {
      decimal(value, &out)
    } else if value is NSNull {
      out.append(0xF0)
    } else if let value = value as? Row {
      count(0xD0, 0xF9, value.count, &out)
      for (key, item) in value {
        text(key, &out)
        try write(item, depth + 1, &out)
      }
    } else if let value = value as? Pairs {
      count(0xD0, 0xF9, value.list.count, &out)
      for (key, item) in value.list {
        text(key, &out)
        try write(item, depth + 1, &out)
      }
    } else if let value = value as? [Any] {
      count(0xC0, 0xF8, value.count, &out)
      for item in value { try write(item, depth + 1, &out) }
    } else {
      throw WireError.invalid
    }
  }

  private static func count(_ small: UInt8, _ large: UInt8, _ count: Int, _ out: inout [UInt8]) {
    if count < 16 {
      out.append(small + UInt8(count))
    } else {
      out.append(large)
      varint(UInt64(count), &out)
    }
  }

  private static func whole(_ value: Int, _ out: inout [UInt8]) {
    if value >= 0 && value < 64 {
      out.append(UInt8(value))
    } else if value >= 0 {
      out.append(0xF3)
      varint(UInt64(value), &out)
    } else {
      out.append(0xF4)
      varint(UInt64(-1 - value), &out)
    }
  }

  private static func decimal(_ value: Double, _ out: inout [UInt8]) {
    guard value.isFinite else {
      out.append(0xF0)
      return
    }
    if value == value.rounded(.toNearestOrEven) && abs(value) < 1e15 {
      whole(Int(value), &out)
      return
    }
    for scale in 1...4 {
      let digits = (value * powers[scale]).rounded(.toNearestOrEven)
      if abs(digits) < 1e15 && digits / powers[scale] == value {
        let whole = Int64(digits)
        out.append(0xF5)
        out.append(UInt8(scale))
        varint(UInt64(bitPattern: (whole << 1) ^ (whole >> 63)), &out)
        return
      }
    }
    out.append(0xF6)
    withUnsafeBytes(of: value.bitPattern.bigEndian) { out.append(contentsOf: $0) }
  }

  private static func text(_ value: String, _ out: inout [UInt8]) {
    if let word = codes[value] {
      if word < 128 {
        out.append(0x40 + UInt8(word))
      } else {
        out.append(0xFA)
        out.append(UInt8(word - 128))
      }
      return
    }
    let bytes = value.utf8
    let count = bytes.count
    if (1...16).contains(count) {
      out.append(0xE0 + UInt8(count - 1))
    } else {
      out.append(0xF7)
      varint(UInt64(count), &out)
    }
    out.append(contentsOf: bytes)
  }

  static func varint(_ value: UInt64, _ out: inout [UInt8]) {
    var value = value
    while value > 0x7F {
      out.append(UInt8(value & 0x7F) | 0x80)
      value >>= 7
    }
    out.append(UInt8(value))
  }

  // MARK: reading

  /// The one object these bytes are; anything else is an error.
  static func decode(_ data: Data) throws -> Row {
    try data.withUnsafeBytes { try decode($0) }
  }

  static func decode(_ bytes: UnsafeRawBufferPointer) throws -> Row {
    var reader = Reader(bytes: bytes)
    guard let row = try reader.value(0) as? Row, reader.at == bytes.count else { throw WireError.invalid }
    return row
  }

  private struct Reader {
    let bytes: UnsafeRawBufferPointer
    var at = 0

    init(bytes: UnsafeRawBufferPointer) { self.bytes = bytes }

    mutating func next() throws -> UInt8 {
      guard at < bytes.count else { throw WireError.invalid }
      defer { at += 1 }
      return bytes[at]
    }

    mutating func varint() throws -> Int {
      var out = 0
      for shift in stride(from: 0, to: 63, by: 7) {
        let byte = Int(try next())
        out |= (byte & 0x7F) << shift
        if byte & 0x80 == 0 { return out }
      }
      throw WireError.invalid
    }

    /// A count of things of at least `each` bytes, which must fit in what is left.
    private mutating func length(_ each: Int) throws -> Int {
      let count = try varint()
      guard count <= (bytes.count - at) / each else { throw WireError.invalid }
      return count
    }

    private mutating func text(_ tag: UInt8) throws -> String? {
      let count: Int
      switch tag {
      case 0x40...0xBF: return Pack.words[Int(tag) - 0x40]
      case 0xFA:
        let word = 128 + Int(try next())
        guard word < Pack.words.count else { throw WireError.invalid }
        return Pack.words[word]
      case 0xE0...0xEF: count = Int(tag) - 0xE0 + 1
      case 0xF7: count = try length(1)
      default: return nil
      }
      guard count <= bytes.count - at else { throw WireError.invalid }
      let slice = UnsafeRawBufferPointer(rebasing: bytes[at..<(at + count)])
      guard let text = strict(slice) else { throw WireError.invalid }
      at += count
      return text
    }

    /// Strict UTF-8: decoding repairs broken bytes, so a text that comes back different was broken.
    private func strict(_ slice: UnsafeRawBufferPointer) -> String? {
      let text = String(decoding: slice, as: UTF8.self)
      return text.utf8.elementsEqual(slice) ? text : nil
    }

    mutating func value(_ depth: Int) throws -> Any {
      guard depth <= Pack.maxDepth else { throw WireError.invalid }
      let tag = try next()
      if tag < 0x40 { return Int(tag) }
      if let text = try text(tag) { return text }
      switch tag {
      case 0xC0...0xCF: return try array(Int(tag) - 0xC0, depth)
      case 0xD0...0xDF: return try object(Int(tag) - 0xD0, depth)
      case 0xF0: return NSNull()
      case 0xF1: return false
      case 0xF2: return true
      case 0xF3: return try varint()
      case 0xF4: return -1 - (try varint())
      case 0xF5:
        let scale = Int(try next())
        guard (1...4).contains(scale) else { throw WireError.invalid }
        let zigzag = try varint()
        return Double((zigzag >> 1) ^ -(zigzag & 1)) / Pack.powers[scale]
      case 0xF6:
        var bits: UInt64 = 0
        for _ in 0..<8 { bits = bits << 8 | UInt64(try next()) }
        let value = Double(bitPattern: bits)
        guard value.isFinite else { throw WireError.invalid }
        return value
      case 0xF8: return try array(length(1), depth)
      case 0xF9: return try object(length(2), depth)
      default: throw WireError.invalid
      }
    }

    private mutating func array(_ count: Int, _ depth: Int) throws -> [Any] {
      guard count <= bytes.count - at else { throw WireError.invalid }
      var out = [Any]()
      out.reserveCapacity(count)
      for _ in 0..<count { out.append(try value(depth + 1)) }
      return out
    }

    private mutating func object(_ count: Int, _ depth: Int) throws -> Row {
      guard count <= (bytes.count - at) / 2 else { throw WireError.invalid }
      var out = Row(minimumCapacity: count)
      for _ in 0..<count {
        guard let key = try text(next()) else { throw WireError.invalid }
        out[key] = try value(depth + 1)
      }
      return out
    }
  }
}
