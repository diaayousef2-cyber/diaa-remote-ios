#if DEBUG
  import Foundation

  /// A car inside the app that speaks the real protocol, bytes and all: for the simulator, for
  /// screenshots and for the host tests. It has the panels a real car sent once (frames in a folder)
  /// and answers controls, charging and the pages with samples.
  final class DemoCar {
    let queue = DispatchQueue(label: "com.diaa.remote.demo")
    let id = DemoCar.serial == 0 ? "demo-car" : "demo-car-\(DemoCar.serial)", name = "Song L", token = "demo-token-demo-token", device = "demo-device"
    static let pin = String(repeating: "ab", count: 32)
    static let address = "192.168.1.20", radio = "00000000-0000-0000-0000-00000000D1AA"

    /// Seconds between a request and its answer, and between the readings of a moving car.
    var pace = 0.25, beat = 1.0
    var process = "demo-1"
    fileprivate var peers = [Peer]()
    private var panels = [String: Row]()
    private var readings = [Int: Row]()
    private var charge: Row = [
      "plug": 2, "plugged": true, "state": 1, "stateName": "Charging", "soc": 64.5, "limit": 80, "latched": false,
      "paused": false, "car": "on", "enabled": true, "target": 80, "limitStopped": false, "scheduled": false, "power": 6.8,
      "eta": ["at": 1, "limit": 42, "full": 100] as Row,
    ]
    /// Seconds until the owner "edits" both panels on the car, once.
    var editing: Double?
    private let pages = DemoPages()
    private var beating = false
    private var step = 0.0
    /// It does not drive about.
    private var still = false

    private let folder: String?

    init(folder: String?) {
      self.folder = folder
      for center in Center.allCases {
        guard let folder, let data = FileManager.default.contents(atPath: folder + "/panel-\(center.rawValue).bin") else { continue }
        var framer = Framer()
        try? framer.read(data) { if case .message(let row) = $0 { panels[center.rawValue] = row } }
      }
      for panel in panels.values {
        for row in panel.rows("values") { readings[row.int("id")] = row }
        for item in panel.obj("catalog").rows("items") { sample(item) }
      }
    }

    /// What it is to be: "-drive" (else it stands at the charger), "-busy", "-edit", "-ble", "-new" and
    /// what the interface reads.
    static var arguments = CommandLine.arguments
    /// Told apart from the demo cars before it, when there are several in one run.
    static var serial = 0

    static func session(timers: Timers) -> Session {
      let car = DemoCar(folder: ProcessInfo.processInfo.environment["DIAA_DEMO_DIR"])
      if !arguments.contains("-drive") { car.park() }
      if arguments.contains("-busy") { car.disturb() }
      if arguments.contains("-edit") { car.editing = 5 }
      let session = Session(
        car.services(timers: timers, wifi: !arguments.contains("-ble"), paired: !arguments.contains("-new")))
      return session
    }

    /// A phone paired with this car, in memory only.
    func services(timers: Timers, wifi: Bool, radio: Bool = true, paired: Bool = true) -> Services {
      let storage = MemoryStorage()
      if paired {
        let car = Car(
          id: id, name: name, device: device, token: token, pin: Self.pin, addresses: [Self.address], radio: Self.radio,
          lastConnected: Date(), lastKind: wifi ? .wifi : .bluetooth)
        storage.write("cars.json", try? JSONEncoder().encode([car]))
      }
      return Services(
        timers: timers, storage: storage, wifi: DemoWifi(self, on: wifi), radio: DemoRadio(self, on: radio), deviceName: "Demo",
        sign: { "\($0.count):\($1)" }, preference: { Pref.defaults[$0] as? Bool ?? false }, notify: { _, _ in }, voice: { DemoVoice() })
    }

    // MARK: links

    /// One connected phone. Everything on the car's queue.
    fileprivate final class Peer {
      let transport: String
      let nonce = UUID().uuidString
      var write: (Row, Bool) -> Void
      var end: (String) -> Void
      /// Whole frames, where the link carries voice.
      var raw: ((Data) -> Void)?
      var listening = false
      var sound = 0
      var paired = false
      var hash = [String: String]()
      var shown = [String: Set<Int>]()
      var told = Set<Int>()
      var charging = false
      /// Signals being followed.
      var signals = [Int]()
      var following = false
      var health: DemoHealth?
      var gone = false
      init(_ transport: String, write: @escaping (Row, Bool) -> Void, end: @escaping (String) -> Void) {
        self.transport = transport
        self.write = write
        self.end = end
      }
    }

    fileprivate func join(_ peer: Peer) {
      peers.append(peer)
      peer.write(
        ["type": "hello", "protocol": 2, "version": "7.0.0", "name": name, "id": id, "nonce": peer.nonce,
          "transport": peer.transport, "video": peer.transport == "wifi"], false)
    }

    fileprivate func leave(_ peer: Peer) {
      peer.gone = true
      peer.health?.leave()
      peers.removeAll { $0 === peer }
    }

    private func follow(_ peer: Peer, _ step: Int) {
      guard !peer.gone, !peer.signals.isEmpty else { return peer.following = false }
      peer.write(DemoData.signalValues(peer.signals, step: step), false)
      later(1) { [weak self] in self?.follow(peer, step + 1) }
    }

    /// Murmuring in the cabin.
    private func murmur(_ peer: Peer, _ number: Int, _ encoder: VoiceEncoder) {
      guard !peer.gone, peer.listening, let raw = peer.raw else { return }
      var encoder = encoder
      raw(Frame.voice(9, number, encoder.encode(DemoVoice.speech(number)[...])))
      let next = encoder
      later(0.02) { [weak self] in self?.murmur(peer, number + 1, next) }
    }

    private func later(_ seconds: Double, _ work: @escaping @Sendable () -> Void) { queue.asyncAfter(deadline: .now() + seconds, execute: work) }

    fileprivate func heard(_ row: Row, _ peer: Peer) {
      let type = row.str("type")
      @Sendable func answer(_ kind: String, _ body: Row = [:], data: Bool = false) {
        var out = body
        out["type"] = kind
        if let id = row["id"] { out["re"] = id }
        peer.write(out, data)
      }
      @Sendable func refuse(_ code: String, _ why: String) { if row["id"] != nil { answer("error", ["code": code, "message": why]) } }
      switch type {
      case "pong": return
      case "ping": return answer("pong", ["time": row["time"] ?? 0])
      case "pair":
        guard row.str("code") == "123456" else { return refuse("pair_refused", "That code is not right") }
        answer("paired", ["device": device, "token": token, "name": row.str("name")])
        return welcome(peer, nil)
      case "auth":
        let expected = "\(token.count):diaatool-auth\n\(peer.nonce)\n\(row.str("nonce"))"
        guard row.str("device") == device, row.str("proof") == expected else {
          return answer("denied", ["reason": "Unknown device or wrong key. Pair again."])
        }
        return welcome(peer, row["id"])
      default: break
      }
      guard peer.paired else { return refuse("not_logged_in", "Log in first") }
      switch type {
      case "panel.watch": watch(row, peer)
      case "control.press", "control.select", "control.step", "control.slide":
        later(pace) { [weak self] in self?.control(row, type, answer: { answer("result", ["ok": true]) }, refuse: { refuse("control_failed", $0) }) }
      case "charge.watch":
        peer.charging = row.flag("on")
        if peer.charging {
          peer.write(["type": "charge", "whole": true, "charge": charge], false)
          run()
        }
      case "charging.get": answer(type + ".result", ["enabled": true, "target": charge.int("target"), "limitStopped": false, "paused": charge.flag("paused"), "scheduled": false])
      case "charging.set":
        if row.has("paused") { charge["paused"] = row.flag("paused") } else {
          charge["target"] = row.int("limit")
          charge["limit"] = row.int("limit")
          charge["enabled"] = row.flag("enabled")
        }
        charge["eta"] = charge.flag("paused") ? NSNull() as Any : ["at": 2, "limit": charge.flag("enabled") ? max(1, (charge.int("limit") - 60) * 2) : NSNull() as Any, "full": 100] as Row
        charge["limit"] = charge.flag("enabled") ? charge["target"] : NSNull()
        peer.write(["type": "charge", "whole": true, "charge": charge], false)
        answer(type + ".result", ["enabled": charge.flag("enabled"), "target": charge.int("target"), "limitStopped": false, "paused": charge.flag("paused"), "scheduled": false])
      case "car.place": answer(type + ".result", ["lat": 25.1972, "lon": 55.2744, "at": Int(Date().timeIntervalSince1970 * 1000) - 5_400_000, "parked": true])
      case "signals.watch":
        peer.signals = row.ints("ids")
        answer(type + ".result", DemoData.answer(type, row) ?? [:])
        if !peer.signals.isEmpty, !peer.following {
          peer.following = true
          follow(peer, 0)
        }
      case "talk.start": later(Self.arguments.contains("-slow") ? 6 : pace * 4) { answer("result", ["stream": 8]) }
      case "location.open":
        let text = row.str("text")
        var body: Row = ["item": row.str("item"), "state": "opened", "app": "Google Maps", "how": "pin", "name": row.str("name")]
        if Self.arguments.contains("-asleep") { body = ["item": row.str("item"), "state": "waiting", "why": "asleep"] }
        if text.contains("nowhere") { body = ["item": row.str("item"), "state": "not_understood"] }
        let told = body
        later(pace * 3) { answer("location.result", told) }
      case "sounds.play":
        peer.sound += 1
        let mine = peer.sound, inside = row.str("place") == "inside"
        answer(type + ".result", ["ok": true, "place": inside ? "inside" : "outside", "volume": row.whole("volume") ?? 55])
        later(pace * 16) { [weak peer] in if let peer, peer.sound == mine { peer.write(["type": "sounds.ended"], false) } }
      case "sounds.stop":
        peer.sound += 1
        answer(type + ".result", ["ok": true])
        peer.write(["type": "sounds.ended"], false)
      case "sounds.volume": answer(type + ".result", ["volume": row.int("volume")])
      case "talk.set", "talk.stop": answer("result", ["ok": true])
      case "listen.start":
        answer("result", ["stream": 9])
        peer.listening = true
        murmur(peer, 0, VoiceEncoder())
      case "listen.stop":
        peer.listening = false
        answer("result", ["ok": true])
      case "health.watch", "health.read", "health.follow", "health.moment", "health.past", "health.cancel":
        if peer.health == nil {
          peer.health = DemoHealth(folder: folder, radio: peer.transport == "ble", write: { [weak peer] in peer?.write($0, false) }, later: { [weak self] in self?.later($0, $1) })
        }
        switch peer.health?.answer(type, row) {
        case .success(let body): later(type == "health.moment" ? pace * 2 : 0) { answer(type + ".result", body) }
        case .failure(let error): refuse(error.code, error.message)
        case nil: refuse("failed", "The demo car has no diagnostics here")
        }
      case "camera.list":
        answer("cameras", ["cameras": [("avm:1", "Rear", "360"), ("avm:4", "Front", "360"), ("avm:2", "Left", "360"), ("avm:3", "Right", "360"), ("dms", "Driver (infrared)", "cabin")]
          .map { ["id": $0.0, "name": $0.1, "group": $0.2, "width": 1920, "height": 1300] as Row }])
      case "screen.start", "camera.start": refuse("no_video", "The demo car has no pictures")
      case "restart.app":
        answer("restart.app.accepted")
        process += "+"
        later(pace) { [weak self] in self?.drop("Restarting") }
      case "unpair":
        answer("result", ["ok": true])
        later(0.05) { peer.end("Unpaired by the device") }
      default:
        if let body = pages.answer(type, row) ?? Self.samples(type, row) { answer(type + ".result", body) } else if type.hasPrefix("clipboard.") || type.hasPrefix("files.") || type.hasPrefix("stream.") || type.hasPrefix("input.") {
          if row["id"] != nil { answer("result", ["ok": true, "result": Row()]) }
        } else {
          refuse("unknown_type", "The demo car does not know this")
        }
      }
    }

    private func welcome(_ peer: Peer, _ request: Any?) {
      peer.paired = true
      var allows = ["controls", "status", "screen", "charging", "restart", "clipboard", "textFiles", "overview", "weather", "health", "features", "location"]
      if peer.transport == "wifi" { allows += ["cameras", "trips", "logs", "automations", "files", "themes", "diagnostics", "signals", "sounds", "seats", "backup", "talk", "listen"] }
      if !Self.arguments.contains("-viewonly") { allows.append("touch") }
      // The owner's switches are off, as Talk and Listen are at first.
      let off = Self.arguments.contains("-off") ? ["talk", "listen", "sounds", "screen", "cameras", "location"].filter(allows.contains) : []
      allows.removeAll(where: off.contains)
      var row: Row = [
        "type": "welcome", "device": ["id": device, "name": "Demo", "platform": "ios"] as Row, "allows": allows, "off": off, "automations": true,
        "video": peer.transport == "wifi", "display": ["width": 1920, "height": 1080, "rotation": 0] as Row,
        "links": ["addresses": [Self.address], "port": 47800, "fingerprint": Self.pin, "ble": true, "bluetooth": false] as Row,
        "process": process, "boot": 7,
      ]
      if let request { row["re"] = request }
      peer.write(row, false)
    }

    /// Ends every link, as a car that goes away does.
    func drop(_ reason: String, only transport: String? = nil) {
      for peer in peers where transport == nil || peer.transport == transport { peer.end(reason) }
    }

    /// Says something to every phone that is signed in.
    func say(_ row: Row) { for peer in peers where peer.paired { peer.write(row, false) } }

    // MARK: panels

    private func watch(_ row: Row, _ peer: Peer) {
      let center = row.str("center")
      guard let panel = panels[center] else { return peer.write(["type": "error", "re": row["id"] ?? 0, "code": "failed", "message": "No panel"], false) }
      if let after = editing {
        editing = nil
        later(after) { [weak self] in self?.edit() }
      }
      let known = Set(panel.obj("catalog").rows("items").map { $0.int("id") })
      let items = (row["items"] == nil ? known : Set(row.ints("items"))).intersection(known)
      peer.shown[center] = items
      if let id = row["id"] {
        var out: Row = ["type": "panel", "re": id, "center": center, "hash": panel.str("hash")]
        if row.str("have") != panel.str("hash") {
          out["catalog"] = panel.obj("catalog")
          peer.told.subtract(known)
        }
        if center == "control" { out["automations"] = true }
        let first = Array(items.sorted().prefix(24))
        out["values"] = first.map { whole($0, peer) }
        peer.write(out, true)
      }
      let rest = items.subtracting(peer.told).sorted()
      for start in stride(from: 0, to: rest.count, by: 24) {
        peer.write(["type": "values", "values": rest[start..<min(start + 24, rest.count)].map { whole($0, peer) }], true)
      }
      if center == "status", !items.isEmpty { run() }
    }

    /// What an owner does in the car's editor: in both panels one item goes, one comes, one gets another
    /// name and one moves to the front of its section. The phones are told, as the car does.
    func edit() {
      for (center, gone, named, fresh) in [
        ("control", "Auto climate", ("Fan", "Cabin fan"), ["id": 900, "name": "Seat massage", "kind": "button", "states": [["name": "Off", "value": 0, "icon": "power"] as Row, ["name": "On", "value": 1, "icon": "fan", "lit": true] as Row]] as Row),
        ("status", "Fuel", ("Power", "Motor power"), ["id": 901, "name": "Cabin noise", "kind": "gauge", "icon": "gauge", "min": 0, "max": 100, "unit": "dB"] as Row),
      ] {
        guard var panel = panels[center] else { continue }
        var catalog = panel.obj("catalog")
        var items = catalog.rows("items"), groups = catalog.rows("groups")
        guard !groups.isEmpty, let lost = items.first(where: { $0.str("name") == gone })?.int("id") else { continue }
        items.removeAll { $0.int("id") == lost }
        for i in items.indices where items[i].str("name") == named.0 { items[i]["name"] = named.1 }
        items.append(fresh)
        var first = groups[0].ints("items").filter { $0 != lost }
        if first.count > 3 { first.insert(first.remove(at: 3), at: 0) }
        first.insert(fresh.int("id"), at: min(1, first.count))
        groups[0]["items"] = first
        catalog["items"] = items
        catalog["groups"] = groups
        panel["catalog"] = catalog
        panel["hash"] = panel.str("hash") + "+"
        panels[center] = panel
        readings[lost] = nil
        readings[fresh.int("id")] = ["id": fresh.int("id"), center == "control" ? "s" : "v": center == "control" ? 1 : 42]
        say(["type": "panel.changed", "center": center])
      }
    }

    /// A car that wants attention: open, unlocked, signalling, parked at the charger.
    func disturb() {
      let live: [String: Row] = [
        "car": ["door_fl": 1, "door_rr": 1, "trunk": 1, "lock": 1, "win_fr": 60, "win_rl": 100, "hood": 1],
        "lights": ["high": 1, "turn": 6, "fog": 1], "tyres": ["p_rr": 178, "p_fl": 214], "belts": ["driver": 0, "rl": 1],
        "battery": ["level": 12, "range": 18, "charging": 1, "to_full": 205], "gear": ["gear": 1], "energy_flow": ["state": 11],
        "parking": ["fl": 60, "flm": 28, "frm": 31, "fr": 90, "rl": 120], "seats": ["heat_d": 3, "vent_d": 1, "heat_p": 2, "vent_p": 1, "wheel": 2],
        "air": ["inside": 52, "outside": 140], "speed": ["speed": 0],
      ]
      show(live)
      still = true
    }

    /// At the charger, in P, everything at rest.
    func park() {
      show([
        "speed": ["speed": 0], "gear": ["gear": 1], "power": ["amp": -17.2], "pedals": ["accelerator": 0, "brake": 0],
        "energy_flow": ["state": 0], "slope": ["slope": 0], "battery": ["charging": 1, "limit": 80, "to_limit": 42, "to_full": 100],
      ])
      for item in panels["status"]?.obj("catalog").rows("items") ?? [] {
        let now = ["Speedometer": 0, "Gear now": 1, "Power": 6, "Pedals": 0, "Charging": 1, "Slope": 0][item.str("name")]
        if let now { readings[item.int("id")]?["v"] = now }
      }
      still = true
    }

    private func show(_ live: [String: Row]) {
      for item in panels["status"]?.obj("catalog").rows("items") ?? [] {
        guard let parts = live[item.str("art")] else { continue }
        var row = readings[item.int("id")] ?? [:]
        row["live"] = row.obj("live").merging(parts) { $1 }
        readings[item.int("id")] = row
      }
    }

    private func whole(_ id: Int, _ peer: Peer) -> Row {
      peer.told.insert(id)
      return readings[id] ?? ["id": id]
    }

    private func change(_ id: Int, _ fields: Row) {
      var reading = readings[id] ?? ["id": id]
      for (key, value) in fields {
        if let parts = value as? Row { reading[key] = reading.obj(key).merging(parts) { $1 } } else { reading[key] = value }
      }
      readings[id] = reading
      var out = fields
      out["id"] = id
      for peer in peers where peer.shown.values.contains(where: { $0.contains(id) }) && peer.told.contains(id) {
        peer.write(["type": "values", "values": [out]], true)
      }
    }

    private func control(_ row: Row, _ type: String, answer: () -> Void, refuse: (String) -> Void) {
      let id = row.int("control")
      guard let item = panels["control"]?.obj("catalog").rows("items").first(where: { $0.int("id") == id }) else { return refuse("No control \(id)") }
      if item.str("name") == "Hill descent" { return refuse("Only while driving slowly") }
      let now = readings[id] ?? [:], states = item.rows("states").count
      switch type {
      case "control.press": change(id, ["s": states > 0 ? (now.int("s") + 1) % states : 0])
      case "control.select": change(id, ["s": row.int("state")])
      case "control.step": change(id, ["v": now.int("v") + row.int("direction") * max(1, item.int("step"))])
      default: change(id, ["v": row.int("value")])
      }
      answer()
    }

    // MARK: samples

    private func sample(_ item: Row) {
      let id = item.int("id"), name = item.str("name")
      let arts: [String: [String: Any]] = [
        "energy_flow": ["state": 1], "battery": ["level": 64.5, "range": 98, "charging": 0], "fuel": ["level": 71, "range": 742],
        "speed": ["speed": 62, "scale": 180], "gear": ["gear": 4], "power": ["volt": 396, "amp": 38.5], "pedals": ["accelerator": 18, "brake": 0],
        "slope": ["slope": 2.5], "range": ["ev": 98, "fuel": 742], "air": ["inside": 8, "outside": 46],
        "car": ["door_fl": 0, "door_fr": 0, "door_rl": 0, "door_rr": 0, "hood": 0, "trunk": 2, "lock": 2, "win_fl": 0, "win_fr": 22, "win_rl": 0, "win_rr": 0, "roof": 0, "sunshade": 0],
        "tyres": ["p_fl": 252, "p_fr": 250, "p_rl": 247, "p_rr": 249, "t_fl": 34, "t_fr": 35, "t_rl": 33, "t_rr": 33],
        "climate": ["power": 1, "fan": 3, "inside": 23.5, "outside": 36, "set": 22, "ac": 1], "lights": ["low": 1, "high": 0, "side": 1, "fog": 0, "rear_fog": 0, "turn": 0],
        "parking": ["fl": 1023, "flm": 1023, "frm": 1023, "fr": 140, "l": 1023, "r": 1023, "rl": 1023, "rr": 1023],
        "belts": ["driver": 1, "passenger": 1, "rl": 0, "rm": 0, "rr": 0], "seats": ["heat_d": 1, "vent_d": 3, "heat_p": 1, "vent_p": 2, "wheel": 1],
      ]
      let values: [String: Int] = [
        "Battery": 65, "Fuel": 71, "Power": 15, "Trips range": 840, "Energy mode": 1, "Charging": 0, "Speedometer": 62, "Gear now": 4, "Driving mode": 2,
        "Car power": 2, "Parking brake": 1, "Auto hold": 1, "Pedals": 18, "Steering angle": -42, "Engine speed": 0, "Engine temp": 78, "Slope": 3,
        "Locks": 2, "Tailgate open": 2, "Window FR": 22, "Climate": 22, "Inside": 24, "Outside": 36, "12 V battery": 138, "Battery health": 99,
        "Battery temp": 31, "Cell temp high": 33, "Cell temp low": 30, "Cell high": 3312, "Cell low": 3305, "Battery level": 645, "Odometer": 18432,
        "EV km": 11260, "Fuel km": 7172, "kWh / 100 km": 162, "L / 100 km": 51, "Electricity used": 2110, "Fuel used": 3652, "Trip A": 384, "Trip kWh": 61,
        "Trip fuel": 0, "Driver temp": 22, "Passenger temp": 23, "Fan speed": 3, "Volume": 14, "Navigation voice": 6, "Brightness": 72, "Ambient light": 60,
        "Ambient colour": 9, "HUD height": 11, "HUD brightness": 7, "Cluster brightness": 80, "Battery hold": 25, "Headlight delay": 30, "Passenger": 22,
        "All-time battery average": 583,
      ]
      let on: Set<String> = ["Fan", "A/C", "Auto climate", "Doors", "Daytime lights", "Auto wipers", "Head-up display", "Wi-Fi", "Bluetooth", "Location", "Blind spot", "Charge limit"]
      var row = readings[id] ?? ["id": id]
      if let live = arts[item.str("art")] { row["live"] = live }
      if item.str("kind") == "button" { if on.contains(name) { row["s"] = 1 } } else if let value = values[name] { row["v"] = value }
      if Self.arguments.contains("-unread") {
        // A car that could read nothing says so: null, never a number of before.
        row = ["id": id, item.str("kind") == "button" ? "s" : "v": NSNull()]
        if let live = arts[item.str("art")] { row["live"] = live.mapValues { _ in NSNull() } }
      }
      readings[id] = row
    }

    /// A drive, once per beat, while a phone looks.
    private func run() {
      guard !beating else { return }
      beating = true
      later(beat) { [weak self] in self?.move() }
    }

    private func move() {
      beating = false
      let looking = peers.contains { $0.shown["status"]?.isEmpty == false }, charging = peers.contains { $0.charging }
      guard looking || charging else { return }
      step += 1
      if looking && !still && !Self.arguments.contains("-unread") {
        let speed = (62 + 24 * sin(step / 7)).rounded(), pull = cos(step / 7)
        for item in panels["status"]?.obj("catalog").rows("items") ?? [] {
          switch item.str("art") {
          case "speed": change(item.int("id"), ["v": Int(speed), "live": ["speed": speed] as Row])
          case "power": change(item.int("id"), ["v": Int(abs(pull * 40)), "live": ["amp": (pull * 200).rounded() / 2] as Row])
          case "pedals": change(item.int("id"), ["live": ["accelerator": max(0, (pull * 40).rounded()), "brake": max(0, (-pull * 25).rounded())] as Row])
          case "energy_flow": change(item.int("id"), ["live": ["state": pull < -0.2 ? 5 : 1] as Row])
          default: break
          }
        }
      }
      if charging {
        charge["soc"] = min(80, (charge.num("soc") ?? 60) + 0.1)
        for peer in peers where peer.charging { peer.write(["type": "charge", "whole": false, "charge": ["soc": charge["soc"]!] as Row], false) }
      }
      run()
    }

    /// What the pages ask for: a full life, or with "-empty" a car nothing was ever done with.
    private static func samples(_ type: String, _ request: Row) -> Row? {
      if arguments.contains("-empty") {
        switch type {
        case "trips.list", "trips.places", "charging.history", "logs.activity", "automations.list", "files.list":
          return ["rows": [], "next": 0, "newest": 0, "active": true, "gestures": [], "days": Row()]
        case "trips.range": return Row()
        case "seats.list": return ["seats": [Row](), "axes": DemoData.answer("seats.list", [:])?.rows("axes") ?? []]
        case "trips.stats":
          let today = TripDay.of(Date()).text
          return ["period": request.str("period"), "from": today, "to": today, "today": today, "zone": "UTC", "weekStart": 1, "currency": "", "totals": Row(), "bars": Row(), "records": [Row](), "routes": [Row]()]
        case "trips.days": return ["days": [String](), "next": NSNull()]
        case "logs.system": return ["text": ""]
        case "weather.get": return ["enabled": false]
        default: break
        }
      }
      if type == "trips.places" {
        return ["rows": [("Home", 25.1, 55.16, 80), ("Office", 25.21, 55.26, 100)].enumerated().map { i, place in
          ["id": i + 1, "name": place.0, "lat": place.1, "lon": place.2, "radius": place.3] as Row
        }]
      }
      return DemoData.answer(type, request)
    }
  }

  // MARK: the demo's phone side

  final class MemoryStorage: Storage {
    private(set) var files = [String: Data]()
    private(set) var writes = 0
    func read(_ name: String) -> Data? { files[name] }
    func write(_ name: String, _ data: Data?) {
      files[name] = data
      writes += 1
    }
  }

  final class DemoWifi: WifiService {
    private let car: DemoCar
    private(set) var path: NetPath
    var onPath: ((NetPath) -> Void)?
    var onServices: (([CarService]) -> Void)?
    private var owners = Owners()

    init(_ car: DemoCar, on: Bool) {
      self.car = car
      path = on ? NetPath(own: ["192.168.1.5"], gateways: ["192.168.1.1"]) : NetPath()
    }

    /// Joins or leaves the car's network.
    func set(_ on: Bool) {
      path = on ? NetPath(own: ["192.168.1.5"], gateways: ["192.168.1.1"]) : NetPath()
      onPath?(path)
      if on { announce() }
    }

    func watch(_ on: Bool) {}
    func browse(_ on: Bool, for owner: String) { if owners.set(on, owner), on { announce() } }
    private func announce() {
      MainThread.run { [self] in
        if owners.any, path.reachesLan { onServices?([CarService(name: car.name, id: car.id, pin: DemoCar.pin)]) }
      }
    }
    func link(address: String) -> Transport { StreamLink(DemoBytes(car, there: path.reachesLan && address == DemoCar.address), address: address) }
    func link(service name: String) -> Transport { StreamLink(DemoBytes(car, there: path.reachesLan), address: "") }
  }

  final class DemoRadio: RadioService {
    private let car: DemoCar
    private var on: Bool
    var problem: String? { on ? nil : "Bluetooth is off" }
    var onProblem: (() -> Void)?
    var onFound: ((String, String) -> Void)?
    private var owners = Owners()

    init(_ car: DemoCar, on: Bool) {
      self.car = car
      self.on = on
    }

    func scan(_ on: Bool, for owner: String) {
      guard owners.set(on, owner), on, self.on else { return }
      MainThread.run { [self] in if owners.any { onFound?(DemoCar.radio, car.name) } }
    }
    func link(peripheral id: String) -> Transport { RadioLink(DemoPackets(car, there: on && id == DemoCar.radio), address: id) }
  }

  private final class DemoBytes: BytePort {
    let queue = DispatchQueue(label: "com.diaa.remote.demo.wifi")
    private let car: DemoCar
    private let there: Bool
    private var peer: DemoCar.Peer?
    private var framer = Framer()

    init(_ car: DemoCar, there: Bool) {
      self.car = car
      self.there = there
    }

    func open(ready: @escaping (String, String) -> Void, data: @escaping (Data) -> Void, closed: @escaping (String) -> Void) {
      guard there else { return queue.async { closed("Nothing is there") } }
      let peer = DemoCar.Peer(
        "wifi",
        write: { [queue] row, _ in
          guard let packed = try? Pack.encode(row) else { return }
          var frame = Data()
          withUnsafeBytes(of: UInt32(packed.count + 1).bigEndian) { frame.append(contentsOf: $0) }
          frame.append(1)
          frame.append(packed)
          let whole = frame
          queue.async { data(whole) }
        },
        end: { [weak self] reason in
          self?.close()
          self?.queue.async { closed(reason) }
        })
      peer.raw = { [queue] frame in queue.async { data(frame) } }
      self.peer = peer
      queue.async { ready(DemoCar.pin, DemoCar.address) }
      car.queue.async { [car] in car.join(peer) }
    }

    let waiting = 0

    func write(_ bytes: Data) {
      car.queue.async { [self] in
        guard let peer else { return }
        try? framer.read(bytes) { if case .message(let row) = $0 { car.heard(row, peer) } }
      }
    }

    func close() {
      guard let peer else { return }
      car.queue.async { [car] in car.leave(peer) }
    }
  }

  /// Somebody who talks and somebody who listens, without a microphone or a speaker.
  final class DemoVoice: VoiceAudio {
    let mayRecord: Bool? = true
    var volume = 1.0
    var stopped: ((String) -> Void)?
    private let queue = DispatchQueue(label: "com.diaa.remote.demo.voice")
    private var timer: DispatchSourceTimer?

    /// 20 ms that swell and fade like words.
    static func speech(_ number: Int) -> [Int16] {
      let swell = 0.5 + 0.5 * sin(Double(number) / 7) * cos(Double(number) / 23)
      return (0..<VoicePiece.samples).map { i in
        let t = Double(number * VoicePiece.samples + i) / Double(VoicePiece.rate)
        return Int16((sin(t * 2 * .pi * 170) + 0.5 * sin(t * 2 * .pi * 430)) * 7000 * swell)
      }
    }

    func ask(_ answer: @escaping (Bool) -> Void) { answer(true) }

    func run(microphone: (([Int16]) -> Void)?, speaker: ((UnsafeMutableBufferPointer<Float>) -> Void)?) {
      timer?.cancel()
      timer = nil
      guard microphone != nil || speaker != nil else { return }
      let timer = DispatchSource.makeTimerSource(queue: queue)
      var number = 0
      timer.schedule(deadline: .now(), repeating: .milliseconds(20))
      timer.setEventHandler {
        number += 1
        microphone?(Self.speech(number))
        var out = [Float](repeating: 0, count: VoicePiece.samples)
        out.withUnsafeMutableBufferPointer { speaker?($0) }
      }
      timer.resume()
      self.timer = timer
    }
  }

  private final class DemoPackets: PacketPort {
    let queue = DispatchQueue(label: "com.diaa.remote.demo.ble")
    let packetSize = 182
    let canWriteNow = true
    private let car: DemoCar
    private let there: Bool
    private var peer: DemoCar.Peer?
    private var joiner = RadioJoiner()
    private var answered: (() -> Void)?
    private var numbers: [UInt8] = [0, 0]

    init(_ car: DemoCar, there: Bool) {
      self.car = car
      self.there = there
    }

    func open(
      connected: @escaping () -> Void, subscribed: @escaping () -> Void, answered: @escaping () -> Void,
      packet: @escaping (Data) -> Void, closed: @escaping (String) -> Void
    ) {
      // A car that is not there is waited for.
      guard there else { return }
      self.answered = answered
      let peer = DemoCar.Peer(
        "ble",
        write: { [weak self] row, data in
          guard let self, let packed = try? Pack.encode(row) else { return }
          var cutter = RadioCutter(packed, data: data)
          while !cutter.done {
            let channel = data ? 1 : 0
            let next = cutter.next(size: self.packetSize, number: self.numbers[channel])
            self.numbers[channel] = (self.numbers[channel] + 1) & 7
            self.queue.async { packet(next) }
          }
        },
        end: { [weak self] reason in
          self?.close()
          self?.queue.async { closed(reason) }
        })
      self.peer = peer
      queue.async {
        connected()
        subscribed()
      }
      car.queue.async { [car] in car.join(peer) }
    }

    func write(_ packet: Data, response: Bool) {
      car.queue.async { [self] in
        guard let peer else { return }
        if let row = try? joiner.add(packet) { car.heard(row, peer) }
        if response { queue.async { self.answered?() } }
      }
    }

    func close() {
      guard let peer else { return }
      car.queue.async { [car] in car.leave(peer) }
    }
  }
#endif
