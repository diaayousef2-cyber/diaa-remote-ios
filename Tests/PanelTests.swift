import Foundation

func panelTests() {
  // The catalog is asked for once and kept; only what is on screen is read, and only changes of that are told.
  do {
    let (world, session, link) = connected(.wifi), panel = session.controls
    equal(link.all("panel.watch").map { $0.str("have") }, ["", ""])
    equal(link.all("panel.watch").map { $0.ints("items").count }, [0, 0])
    equal(panel.phase, .ready)
    check(panel.live)
    equal(panel.sections.map(\.name), ["Main", "Other"])
    equal(panel.sections.map { $0.items.map(\.id) }, [[1, 2], [3, 4, 5]])
    equal(panel.library.map(\.id), [10])
    equal(panel.symbol("a"), .path(stroke: [.move(.zero), .line(CGPoint(x: 5, y: 5))], fill: []))
    let before = link.all("panel.watch").count
    for id in [3, 1, 2, 10] { panel.appear(id, for: "a") }
    panel.appear(1, for: "b")
    world.timers.pass(0.1)
    equal(link.all("panel.watch").count, before)
    world.timers.pass(0.1)
    equal(link.last("panel.watch").ints("items"), [1, 2, 3])
    check(link.last("panel.watch")["id"] == nil && link.last("panel.watch")["have"] == nil)
    panel.disappear(1, for: "a")
    panel.disappear(2, for: "a")
    panel.appear(2, for: "a")
    world.timers.pass(1)
    equal(link.all("panel.watch").count, before + 1)
    panel.disappear(2, for: "a")
    world.timers.pass(0.5)
    equal(link.all("panel.watch").count, before + 1)
    world.timers.pass(0.2)
    equal(link.last("panel.watch").ints("items"), [1, 3])
    for owner in ["a", "b"] { for id in [1, 3] { panel.disappear(id, for: owner) } }
    world.timers.pass(1)
    equal(link.last("panel.watch").ints("items"), [])

    // The first reading is whole, later ones differences; null takes a part away.
    let car = session.status.items[101]!
    check(!car.current)
    link.say(["type": "values", "values": [["id": 101, "v": 0, "live": ["lock": 2, "hood": 1] as Row] as Row]])
    check(car.current)
    link.say(["type": "values", "values": [["id": 101, "live": ["hood": NSNull(), "trunk": 1] as Row] as Row, ["id": 555, "v": 1] as Row]])
    equal(car.live, ["lock": 2, "trunk": 1])
    equal(CarCheck.issues(session.status).map(\.id), ["trunk"])
    equal(session.status.item(art: "car")?.id, 101)

    // The owner edits the panel: a new catalog, whole readings again, untouched items stay the same objects.
    session.status.appear(101, for: "x")
    world.timers.pass(1)
    let writes = world.storage.writes
    link.say(["type": "panel.changed", "center": "status"])
    world.timers.pass(1)
    equal(world.storage.writes, writes)
    equal(link.last("panel.watch").str("have"), "h1")
    world.hash = "h2"
    link.say(["type": "panel.changed", "center": "status"])
    world.timers.pass(1)
    check(session.status.items[101] === car)
    equal(car.live, ["lock": 2, "hood": 0])
    equal(world.storage.writes, writes + 1)

    // The end: last values saved once, and there again before any link.
    link.fail()
    check(!car.current && session.status.updated != nil && !session.status.live)
    let world2 = World()
    for (name, data) in world.storage.files { world2.storage.write(name, data) }
    world2.hash = "h2"
    world2.session.start()
    equal(world2.session.status.phase, .ready)
    equal(world2.session.status.items[101]?.live, ["lock": 2, "hood": 0])
    check(world2.session.status.items[101]?.current == false && world2.session.status.updated != nil)
    world2.lan(true)
    world2.there = ["192.168.1.2"]
    world2.timers.pass(1)
    equal(world2.live.first?.all("panel.watch").first { $0.str("center") == "status" }?.str("have"), "h2")
  }
  // The owner edits the panel on the car: followed by itself, and what stayed the same stays itself.
  do {
    let (world, session, link) = connected(.wifi), panel = session.controls
    let asks = { link.all("panel.watch").filter { $0.str("center") == "control" && $0["id"] != nil }.count }
    let changed = { link.say(["type": "panel.changed", "center": "control"]) }
    // Nobody looks: nothing is asked until somebody does.
    changed()
    world.timers.pass(5)
    equal(asks(), 1)
    for id in [1, 2, 3, 5] { panel.appear(id, for: "p") }
    world.timers.pass(1)
    equal(asks(), 2)
    let fan = panel.items[1]!, mode = panel.items[2]!, slider = panel.items[3]!, next = panel.items[5]!
    world.hold = ["control.slide", "control.press", "control.select"]
    session.slide(slider, to: 44, ended: false)
    session.press(next)
    session.press(mode)
    // A burst: one added in front, one renamed, one deleted, the order turned; one request.
    let writes = world.storage.writes
    for i in 2...6 {
      world.hash = "h\(i)"
      world.edit = { center, items, main, loose in
        guard center == "control" else { return }
        items[1]["name"] = "Mode \(i)"
        items.removeAll { $0.int("id") == 5 }
        items.append(["id": 20, "name": "New", "kind": "slider", "icon": "a", "min": 0, "max": 9])
        main = [20, 2, 1]
        loose = [4, 3]
      }
      changed()
      world.timers.pass(0.02)
    }
    world.timers.pass(1)
    equal(asks(), 3)
    equal(world.storage.writes, writes + 1)
    equal(panel.sections.map { $0.items.map(\.id) }, [[20, 2, 1], [4, 3]])
    check(panel.items[1] === fan && panel.items[3] === slider && slider.value == 44)
    check(panel.items[2] !== mode && panel.items[2]?.name == "Mode 6" && panel.items[2]?.state == 0)
    check(panel.items[5] == nil)
    equal(link.last("panel.watch").ints("items"), [1, 2, 3])
    // The deleted item's command ends, once, and a scene that names it says so.
    check(next.busy)
    link.say(["type": "error", "re": link.last("control.press").int("id"), "message": "No control 5"])
    link.say(["type": "error", "re": link.last("control.press").int("id"), "message": "No control 5"])
    check(!next.busy)
    equal(session.toasts.filter { $0.text == "Next: No control 5" }.count, 1)
    link.say(["type": "result", "re": link.last("control.select").int("id"), "ok": true])
    check(!mode.busy)
    var over = false
    Task { @MainActor in
      await session.scenes.run(Scene(name: "S", symbol: "", color: 0, steps: [SceneStep(control: 5, name: "Next", state: 0)]))
      over = true
    }
    wait { over }
    equal(session.toasts.last?.text, "S: Next is no longer on the car")
    // The new one is read as soon as it shows.
    panel.appear(20, for: "p")
    world.timers.pass(1)
    equal(link.last("panel.watch").ints("items"), [1, 2, 3, 20])
    equal(panel.items[20]?.value, 20)
    // A finger still on the slider: its next value goes on.
    link.say(["type": "result", "re": link.last("control.slide").int("id"), "ok": true])
    session.slide(slider, to: 50, ended: true)
    equal(link.last("control.slide").int("value"), 50)
    // Edited while there is no link: the hash tells at the next login.
    link.fail()
    world.hash = "h9"
    world.edit = { center, items, main, _ in if center == "control" { main = [2, 1] } }
    world.timers.pass(3)
    let again = world.live[0]
    equal(again.all("panel.watch").first { $0.str("center") == "control" }?.str("have"), "h6")
    equal(panel.sections[0].items.map(\.id), [2, 1])
    equal(panel.sections[1].items.map(\.id), [3, 4, 5])
    check(panel.items[1] === fan && panel.items[20] == nil)
    // A panel that was empty fills by itself.
    world.edit = { _, items, main, loose in (items, main, loose) = ([], [], []) }
    world.hash = "h10"
    again.say(["type": "panel.changed", "center": "control"])
    world.timers.pass(1)
    check(panel.sections.isEmpty && panel.items.isEmpty)
    world.edit = nil
    world.hash = "h11"
    for id in [1, 2, 3, 5, 20] { panel.disappear(id, for: "p") }
    again.say(["type": "panel.changed", "center": "control"])
    world.timers.pass(1)
    equal(panel.sections.count, 2)
  }
  // Pressing: shown at once, busy until the answer, back when the car says no.
  do {
    let (world, session, link) = connected(.wifi), fan = session.controls.items[1]!
    session.controls.appear(1, for: "a")
    world.timers.pass(1)
    world.hold = ["control.select", "control.press", "control.slide"]
    func answer(_ ok: Bool, _ type: String = "control.select") {
      let id = link.last(type).int("id")
      link.say(ok ? ["type": "result", "re": id, "ok": true] : ["type": "error", "re": id, "code": "control_failed", "message": "No"])
    }
    session.press(fan)
    check(fan.state == 1 && fan.busy)
    link.say(["type": "values", "values": [["id": 1, "s": 1] as Row]])
    answer(true)
    check(fan.state == 1 && !fan.busy)
    // Pressed three times quickly: the first and the last go.
    let mode = session.controls.items[2]!
    for _ in 0..<3 { session.press(mode) }
    equal(mode.state, 3)
    equal(link.all("control.select").filter { $0.int("control") == 2 }.map { $0.int("state") }, [1])
    answer(true)
    equal(link.last("control.select").int("state"), 3)
    link.say(["type": "values", "values": [["id": 2, "s": 1] as Row]])
    equal(mode.state, 3)
    answer(true)
    // The car never says it is so: its own reading wins after a moment.
    world.timers.pass(2)
    equal(mode.state, 1)
    session.press(fan)
    equal(fan.state, 0)
    answer(false)
    check(fan.state == 1 && fan.failure == "No" && !fan.busy)
    equal(session.toasts.last?.text, "Fan: No")
    world.timers.pass(7)
    equal(fan.failure, nil)
    // No answer at all, on a link that lives.
    session.press(fan)
    for _ in 0..<8 {
      world.timers.pass(4)
      link.say(["type": "values", "values": [Row]()])
    }
    check(fan.state == 1 && !fan.busy && session.online && fan.failure != nil)
    // One state: pressed, not selected, and not twice at once.
    let next = session.controls.items[5]!
    session.press(next)
    session.press(next)
    equal(link.all("control.press").count, 1)
    answer(true, "control.press")
  }
  // Sliding: one request at a time, the newest value next, the finger is never moved.
  do {
    let (world, session, link) = connected(.wifi), slider = session.controls.items[3]!
    session.controls.appear(3, for: "a")
    world.timers.pass(1)
    equal(slider.value, 20)
    world.hold = ["control.slide"]
    let sent = { link.all("control.slide").map { $0.int("value") } }
    for value in 21...60 { session.slide(slider, to: value, ended: false) }
    equal(sent(), [21])
    link.say(["type": "values", "values": [["id": 3, "v": 21] as Row]])
    equal(slider.value, 60)
    link.say(["type": "result", "re": link.last("control.slide").int("id"), "ok": true])
    equal(sent(), [21, 60])
    session.slide(slider, to: 60, ended: true)
    link.say(["type": "result", "re": link.last("control.slide").int("id"), "ok": true])
    equal(sent(), [21, 60])
    link.say(["type": "values", "values": [["id": 3, "v": 60] as Row]])
    world.timers.pass(2)
    check(slider.value == 60 && !slider.busy)
    // Only on release.
    let late = session.controls.items[4]!
    for value in 1...9 { session.slide(late, to: value, ended: false) }
    equal(sent().count, 2)
    session.slide(late, to: 9, ended: true)
    equal(sent(), [21, 60, 9])
    link.say(["type": "error", "re": link.last("control.slide").int("id"), "message": "No"])
    check(late.value != 9)
    // A drag under way when the link ends.
    session.slide(slider, to: 80, ended: false)
    link.fail()
    equal(slider.value, 60)
    session.slide(slider, to: 81, ended: false)
    session.slide(slider, to: 82, ended: true)
    equal(slider.value, 60)
    equal(session.toasts.last?.kind, .warning)
  }
  // Scenes: in order, stopping where the car says no; kept per car.
  do {
    let (world, session, link) = connected(.wifi)
    let scene = Scene(
      name: "Cool", symbol: "snow", color: 1,
      steps: [SceneStep(control: 1, name: "Fan", state: 1), SceneStep(control: 77, name: "Temp", value: 40), SceneStep(control: 2, name: "Mode", state: 1)])
    session.scenes.save(scene)
    session.scenes.save(Scene(name: "B", symbol: "x", color: 2, steps: []))
    session.scenes.move(from: [0], to: 2)
    equal(session.scenes.scenes.map(\.name), ["B", "Cool"])
    var over = false
    Task { @MainActor in
      await session.scenes.run(scene)
      over = true
    }
    let types = { link.sent.filter { $0.str("type").hasPrefix("control.") }.map { "\($0.str("type")) \($0.int("control"))" } }
    wait { types().count == 1 }
    equal(session.scenes.running, scene.id)
    world.timers.pass(0.1)
    wait { types().count == 2 }
    equal(types().last, "control.slide 3")
    world.hold = ["control.slide", "control.select"]
    world.timers.pass(0.1)
    wait { types().count == 3 }
    link.say(["type": "error", "re": link.last("control.select").int("id"), "message": "Not now"])
    wait { over }
    equal(session.toasts.last?.text, "Cool stopped at Mode: Not now")
    equal(session.scenes.running, nil)
    let again = World()
    for (name, data) in world.storage.files { again.storage.write(name, data) }
    again.session.start()
    equal(again.session.scenes.scenes.map(\.name), ["B", "Cool"])
  }
  // Charging: read while someone looks, differences merged, one notice at its end.
  do {
    let (world, session, link) = connected(.wifi) { $0.alerts = true }
    equal(link.all("charge.watch").count, 1)
    session.charge.watch(true, for: "page")
    equal(link.all("charge.watch").count, 1)
    link.say(["type": "charge", "whole": true, "charge": ["state": 1, "plugged": true, "soc": 78.5, "limit": 80, "power": 6.6, "car": "asleep"] as Row])
    check(session.charge.known && session.charge.charging && session.charge.asleep)
    link.say(["type": "charge", "whole": false, "charge": ["soc": 80, "state": 9, "power": NSNull()] as Row])
    equal(session.charge.power, nil)
    equal(session.charge.limit, 80)
    equal(session.charge.history.map(\.1), [78.5, 80])
    equal(world.notices, ["Charged to 80%: DiaaTool's charge limit (80%) holds it there"])
    world.alerts = false
    session.preferencesChanged()
    equal(link.all("charge.watch").count, 1)
    session.charge.watch(false, for: "page")
    equal(link.last("charge.watch").flag("on"), false)
  }
  // The picture: opened, shown past the main thread, and again by itself after a new link.
  do {
    final class Screen: VideoSink {
      var calls = [String]()
      func configure(hevc: Bool) { calls.append("configure \(hevc)") }
      func feed(_ annexB: Data, key: Bool, config: Bool) { calls.append("feed \(annexB.count) \(key)") }
      func clear() { calls.append("clear") }
    }
    let (world, session, link) = connected(.wifi) { $0.near = true }
    world.hold = ["screen.start", "camera.start"]
    let screen = Screen(), video = session.video
    video.sink = screen
    video.open(.screen)
    equal(video.phase, .opening)
    let opened: Row = ["type": "stream.opened", "re": link.last("screen.start").int("id"), "stream": 4]
    let format: Row = ["type": "stream.format", "stream": 4, "codec": "h265", "width": 1920, "height": 1080]
    for row in [opened, format] {
      link.router?.message(row)
      link.say(row)
    }
    equal(video.phase, .waiting)
    link.router?.frame(3, flags: 2, Data([1]))
    link.router?.frame(4, flags: 2, Data([1, 2]))
    wait { video.phase == .playing }
    equal(screen.calls.filter { $0 != "clear" }, ["configure true", "feed 2 true"])
    equal(video.width, 1920)
    video.needKeyframe()
    video.needKeyframe()
    equal(link.all("stream.keyframe").count, 1)
    video.quality(720)
    equal(link.last("stream.quality").int("maxSize"), 720)
    link.say(["type": "video.paused", "reason": "slow"])
    equal(video.phase, .paused("slow"))
    // Over Bluetooth it waits for Wi-Fi.
    world.there = []
    world.lan(false, tell: false)
    link.fail()
    world.timers.pass(1)
    equal(video.phase, .paused("Waiting for Wi-Fi"))
    world.there = ["192.168.1.2"]
    world.lan(true)
    world.timers.pass(1)
    equal(video.phase, .opening)
    let next = world.live.last!
    equal(next.last("screen.start").int("maxSize"), 720)
    // Left before the car opened it: closed again.
    video.open(.camera("avm:1"))
    next.say(["type": "stream.opened", "re": next.last("screen.start").int("id"), "stream": 8])
    equal(next.last("stream.stop").int("stream"), 8)
    equal(video.source, .camera("avm:1"))
    video.close()
    equal(video.phase, .idle)
    next.say(["type": "stream.opened", "re": next.last("camera.start").int("id"), "stream": 9])
    equal(next.last("stream.stop").int("stream"), 9)
  }
  // Clipboard and files.
  do {
    let (world, session, link) = connected(.wifi), board = session.companion
    var written = [String]()
    board.writeClipboard = { written.append($0) }
    equal(link.all("clipboard.ready").count, 1)
    let id = UUID().uuidString.lowercased()
    for _ in 0..<2 { link.say(["type": "clipboard.incoming", "item": id, "text": "hello"]) }
    equal(written, ["hello"])
    equal(link.all("clipboard.ack").count, 2)
    link.say(["type": "clipboard.incoming", "item": "../x", "text": "bad"])
    equal(written.count, 1)
    board.sendClipboard("from phone", car: "car-1")
    equal(link.last("clipboard.send").str("text"), "from phone")
    equal(board.queued, ["car-1"])
    world.timers.pass(0.1)
    equal(board.queued, [])
    // What waits while there is no link goes with the next, once.
    link.fail()
    board.sendClipboard("later", car: "car-1")
    world.timers.pass(3)
    equal(world.live[0].all("clipboard.send").map { $0.str("text") }, ["later"])
    // A file up, in pieces.
    let file = URL(fileURLWithPath: "build/upload test.bin")
    try! Data(count: 300_000).write(to: file)
    board.upload(file, apk: false, downloads: true)
    let now = world.live[0]
    for _ in 0..<200 where board.progress != nil {
      wait(0.004)
      world.timers.pass(0.02)
    }
    equal(board.progress, nil)
    equal(now.all("file").map { $0.int("count") }, [131072, 131072, 37856])
    equal(now.last("files.upload.begin").int("size"), 300_000)

    // A listed file is still the same one unless something that both sides know differs.
    let listed: Row = ["item": "0f0e0d0c-0b0a-4908-8706-050403020100", "name": "clip.mp4", "size": 9, "modified": 1_700_000_000_000]
    let kept = CompanionItem(listed)!
    equal(kept.modified, 1_700_000_000_000)
    check(kept.isStill(CompanionItem(listed.merging(["modified": NSNull()]) { $1 })))
    check(!kept.isStill(CompanionItem(listed.merging(["modified": 1_700_000_000_001]) { $1 })))
    check(!kept.isStill(CompanionItem(listed.merging(["size": 10]) { $1 })) && !kept.isStill(nil))
    equal(now.all("files.upload.finish").count, 1)
    // A link lost under way ends it with words.
    board.upload(file, apk: false, downloads: true)
    wait { now.all("files.upload.begin").count == 2 }
    now.fail()
    wait { board.progress == nil }
    check(!board.message.isEmpty && now.all("files.upload.finish").count == 1)
  }
  // The parked place: asked once per connection, kept for later.
  do {
    let (world, session, link) = connected(.bluetooth) { $0.hold = ["car.place"] }
    link.say(["type": "car.place.result", "re": link.last("car.place").int("id"), "lat": 25.5, "lon": 55.25, "at": 1_700_000_000_000, "parked": true])
    equal(session.place, ParkedPlace(lat: 25.5, lon: 55.25, at: Date(timeIntervalSince1970: 1_700_000_000), parked: true))
    let again = World()
    for (name, data) in world.storage.files { again.storage.write(name, data) }
    again.session.start()
    equal(again.session.place, session.place)
  }

  // Signals: only what is on screen is watched, one message for a bunch, nothing once it is hidden.
  do {
    let (world, session, link) = connected(.wifi), signals = session.signals
    let speed = SignalInfo(["signal": 7, "name": "Speed", "type": "decimal"])!, name = SignalInfo(["signal": "app:song", "name": "Song", "type": "text"])!
    check(SignalInfo(["signal": true]) == nil && SignalInfo([:]) == nil)
    signals.follow(speed, true)
    signals.follow(name, true)
    signals.follow(speed, true)
    equal(signals.followed.map(\.name), ["Speed", "Song"])
    signals.appear(speed.id)
    signals.appear(name.id)
    signals.appear(speed.id)
    world.timers.pass(0.3)
    equal(link.all("signals.watch").count, 0)
    world.timers.pass(0.3)
    equal(link.all("signals.watch").count, 1)
    equal(link.last("signals.watch").ints("ids"), [7])
    equal(link.last("signals.watch").texts("ids"), ["app:song"])
    link.say(["type": "signals.values", "values": [["signal": 7, "value": 1.5] as Row, ["signal": "app:song", "value": "Blue"] as Row, ["signal": 9, "value": 3] as Row]])
    link.say(["type": "signals.values", "values": [["signal": 7, "value": 1.5] as Row]])
    link.say(["type": "signals.values", "values": [["signal": 7, "value": 2] as Row]])
    let live = signals.live(speed.id)
    equal(live.points.map(\.value), [1.5, 2])
    equal(signals.live(name.id).text, "Blue")
    check(!signals.live(.number(9)).known)
    link.say(["type": "signals.values", "values": [["signal": 7, "value": NSNull()] as Row]])
    check(live.known && live.value == nil && live.points.count == 2)
    signals.disappear(speed.id)
    world.timers.pass(1)
    equal(link.all("signals.watch").count, 1)
    signals.disappear(speed.id)
    signals.disappear(name.id)
    world.timers.pass(1)
    equal((link.last("signals.watch")["ids"] as? [Any])?.count, 0)
    for i in 0..<60 { signals.appear(.number(100 + i)) }
    world.timers.pass(1)
    equal(link.last("signals.watch").ints("ids").count, SignalModel.maxWatched)
    // A refusal for haste is asked once more; the list is there again after a restart of the app.
    world.hold = ["signals.watch"]
    for i in 0..<59 { signals.disappear(.number(100 + i)) }
    world.timers.pass(1)
    let asked = link.all("signals.watch").count
    link.say(["type": "error", "re": link.last("signals.watch").int("id"), "code": "rate_limited", "message": "Slowly"])
    world.timers.pass(2)
    equal(link.all("signals.watch").count, asked + 1)
    let again = World()
    for (name, data) in world.storage.files { again.storage.write(name, data) }
    again.session.start()
    equal(again.session.signals.followed, signals.followed)
    let point = SignalLive()
    for i in 0..<1000 { point.read(i, at: Date()) }
    check(point.points.count <= SignalLive.maxPoints && point.points.last?.value == 999)
  }
  // Car health: progress while it runs, the report afterwards, and leaving ends one's own check only.
  do {
    let (world, session, link) = connected(.wifi) { $0.hold = ["health.get", "health.scan"] }
    let health = session.health
    health.load()
    health.load()
    equal(link.all("health.get").count, 1)
    link.say(["type": "health.get.result", "re": link.last("health.get").int("id"), "running": false, "asleep": false])
    health.leave()
    equal(link.all("health.cancel").count, 0)
    health.scan("modules")
    health.scan("tyres")
    equal(link.all("health.scan").map { $0.str("what") }, ["modules"])
    link.say(["type": "health.progress", "job": "modules", "done": 3, "total": 40, "what": "720"])
    equal(health.progress, HealthModel.Progress(job: "modules", done: 3, total: 40, what: "720"))
    health.leave()
    world.timers.pass(0.1)
    equal(link.all("health.cancel").count, 1)
    link.say(["type": "health.done", "ok": true, "message": "Read"])
    check(health.progress == nil && health.ended?.ok == true)
    equal(link.all("health.get").count, 2)
    link.say(["type": "health.get.result", "re": link.last("health.get").int("id"), "running": false, "service": ["days": 40] as Row])
    equal(health.report.obj("service").int("days"), 40)
    health.scan("all")
    link.say(["type": "error", "re": link.last("health.scan").int("id"), "code": "failed", "message": "The car sleeps"])
    check(health.progress == nil && health.ended?.message == "The car sleeps")
  }
  // The demo's answers for the pages are messages the real wire takes.
  do {
    for type in ["weather.get", "health.get", "signals.search", "signals.info", "signals.watch", "backup.export"] {
      let answer = DemoData.answer(type, ["signal": 5, "ids": [1, 2], "part": "all"])
      check(answer.flatMap { try? Pack.encode($0) } != nil, type)
    }
    check(CompanionItem(DemoData.answer("backup.export", [:])!) != nil)
    equal(DemoData.answer("signals.search", [:])!.rows("rows").compactMap(SignalInfo.init).count, 12)
    equal(DemoData.signalValues([1, 10, 99], step: 3).rows("values").count, 2)
    equal(DemoData.healthEvent("all", step: 24).str("type"), "health.done")
  }
}
