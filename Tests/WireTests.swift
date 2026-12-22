import Foundation

func bytes(_ hex: Substring) -> Data {
  var out = Data(capacity: hex.utf8.count / 2), high: UInt8?
  for c in hex.utf8 {
    let digit = c < 58 ? c - 48 : c - 87
    if let h = high {
      out.append(h << 4 | digit)
      high = nil
    } else { high = digit }
  }
  return out
}

/// JSON with its keys in order, for the vectors.
private struct Json {
  let text: [UInt8]
  var at = 0

  static func read(_ text: Substring) -> Any {
    var json = Json(text: Array(text.utf8))
    return json.value()
  }

  private mutating func skip() { while at < text.count, [32, 9, 10, 13].contains(text[at]) { at += 1 } }

  private mutating func value() -> Any {
    skip()
    switch text[at] {
    case UInt8(ascii: "{"):
      at += 1
      var list = [(String, Any)]()
      while true {
        skip()
        if text[at] == UInt8(ascii: "}") { break }
        if text[at] == UInt8(ascii: ",") { at += 1 }
        skip()
        let key = string()
        skip()
        at += 1
        list.append((key, value()))
      }
      at += 1
      return Pack.Pairs(list: list)
    case UInt8(ascii: "["):
      at += 1
      var list = [Any]()
      while true {
        skip()
        if text[at] == UInt8(ascii: "]") { break }
        if text[at] == UInt8(ascii: ",") { at += 1 }
        list.append(value())
      }
      at += 1
      return list
    case UInt8(ascii: "\""): return string()
    case UInt8(ascii: "t"):
      at += 4
      return true
    case UInt8(ascii: "f"):
      at += 5
      return false
    case UInt8(ascii: "n"):
      at += 4
      return NSNull()
    default:
      let start = at
      while at < text.count, "+-.0123456789eE".utf8.contains(text[at]) { at += 1 }
      let number = String(decoding: text[start..<at], as: UTF8.self)
      return Int(number) ?? Double(number)!
    }
  }

  private mutating func string() -> String {
    let start = at
    at += 1
    while text[at] != UInt8(ascii: "\"") { at += text[at] == UInt8(ascii: "\\") ? 2 : 1 }
    at += 1
    return try! JSONDecoder().decode([String].self, from: Data([91] + text[start..<at] + [93]))[0]
  }
}

func lines(_ file: String) -> [Substring] {
  // Only at line feeds: texts hold every other kind of line end.
  let data = try! Data(contentsOf: URL(fileURLWithPath: file)).filter { $0 != 13 }
  return data.split(separator: 10).map { Substring(String(decoding: $0, as: UTF8.self)) }
}

func panelFrame(_ center: String) -> Data { try! Data(contentsOf: URL(fileURLWithPath: "Tests/Vectors/panel-\(center).bin")) }

func panelRow(_ center: String) -> Row {
  var framer = Framer(), found = Row()
  try! framer.read(panelFrame(center)) { if case .message(let row) = $0 { found = row } }
  return found
}

func frame(_ kind: UInt8, _ body: Data) -> Data {
  var out = Data()
  withUnsafeBytes(of: UInt32(body.count + 1).bigEndian) { out.append(contentsOf: $0) }
  out.append(kind)
  return out + body
}

private func random(_ dice: inout Dice, _ depth: Int) -> Any {
  switch Int.random(in: 0..<(depth > 3 ? 6 : 8), using: &dice) {
  case 0: return Int.random(in: -70...70, using: &dice)
  case 1: return Int.random(in: Int(Int32.min) * 1000...Int(Int32.max) * 1000, using: &dice)
  case 2: return (Double.random(in: -9999...9999, using: &dice) * 100).rounded() / 100
  case 3: return Bool.random(using: &dice)
  case 4: return Bool.random(using: &dice) ? Pack.words.randomElement(using: &dice)! : String((0..<Int.random(in: 0...30, using: &dice)).map { _ in "aé✓😀 z".randomElement(using: &dice)! })
  case 5: return NSNull()
  case 6: return (0..<Int.random(in: 0...20, using: &dice)).map { _ in random(&dice, depth + 1) }
  default:
    var row = Row()
    for _ in 0..<Int.random(in: 0...20, using: &dice) { row[Pack.words.randomElement(using: &dice)!] = random(&dice, depth + 1) }
    return row
  }
}

func wireTests() {
  equal(Pack.words, String(decoding: try! Data(contentsOf: URL(fileURLWithPath: "Tests/Vectors/words.txt")), as: UTF8.self)
    .split(whereSeparator: \.isWhitespace).map(String.init))
  for line in lines("Tests/Vectors/pack.txt") {
    let tab = line.firstIndex(of: "\t")!
    let packed = bytes(line[..<tab]), value = Json.read(line[line.index(after: tab)...])
    check((try? Pack.encode(value)) == packed, "encode \(line.prefix(80))")
    check(same(try? Pack.decode(packed), value), "decode \(line.prefix(80))")
  }
  var dice = Dice(state: 42)
  var samples = [Data]()
  for _ in 0..<400 {
    let row: Row = ["type": "x", "v": random(&dice, 0)]
    let packed = try! Pack.encode(row)
    samples.append(packed)
    check(same(try? Pack.decode(packed), row), "round trip")
    throwsError("cut short") { _ = try Pack.decode(packed.dropLast()) }
    throwsError("something behind") { _ = try Pack.decode(packed + [0]) }
  }
  // Broken bytes are an error or another object, never a crash or an endless read.
  for _ in 0..<20_000 {
    var data = samples.randomElement(using: &dice)!
    for _ in 0..<Int.random(in: 1...4, using: &dice) { data[data.indices.randomElement(using: &dice)!] = UInt8.random(in: 0...255, using: &dice) }
    _ = try? Pack.decode(data)
  }
  throwsError("deep") { _ = try Pack.decode(Data([0xD1, 0x40] + [UInt8](repeating: 0xC1, count: 60) + [0])) }
  throwsError("bad text") { _ = try Pack.decode(Data([0xD1, 0x40, 0xE1, 0xC3, 0x28])) }
  throwsError("huge list") { _ = try Pack.decode(Data([0xD1, 0x40, 0xF8, 0xFF, 0xFF, 0xFF, 0x7F])) }

  for line in lines("build/deflate.txt") {
    let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
    let plain = bytes(parts[0]), packed = bytes(parts[1])
    check((try? packed.withUnsafeBytes { try Inflate.expand($0, size: plain.count) }) == [UInt8](plain), "inflate \(plain.count)")
    throwsError("size too large") { _ = try packed.withUnsafeBytes { try Inflate.expand($0, size: plain.count + 1) } }
    if !plain.isEmpty { throwsError("size too small") { _ = try packed.withUnsafeBytes { try Inflate.expand($0, size: plain.count - 1) } } }
    if packed.count < 4000 {
      for _ in 0..<20 {
        var broken = packed
        broken[broken.indices.randomElement(using: &dice)!] ^= 1 << UInt8.random(in: 0...7, using: &dice)
        _ = try? broken.withUnsafeBytes { try Inflate.expand($0, size: plain.count) }
      }
    }
  }

  // Frames in any pieces.
  let control = panelRow("control"), status = panelRow("status")
  equal(control.obj("catalog").rows("items").count, 99)
  equal(status.obj("catalog").rows("items").count, 57)
  let video = Data([0, 7, 2, 0, 0, 0, 0, 0, 0, 0, 0, 9, 0, 0, 0, 1, 0x65, 1, 2, 3])
  let file = try! Frame.file(5, offset: 300, bytes: Data([9, 8, 7]))
  let message = try! Frame.message(Pack.encode(["type": "bye", "reason": "x"]))
  let stream = panelFrame("control") + frame(2, video) + file + message + panelFrame("status")
  for round in 0..<60 {
    var framer = Framer(), at = 0, seen = [String]()
    let largest = [1, 3, 17, 900, 100_000][round % 5]
    while at < stream.count {
      let count = min(stream.count - at, Int.random(in: 1...largest, using: &dice))
      try! framer.read(stream[at..<(at + count)]) { item in
        switch item {
        case .message(let row): seen.append(row.str("type"))
        case .voice(let id, let number, let piece): seen.append("voice \(id) \(number) \(piece.count)")
        case .media(let id, let flags, let data): seen.append("video \(id) \(flags) \([UInt8](data))")
        case .file(let request, let offset, let bytes): seen.append("file \(request) \(offset) \([UInt8](bytes))")
        }
      }
      at += count
    }
    equal(seen, ["panel", "video 7 2 [0, 0, 0, 1, 101, 1, 2, 3]", "file 5 300 [9, 8, 7]", "bye", "panel"])
  }
  for bad in [frame(4, Data([1, 2])), frame(1, Data([0xD0])), frame(2, Data([1])), Data([0, 0, 0, 0, 1]), Data([0x7F, 0, 0, 0, 1]), frame(3, Data(count: 13)), frame(5, Data([0xFF, 0xFF, 0xFF, 0xFF, 1]))] {
    throwsError("bad frame \([UInt8](bad.prefix(8)))") {
      var framer = Framer()
      try framer.read(bad) { _ in }
    }
  }
  throwsError("too long") { _ = try Frame.message(Data(count: Frame.maxClient)) }
  throwsError("file too long") { _ = try Frame.file(1, offset: 0, bytes: Data(count: Frame.chunk + 1)) }
}

// MARK: a whole login over a real link's frames

/// Raw deflate with the fixed codes and nothing repeated.
private func deflate(_ plain: Data) -> Data {
  var bits = [Bool]()
  func code(_ value: Int, _ count: Int) { for i in (0..<count).reversed() { bits.append(value >> i & 1 == 1) } }
  bits += [true, true, false]
  for byte in plain { byte < 144 ? code(0x30 + Int(byte), 8) : code(0x190 + Int(byte) - 144, 9) }
  code(0, 7)
  var out = Data(count: (bits.count + 7) / 8)
  for (i, bit) in bits.enumerated() where bit { out[i / 8] |= 1 << UInt8(i % 8) }
  return out
}

private func deflatedFrame(_ row: Row) -> Data {
  let packed = try! Pack.encode(row)
  var body = Data(), size = packed.count
  repeat {
    body.append(UInt8(size & 0x7F) | (size > 0x7F ? 0x80 : 0))
    size >>= 7
  } while size > 0
  return frame(5, body + deflate(packed))
}

private final class ScriptedPort: BytePort {
  let queue = DispatchQueue(label: "test.port")
  var data: ((Data) -> Void)?
  let waiting = 0
  func open(ready: @escaping (String, String) -> Void, data: @escaping (Data) -> Void, closed: @escaping (String) -> Void) {
    self.data = data
    ready("pin", "192.168.1.2")
  }
  func write(_ bytes: Data) {}
  func close() {}
}

/// The car's welcome comes plain or deflated, in whatever parts.
func loginTests() {
  let row: Row = [
    "type": "welcome", "re": 1, "video": true, "process": "p", "boot": 412,
    "allows": ["controls", "status", "screen", "cameras", "talk", "listen", "é"], "links": ["addresses": ["192.168.1.2"]] as Row,
  ]
  for (whole, part) in [(try! Frame.message(Pack.encode(row)), 1000), (deflatedFrame(row), 1000), (deflatedFrame(row), 1)] {
    let port = ScriptedPort(), world = World()
    let login = Login(StreamLink(port, address: "192.168.1.2"), services: world.services, reach: 5)
    var welcomed: Row?, ends = 0
    login.decide = { login in
      .prove(Car(id: "car-1", name: "Song", device: "dev", token: "t", pin: "pin", addresses: [], radio: "", lastConnected: nil, lastKind: .wifi))
    }
    login.onWelcome = { welcomed = $2 }
    login.onEnd = { _, _ in ends += 1 }
    login.start()
    let hello = try! Frame.message(Pack.encode(["type": "hello", "protocol": 2, "version": "6.0.0", "name": "Song", "id": "car-1", "nonce": "n", "transport": "wifi", "video": true]))
    port.queue.sync {
      for at in stride(from: 0, to: (hello + whole).count, by: part) { port.data?(Data((hello + whole).dropFirst(at).prefix(part))) }
    }
    wait(2) { welcomed != nil || ends > 0 }
    equal(welcomed?.texts("allows") ?? [], row.texts("allows"))
    check(welcomed?.int("boot") == 412 && ends == 0)
  }
}

// MARK: Bluetooth packets

/// The car's side of the packets: cuts messages up, deflated bodies included.
private func cut(_ body: Data, data: Bool, deflated: Bool = false, size: Int, _ numbers: inout [UInt8]) -> [Data] {
  var cutter = RadioCutter(body, data: data, deflated: deflated), out = [Data]()
  while !cutter.done {
    out.append(cutter.next(size: size, number: numbers[data ? 1 : 0]))
    numbers[data ? 1 : 0] = (numbers[data ? 1 : 0] + 1) & 7
  }
  return out
}

final class FakePacketPort: PacketPort {
  let queue = DispatchQueue(label: "test.radio")
  var connected: (() -> Void)?
  var packetSize = 182, canWriteNow = true
  var written = [(Data, Bool)]()
  var closes = 0
  var subscribed: (() -> Void)?, answered: (() -> Void)?, packet: ((Data) -> Void)?, ended: ((String) -> Void)?
  func open(
    connected: @escaping () -> Void, subscribed: @escaping () -> Void, answered: @escaping () -> Void,
    packet: @escaping (Data) -> Void, closed: @escaping (String) -> Void
  ) {
    (self.subscribed, self.answered, self.packet, ended) = (subscribed, answered, packet, closed)
    self.connected = connected
    queue.async { self.connected?() }
  }
  func write(_ packet: Data, response: Bool) { written.append((packet, response)) }
  func close() { closes += 1 }

  func on(_ work: @escaping () -> Void) { queue.sync(execute: work) }
}

func radioTests() {
  var dice = Dice(state: 7)
  // Two channels interleaved, any packet size.
  for _ in 0..<120 {
    var numbers: [UInt8] = [0, 0], joiner = RadioJoiner(), lanes = [[Data](), [Data]()], sent = [[Row](), [Row]()]
    for i in 0..<12 {
      let row: Row = ["type": "values", "n": i, "text": String(repeating: "ab", count: Int.random(in: 0...400, using: &dice))]
      let lane = Int.random(in: 0...1, using: &dice)
      lanes[lane] += cut(try! Pack.encode(row), data: lane == 1, size: Int.random(in: 20...244, using: &dice), &numbers)
      sent[lane].append(row)
    }
    var got = [Row]()
    while !lanes[0].isEmpty || !lanes[1].isEmpty {
      let lane = lanes[0].isEmpty ? 1 : lanes[1].isEmpty ? 0 : Int.random(in: 0...1, using: &dice)
      if let row = try! joiner.add(lanes[lane].removeFirst()) { got.append(row) }
    }
    equal(got.count, 12)
    check(sent.flatMap { $0 }.allSatisfy { row in got.contains { same($0, row) } })
  }
  // A catalog as the car deflates it.
  do {
    var numbers: [UInt8] = [0, 0], joiner = RadioJoiner(), found: Row?
    for packet in cut(panelFrame("control").dropFirst(5), data: true, deflated: true, size: 244, &numbers) { found = try joiner.add(packet) ?? found }
    equal(found?.str("type"), "panel")
    equal(joiner.owed, 30)
  } catch { check(false, "\(error)") }
  // A packet lost anywhere is noticed at once or with the next one.
  let body = try! Pack.encode(["type": "values", "text": String(repeating: "q", count: 600)])
  for lost in 0..<6 {
    var numbers: [UInt8] = [0, 0], joiner = RadioJoiner()
    var packets = cut(body, data: true, size: 100, &numbers) + cut(body, data: true, size: 100, &numbers)
    packets.remove(at: lost)
    throwsError("lost packet \(lost)") { for packet in packets { _ = try joiner.add(packet) } }
  }
  for _ in 0..<20_000 {
    var joiner = RadioJoiner()
    for _ in 0..<3 { _ = try? joiner.add(Data((0..<Int.random(in: 0...30, using: &dice)).map { _ in UInt8.random(in: 0...255, using: &dice) })) }
  }

  // What waits: whole messages in order, a pong first, moves replaced, credit between.
  func joined(_ queue: inout RadioQueue, size: Int = 50) -> [Row] {
    var joiner = RadioJoiner(), out = [Row]()
    while let (packet, single) = queue.next(size: size) {
      check(packet.count <= size)
      let row = try! joiner.add(packet)
      if single, packet.first != 8 { check(row != nil) }
      if let row { out.append(row) }
    }
    return out
  }
  var queue = RadioQueue()
  func put(_ row: Row, _ rank: Rank = .normal) -> Bool { queue.push(try! Pack.encode(row), rank) }
  _ = put(["type": "a", "text": String(repeating: "l", count: 200)])
  var rest = [Row](), joiner = RadioJoiner()
  _ = try! joiner.add(queue.next(size: 50)!.packet)
  _ = put(["type": "down"], .touch(1))
  for x in 0..<20 { _ = put(["type": "move", "x": x], .move(1)) }
  _ = put(["type": "pong"], .urgent)
  _ = put(["type": "up"], .touch(1))
  _ = put(["type": "move", "x": 99], .move(1))
  queue.give(credit: 6)
  equal(queue.next(size: 50)?.packet, Data([8, 6]))
  while let (packet, _) = queue.next(size: 50) { if let row = try! joiner.add(packet) { rest.append(row) } }
  equal(rest.map { $0.str("type") }, ["a", "pong", "down", "move", "up", "move"])
  equal(rest[3].int("x"), 19)
  check(queue.isEmpty && queue.waiting == 0)
  check(!put(["type": "long", "text": String(repeating: "x", count: 70_000)]))
  _ = joined(&queue)

  // The link: single packets without a response, long ones with; credit; a new subscription starts over.
  let port = FakePacketPort(), link = RadioLink(port, address: "p")
  var events = [String]()
  link.onEvent = { event in
    switch event {
    case .opened: events.append("opened")
    case .message(let row): events.append(row.str("type"))
    case .closed(let why): events.append("closed " + why)
    case .file: break
    }
  }
  link.open()
  port.on {}
  check(link.send(try! Pack.encode(["type": "early"]), .normal))
  port.on {}
  equal(port.written.count, 0)
  port.on { port.subscribed?() }
  equal(port.written.map(\.1), [false])
  check(link.send(try! Pack.encode(["type": "long", "text": String(repeating: "z", count: 400)]), .normal))
  port.on {}
  equal(port.written.count, 2)
  check(port.written[1].1, "a long message asks for a response")
  port.on { port.answered?() }
  port.on { port.answered?() }
  port.on { port.answered?() }
  equal(port.written.count, 4)
  port.canWriteNow = false
  _ = link.send(try! Pack.encode(["type": "x"]), .normal)
  _ = link.send(try! Pack.encode(["type": "y"]), .normal)
  port.on {}
  equal(port.written.count, 5)
  check(port.written[4].1, "without room, the response paces it")
  port.canWriteNow = true
  port.on { port.answered?() }
  equal(port.written.count, 6)
  var numbers: [UInt8] = [0, 0]
  let packets = (0..<14).flatMap { _ in cut(try! Pack.encode(["type": "values"]), data: true, size: 100, &numbers) }
  port.on { packets.forEach { port.packet?($0) } }
  equal(port.written.suffix(2).map { [UInt8]($0.0) }, [[8, 6], [8, 6]])
  // The car's ping is answered without the main thread.
  let before = port.written.count
  port.on { cut(try! Pack.encode(["type": "ping", "time": 5]), data: false, size: 100, &numbers).forEach { port.packet?($0) } }
  equal(port.written.count, before + 1)
  // Subscribed again on the same connection: the car counts from 0 and greets anew.
  port.on { port.subscribed?() }
  numbers = [0, 0]
  let again = cut(try! Pack.encode(["type": "hello"]), data: false, size: 100, &numbers) + cut(try! Pack.encode(["type": "values"]), data: true, size: 100, &numbers)
  port.on { again.forEach { port.packet?($0) } }
  let wrote = port.written.count
  _ = link.send(try! Pack.encode(["type": "auth"]), .normal)
  port.on {}
  equal(port.written.count, wrote + 1)
  equal(port.written.last?.0.first, 0x60)
  let five = (0..<5).flatMap { _ in cut(try! Pack.encode(["type": "values"]), data: true, size: 100, &numbers) }
  port.on { five.forEach { port.packet?($0) } }
  equal(port.written.last.map { [UInt8]($0.0) }, [8, 6])
  // A lost packet ends the link, once.
  port.on {
    port.packet?(Data([0xE3, 1]))
    port.packet?(Data([0xE3, 1]))
    port.ended?("later")
  }
  wait(1) { events.contains { $0.hasPrefix("closed") } }
  equal(events.filter { $0.hasPrefix("closed") }.count, 1)
  equal(events.filter { $0 == "hello" }.count, 1)
  link.close()
  check(port.closes > 0)
}
