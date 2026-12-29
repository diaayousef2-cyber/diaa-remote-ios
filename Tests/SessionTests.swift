import Foundation

func sessionTests() {
  // Launch: the last car by itself, over the way that worked last.
  do {
    let (world, session, link) = connected(.wifi)
    equal(session.kind, .wifi)
    check(session.can("trips") && session.canStream)
    equal(link.last("panel.watch").str("center"), "status")
    equal(world.made.filter { $0.kind == .bluetooth }.count, 0)
    check(!world.browsers.any && !world.scanners.any)
    session.disconnect()
    equal(session.connection, .offline)
    check(session.car != nil)
    world.timers.pass(200)
    equal(world.live.count, 0)
  }
  // Nothing at all in the background, everything again in front; the page's items are watched by themselves.
  do {
    let (world, session, _) = connected(.wifi)
    session.controls.appear(1, for: "page")
    world.timers.pass(1)
    session.foreground(false)
    equal(world.made.filter { !$0.closed }.count, 0)
    check(!world.watching && !world.browsers.any && !world.scanners.any)
    let made = world.made.count
    world.timers.pass(500)
    equal(world.made.count, made)
    equal(world.timers.waiting, 0)
    session.foreground(true)
    world.timers.pass(1)
    equal(session.connection, .online(.wifi))
    equal(world.live[0].all("panel.watch").first { $0.str("center") == "control" }?.ints("items"), [1])
  }
  // Pairing over Bluetooth learns the other ways, and Wi-Fi takes over quietly.
  do {
    let world = World(), session = world.session
    world.near = true
    session.start()
    session.discover(true)
    world.onFound?("R1", "Song")
    equal(session.found, [FoundCar(id: "ble:R1", name: "Song", kind: .bluetooth, saved: false)])
    session.connect(session.found[0])
    world.timers.pass(1)
    equal(session.pairing, PairingPrompt(carName: "Song", kind: .bluetooth, fingerprint: nil, needsCode: true))
    session.pair(code: "999999")
    world.timers.pass(1)
    equal(session.toasts.last?.kind, .error)
    let first = session.toasts.last?.id
    check(session.pairing != nil)
    session.pair(code: "999 999")
    world.timers.pass(1)
    check(session.toasts.last?.id != first && session.toasts.last?.kind == .error)
    world.links = ["addresses": ["192.168.1.2"], "port": 47800, "fingerprint": world.pin, "ble": true]
    session.pair(code: "123456")
    world.timers.pass(1)
    equal(session.connection, .online(.bluetooth))
    equal(world.made.count, 1)
    equal(session.pairing, nil)
    equal(session.cars.first?.addresses, ["192.168.1.2"])
    equal(session.cars.first?.pin, world.pin)
    session.discover(false)
    world.there = ["192.168.1.2"]
    world.lan(true)
    world.timers.pass(1)
    equal(session.connection, .online(.wifi))
    equal(world.live.count, 1)
    equal(session.cars.first?.radio, "R1")
  }
  // Pairing over Wi-Fi: the fingerprint and the code at once; the code waits for the car's greeting.
  do {
    let world = World(), session = world.session
    world.lan(true, tell: false)
    world.announced = [CarService(name: "Song", id: "car-1", pin: "")]
    world.there = ["Song"]
    session.start()
    session.discover(true)
    session.connect(session.found[0])
    world.timers.pass(0.5)
    equal(session.pairing?.fingerprint?.count, 95)
    equal(session.pairing?.needsCode, true)
    check(world.made.allSatisfy(\.closed))
    world.timers.pass(120)
    check(session.pairing != nil)
    session.trustFingerprint()
    session.pair(code: "123456")
    world.timers.pass(0.01)
    equal(world.made.last?.all("pair").count, 0)
    world.timers.pass(1)
    equal(world.made.last?.all("pair").count, 1)
    equal(session.connection, .online(.wifi))
    // Learns the car's Bluetooth later, by who greets.
    session.disconnect()
    world.links = ["ble": true]
    world.near = true
    session.connect(session.cars[0])
    world.timers.pass(4)
    check(world.scanners.any)
    world.onFound?("R9", "Other")
    world.timers.pass(13)
    session.disconnect()
  }
  do {
    let (world, session, _) = connected(.wifi) {
      $0.save(radio: "")
      $0.links = ["ble": true]
      $0.near = true
    }
    world.timers.pass(3)
    world.onFound?("R1", "Song")
    world.timers.pass(1)
    equal(session.car?.radio, "R1")
    equal(session.connection, .online(.wifi))
    equal(world.live.count, 1)
    check(!world.scanners.any)
  }
  // Another car answers where the code should go: it does not get it.
  do {
    let world = World(), session = world.session
    world.lan(true, tell: false)
    world.there = ["192.168.1.9"]
    session.start()
    session.connect(address: "192.168.1.9")
    world.timers.pass(0.5)
    world.pin = String(repeating: "d", count: 64)
    session.pair(code: "123456")
    world.timers.pass(1)
    check(world.made.allSatisfy { $0.all("pair").isEmpty })
    equal(session.pairing, nil)
    equal(session.connection, .offline)
  }
  // Wi-Fi goes: Bluetooth takes over at once, then back. A request under way fails once and is never repeated.
  do {
    let (world, session, wifi) = connected(.wifi)
    world.near = true
    session.controls.appear(3, for: "p")
    session.controls.appear(1, for: "p")
    world.timers.pass(1)
    world.hold = ["control.select"]
    session.press(session.controls.items[1]!)
    equal(session.controls.items[1]?.state, 1)
    var ends = 0
    session.ask("trips.range") { _ in ends += 1 }
    world.there = []
    world.lan(false, tell: false)
    wifi.fail()
    equal(ends, 1)
    check(session.controls.items[1]?.state == 0 && session.controls.items[1]?.failure == nil)
    equal(session.toasts.last?.kind, .warning)
    check(session.car != nil && !session.online)
    world.timers.pass(0.5)
    equal(session.connection, .online(.bluetooth))
    let ble = world.live[0]
    equal(ble.all("control.select").count, 0)
    equal(Set(ble.all("panel.watch").first { $0.str("center") == "control" }?.ints("items") ?? []), [1, 3])
    // Back: the command under way ends on the old link, new ones go on the new.
    world.hold = ["control.select"]
    session.press(session.controls.items[1]!)
    world.there = ["192.168.1.2"]
    world.lan(true)
    world.timers.pass(1)
    equal(session.connection, .online(.wifi))
    equal(world.live.count, 2)
    check(session.controls.items[1]!.busy)
    session.select(session.controls.items[2]!, state: 1)
    let next = world.live.first { $0.kind == .wifi }!
    equal(next.all("control.select").count, 1)
    ble.say(["type": "result", "re": ble.last("control.select").int("id"), "ok": true])
    check(!session.controls.items[1]!.busy)
    check(ble.closed && !next.closed)
    equal(ends, 1)
  }
  // Links without a network keep what is known; the same addresses again are a cue to look.
  do {
    let (world, session, ble) = connected(.bluetooth) { $0.links = ["addresses": [String](), "fingerprint": ""] }
    equal(session.car?.addresses, ["192.168.1.2"])
    equal(session.car?.pin, world.pin)
    let writes = world.storage.writes
    ble.say(["type": "links.changed", "links": ["addresses": [String](), "fingerprint": ""] as Row])
    equal(session.car?.addresses, ["192.168.1.2"])
    equal(world.storage.writes, writes)
    world.lan(true)
    world.timers.pass(30)
    let tries = world.made.count
    world.timers.pass(20)
    equal(world.made.count, tries)
    world.there = ["192.168.1.2"]
    ble.say(["type": "links.changed", "links": ["addresses": ["192.168.1.2"], "fingerprint": world.pin] as Row])
    world.timers.pass(1)
    equal(session.connection, .online(.wifi))
  }
  // Bluetooth that died in silence: one question, then a new link. Nothing is asked while anything arrives.
  do {
    let (world, session, ble) = connected(.bluetooth)
    world.timers.pass(1)
    for _ in 0..<10 {
      world.timers.pass(20)
      ble.say(["type": "values", "values": [Row]()])
    }
    equal(ble.all("ping").count, 0)
    world.timers.pass(26)
    equal(ble.all("ping").count, 1)
    equal(session.connection, .online(.bluetooth))
    world.hold = ["ping"]
    world.near = false
    world.timers.pass(24)
    equal(ble.all("ping").count, 1)
    world.timers.pass(10)
    equal(ble.all("ping").count, 2)
    check(ble.closed && !session.online)
    world.near = true
    world.timers.pass(3)
    equal(session.connection, .online(.bluetooth))
    equal(world.live.count, 1)
  }
  // A request nobody answers on a silent link shows the same; on a talking one it only fails.
  do {
    let (world, session, ble) = connected(.bluetooth)
    world.hold = ["charging.get", "ping"]
    var error = ""
    session.ask("charging.get") { if case .failure(let e) = $0 { error = e.code } }
    for _ in 0..<5 {
      world.timers.pass(9)
      ble.say(["type": "values", "values": [Row]()])
    }
    equal(error, "timeout")
    check(session.online && !ble.closed)
    // Its answer still comes: nobody gets it.
    ble.say(["type": "result", "re": ble.last("charging.get").int("id"), "ok": true])
  }
  // A new session begun by the car on the same Bluetooth connection.
  do {
    let (world, session, ble) = connected(.bluetooth)
    ble.say(["type": "hello", "protocol": 2, "id": "car-1", "nonce": "n"])
    check(ble.closed)
    world.timers.pass(3)
    equal(session.connection, .online(.bluetooth))
  }
  // Certificate and pairing that no longer hold stop the search with words; elsewhere they do not matter.
  do {
    let world = World(), session = world.session
    world.save(radio: "")
    world.lan(true, tell: false)
    world.there = ["192.168.1.2"]
    world.pin = String(repeating: "e", count: 64)
    session.start()
    world.timers.pass(30)
    equal(session.connection, .offline)
    check(session.toasts.isEmpty && session.log.contains { $0.contains("certificate") })
    check(world.made.allSatisfy { $0.all("auth").isEmpty })
    world.announced = [CarService(name: "Song", id: "car-1", pin: "")]
    world.there.insert("Song")
    session.discover(true)
    equal(session.found.first?.saved, false)
    session.connect(session.found[0])
    world.timers.pass(1)
    equal(session.pairing?.needsCode, true)
    session.pair(code: "123456")
    world.timers.pass(1)
    equal(session.connection, .online(.wifi))
    equal(session.cars.count, 1)
    equal(session.found.first?.saved, true)
  }
  do {
    // With another certificate on Wi-Fi, Bluetooth still carries the session.
    let world = World(), session = world.session
    world.save()
    world.lan(true, tell: false)
    world.there = ["192.168.1.2"]
    world.near = true
    world.pin = String(repeating: "e", count: 64)
    session.start()
    world.timers.pass(15)
    equal(session.connection, .online(.bluetooth))
    equal(session.car?.pin, String(repeating: "c", count: 64))
  }
  do {
    let world = World(), session = world.session
    world.save()
    world.lan(true, tell: false)
    world.there = ["192.168.1.2"]
    world.token = "another-token-another"
    session.start()
    world.timers.pass(5)
    equal(session.connection, .offline)
    equal(session.toasts.last?.kind ?? .error, .error)
    check(session.log.contains { $0.contains("Unknown device") })
  }
  do {
    // A stranger at the remembered address; the car itself is found by its announcement.
    let world = World(), session = world.session
    world.save(radio: "")
    world.lan(true, tell: false)
    world.id = "other"
    world.there = ["192.168.1.2"]
    session.start()
    world.timers.pass(20)
    if case .waiting = session.connection {} else { check(false, "\(session.connection)") }
    check(world.made.allSatisfy { $0.all("auth").isEmpty })
    world.id = "car-1"
    world.there = ["Song"]
    world.onServices?([CarService(name: "Song", id: "car-1", pin: "")])
    world.timers.pass(0.5)
    equal(session.connection, .online(.wifi))
  }
  // Waiting costs little and less over time; a network change ends the wait.
  do {
    let world = World(), session = world.session
    world.save()
    world.lan(true, tell: false)
    session.start()
    world.timers.pass(60)
    let early = world.made.count
    world.timers.pass(600)
    let late = world.made.count - early
    check(late <= 12 * 3 + 2, "\(late) tries in ten minutes")
    equal(world.made.filter { $0.kind == .bluetooth && !$0.closed }.count, 1)
    world.there = ["192.168.1.2"]
    world.lan(false, tell: false)
    world.lan(true)
    world.timers.pass(0.5)
    world.onPath?(NetPath(own: ["192.168.1.5", "192.168.1.6"], gateways: ["192.168.1.1"]))
    world.timers.pass(0.5)
    equal(session.connection, .online(.wifi))
    equal(world.live.count, 1)
    equal(world.made.filter { !$0.closed }.count, 1)
  }
  // The phone's hotspot: its guests are tried only while it is on.
  do {
    let (world, session, _) = connected(.bluetooth) { $0.save(addresses: [], kind: .bluetooth) }
    world.there = ["172.20.10.9"]
    world.path = NetPath(own: [NetPath.hotspotHost])
    world.onPath?(world.path)
    world.timers.pass(6)
    equal(session.connection, .online(.wifi))
    equal(session.car?.addresses.first, "172.20.10.9")
  }
  // The car says goodbye.
  do {
    let (world, session, link) = connected(.wifi)
    link.say(["type": "bye", "reason": "Disconnected on the car"])
    world.timers.pass(100)
    equal(session.connection, .offline)
    session.connect(session.cars[0])
    world.timers.pass(1)
    world.live[0].say(["type": "bye", "reason": "The car's remote receiver was turned off"])
    world.timers.pass(1.5)
    equal(session.connection, .online(.wifi))
    world.live[0].say(["type": "bye", "reason": "Unpaired on the car"])
    world.timers.pass(100)
    equal(session.connection, .offline)
  }
  // Forgetting tells the car, and leaves nothing on the phone.
  do {
    let (world, session, link) = connected(.wifi)
    session.controls.appear(1, for: "p")
    world.timers.pass(1)
    session.forget(session.cars[0])
    world.timers.pass(1)
    equal(link.all("unpair").count, 1)
    check(session.cars.isEmpty && session.car == nil && session.controls.items.isEmpty)
    equal(world.storage.files.keys.sorted(), ["cars.json"])
  }
  // A restart is over when another process greets.
  do {
    let (world, session, link) = connected(.wifi)
    var ended = false
    Task { @MainActor in
      try? await session.restart(headUnit: false)
      ended = true
    }
    wait { link.all("restart.app").count == 1 }
    check(session.restarting != nil)
    world.timers.pass(0.1)
    wait { ended }
    link.fail()
    world.timers.pass(3)
    check(session.online && session.restarting != nil)
    world.process = "p2"
    world.live[0].fail()
    world.timers.pass(3)
    equal(session.restarting, nil)
    equal(session.toasts.last?.kind, .success)
  }
  // Every request ends exactly once, whatever happens to its link.
  do {
    var dice = Dice(state: 99)
    for round in 0..<60 {
      let (world, session, _) = connected(round % 2 == 0 ? .wifi : .bluetooth)
      world.near = true
      world.there = ["192.168.1.2"]
      var asked = 0, answered = 0
      for _ in 0..<40 {
        switch Int.random(in: 0..<8, using: &dice) {
        case 0: world.hold = Bool.random(using: &dice) ? ["charging.get", "car.place", "panel.watch"] : []
        case 1: world.live.randomElement(using: &dice)?.fail()
        case 2: world.lan(Bool.random(using: &dice))
        case 3: session.foreground(Bool.random(using: &dice))
        case 4: world.live.randomElement(using: &dice)?.say(["type": "result", "re": Int.random(in: 1...20, using: &dice)])
        default:
          asked += 1
          session.ask("charging.get") { _ in answered += 1 }
        }
        world.timers.pass(Double.random(in: 0...6, using: &dice))
      }
      session.disconnect()
      equal(answered, asked)
      equal(world.made.filter { !$0.closed }.count, 0)
      check(world.live.isEmpty)
      world.timers.pass(20)
      equal(world.timers.waiting, 0)
    }
  }
  // The owner switches touch off: the screen is only shown, and nothing is sent that would be refused.
  for kind in [LinkKind.wifi, .bluetooth] {
    let (world, session, link) = connected(kind) { $0.withheld = ["touch"] }
    let types = ["input.touch", "input.key", "input.text", "input.scroll", "screen.power"]
    func all() -> Int { types.reduce(0) { $0 + link.all($1).count } }
    func tryAll() -> Int {
      var refused = 0
      for type in types {
        session.send(type, ["action": "down", "pointer": 0])
        session.ask(type, ["on": true]) { if case .failure(let error) = $0, ["unavailable", "off"].contains(error.code) { refused += 1 } }
      }
      return refused
    }
    check(session.viewOnly && session.can("screen"))
    equal(tryAll(), types.count)
    equal(all(), 0)
    if kind == .wifi {
      session.video.open(.screen)
      equal(link.all("screen.start").count, 1)
    }
    link.say(["type": "allows.changed", "allows": ["screen", "touch"]])
    check(!session.viewOnly)
    equal(tryAll(), 0)
    equal(all(), types.count * 2)
    link.say(["type": "allows.changed", "allows": ["screen"]])
    check(session.viewOnly)
    equal(tryAll(), types.count)
    equal(all(), types.count * 2)
    // A short loss of the link brings no controls back.
    world.there = []
    link.fail()
    check(session.viewOnly && session.allowed.isEmpty)
    session.disconnect()
  }
  // Nothing keeps a session alive that nobody holds.
  do {
    weak var gone: Session?
    do {
      let world = World()
      world.save()
      world.lan(true, tell: false)
      world.there = ["192.168.1.2"]
      let session = Session(world.services)
      gone = session
      session.start()
      session.controls.appear(1, for: "a")
      session.video.open(.screen)
      world.timers.pass(2)
      check(session.online)
      session.press(session.controls.items[1]!)
      session.foreground(false)
    }
    check(gone == nil, "the session is kept")
  }
}
