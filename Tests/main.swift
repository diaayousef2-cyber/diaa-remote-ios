import Foundation
#if canImport(CoreGraphics)
  import CoreGraphics
#endif

// Deliberately reorder UI events, transport failures and server replies.

var seed: UInt64 = 0x9258_f300
func random(_ n: Int) -> Int {
  seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
  return Int(seed >> 32) % n
}
let welcome: Row = [
  "allows": [
    "controls", "screen", "cameras", "status", "automations", "logs", "restart", "charging",
    "trips",
  ], "video": true,
]
let radio = Access(welcome, ble: true)
for command in ["camera.start", "camera.list", "screen.start", "stream.keyframe", "stream.quality"]
{
  precondition(!radio.permits(command) && Access(welcome).permits(command))
}
for command in [
  "controls.get", "control.select", "statuscenter.watch", "input.touch", "screen.power",
  "trips.get", "charge.watch", "automations.list", "logs.activity", "restart.app",
] {
  precondition(radio.permits(command) && !Access().permits(command))
}
let frame = try Wire.encode(["type": "charge", "soc": 75, "text": "مرحبا 🚙"])
let media = Data([0, 0, 0, 18, 2, 0, 11, 2, 0, 0, 0, 0, 0, 0, 0, 0, 7, 0, 0, 1, 101, 9])
let sample = frame + media + frame
func verify(_ chunks: [Data]) throws {
  var w = Wire()
  let packets = try chunks.flatMap { try w.read($0) }
  guard packets.count == 3, case .message(let a) = packets[0],
    case .video(11, 2, let bytes) = packets[1], case .message(let b) = packets[2],
    a.int("soc") == 75, b.str("text") == "مرحبا 🚙", Annex.units(bytes) == [Data([101, 9])]
  else { fatalError("Fragmentation") }
}
for i in 0...sample.count { try verify([sample.prefix(i), sample.dropFirst(i)]) }
try verify(sample.map { Data([$0]) })
for bad in [
  [0, 0, 0, 0, 1], [255, 255, 255, 255, 2], [0, 0, 0, 1, 3], [0, 0, 0, 13, 2],
  [0, 0, 0, 3, 1, 91, 93],
] as [[UInt8]] {
  var w = Wire()
  do {
    _ = try w.read(Data(bad))
    fatalError("Invalid frame accepted")
  } catch {}
}
precondition(
  Annex.units(Data([0, 0, 0, 1, 103, 1, 0, 0, 1, 104, 0, 0])) == [Data([103, 1]), Data([104])])
precondition(csv([["m": "=2+2", "n": "a\"b"]]).contains("\"'=2+2\",\"a\"\"b\""))
for i in 0..<20000 {
  var bytes = sample
  for _ in 0...random(8) { bytes[random(bytes.count)] = UInt8(random(256)) }
  var w = Wire()
  var pos = 0
  while pos < bytes.count {
    let end = min(bytes.count, pos + 1 + random(57))
    do { _ = try w.read(bytes[pos..<end]) } catch { break }
    pos = end
  }
  if i % 4 == 0 { bytes = Data((0..<random(1024)).map { _ in UInt8(random(5)) }) }
  for unit in Annex.units(bytes) { precondition(!unit.isEmpty && unit.count <= bytes.count) }
}
print(
  "PASS · split boundaries, byte streams, BLE permissions, CSV, Annex B and 20,000 deterministic mutations"
)
let pairingTestRoot = URL(fileURLWithPath: "build/pairing-" + UUID().uuidString, isDirectory: true)
let pairingDirectory = pairingTestRoot.appendingPathComponent("Pairings", isDirectory: true)
let pairingFile = pairingDirectory.appendingPathComponent("pairings.json")
let pairingStore = PairingStore(directory: pairingDirectory)
defer { try? FileManager.default.removeItem(at: pairingTestRoot) }
let session = Session(pairingStore: pairingStore)
precondition(session.cars.isEmpty && session.issue.isEmpty)
let greeting: Row = ["type": "hello", "protocol": 1, "id": "car", "nonce": "random", "name": "BYD"]
let logged = welcome.merging(["type": "welcome", "boot": 2, "process": "abc"]) { _, v in v }
func receive(_ r: Row) { session.link?.packet?(.message(r)) }
session.connect(host: "test")
receive(greeting)
precondition(session.pairing && session.link!.sent.isEmpty)
session.pair("123456")
session.link?.pin = "changed"
receive(greeting)
precondition(session.link == nil && session.cars.isEmpty)
session.connect(host: "test")
receive(greeting)
session.pair("123456")
receive(greeting)
precondition(session.link!.sent.first?.str("type") == "pair")
receive(["type": "paired", "device": "iPad", "token": String(repeating: "x", count: 40)])
receive(logged)
precondition(session.ready && session.page == .controls && session.cars.count == 1)
precondition(Page.allCases.allSatisfy { $0.available(session.access) })
let sent = session.link!.sent.count
session.watches()
precondition(session.link!.sent.count == sent)
receive(["type": "ping", "time": 1234])
precondition(session.link!.sent.last!.str("type") == "pong")
session.send("trips.get") { r in precondition(r.str("type") == "trips.get.result") }
receive(["type": "trips.get.result", "re": session.serial])
precondition(session.waiting[session.serial] == nil)
session.recovery = ("car", "boot", "1")
session.disconnect()
session.scan()
session.connect(peer: CBPeripheral())
receive(greeting)
precondition(session.link!.sent.first?.str("type") == "auth")
receive(logged)
precondition(
  session.recovery == nil && session.ble && !session.access.video
    && !Page.cameras.available(session.access))
let count = session.link!.sent.count
session.play()
session.send("screen.start")
session.send("camera.list")
precondition(session.link!.sent.count == count)
session.send("input.key", ["key": "back"])
precondition(session.link!.sent.count == count + 1)
session.disconnect()
print(
  "PASS · certificate substitution, pairing, auth dispatch, watches, request routing, restart and BLE session"
)
let glyphs = [
  "M20 14.5A8.5 8.5 0 1 1 9.5 4a7 7 0 0 0 10.5 10.5z", "M10 6h2.5a6 6 0 0 1 0 12H10z",
  "M8 8L8 16Z M3 3Q2 1 0 0T10 22",
  "M12 3a6 6 0 0 0-3.5 10.9c.6.5 1 1.2 1 2.1h5c0-.9.4-1.6 1-2.1A6 6 0 0 0 12 3Z",
]
for glyph in glyphs {
  let segments = try SymbolPath.parse(glyph)
  precondition(segments.count >= 3)
}
for _ in 0..<5000 {
  var input = Array(glyphs[random(glyphs.count)].utf8)
  for _ in 0...random(4) { input[random(input.count)] = UInt8(random(128)) }
  _ = try? SymbolPath.parse(String(decoding: input, as: UTF8.self))
}
print("PASS · control symbols and 5,000 SVG mutations")
for _ in 0..<1000 {
  var queue = RadioQueue()
  let blocks = [frame, sample, media]
  try queue.push(blocks[0])
  try queue.push(blocks[1])
  var output = Data()
  let first = queue.next(mtu: 1 + random(16))!
  output.append(first)
  try queue.push(blocks[2], priority: true)
  while queue.bytes > 0 {
    precondition(queue.next(mtu: 50) == nil)
    queue.acknowledge()
    let mtu = 1 + random(514)
    let part = queue.next(mtu: mtu)!
    precondition(part.count <= min(mtu, 180))
    output.append(part)
  }
  precondition(output == frame + media + sample)
}
var full = RadioQueue()
try full.push(Data(repeating: 4, count: 24 * 1024))
do {
  try full.push(frame)
  fatalError("Queue exceeded bound")
} catch {}
try full.push(frame, command: true)
try full.push(sample, priority: true)
try full.push(frame, priority: true)
precondition(full.next(mtu: 180) == frame)
full.acknowledge()
precondition(full.next(mtu: 180) == frame)
session.connect(host: "test")
receive(greeting)
receive(logged)
receive(["type": "controls", "controls": [["id": 1, "state": 0], ["id": 2, "state": 0]]])
for n in 1...1000 { receive(["type": "control", "control": ["id": 1, "state": n]]) }
session.flushPanels()
precondition(session.controls.rows("controls")[0].int("state") == 1000)
precondition(session.controls.rows("controls")[1].int("state") == 0)
session.disconnect()
print("PASS · 1,000 adaptive MTU runs, backpressure, priority frames, coalesced updates")
let travel = DriveChart(rows: [
  ["id": 4, "km": 12.5], ["id": 3, "km": NSNull()], ["id": 2, "parked": true, "km": 33],
  ["id": 1, "km": 4.2],
])
precondition(travel.drives.map { $0.id } == [1, 4])
let second = Session(pairingStore: pairingStore)
let hello2 = greeting.merging(["id": "second"]) { _, b in b }
second.scan()
second.connect(peer: CBPeripheral())
second.handle(.message(hello2))
second.pair("123456")
second.handle(
  .message(["type": "paired", "device": "radio", "token": String(repeating: "r", count: 40)]))
second.handle(.message(logged))
precondition(second.ready && !second.access.video && second.active?.pin.isEmpty == true)
second.disconnect()
second.connect(host: "test")
second.handle(.message(hello2))
precondition(second.addNetwork && second.link!.sent.isEmpty)
second.pair("")
second.handle(.message(hello2))
precondition(second.link!.sent.first?.str("type") == "auth")
second.handle(.message(logged))
precondition(second.access.video && second.active?.pin == "test-certificate")
second.disconnect()
print("PASS · BLE-first onboarding, adding Wi-Fi and trip chart filtering")
let audit = Session(pairingStore: pairingStore)
func packet(_ r: Row) { audit.link?.packet?(.message(r)) }
func login(_ info: Row = logged) {
  audit.connect(host: "test")
  packet(greeting)
  packet(info)
  precondition(audit.ready)
}
let savedTime = Date(timeIntervalSince1970: 1_700_000_000)
try FileManager.default.setAttributes([.modificationDate: savedTime], ofItemAtPath: pairingFile.path)
login()
let loginAttributes = try FileManager.default.attributesOfItem(atPath: pairingFile.path)
precondition(loginAttributes[.modificationDate] as? Date == savedTime)
audit.page = .cameras
audit.play("avm:1")
let openID = audit.serial
audit.play("avm:1")
precondition(audit.serial == openID && audit.openingVideo)
audit.page = .screen
packet(["type": "stream.opened", "re": openID, "stream": 17])
precondition(
  !audit.picture && !audit.openingVideo && audit.link?.sent.last?.str("type") == "stream.stop")
audit.play()
let tardy = audit.serial
audit.waiting[tardy]?.deadline = 0
audit.tick()
precondition(!audit.openingVideo)
packet(["type": "stream.opened", "stream": 22, "re": tardy])
precondition(audit.link?.sent.last?.int("stream") == 22 && !audit.picture)
audit.play()
packet(["type": "stream.opened", "re": audit.serial, "stream": 23])
precondition(!audit.picture && audit.stream == 23 && !audit.cameraVideo)
audit.openScreenControl()
precondition(audit.picture && audit.stream == 23)
var touchCancellations = 0
audit.cancelScreenTouches = {
  precondition(audit.picture && audit.stream == 23)
  touchCancellations += 1
}
audit.closeFullScreen()
precondition(!audit.picture && audit.stream == 23 && audit.link?.sent.last?.int("stream") != 23)
audit.videoPresentationChanged()
precondition(touchCancellations == 1)
packet(["type": "stream.opened", "stream": 23, "re": tardy])
precondition(audit.stream == 23)
audit.page = .cameras
audit.pageChanged()
precondition(audit.stream == 0 && audit.link?.sent.contains { $0.str("type") == "stream.stop" && $0.int("stream") == 23 } == true)
audit.play("avm:2")
packet(["type": "stream.opened", "re": audit.serial, "stream": 24])
precondition(audit.picture && audit.cameraVideo)
audit.picture = false
audit.videoPresentationChanged()
precondition(audit.stream == 0 && audit.link?.sent.last?.int("stream") == 24)
audit.play("avm:2")
packet(["type": "stream.opened", "re": audit.serial, "stream": 25])
packet(["type": "stream.ended", "stream": 25, "reason": "Ended"])
precondition(!audit.picture && audit.stream == 0)
var interrupted = 0
audit.send("charging.set", ["paused": true]) { row in
  precondition(row.str("type") == "error")
  interrupted += 1
}
let oldLink = audit.link!
let oldID = audit.serial
audit.fail("Link lost")
precondition(interrupted == 1 && audit.retryCar != nil && audit.notice.contains("Check the car"))
precondition(audit.waiting.isEmpty && audit.active == nil)
audit.retry?.perform()
packet(greeting)
packet(logged)
precondition(audit.ready && audit.retry == nil)
oldLink.packet?(.message(["type": "charging.set.result", "re": oldID]))
precondition(interrupted == 1 && !audit.link!.sent.contains { $0.str("type") == "charging.set" })
audit.acceptedRestart("restart.headunit", ["type": "restart.headunit.accepted"])
login(logged.merging(["boot": -1]) { _, b in b })
precondition(audit.recovery != nil && audit.notice != "Restart verified")
login(logged)
precondition(audit.recovery != nil)
login(logged.merging(["boot": 3]) { _, b in b })
precondition(audit.recovery == nil && audit.notice == "Restart verified")
audit.acceptedRestart("restart.app", ["type": "restart.app.accepted"])
audit.restartDeadline = 0
audit.tick()
precondition(audit.recovery == nil && audit.notice.contains("could not be verified"))
audit.disconnect()
print(
  "PASS · late streams, cancelled writes, stale link, session recovery, restart identity and timeout"
)
audit.discover()
let browser = audit.browser!
let endpoint = NWEndpoint.service(
  name: "Test", type: "_diaatool._tcp", domain: "local.", interface: nil)
browser.browseResultsChangedHandler?([NWBrowser.Result(endpoint: endpoint)], 0)
precondition(audit.nearby.count == 1)
audit.browser = nil
browser.browseResultsChangedHandler?([], 0)
precondition(audit.nearby.count == 1)
audit.scan()
let central = audit.central!

let peer = CBPeripheral()
audit.centralManagerDidUpdateState(central)
precondition(central.scanning)
audit.centralManager(central, didDiscover: peer, advertisementData: [:], rssi: -40)
precondition(audit.radios[peer.identifier] === peer)
audit.connect(peer: peer)
peer.state = .connected
audit.centralManager(central, didConnect: peer)
precondition(peer.requested == [Link.service] && !central.scanning)
peer.state = .disconnected
audit.centralManager(central, didDiscover: CBPeripheral(), advertisementData: [:], rssi: -40)
precondition(audit.radios.count == 1)
let thirdHello = greeting.merging(["id": "third"]) { _, b in b }
packet(thirdHello)
audit.pair("001234")
packet(["type": "paired", "device": "remote", "token": String(repeating: "z", count: 40)])
let reopened = Session(pairingStore: pairingStore)
precondition(!audit.ready && reopened.cars == audit.cars && reopened.cars.contains { $0.id == "third" })
audit.fail("Lost before welcome")
precondition(audit.retryCar?.id == "third")
audit.connect(peer: peer)
packet(thirdHello)
precondition(audit.link?.sent.first?.str("type") == "auth")
packet(logged)
central.state = .poweredOff
audit.centralManagerDidUpdateState(central)
precondition(!audit.ready && audit.pendingRadio?.id == "third")
central.state = .poweredOn
audit.centralManagerDidUpdateState(central)
audit.centralManager(central, didDiscover: peer, advertisementData: [:], rssi: -40)
precondition(audit.link?.peer === peer)
packet(thirdHello)
packet(logged)
precondition(audit.ready && !audit.access.video)
peer.state = .connected
let attemptsBeforeReconnect = central.connectionAttempts
audit.connect(peer: peer)
let replacementLink = audit.link
precondition(central.connectionAttempts == attemptsBeforeReconnect + 1)
peer.state = .disconnecting
audit.centralManager(central, didConnect: peer)
precondition(peer.delegate == nil)
peer.state = .disconnected
audit.centralManager(central, didDisconnectPeripheral: peer, error: nil)
precondition(audit.link === replacementLink && central.connectionAttempts == attemptsBeforeReconnect + 2)
audit.centralManager(central, didConnect: peer)
precondition(peer.delegate == nil)
peer.state = .connected
audit.centralManager(central, didConnect: peer)
precondition(peer.delegate === replacementLink)
peer.requested = []
audit.centralManager(central, didConnect: peer)
precondition(peer.requested.isEmpty)
audit.disconnect()
let existing = audit.cars[0]
audit.notice = ""
let parkedDirectory = pairingTestRoot.appendingPathComponent("Saved", isDirectory: true)
try FileManager.default.moveItem(at: pairingDirectory, to: parkedDirectory)
try Data().write(to: pairingDirectory)
audit.forget(existing)
precondition(
  audit.cars.contains(existing) && audit.notice.isEmpty && audit.issue.contains("Could not save"))
try FileManager.default.removeItem(at: pairingDirectory)
try FileManager.default.moveItem(at: parkedDirectory, to: pairingDirectory)
audit.forget(existing)
precondition(Session(pairingStore: pairingStore).cars == audit.cars && !audit.cars.contains(existing))

let savedPairings = try Data(contentsOf: pairingFile)
try Data("invalid JSON".utf8).write(to: pairingFile, options: .atomic)
let recovery = Session(pairingStore: pairingStore)
precondition(recovery.cars.isEmpty && recovery.issue.contains("Could not read"))
recovery.connect(host: "test")
precondition(recovery.link == nil)
try savedPairings.write(to: pairingFile, options: .atomic)
recovery.connect(host: "test")
precondition(recovery.link != nil && recovery.cars == audit.cars)
recovery.disconnect()
print(
  "PASS · Bonjour, BLE radio lifecycle, pairing persistence and storage failure recovery"
)
let radioPeer = CBPeripheral()

var radioTime: TimeInterval = 0
let transport = Link(clock: { radioTime })
transport.peer = radioPeer
let svc = CBService(Link.service)
let rx = CBCharacteristic(Link.rx)

let tx = CBCharacteristic(Link.tx)
radioPeer.services = [svc]
svc.characteristics = [rx, tx]
transport.peripheral(radioPeer, didDiscoverServices: nil)
precondition(radioPeer.requested == [Link.rx, Link.tx])
transport.peripheral(radioPeer, didDiscoverCharacteristicsFor: svc, error: nil)
precondition(tx.isNotifying && !rx.isNotifying)
transport.send(["type": "pong", "time": 42])
precondition(radioPeer.writes.isEmpty)
transport.peripheral(radioPeer, didUpdateNotificationStateFor: tx, error: nil)
precondition(!radioPeer.writes.isEmpty)
while transport.pending.writing { transport.peripheral(radioPeer, didWriteValueFor: rx, error: nil) }
radioPeer.writes.removeAll()
var failures = [String]()

var inbound = [Row]()
transport.failure = { failures.append($0) }
transport.packet = { if case .message(let r) = $0 { inbound.append(r) } }
for b in frame {
  tx.value = Data([b])
  transport.peripheral(radioPeer, didUpdateValueFor: tx, error: nil)
}
precondition(inbound.count == 1 && inbound[0].int("soc") == 75)
tx.value = frame.prefix(5)
radioTime = 5
transport.peripheral(radioPeer, didUpdateValueFor: tx, error: nil)
var heartbeatWire = Wire()
var heartbeats = [Row]()
while transport.pending.writing {
  for packet in try heartbeatWire.read(radioPeer.writes.last!) {
    if case .message(let row) = packet { heartbeats.append(row) }
  }
  transport.peripheral(radioPeer, didWriteValueFor: rx, error: nil)
}
precondition(heartbeats.count == 1 && heartbeats[0].str("type") == "pong" && heartbeats[0].int("time") == 0)
radioPeer.writes.removeAll()
radioTime = 9
tx.value = frame.suffix(from: 5)
transport.peripheral(radioPeer, didUpdateValueFor: tx, error: nil)
precondition(radioPeer.writes.isEmpty && inbound.count == 2)
transport.send(["type": "input.text", "text": String(repeating: "q", count: 480)])
transport.send(["type": "input.key", "key": "enter"])
transport.send(["type": "pong", "time": 42])
precondition(radioPeer.writes.count == 1 && radioPeer.writes[0].count == 20)
var outputWire = Wire()

var ordered = [String]()
while transport.pending.writing {
  let bytes = radioPeer.writes.last!
  precondition(bytes.count <= min(180, radioPeer.mtu))
  for p in try outputWire.read(bytes) {
    if case .message(let r) = p { ordered.append(r.str("type")) }
  }
  radioPeer.mtu = 1 + random(245)
  transport.peripheral(radioPeer, didWriteValueFor: rx, error: nil)
}
precondition(ordered == ["input.text", "pong", "input.key"] && failures.isEmpty)
tx.isNotifying = false
transport.peripheral(radioPeer, didUpdateNotificationStateFor: tx, error: nil)
precondition(failures.count == 1)
print(
  "PASS · production GATT callback path, fragmented inbound data, write acknowledgements and loss of notifications"
)
let corpus = try String(contentsOfFile: "Tests/ControlPaths.txt", encoding: .utf8).split(
  whereSeparator: { $0.isNewline })
for (i, path) in corpus.enumerated() {
  do {
    let actual = try SymbolPath.parse(String(path))
    precondition(!actual.isEmpty)
  } catch { fatalError("Control path failed on line \(i+1)") }
}
print("PASS · \(corpus.count) paths exported from the Android control library")
let original: Row = [
  "enabled": false, "lat": -42.5, "margin": 3, "fuel_price": 2.3, "capacity_kwh": NSNull(),
  "note": "trip",
]
var edited = original
edited["enabled"] = true
let patch = try changedSettings(
  edited, original: original,
  numbers: ["margin": "3", "lat": "-42,5", "fuel_price": "", "capacity_kwh": "87.5"], all: false)
precondition(
  patch.count == 3 && patch.flag("enabled") && patch["fuel_price"] is NSNull
    && patch["capacity_kwh"] as? Double == 87.5)
let settings = try changedSettings(edited, original: original, numbers: [:], all: true)
precondition(
  settings.count == original.count && settings["capacity_kwh"] is NSNull
    && settings.int("margin") == 3)
for input in ["", "NaN", "infinity", "--12", "1.2.3", "1e700"] {
  do {
    _ = try changedSettings(original, original: original, numbers: ["margin": input], all: false)
    fatalError("Invalid setting")
  } catch let e as InvalidField { precondition(e.key == "margin") }
}
for bounds in [
  CGRect(x: 0, y: 0, width: 1024, height: 768), CGRect(x: 12, y: 40, width: 320, height: 890),
  CGRect(x: 0, y: 0, width: 1366, height: 400),
] {
  for aspect: CGFloat in [16.0 / 9, 9.0 / 16, 1, 4.0 / 3] {
    let area = TouchMap.image(in: bounds, aspect: aspect)
    precondition(abs(area.width / area.height - aspect) < 0.0001)
    let center = TouchMap.normalized(
      CGPoint(x: bounds.midX, y: bounds.midY), in: area, starting: true)!
    precondition(abs(center.x - 0.5) < 0.00001 && abs(center.y - 0.5) < 0.00001)
    let outside = CGPoint(x: area.maxX + 10, y: area.minY - 1)
    precondition(TouchMap.normalized(outside, in: area, starting: true) == nil)
    precondition(TouchMap.normalized(outside, in: area, starting: false) == CGPoint(x: 1, y: 0))
  }
}
precondition(TouchMap.normalized(.zero, in: .zero, starting: false) == nil)
print("PASS · numeric editing, optional values, changed fields and 12 touch coordinate layouts")

let viewport = CGRect(x: 0, y: 0, width: 700, height: 500)
let image = TouchMap.image(in: viewport, aspect: 16.0 / 9)
var zoom = CameraZoom()
let anchor = CGPoint(x: 400, y: 270)
zoom.change(by: 2, from: anchor, to: anchor, in: image)
zoom.constrain(image: image, viewport: viewport)
precondition(zoom.scale == 2 && zoom.offset == CGPoint(x: -50, y: -20))
for _ in 0..<10_000 {
  let factor = CGFloat(random(900) + 1) / 300
  let target = CGPoint(x: random(2_000) - 1_000, y: random(2_000) - 1_000)
  zoom.change(by: factor, from: anchor, to: target, in: image)
  zoom.constrain(image: image, viewport: viewport)
  precondition((1...5).contains(zoom.scale))
  precondition(abs(zoom.offset.x) <= max(0, (image.width * zoom.scale - viewport.width) / 2))
  precondition(abs(zoom.offset.y) <= max(0, (image.height * zoom.scale - viewport.height) / 2))
}
zoom.change(by: 0.01, from: anchor, to: anchor, in: image)
zoom.constrain(image: image, viewport: viewport)
precondition(zoom.scale == 1 && zoom.offset == .zero)
let acrossDateLine = TripRoute([[0, 179_900_000], [12, -179_900_000, 85, -179_800_000]])!
precondition(acrossDateLine.segments.map(\.count) == [1, 2])
precondition(abs(abs(acrossDateLine.center.longitude) - 180) < 0.1 && acrossDateLine.longitudeSpan < 0.5)
precondition(TripRoute([[0, 0]])?.start == TripRoute.Point(latitude: 0, longitude: 0))
precondition(TripRoute([[NSNumber(value: true), NSNumber(value: 0)]]) == nil)
precondition(TripRoute([[0, 0, 1]]) == nil)
precondition(TripRoute([Array(repeating: 0, count: 770)]) == nil)
for _ in 0..<4_000 {
  let latitude = random(220_000_001) - 110_000_000
  let longitude = random(420_000_001) - 210_000_000
  let route = TripRoute([[latitude, longitude]])
  precondition((route != nil) == (abs(latitude) <= 90_000_000 && abs(longitude) <= 180_000_000))
}
print("PASS · screen preview handoff, BLE progress pulse, 10,000 camera gestures and 4,000 route mutations")

do {
  for i in 0..<6000 {
    let id = i + 1, offset = 4_294_967_296 + random(100_000)
    let bytes = Data((0..<(1 + random(120))).map { _ in UInt8(random(256)) })
    let frame = try Wire.file(id, offset: offset, bytes: bytes)
    let split = random(frame.count)
    var wire = Wire()
    let prefix = try wire.read(frame.prefix(split))
    precondition(prefix.isEmpty)
    let packets = try wire.read(frame.dropFirst(split))
    guard packets.count == 1, case .file(id, offset, bytes) = packets[0] else {
      fatalError("Companion chunk did not round-trip")
    }
    var malformed = frame
    malformed[i.isMultiple(of: 2) ? 5 : 9] = 255
    var badWire = Wire()
    do {
      _ = try badWire.read(malformed)
      fatalError("Accepted an invalid chunk header")
    } catch WireError.invalid {}
  }
  precondition(!CompanionStorage.validName("../escape") && !CompanionStorage.validName("x\u{202e}"))
  precondition(CompanionStorage.validName("Camera 🚙.mp4"))
}

do {
  let handset = Session(pairingStore: pairingStore)
  let link = Link()
  link.network = NWConnection()
  let paired = Car(id: "companion-test", name: "Test car", device: "device", token: "token",
    pin: "pin", host: "car", radio: "")
  let capabilities: Row = ["allows": ["clipboard", "files"], "video": true]
  handset.link = link
  handset.active = paired
  handset.welcome = capabilities
  handset.access = Access(capabilities)
  precondition(Access(capabilities, ble: true).permits("clipboard.send"))
  precondition(!Access(capabilities, ble: true).permits("files.read"))
  let board = handset.companion
  var clipboard = [String]()
  board.writeClipboard = { clipboard.append($0) }
  board.sendClipboard("superseded", car: paired.id)
  board.sendClipboard("send on reopen", car: paired.id)
  board.connect(handset)
  precondition(link.sent.isEmpty)
  board.foreground(true)
  let first = link.sent.last!
  precondition(first.str("type") == "clipboard.send" && first.str("text") == "send on reopen")
  board.sendClipboard("never replay", car: paired.id)
  board.sendClipboard("latest", car: paired.id)
  handset.handle(.message(["type": "clipboard.send", "re": first.int("id")]))
  let second = link.sent.last!
  precondition(second.str("text") == "latest")
  handset.handle(.message(["type": "clipboard.send", "re": second.int("id")]))
  precondition(board.queued.isEmpty)
  board.foreground(false)
  let a = UUID().uuidString.lowercased(), b = UUID().uuidString.lowercased()
  handset.handle(.message(["type": "clipboard.incoming", "item": a, "text": "superseded"]))
  handset.handle(.message(["type": "clipboard.incoming", "item": b, "text": "apply once"]))
  precondition(clipboard.isEmpty)
  board.foreground(true)
  handset.handle(.message(["type": "clipboard.incoming", "item": b, "text": "apply once"]))
  precondition(clipboard == ["apply once"] && link.sent.last?.str("item") == b)
  board.sendClipboard("interrupted", car: paired.id)
  let interrupted = link.sent.last!
  handset.reset()
  precondition(board.queued.contains(paired.id))
  handset.link = link
  handset.active = paired
  handset.welcome = capabilities
  handset.access = Access(capabilities)
  board.connect(handset)
  precondition(link.sent.last?.str("item") == interrupted.str("item"))
}
print("PASS · 6,000 fragmented companion chunks, malformed headers, foreground clipboard, replacement and retry")

do {
  let handset = Session(pairingStore: pairingStore)
  let link = Link()
  link.network = NWConnection()
  handset.link = link
  let peer = Car(id: "text-file-car", name: "Test car", device: "device", token: "token",
    pin: "pin", host: "car", radio: "")
  handset.active = peer
  handset.welcome = ["allows": ["clipboard", "textFiles"]]
  handset.access = Access(handset.welcome, ble: true)
  precondition(handset.access.permits("clipboard.file.send"))
  precondition(!Access(["allows": ["clipboard"]]).permits("clipboard.file.send"))
  let board = handset.companion
  board.connect(handset)
  precondition(board.sendTextFile("First line\nمرحبا", car: peer.id))
  precondition(board.sendTextFile("Keep the second text too", car: peer.id))
  precondition(link.sent.isEmpty && board.queued.contains(peer.id))
  board.foreground(true)
  precondition(link.sent.first?.flag("textFiles") == true)
  let first = link.sent.last!
  precondition(first.str("type") == "clipboard.file.send" && first.str("text") == "First line\nمرحبا")
  handset.handle(.message(["type": "clipboard.file.send", "re": first.int("id"), "result": ["name": "Text-a.txt"]]))
  let second = link.sent.last!
  precondition(second.str("item") != first.str("item") && second.str("text") == "Keep the second text too")
  handset.handle(.message(["type": "clipboard.file.send", "re": second.int("id"), "result": ["name": "Text-b.txt"]]))
  precondition(board.queued.isEmpty && board.message == "Saved on the car as Text-b.txt")

  let folder = URL(fileURLWithPath: "build/companion-text-" + UUID().uuidString, isDirectory: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let id = UUID().uuidString.lowercased()
  let text = "Two lines.\nمرحبا 🚙"
  let saved = try CompanionStorage.saveText(text, item: id, in: folder)
  let duplicate = try CompanionStorage.saveText("Do not replace the first file", item: id, in: folder)
  let recovered = try String(contentsOf: saved, encoding: .utf8)
  precondition(saved == duplicate && saved.pathExtension == "txt" && recovered == text)
}
print("PASS · text-file queue, BLE capability, UTF-8 save and duplicate delivery")

do {
  let payload = try Wire.encode(["type": "controls", "body": String(repeating: "x", count: 700)])
  var radio = RadioQueue()
  let watch = try Wire.encode(["type": "controls.watch"])
  let commandFrame = try Wire.encode(["type": "control.press"])
  let pong = try Wire.encode(["type": "pong"])
  try radio.push(watch)
  try radio.push(commandFrame, command: true)
  try radio.push(pong, priority: true)
  precondition(radio.next(mtu: 180, holdOrdinary: true) == pong)
  radio.acknowledge()
  precondition(radio.next(mtu: 180, holdOrdinary: true) == commandFrame)
  radio.acknowledge()
  precondition(radio.next(mtu: 180, holdOrdinary: true) == nil)
  precondition(radio.next(mtu: 180) == watch)
  radio.acknowledge()
  let fragments = Wire.bluetoothFrames(payload)
  precondition(fragments.count > 1 && fragments.allSatisfy { $0.count <= 198 })
  let response = try Wire.encode(["type": "result", "re": 99, "ok": true])
  for _ in 0..<1_000 {
    let bytes = fragments[0] + response + fragments.dropFirst().reduce(Data(), +)
    var wire = Wire()
    wire.allowBLEFragments = true
    var observed = [String]()
    var offset = 0
    while offset < bytes.count {
      let end = min(bytes.count, offset + 1 + random(20))
      for packet in try wire.read(bytes[offset..<end]) {
        if case .message(let row) = packet { observed.append(row.str("type")) }
      }
      offset = end
    }
    precondition(observed == ["result", "controls"])
  }

  let session = Session(pairingStore: pairingStore)
  let bluetooth = Link()
  bluetooth.network = NWConnection()
  bluetooth.peer = CBPeripheral()
  session.link = bluetooth
  session.active = Car(id: "wifi-test", name: "Hotspot", device: "device", token: "test-secret",
    pin: "", host: "", radio: "")
  session.page = .controls
  session.welcome = ["allows": ["controls", "status", "charging", "clipboard"], "bleBudget": true]
  session.access = Access(session.welcome, ble: true)
  session.companion.foreground(true)
  session.companion.connect(session)
  session.watches()
  precondition(bluetooth.sent.map { $0.str("type") } == ["controls.watch", "controls.get"])
  let pageID = session.serial
  session.handle(.message(["type": "controls", "re": pageID, "layout": "test", "controls": [
    ["id": 1, "name": "Vent", "state": 0, "live": ["left": 5, "right": 6]],
  ]]))
  session.handle(.message(["type": "control.delta", "control": ["id": 1, "center": "control", "live": ["left": 8]]]))
  session.flushPanels()
  let row = session.controls.rows("controls").first!
  precondition(row.str("name") == "Vent" && row.obj("live").int("left") == 8 && row.obj("live").int("right") == 6)
  session.page = .status
  session.pageChanged()
  precondition(bluetooth.sent.suffix(3).map { $0.str("type") } == ["controls.watch", "statuscenter.watch", "statuscenter.get"])
  precondition(!bluetooth.sent.suffix(3).first!.flag("on"))
  session.page = .controls
  session.pageChanged()
  let refresh = bluetooth.sent.last!
  precondition(refresh.str("type") == "controls.get" && refresh.str("layout") == "test" && refresh.int("shown") == 1)
  session.handle(.message(["type": "control.delta", "control": ["id": 1, "center": "control", "state": 0]]))
  session.handle(.message(["type": "controls", "re": refresh.int("id"), "refresh": true, "layout": "test", "controls": [
    ["id": 1, "center": "control", "state": 1, "live": ["left": 9, "right": 6]],
  ]]))
  session.flushPanels()
  precondition(session.controls.rows("controls").first?.int("state") == 1)
  session.page = .trips
  session.pageChanged()
  precondition(bluetooth.sent.last?.str("type") == "controls.watch" && session.watched.isEmpty)

  session.welcome["wifiHandoff"] = true
  let paths = NWPathMonitor.current!
  paths.pathUpdateHandler?(0)
  let firstHint = session.serial
  for _ in 0..<25 { session.handle(.message(["type": "wifi.available"])) }
  precondition(session.serial == firstHint && bluetooth.sent.last?.str("type") == "wifi.endpoints")
  let fingerprint = String(repeating: "a", count: 64)
  session.handle(.message(["type": "wifi.endpoints.result", "re": firstHint,
    "fingerprint": fingerprint, "addresses": ["192.168.1.2"]]))
  precondition(session.serial == firstHint + 1 && bluetooth.sent.last?.str("type") == "wifi.endpoints")
  session.handle(.message(["type": "wifi.endpoints.result", "re": session.serial,
    "fingerprint": fingerprint, "addresses": [String]()]))
  precondition(session.serial == firstHint + 1 && session.active?.pin == "")
  session.send("control.press", ["control": 1]) { _ in }
  let command = session.serial
  session.discover()
  let service = NWEndpoint.service(name: "Hotspot", type: "_diaatool._tcp", domain: "local.", interface: nil)
  session.browser?.browseResultsChangedHandler?([NWBrowser.Result(endpoint: service)], 0)
  let wifi = Link.lastOpened!
  wifi.pin = fingerprint
  wifi.packet?(.message(["type": "hello", "id": "wifi-test", "nonce": "challenge", "protocol": 1]))
  precondition(wifi.sent.first?.str("type") == "auth")
  wifi.packet?(.message(["type": "welcome", "re": 1, "allows": ["controls", "trips", "charging"], "video": true]))
  precondition(session.link === bluetooth && session.ble)
  session.handle(.message(["type": "result", "re": command, "ok": true]))
  precondition(session.link === wifi && !session.ble && session.page == .trips && bluetooth.packet == nil)
  precondition(!wifi.sent.contains { $0.str("type") == "control.press" })
  precondition(NWPathMonitor.current == nil && session.browser == nil && session.nearby.isEmpty)
  paths.pathUpdateHandler?(1)
  precondition(!wifi.sent.contains { $0.str("type") == "wifi.endpoints" })
  session.page = .controls
  session.pageChanged()
  let abandoned = session.serial
  session.page = .trips
  session.pageChanged()
  session.page = .controls
  session.pageChanged()
  let reopenedID = session.serial
  precondition(reopenedID != abandoned && wifi.sent.last?.str("type") == "controls.get")
  session.handle(.message(["type": "controls", "re": abandoned, "layout": "stale", "controls": []]))
  precondition(session.controls.str("layout") != "stale" && session.loadingPanels.contains("controls"))
  session.handle(.message(["type": "controls", "re": reopenedID, "layout": "wifi", "controls": [
    ["id": 1, "state": 1],
  ]]))
  session.handle(.message(["type": "control.delta", "control": ["id": 1, "state": 2]]))
  session.flushPanels()
  precondition(session.controls.rows("controls").first?.int("state") == 2)
  session.page = .charging
  session.pageChanged()
  session.showBatteryPanel(true)
  precondition(session.watched.contains("charge"))
  session.showBatteryPanel(false)
  precondition(session.watched.contains("charge") == UserDefaults.standard.bool(forKey: "alerts"))
  if !session.watched.contains("charge") {
    session.handle(.message(["type": "charge", "soc": 75]))
    precondition(session.charge.isEmpty)
  }
  session.page = .cars
  session.pageChanged()
  precondition(session.browser != nil && NWPathMonitor.current == nil)
  session.monitorForeground(false)
  precondition(session.browser == nil)
  session.disconnect()
}
print("PASS · 1,000 constrained BLE fragment runs, visible-tab traffic, sparse readings and seamless handoff ordering")
