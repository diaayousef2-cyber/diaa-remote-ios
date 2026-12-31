import Foundation

/// A step of the car's own vectors: what it said, and what this app must then know.
private struct Step {
  let name: String
  let messages: [Row]
  let has: Row
}

private func file() -> [String: Any] {
  try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "Tests/Vectors/health.json"))) as! [String: Any]
}

/// The packed form as the car sends it, checked against the JSON beside it.
private func unpack(_ one: [String: Any]) -> Row {
  let row = try! Pack.decode(Data(base64Encoded: one["packed"] as! String)!)
  check(alike(row, one["json"]!), "packed and JSON differ")
  return row
}

/// JSONSerialization has its own numbers and truth values.
private func alike(_ a: Any, _ b: Any) -> Bool {
  if let a = a as? Row {
    guard let b = b as? [String: Any], a.count == b.count else { return false }
    return a.allSatisfy { key, value in b[key].map { alike(value, $0) } ?? false }
  }
  if let a = a as? [Any] {
    guard let b = b as? [Any], a.count == b.count else { return false }
    return zip(a, b).allSatisfy { alike($0, $1) }
  }
  if a is NSNull { return b is NSNull }
  if type(of: a) == Bool.self { return (b as? NSNumber)?.boolValue == a as? Bool }
  if let a = a as? String { return a == b as? String }
  let x = (a as? Int).map(Double.init) ?? a as? Double
  return x != nil && x == (b as? NSNumber)?.doubleValue
}

private func parts(_ health: HealthModel) -> [String: HealthPart] {
  [
    "overview": health.overview, "faults": health.faults, "units": health.units, "battery": health.battery, "tyres": health.tyres,
    "engine": health.engine, "service": health.service, "consumption": health.consumption, "headUnit": health.headUnit,
  ]
}

func healthTests() {
  let all = file()
  let steps = (all["steps"] as! [[String: Any]]).map { step in
    Step(name: step["name"] as! String, messages: (step["messages"] as! [[String: Any]]).map(unpack), has: step["has"] as? Row ?? [:])
  }
  vectors(steps)
  moments((all["moments"] as! [[String: Any]]).map(unpack))
  radio((all["radio"] as! [[String: Any]]).map(unpack))
  watching()
  reading()
  broken(steps.flatMap(\.messages) + (all["radio"] as! [[String: Any]]).map(unpack))
  demo()
}

private func vectors(_ steps: [Step]) {
  let (world, session, link) = connected(.wifi), health = session.health, page = UUID()
  health.show(HealthSection.allCases, for: page)
  world.timers.pass(0.1)
  equal(link.last("health.watch").texts("sections"), HealthSection.allCases.map(\.rawValue))
  for (i, step) in steps.enumerated() {
    for message in step.messages { link.say(message) }
    for (name, part) in parts(health) {
      if let known = step.has[name] { check(alike(part.row, known), "\(step.name): \(name)") }
    }
    let data = step.has["state"] as? Row
    if let data { equal(health.job.running, (data["running"] as? NSNumber)?.boolValue ?? false) }
    switch i {
    case 0:
      equal(health.overview.answer?.level, .unknown)
      equal(health.faults.report.state, .unread)
      equal(health.battery.stream.state, .off)
      check(health.battery.cells == nil && health.battery.pack.soc == nil && health.units.readAt == nil && health.battery.strength == nil)
      equal(health.units.units.count, 34)
      equal(health.engine.gauges.count, 6)
      check(health.engine.values.isEmpty && health.engine.motor == HealthEngine.Motor() && health.engine.motorHeard == nil)
      equal(health.consumption.curves.map(\.state), [.unread, .unread, .unread])
    case 1:
      equal(health.battery.stream.have, 7)
      equal(health.battery.stream.need, 36)
    case 2:
      check(health.job.running && health.job.yours && health.telling && !health.ready)
      equal(health.job.total, 34)
    case 3:
      check(!health.job.running && !health.telling && health.finished == 1)
      equal(health.overview.answer?.level, .fault)
      equal(health.overview.issues.first?.fault, health.faults.report.codes.first?.id)
      equal(health.overview.issues.count, 6)
      equal(health.faults.report.counts, .init(active: 1, pending: 1, stored: 5, history: 13))
      told(health.faults.report)
      equal(health.faults.reads.count, 3)
      equal(health.battery.cells?.mv.count, 106)
      check(health.battery.cells?.mv.contains(nil) == true)
      equal(health.battery.controller.modules.count, 8)
      equal(health.tyres.tyres.wheel("rear_right")?.level, .bad)
      equal(health.tyres.sensors.rows.map(\.heard), [true, true, true, false])
      let motor = health.engine.motor
      equal([motor.motor, motor.inverter, motor.bus], [15, 13, 612])
      equal(motor.insulation?.level, .good)
      check(motor.note != nil && motor.insulation?.note.isEmpty == false && motor.raw.count == 3 && motor.raw.allSatisfy { $0.value != "—" && !$0.warn })
      check(health.engine.motorHeard != nil)
      equal(health.battery.controller.lines.count, 6)
      equal(health.battery.strength?.drives.count, 11)
      equal([health.battery.strength?.milliohms, health.battery.strength?.usual], [90.9, 92.3])
      equal(health.units.units.first { $0.id == "783" }?.name, "Power steering (EPS)")
      check(health.units.units.allSatisfy { $0.named && $0.note != nil })
      let flow = health.engine.flow
      equal(flow.mode, .generating)
      equal(flow.engine, .init(rpm: 1650, litres: 5.2))
      equal(HealthEngine.Flow.Path.allCases.map(flow.way), [1, 1, 0, 1, 1])
      check(motor.boost && motor.pack == 352 && health.engine.raw.count == 7)
      equal(health.engine.results?.tests.last?.state, .notRun)
      equal(health.engine.results?.tests.last?.mark, nil)
      equal(health.service.service.warnings, 1)
      equal(health.consumption.curves.map(\.state), [.ok, .zero, HealthState.none])
      equal(health.consumption.curves[0].points.count, 6)
      check(health.consumption.curves[0].points[3] == nil)
      equal(health.headUnit.checks.groups.flatMap(\.checks).filter(\.failing).count, health.headUnit.checks.failing)
    case 4: equal(health.battery.cells?.odd, [90])
    case 5: check(health.job.following && health.following && health.mayFollow && health.engine.values["rpm"] == 1250)
    default:
      check(health.job.asleep && !health.ready && !health.mayFollow)
      equal(health.notice?.level, .info)
      check(health.battery.cells == nil && health.battery.pack.soc == 70)
    }
  }
  equal(steps.count, 7)
  // A change redraws only what it is about: what did not change keeps its very value.
  let codes = health.faults.report
  link.say(["type": "health.data", "section": "faults", "whole": false, "data": ["fresh": false]])
  equal(health.faults.report, codes)
  link.say(["type": "health.data", "section": "tyres", "whole": false, "data": ["tyresAt": NSNull()]])
  check(health.tyres.tyresAt == nil && health.tyres.tyres.wheels.count == 4)
}

/// New, still there, back, gone, and what a story tells once.
private func told(_ report: FaultReport) {
  let every = FaultState.allCases.flatMap { report.alone($0) } + report.stories.flatMap { report.codes(of: $0) }
  equal(Set(every.map(\.id)), Set(report.codes.map(\.id)))
  equal(every.count, 20)
  equal(report.stories.map(\.id), ["restart", "contact", "mobile"])
  equal(report.stories.map(\.codes), [4, 11, 2])
  equal(report.codes.filter(\.early).map(\.state), [.pending])
  for story in report.stories {
    let codes = report.codes(of: story)
    equal(codes.count, story.codes)
    equal(codes.map(\.state).max(), story.state)
    check(!story.cause.isEmpty && !story.advice.isEmpty && codes.allSatisfy { !$0.lamp && [.stored, .history].contains($0.state) })
  }
  equal(report.alone(.active).count + report.alone(.pending).count + report.alone(.stored).count, 3)
  for code in report.codes {
    check(code.since != nil && code.cause != nil && !code.advice.isEmpty)
    equal(code.before != nil, code.trend == .back)
    if let before = code.before, let since = code.since { check(before < since) }
  }
  equal(Set(report.codes.map(\.trend)), [.new, .still, .back])
  equal(report.gone.count, 1)
  check(report.gone[0].lastAt != nil && !report.gone[0].erased && !report.codes.contains { $0.id == report.gone[0].id })
}

private func moments(_ rows: [Row]) {
  let made = rows.map(FaultMoment.init)
  equal(made.map(\.kind), [.moment, .raw, .refused])
  equal(made[0].values.count, 8)
  check(made[0].raw == nil && made[1].raw?.isEmpty == false && made.allSatisfy { !$0.text.isEmpty })
}

/// Bluetooth: two sections and no other request.
private func radio(_ rows: [Row]) {
  let (world, session, link) = connected(.bluetooth), health = session.health, page = UUID()
  check(!health.whole)
  health.show([.overview, .units], for: page)
  world.timers.pass(0.1)
  equal(link.last("health.watch").texts("sections"), ["overview"])
  health.show([.faults], for: page)
  world.timers.pass(0.1)
  equal(link.last("health.watch").texts("sections"), ["faults"])
  rows.forEach { link.say($0) }
  equal(health.overview.issues.count, 6)
  equal(health.faults.report.left, 13)
  check(health.faults.reads.isEmpty && health.faults.report.silent.isEmpty && health.faults.report.codes.allSatisfy { $0.failure == nil && $0.moment == "unread" })
  // Of what stands beside the earlier reads only how it stands: nothing half known.
  let report = health.faults.report
  check(report.stories.isEmpty && report.gone.isEmpty && report.codes.allSatisfy { $0.since == nil && $0.before == nil && $0.cause == nil && $0.story == nil })
  equal(report.codes.map(\.trend), [.back, .back, .still, .still, .new, .back, .back])
  equal(FaultState.allCases.reduce(0) { $0 + report.alone($1).count }, report.codes.count)
  check(!health.ready && !health.mayFollow)
  health.read(.all)
  health.follow(true)
  health.cancel()
  health.readMoment(health.faults.report.codes[0])
  health.show([.battery], for: page)
  world.timers.pass(1)
  equal(link.all("health.read").count + link.all("health.follow").count + link.all("health.moment").count + link.all("health.cancel").count, 0)
  equal((link.last("health.watch")["sections"] as? [Any])?.count, 0)
}

private func answer(_ link: FakeLink, _ type: String, _ row: Row) {
  link.say(row.merging(["type": row["code"] == nil ? type + ".result" : "error", "re": link.last(type).int("id")]) { a, _ in a })
}

private func watching() {
  let (world, session, link) = connected(.wifi) { $0.hold = ["health.watch"] }, health = session.health
  let first = UUID(), second = UUID()
  check(health.whole)
  equal(link.all("health.watch").count, 0)
  health.show([.overview, .units], for: first)
  health.show([.units, .overview], for: first)
  world.timers.pass(0.1)
  equal(link.all("health.watch").count, 1)
  answer(link, "health.watch", ["watching": ["overview", "units"]])
  // The next page comes before this one goes: one message, and never an empty one between.
  health.show([.battery], for: second)
  world.timers.pass(0.5)
  health.hide(first)
  world.timers.pass(0.5)
  equal(link.all("health.watch").map { $0.texts("sections") }, [["overview", "units"], ["battery"]])
  answer(link, "health.watch", ["watching": ["battery"]])
  // A change before the whole says nothing; the whole does.
  link.say(["type": "health.data", "section": "battery", "whole": false, "data": ["packAt": 1_797_926_340_000]])
  check(health.battery.packAt == nil && !health.current.contains(.battery))
  link.say(["type": "health.data", "section": "battery", "whole": true, "data": ["packAt": 1_797_926_340_000]])
  check(health.battery.packAt != nil && health.current == [.battery] && health.known == [.battery])
  // Back, then away for good.
  health.show([.overview, .units], for: first)
  health.hide(second)
  world.timers.pass(0.1)
  equal(link.last("health.watch").texts("sections"), ["overview", "units"])
  health.hide(first)
  world.timers.pass(0.2)
  equal(link.all("health.watch").count, 3)
  world.timers.pass(0.2)
  equal(link.all("health.watch").count, 4)
  equal((link.last("health.watch")["sections"] as? [Any])?.count, 0)
  health.hide(first)
  world.timers.pass(1)
  equal(link.all("health.watch").count, 4)
  // Also leaving is said again when the car had no time for it.
  answer(link, "health.watch", ["code": "rate_limited", "message": "Slowly"])
  world.timers.pass(2)
  equal(link.all("health.watch").count, 5)
  equal((link.last("health.watch")["sections"] as? [Any])?.count, 0)
  answer(link, "health.watch", ["watching": [String]()])
  // Refused for haste: again by itself, and with words when it does not help.
  health.show([.tyres], for: first)
  for _ in 0..<4 {
    check(health.problem == nil)
    world.timers.pass(5)
    answer(link, "health.watch", ["code": "rate_limited", "message": "Slowly"])
  }
  equal(health.problem, "Slowly")
  let asked = link.all("health.watch").count
  world.timers.pass(20)
  equal(link.all("health.watch").count, asked)
  health.again()
  equal(link.all("health.watch").count, asked + 1)
  answer(link, "health.watch", ["watching": ["tyres"]])
  equal(health.problem, nil)
  // The owner's switch.
  link.say(["type": "allows.changed", "allows": ["controls", "health"]])
  world.timers.pass(0.1)
  check(!health.whole)
  equal((link.last("health.watch")["sections"] as? [Any])?.count, 0)
  link.say(["type": "allows.changed", "allows": ["controls", "health", "diagnostics"]])
  world.timers.pass(0.1)
  equal(link.last("health.watch").texts("sections"), ["tyres"])
  // In the background nothing; back in front, by itself.
  world.hold = []
  session.foreground(false)
  check(health.current.isEmpty && health.battery.packAt != nil && health.known == [.battery])
  session.foreground(true)
  world.timers.pass(3)
  let next = world.live.last!
  check(next !== link)
  equal(next.all("health.watch").map { $0.texts("sections") }, [["tyres"]])
  // Wi-Fi goes, Bluetooth takes over, and back.
  health.show([.faults, .units], for: first)
  world.timers.pass(0.1)
  world.near = true
  world.there = []
  world.lan(false)
  next.fail()
  world.timers.pass(5)
  equal(session.kind, .bluetooth)
  equal(world.live.last!.all("health.watch").map { $0.texts("sections") }, [["faults"]])
  check(!health.whole)
  world.there = ["192.168.1.2"]
  world.lan(true)
  world.timers.pass(5)
  equal(session.kind, .wifi)
  equal(world.live.last!.all("health.watch").map { $0.texts("sections") }, [["faults", "units"]])
  check(health.whole)
}

private func reading() {
  let (world, session, link) = connected(.wifi) { $0.hold = ["health.read", "health.follow", "health.moment", "health.cancel"] }, health = session.health, page = UUID()
  func state(_ data: Row, whole: Bool = false) { link.say(["type": "health.data", "section": "state", "whole": whole, "data": data]) }
  health.read(.all)
  equal(link.all("health.read").count, 0)
  health.show([.engine], for: page)
  world.timers.pass(0.1)
  link.say(["type": "health.data", "section": "engine", "whole": true, "data": [:] as Row])
  state(["asleep": false, "running": false, "message": NSNull()], whole: true)
  check(health.ready)
  health.read(.engine)
  health.read(.engine)
  equal(link.all("health.read").map { $0.str("what") }, ["engine"])
  check(!health.ready && health.asking == .engine)
  answer(link, "health.read", ["code": "failed", "message": "The car is asleep."])
  check(health.ready)
  equal(health.notice, HealthNotice("The car is asleep.", .warn))
  equal(health.finished, 1)
  health.read(.engine)
  check(health.notice == nil)
  answer(link, "health.read", ["started": true])
  state(["running": true, "yours": true, "job": "Reading", "done": 9, "total": 4])
  check(health.telling && health.asking == nil && health.job.done == 4 && health.job.part == 1)
  health.cancel()
  equal(link.all("health.cancel").count, 1)
  state(["running": false, "yours": false, "message": ["text": "Shift to P", "level": "warn"] as Row])
  equal(health.notice?.text, "Shift to P")
  equal(health.finished, 2)
  state(["done": 0])
  equal(health.notice?.text, "Shift to P")
  health.dismiss()
  check(health.notice == nil && health.ready)
  // Another's job: said only when it lasts, and nothing for this finger at its end.
  state(["running": true, "job": "Reading"])
  world.timers.pass(2)
  check(!health.telling && !health.ready)
  world.timers.pass(2)
  check(health.telling)
  state(["running": false])
  check(!health.telling && health.finished == 2)
  state(["running": true])
  world.timers.pass(1)
  state(["running": false])
  world.timers.pass(5)
  check(!health.telling)
  // Following beside somebody else.
  state(["running": true, "following": true, "yours": false])
  check(health.mayFollow && !health.following && !health.ready)
  health.follow(true)
  equal(link.last("health.follow").flag("on"), true)
  answer(link, "health.follow", ["following": true])
  state(["yours": true])
  check(health.following)
  health.follow(false)
  equal(link.last("health.follow").flag("on"), false)
  state(["running": false, "following": false, "yours": false])
  // What a unit kept: asked once, kept until the units are read again.
  let code = FaultCode(["module": "7E0", "code": "P0460-00", "state": "new state"])!
  equal(code.state, .stored)
  equal(code.unit, "Unit 0x7E0")
  equal(code.trend, .first)
  // A state no code can have hides nothing, nor does a story that is not told.
  let odd = FaultReport(["codes": [["module": "7E0", "code": "A", "state": "fine", "story": "none"] as Row, ["module": "7E0", "code": "B", "state": "history", "story": "x"] as Row], "stories": [["story": "x"] as Row]])
  equal(odd.alone(.stored).map(\.code), ["A"])
  equal(odd.alone(.history).map(\.code), ["B"])
  equal(HealthEngine.Motor(["state": "ok", "insulation": ["title": "x", "level": "very_low"] as Row]).insulation?.level, .veryLow)
  equal(HealthEngine.Motor(["insulation": ["title": "x", "level": "else"] as Row]).insulation?.level, .unknown)
  health.readMoment(code)
  health.readMoment(code)
  equal(link.all("health.moment").count, 1)
  equal(health.moment(code), .reading)
  answer(link, "health.moment", ["code": "failed", "message": "Shift to P"])
  equal(health.moment(code), .failed("Shift to P"))
  health.readMoment(code)
  link.say(["type": "health.moment.result", "re": link.last("health.moment").int("id"), "module": "7E0", "code": "P0460-00", "moment": "nothing", "text": "None"])
  health.readMoment(code)
  equal(link.all("health.moment").count, 2)
  if case .known(let kept) = health.moment(code) { equal(kept.kind, .nothing) } else { check(false) }
  link.say(["type": "health.data", "section": "faults", "whole": true, "data": ["readAt": 1_797_926_340_000] as Row])
  check(health.moment(code) == nil)
  // Another car knows nothing of this one.
  health.open(car: "other")
  check(health.known.isEmpty && health.faults.report == FaultReport() && health.current.isEmpty)
}

/// Whatever comes, it ends in something that can be shown, and within bounds.
private func broken(_ rows: [Row]) {
  var dice = Dice(state: 9)
  let (world, session, link) = connected(.wifi), health = session.health
  health.show(HealthSection.allCases, for: UUID())
  world.timers.pass(0.1)
  let junk: [Any] = [NSNull(), -1, 0, 1e300, -5.5, true, "", "x", Int.max, Int.min, [Any](), [1, "a", NSNull(), Row()] as [Any], Row(), ["state": 7] as Row, String(repeating: "é", count: 9000)]
  func spoil(_ value: Any, _ depth: Int) -> Any {
    if Int.random(in: 0..<12, using: &dice) == 0 { return junk.randomElement(using: &dice)! }
    if depth > 0, let row = value as? Row {
      var out = row.mapValues { spoil($0, depth - 1) }
      if Int.random(in: 0..<6, using: &dice) == 0, let key = out.keys.sorted().randomElement(using: &dice) { out[key] = nil }
      return out
    }
    if depth > 0, let list = value as? [Any] { return list.prefix(12).map { spoil($0, depth - 1) } }
    return value
  }
  for i in 0..<3000 {
    let row = rows[i % rows.count]
    link.say(row.merging(["whole": Bool.random(using: &dice), "data": spoil(row.obj("data"), 6)]) { $1 })
    _ = FaultMoment(spoil(row.obj("data"), 3) as? Row ?? [:])
    if let cells = health.battery.cells {
      check((cells.lowest + cells.highest + cells.odd).allSatisfy { cells.mv.indices.contains($0 - 1) } && cells.min <= cells.max)
    }
    for gauge in health.engine.gauges { check((0...1).contains(gauge.part(health.engine.values[gauge.id])) && gauge.max > gauge.min) }
    for test in health.engine.results?.tests ?? [] { check([test.low, test.high, test.mark].allSatisfy { $0.map { (0...1).contains($0) } ?? true }) }
    let codes = health.faults.report.codes.map(\.id), units = health.units.units.map(\.id)
    check(Set(codes).count == codes.count && Set(units).count == units.count)
    // Every code is shown in exactly one place.
    let report = health.faults.report
    let every = [FaultState.active, .pending, .stored, .history].flatMap { report.alone($0) } + report.stories.flatMap { report.codes(of: $0) }
    check(every.count == codes.count && Set(every.map(\.id)).count == codes.count)
    check(Set(report.stories.map(\.id)).count == report.stories.count && Set(report.gone.map(\.id)).count == report.gone.count)
    check((0...1).contains(health.job.part))
  }
  // Too much of everything.
  let many = 5000
  link.say(["type": "health.data", "section": "faults", "whole": true, "data": ["codes": (0..<many).map { ["module": "7E0", "code": "P\($0)"] as Row }] as Row])
  equal(health.faults.report.codes.count, HealthLimit.codes)
  equal(health.faults.report.left, many - HealthLimit.codes)
  let flood: Row = [
    "stories": (0..<many).map { ["story": "s\($0)", "title": "x"] as Row }, "gone": (0..<many).map { ["module": "7E0", "code": "P\($0)"] as Row },
  ]
  link.say(["type": "health.data", "section": "faults", "whole": true, "data": flood])
  equal(health.faults.report.stories.count, HealthLimit.stories)
  equal(health.faults.report.gone.count, HealthLimit.gone)
  link.say(["type": "health.data", "section": "engine", "whole": true, "data": ["motor": ["raw": (0..<many).map { ["label": "\($0)", "value": "1"] as Row }] as Row] as Row])
  equal(health.engine.motor.raw.count, 40)
  link.say(["type": "health.data", "section": "units", "whole": true, "data": ["units": (0..<many).map { ["module": "\($0 % 900)"] as Row }] as Row])
  equal(health.units.units.count, HealthLimit.units)
  link.say(["type": "health.data", "section": "consumption", "whole": true, "data": ["curves": [["curve": "e", "points": [Int](repeating: 1, count: 9000)] as Row]] as Row])
  equal(health.consumption.curves[0].points.count, HealthLimit.points)
  link.say(["type": "health.data", "section": "battery", "whole": true, "data": ["cells": ["mv": [Int](repeating: 3300, count: many), "min": 3300, "max": 3300, "odd": [0, 1, many]] as Row] as Row])
  equal(health.battery.cells?.mv.count, HealthLimit.cells)
  equal(health.battery.cells?.odd, [1])
  let ohms: Row = ["at": 1, "milliohms": 91, "celsius": 15, "words": "x", "usual": NSNull(), "drives": (0..<many).map { ["at": $0 + 1, "milliohms": 90, "celsius": 12.5] as Row }]
  link.say(["type": "health.data", "section": "battery", "whole": false, "data": ["strength": ohms] as Row])
  check(health.battery.strength?.drives.count == HealthLimit.days && health.battery.strength?.usual == nil && health.battery.strength?.drives.last?.at.timeIntervalSince1970 == 5)
  link.say(["type": "health.data", "section": "battery", "whole": false, "data": ["strength": NSNull()] as Row])
  check(health.battery.strength == nil && health.battery.cells != nil)
  link.say(["type": "health.data", "section": "no such", "whole": true, "data": [:] as Row])
  link.say(["type": "health.data"])
  check(session.online)
}

/// The demo car speaks it over real bytes, over both links.
private func demo() {
  for wifi in [true, false] {
    let car = DemoCar(folder: "Tests/Vectors")
    car.pace = 0.01
    let session = Session(car.services(timers: LiveTimers(), wifi: wifi)), health = session.health, page = UUID()
    session.start()
    health.show(HealthSection.allCases, for: page)
    check(wait { health.current.count == (wifi ? 9 : 2) }, "\(health.current)")
    equal(health.overview.answer?.level, .fault)
    if wifi {
      check(wait { health.ready })
      check(abs((health.faults.report.readAt ?? .distantPast).timeIntervalSinceNow) < 600)
      health.follow(true)
      check(wait { health.following && (health.engine.values["rpm"] ?? 0) > 0 && health.engine.values["coolant"] == 84 })
      health.follow(false)
      check(wait { health.ready })
      let code = health.faults.report.codes[0]
      health.readMoment(code)
      check(wait { health.moment(code) != .reading })
      health.read(.all)
      check(wait { health.job.running && health.job.yours })
      health.cancel()
      check(wait { !health.job.running && health.notice != nil })
      var past: Row?
      session.ask("health.past", ["at": health.faults.reads[0].id]) { past = try? $0.get() }
      check(wait { past != nil } && FaultReport(past ?? [:]).codes.count == 20 && FaultReport(past ?? [:]).stories.count == 3)
      // The motor comes by itself, without a read.
      check(wait { (health.engine.motor.motor ?? 0) > 40 })
      equal(health.faults.report.gone.map(\.erased), [false, true])
    }
    health.hide(page)
    session.disconnect()
  }
}
