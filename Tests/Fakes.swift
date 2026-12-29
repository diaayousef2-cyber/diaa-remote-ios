import Foundation

/// Time that passes only when a test says so.
final class FakeTimers: Timers {
  private final class Work: Ticket {
    let at: Double, order: Int
    var run: (() -> Void)?
    init(_ at: Double, _ order: Int, _ run: @escaping () -> Void) {
      self.at = at
      self.order = order
      self.run = run
    }
    func cancel() { run = nil }
  }

  private(set) var now = 1000.0
  private var works = [Work]()
  private var order = 0
  var waiting: Int { works.filter { $0.run != nil }.count }

  func after(_ seconds: Double, _ work: @escaping () -> Void) -> Ticket {
    order += 1
    let entry = Work(now + max(0, seconds), order, work)
    works.append(entry)
    return entry
  }

  func pass(_ seconds: Double) {
    let end = now + seconds
    while true {
      works.removeAll { $0.run == nil }
      guard let next = works.filter({ $0.at <= end }).min(by: { ($0.at, $0.order) < ($1.at, $1.order) }) else { break }
      now = max(now, next.at)
      let run = next.run
      next.run = nil
      run?()
    }
    now = end
  }
}

/// One link to the pretended car.
final class FakeLink: Transport {
  let kind: LinkKind
  var address: String
  private(set) var pin = ""
  let traffic = Traffic()
  var onEvent: ((LinkEvent) -> Void)?
  var router: VideoRouter?
  private unowned let world: World
  private let there: () -> Bool
  let nonce = UUID().uuidString
  private(set) var opened = false, closed = false, welcomed = false
  private(set) var sent = [Row]()

  init(_ kind: LinkKind, _ address: String, _ world: World, there: @escaping () -> Bool) {
    self.kind = kind
    self.address = address
    self.world = world
    self.there = there
  }

  func open() {
    opened = true
    greet()
  }

  /// A Bluetooth connection waits until the car is there.
  func greet() {
    guard opened, !closed, there() else { return }
    _ = world.timers.after(0.02) { [weak self] in
      guard let self, !self.closed, self.there() else { return }
      if self.kind == .wifi { self.pin = self.world.pin }
      self.onEvent?(.opened)
      self.say(["type": "hello", "protocol": 2, "version": "6.0.0", "name": "Song", "id": self.world.id, "nonce": self.nonce, "transport": self.kind == .wifi ? "wifi" : "ble", "video": self.kind == .wifi])
    }
  }

  func say(_ row: Row) {
    guard !closed else { return }
    traffic.add(received: 10)
    onEvent?(.message(row))
  }

  func send(_ packed: Data, _ rank: Rank) -> Bool {
    let row = try! Pack.decode(packed)
    sent.append(row)
    traffic.add(sent: packed.count)
    let type = row.str("type")
    func later(_ answer: Row) { _ = world.timers.after(0.01) { [weak self] in self?.say(answer) } }
    switch type {
    case "auth":
      let proof = world.token + "|diaatool-auth\n\(nonce)\n\(row.str("nonce"))"
      if row.str("proof") == proof, row.str("device") == "dev" { welcome(1) } else { later(["type": "denied", "re": 1, "reason": "Unknown device"]) }
    case "pair":
      if row.str("code") == world.code {
        later(["type": "paired", "re": 1, "device": "dev", "token": world.token, "name": "Phone"])
        welcome(nil)
      } else {
        later(["type": "error", "re": 1, "code": "pair_refused", "message": "Wrong code"])
      }
    case "panel.watch":
      if row["id"] == nil {
        if !row.ints("items").isEmpty { later(["type": "values", "values": world.panel(["re": 0, "id": 0, "have": world.hash].merging(row) { $1 })["values"]!]) }
      } else if !world.hold.contains(type) { later(world.panel(row)) }
    default:
      if let id = row["id"], !world.hold.contains(type) { later(["type": type == "ping" ? "pong" : "result", "re": id, "ok": true]) }
    }
    return true
  }

  private func welcome(_ id: Int?) {
    _ = world.timers.after(0.01) { [weak self] in
      guard let self else { return }
      self.welcomed = true
      var allows = ["controls", "status", "screen", "charging", "restart", "clipboard", "textFiles", "touch", "health", "location", "overview"].filter { !self.world.withheld.contains($0) }
      if self.kind == .wifi { allows += ["cameras", "trips", "logs", "automations", "files", "weather", "diagnostics", "signals", "backup", "talk", "listen", "sounds"].filter { !self.world.withheld.contains($0) } }
      var row: Row = ["type": "welcome", "allows": allows, "off": Array(self.world.withheld).sorted(), "video": self.kind == .wifi, "links": self.world.links, "process": self.world.process, "boot": 1]
      if let id { row["re"] = id }
      self.say(row)
    }
  }

  func sendFile(_ request: Int, offset: Int, bytes: Data) -> Bool {
    sent.append(["type": "file", "id": request, "offset": offset, "count": bytes.count])
    _ = world.timers.after(0.01) { [weak self] in self?.say(["type": "result", "re": request, "ok": true]) }
    return true
  }

  var ear: VoiceEar?
  private(set) var voice = [(stream: Int, number: Int, piece: [UInt8])]()
  func sendVoice(_ stream: Int, _ number: Int, _ piece: [UInt8]) { voice.append((stream, number, piece)) }

  func close() {
    closed = true
    onEvent = nil
  }

  func fail(_ why: String = "gone") { onEvent?(.closed(why)) }

  func all(_ type: String) -> [Row] { sent.filter { $0.str("type") == type } }
  func last(_ type: String) -> Row { all(type).last ?? [:] }
}

/// A microphone and a speaker that only do what a test does with them.
final class FakeSound: VoiceAudio {
  var mayRecord: Bool? = true
  var asked: ((Bool) -> Void)?
  var volume = 0.0
  var stopped: ((String) -> Void)?
  private(set) var microphone: (([Int16]) -> Void)?
  private(set) var speaker: ((UnsafeMutableBufferPointer<Float>) -> Void)?
  func ask(_ answer: @escaping (Bool) -> Void) { asked = answer }
  func run(microphone: (([Int16]) -> Void)?, speaker: ((UnsafeMutableBufferPointer<Float>) -> Void)?) {
    self.microphone = microphone
    self.speaker = speaker
  }
}

/// The phone, its networks and a car, all pretended.
final class World: WifiService, RadioService {
  let timers = FakeTimers()
  let storage = MemoryStorage()
  var id = "car-1", token = "token-token-token-token", pin = String(repeating: "c", count: 64), code = "123456", process = "p1"
  var links: Row = [:]
  /// Requests the car leaves unanswered.
  var hold = Set<String>()
  /// What the owner switched off.
  var withheld = Set<String>()
  /// Addresses and service names where the car answers, and whether it is in Bluetooth's reach.
  var there = Set<String>() { didSet { made.forEach { if !$0.welcomed { $0.greet() } } } }
  var near = false { didSet { if near { made.filter { $0.kind == .bluetooth && !$0.welcomed }.forEach { $0.greet() } } } }
  var made = [FakeLink]()
  var hash = "h1", names = ["Fan", "Mode", "Temp"]
  var alerts = false
  /// The owner's edits: of a center's items and its groups' and loose ids.
  var edit: ((String, inout [Row], inout [Int], inout [Int]) -> Void)?
  var notices = [String]()

  var path = NetPath()
  var onPath: ((NetPath) -> Void)?
  var onServices: (([CarService]) -> Void)?
  var problem: String?
  var onProblem: (() -> Void)?
  var onFound: ((String, String) -> Void)?
  var browsers = Owners(), scanners = Owners(), scans = 0, watching = false
  var announced = [CarService]()

  lazy var session = Session(services)
  lazy var services = Services(
      timers: timers, storage: storage, wifi: self, radio: self, deviceName: "Phone", sign: { "\($0)|\($1)" },
      preference: { [unowned self] in $0 == Pref.alerts ? self.alerts : Pref.defaults[$0] as? Bool ?? false },
      notify: { [unowned self] in self.notices.append("\($0): \($1)") }, voice: { [unowned self] in self.sound })
  let sound = FakeSound()

  func watch(_ on: Bool) { watching = on }
  func browse(_ on: Bool, for owner: String) { if browsers.set(on, owner), on, !announced.isEmpty { onServices?(announced) } }
  func scan(_ on: Bool, for owner: String) { if scanners.set(on, owner), on { scans += 1 } }
  func link(address: String) -> Transport { make(FakeLink(.wifi, address, self) { [unowned self] in self.there.contains(address) }) }
  func link(service name: String) -> Transport { make(FakeLink(.wifi, "", self) { [unowned self] in self.there.contains(name) }) }
  func link(peripheral id: String) -> Transport { make(FakeLink(.bluetooth, id, self) { [unowned self] in self.near && id == "R1" }) }
  private func make(_ link: FakeLink) -> FakeLink {
    made.append(link)
    return link
  }

  /// The links that carry a session now.
  var live: [FakeLink] { made.filter { $0.welcomed && !$0.closed } }

  func lan(_ on: Bool, tell: Bool = true) {
    path = on ? NetPath(own: ["192.168.1.5"], gateways: ["192.168.1.1"]) : NetPath()
    if tell { onPath?(path) }
  }

  func save(addresses: [String] = ["192.168.1.2"], radio: String = "R1", pinned: Bool = true, kind: LinkKind = .wifi) {
    let car = Car(id: id, name: "Song", device: "dev", token: token, pin: pinned ? pin : "", addresses: addresses, radio: radio, lastConnected: Date(), lastKind: kind)
    storage.write("cars.json", try! JSONEncoder().encode([car]))
  }

  func panel(_ asked: Row) -> Row {
    let control = asked.str("center") == "control", base = control ? 1 : 101
    var out: Row = ["type": "panel", "re": asked["id"]!, "center": asked.str("center"), "hash": hash]
    if asked.str("have") != hash {
      let two = [["name": "Off", "value": 0, "icon": "a"] as Row, ["name": "On", "value": 1, "icon": "a", "lit": true] as Row]
      var items: [Row] = control
        ? [["id": base, "name": names[0], "kind": "button", "states": two], ["id": base + 1, "name": names[1], "kind": "button", "states": two + two],
          ["id": base + 2, "name": names[2], "kind": "slider", "icon": "a", "min": 0, "max": 100], ["id": base + 3, "name": "Late", "kind": "slider", "icon": "a", "min": 0, "max": 100, "onRelease": true],
          ["id": base + 4, "name": "Next", "kind": "button", "states": [two[0]]], ["id": base + 9, "name": "Spare", "kind": "button", "states": two]]
        : [["id": base, "name": "Car", "kind": "gauge", "art": "car", "icon": "a", "min": 0, "max": 0], ["id": base + 1, "name": "Speed", "kind": "gauge", "unit": "km/h", "icon": "a", "min": 0, "max": 200]]
      var main = [base, base + 1], loose = control ? [base + 2, base + 3, base + 4] : [Int]()
      edit?(asked.str("center"), &items, &main, &loose)
      out["catalog"] = ["groups": [["id": 7, "name": "Main", "items": main] as Row], "placed": loose, "items": items, "icons": ["a": ["stroke": "M0 0L5 5"] as Row] as Row] as Row
    }
    let shown = asked.ints("items")
    if !shown.isEmpty { out["values"] = shown.map { id -> Row in id > 100 ? ["id": id, "v": 5, "live": ["lock": 2, "hood": 0] as Row] : [1, 2, 5, 10].contains(id) ? ["id": id, "s": 0] : ["id": id, "v": 20] } }
    return out
  }
}

/// A world with a saved car, connected over this link.
func connected(_ kind: LinkKind, _ prepare: (World) -> Void = { _ in }) -> (World, Session, FakeLink) {
  let world = World()
  world.save(kind: kind)
  if kind == .wifi {
    world.lan(true, tell: false)
    world.there = ["192.168.1.2"]
  } else {
    world.near = true
  }
  prepare(world)
  world.session.start()
  world.timers.pass(1.5)
  let link = world.live.last ?? FakeLink(kind, "", world) { false }
  equal(world.session.connection, .online(kind))
  return (world, world.session, link)
}
