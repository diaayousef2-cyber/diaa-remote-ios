#if DEBUG
  import Foundation

  /// The diagnostics of the demo car, one per phone: the messages in Tests/Vectors/health.json, made longer
  /// where a picture needs it, their times moved to now, and moving while they are looked at.
  ///
  /// Demo arguments: "-unread" (nothing was ever read), "-asleep", "-fine" (no fault), "-reading" (a read is
  /// under way), "-quiet" (a car that gives little), "-leak" (a very low insulation value).
  final class DemoHealth {
    private let write: (Row) -> Void
    private let later: (Double, @escaping @Sendable () -> Void) -> Void
    private let radio: Bool
    private var sections = [String: Row](), moments = [Row]()
    private var state: Row = [
      "asleep": false, "running": false, "job": NSNull(), "yours": false, "done": 0, "total": 0, "what": "", "following": false, "message": NSNull(),
    ]
    private var shown = [String]()
    private var beating = false, step = 0
    private var left = 0, ending: Row?

    init?(folder: String?, radio: Bool, write: @escaping (Row) -> Void, later: @escaping (Double, @escaping @Sendable () -> Void) -> Void) {
      guard let folder, let file = FileManager.default.contents(atPath: folder + "/health.json"),
        let all = try? JSONSerialization.jsonObject(with: file) as? [String: Any]
      else { return nil }
      self.write = write
      self.later = later
      self.radio = radio
      func rows(_ value: Any?) -> [Row] {
        ((value as? [[String: Any]]) ?? []).compactMap { ($0["packed"] as? String).flatMap { Data(base64Encoded: $0) }.flatMap { try? Pack.decode($0) } }
      }
      let steps = ((all["steps"] as? [[String: Any]]) ?? []).map { rows($0["messages"]) }
      let arguments = DemoCar.arguments
      let scene = arguments.contains("-unread") ? 2 : arguments.contains("-asleep") ? steps.count : steps.count - 2
      for row in steps.prefix(scene).joined() where row.str("section") != "state" {
        sections[row.str("section"), default: [:]].merge(row.obj("data")) { $1 }
      }
      moments = rows(all["moments"])
      let newest = sections.values.flatMap(\.values).compactMap { ["v": $0].whole("v") }.filter { $0 > 1_000_000_000_000 }.max() ?? 0
      let now = Int(Date().timeIntervalSince1970 * 1000)
      let shift = newest > 0 ? now - 4000 - newest : 0
      sections = sections.mapValues { Self.moved($0, shift) as? Row ?? $0 }
      moments = moments.map { Self.moved($0, shift) as? Row ?? $0 }
      if scene > 2 { enrich() }
      if arguments.contains("-fine") { heal() }
      if arguments.contains("-quiet") { quieten() }
      if arguments.contains("-leak"), var motor = sections["engine"]?.obj("motor") {
        motor["insulation"] = [
          "level": "very_low", "title": "High-voltage insulation: very low",
          "detail": "About 28 kΩ at 352 V, 80 Ω for each volt. Under 100 would be a serious leakage, if the unit is right. The car warns by itself when there is one: then stop, call a service and touch no orange cable.",
          "note": "The unit (kΩ) is inferred, so DiaaTool raises no alarm on it.", "ohmsPerVolt": 80,
        ] as Row
        sections["engine"]?["motor"] = motor
      }
      if let mode = arguments.first(where: { Self.flows[$0] != nil }) { sections["engine"]?["flow"] = Self.flows[mode] }
      if arguments.contains("-asleep") {
        state["asleep"] = true
        state["message"] = NSNull()
      }
      if radio {
        for row in rows(all["radio"]) {
          let data = Self.moved(row.obj("data"), shift) as? Row ?? [:]
          if scene > 2 { sections[row.str("section")] = data }
        }
        if scene == 2, var answer = sections["overview"]?.obj("verdict") {
          answer["detail"] = "Its control units are read on the car's own screen or over Wi-Fi."
          sections["overview"]?["verdict"] = answer
        }
        for key in ["silent", "reads", "stories", "gone"] { sections["faults"]?[key] = nil }
      }
      if arguments.contains("-reading") {
        state = state.merging(["running": true, "job": "Checking the whole car", "yours": true, "done": 9, "total": 34, "what": "Brakes (IPB)"]) { $1 }
        left = 25
      }
    }

    /// "-electric", "-braking", "-direct", "-standing" and "-plugged" show the energy going other ways.
    private static let flows: [String: Row] = [
      "-electric": flow("electric", "Driving on the battery", "The engine is off.", 24.6, 22.4, 1.4, 0.5, slope: 2),
      "-braking": flow("braking", "Slowing down charges the battery", "The motor works as a generator; the engine is off.", -13.8, -16, 1.3, 0.4, slope: -4),
      "-direct": flow("direct", "The engine drives the wheels", "It is locked to them, and the motor helps from the battery.", 6.1, 4.2, 1.2, 0.4, engine: ["rpm": 2240, "litres": 7.1]),
      "-standing": flow("standing", "Standing", "Most of the energy goes into heating or cooling.", 2.6, 0, 2.1, 0.4),
      "-plugged": flow("charging", "The battery is charging", "More goes in than the car uses.", -6.6, 0, 0, 0.3),
    ]
    private static func flow(
      _ mode: String, _ title: String, _ detail: String, _ battery: Double, _ motor: Double, _ climate: Double, _ aux: Double, engine: Row? = nil, slope: Double? = nil
    ) -> Row {
      [
        "state": "ok", "mode": mode, "title": title, "detail": detail, "battery": battery, "motor": motor, "climate": climate, "aux": aux, "made": NSNull(),
        "engine": engine ?? NSNull() as Any, "slope": slope ?? NSNull() as Any,
      ]
    }

    /// Every time in it, so that ages read as they would.
    private static func moved(_ value: Any, _ by: Int) -> Any {
      if let row = value as? Row { return row.mapValues { moved($0, by) } }
      if let list = value as? [Any] { return list.map { moved($0, by) } }
      if type(of: value) != Bool.self, let time = value as? Int, time > 1_000_000_000_000 { return time + by }
      return value
    }

    // MARK: asked

    /// The answer's fields, or why not.
    func answer(_ type: String, _ row: Row) -> Result<Row, RemoteError> {
      func no(_ why: String, _ code: String = "failed") -> Result<Row, RemoteError> { .failure(RemoteError(code: code, message: why)) }
      if radio && type != "health.watch" { return no("Not on this link", "unavailable") }
      let busy = state.flag("running"), asleep = state.flag("asleep")
      switch type {
      case "health.watch":
        let wanted = row.texts("sections")
        guard wanted.allSatisfy({ HealthSection(rawValue: $0) != nil }) else { return no("Unknown section", "invalid_request") }
        if radio, wanted.contains(where: { !["overview", "faults"].contains($0) }) { return no("Not on this link", "unavailable") }
        shown = wanted
        guard !shown.isEmpty else { return .success(["watching": [String]()]) }
        state["message"] = NSNull()
        tell("state", state, whole: true)
        for section in shown { tell(section, sections[section] ?? [:], whole: true) }
        beat()
        return .success(["watching": wanted])
      case "health.read":
        if asleep { return no("The car is asleep. Switch it on first.") }
        if busy { return no("Another read is running. Try again when it ends.") }
        left = 12
        change("state", ["running": true, "job": "Reading", "yours": true, "done": 0, "total": 12, "what": "", "message": NSNull()])
        beat()
        return .success(["started": true])
      case "health.follow":
        let on = row.flag("on")
        if on && asleep { return no("The car is asleep. Switch it on first.") }
        change("state", ["running": on, "job": on ? "Following" as Any : NSNull(), "yours": on, "following": on, "done": 0, "total": 0, "what": "", "message": NSNull()])
        return .success(["following": on])
      case "health.moment":
        if asleep { return no("The car is asleep. Switch it on first.") }
        return .success(moments.first { $0.str("code") == row.str("code") } ?? [
          "module": row.str("module"), "code": row.str("code"), "at": Int(Date().timeIntervalSince1970 * 1000), "moment": "nothing",
          "text": "The unit keeps no details with this code.", "values": [Row](), "raw": NSNull(), "counters": "none",
        ])
      case "health.past":
        guard var past = sections["faults"], let read = past.rows("reads").first(where: { $0.int("at") == row.int("at") }) else { return no("That read is no longer kept") }
        past["reads"] = nil
        past["readAt"] = read["at"]
        past["fresh"] = false
        return .success(past)
      case "health.cancel":
        let own = state.flag("yours")
        if own { stop(["text": "Stopped. What was read is kept.", "level": "info"]) }
        return .success(["ok": own])
      default: return no("Unknown", "unknown_type")
      }
    }

    func leave() { shown = [] }

    private func tell(_ section: String, _ data: Row, whole: Bool) {
      write(["type": "health.data", "section": section, "whole": whole, "data": data])
    }

    private func change(_ section: String, _ fields: Row) {
      if section == "state" { state.merge(fields) { $1 } } else { sections[section, default: [:]].merge(fields) { $1 } }
      if section == "state" ? !shown.isEmpty : shown.contains(section) { tell(section, fields, whole: false) }
    }

    private func stop(_ message: Row?) {
      left = 0
      change("state", ["running": false, "job": NSNull(), "yours": false, "following": false, "done": 0, "total": 0, "what": "", "message": message ?? NSNull()])
    }

    // MARK: living

    private func beat() {
      guard !beating else { return }
      beating = true
      later(0.7) { [weak self] in self?.move() }
    }

    private func move() {
      beating = false
      guard !shown.isEmpty else { return }
      step += 1
      let names = ["Engine computer", "Brakes (IPB)", "Body control, left", "Instrument cluster", "Airbags (SRS)"]
      if left > 0 {
        left -= 1
        if left == 0 { stop(nil) } else {
          change("state", ["done": state.int("total") - left, "what": names[left % names.count]])
        }
      }
      let now = Int(Date().timeIntervalSince1970 * 1000), wave = Double(step)
      if state.flag("following") {
        change("engine", ["engineAt": now, "values": [
          "rpm": Int(1450 + 420 * sin(wave / 3)), "load": Int(38 + 14 * sin(wave / 2)), "coolant": 84, "catalyst": Int(412 + 9 * sin(wave / 5)), "intake": 31, "supply": 14.1,
        ] as Row])
      }
      if !state.flag("asleep"), var motor = sections["engine"]?.obj("motor"), motor.str("state") == "ok" {
        motor.merge(["motor": 41 + step / 4 % 3, "inverter": 36 + step / 8 % 2]) { $1 }
        var flow = sections["engine"]?.obj("flow") ?? [:]
        if flow.str("mode") == "generating" {
          let pull = 11 + 4 * sin(wave / 4)
          flow.merge(["motor": (pull * 10).rounded() / 10, "battery": ((pull - 17.6) * 10).rounded() / 10, "made": 19.3]) { $1 }
        }
        change("engine", ["motor": motor, "flow": flow, "motorAt": now])
      }
      if step % 5 == 0, !state.flag("asleep"), var cells = sections["battery"]?.obj("cells"), !cells.isEmpty {
        cells["average"] = 3319.2 + Double(step % 3) / 10
        change("battery", ["cells": cells, "cellsAt": now, "probesAt": now, "packAt": now])
      }
      beat()
    }

    // MARK: other cars

    private func enrich() {
      let curve: [Any] = (0..<96).map { i -> Any in
        let hill = 16 + 7 * sin(Double(i) / 6) + 5 * sin(Double(i) / 2.3) - (i % 19 == 0 ? 14 : 0)
        return i == 40 || i == 41 ? NSNull() as Any : (hill * 10).rounded() / 10
      }
      let known = curve.compactMap { $0 as? Double }
      var curves = sections["consumption"]?.rows("curves") ?? []
      if !curves.isEmpty {
        curves[0].merge([
          "points": curve, "count": curve.count, "average": (known.reduce(0, +) / Double(known.count) * 10).rounded() / 10, "min": known.min() ?? 0, "max": known.max() ?? 0,
        ]) { $1 }
        sections["consumption"]?["curves"] = curves
      }
      let groups: [(String, String, [String])] = [
        ("camera", "Cameras", ["Rear camera", "Front camera", "Left camera", "Right camera"]), ("power", "Power and temperature", ["Main supply", "Screen heat", "Board temperature"]),
        ("network", "Network and position", ["Wi-Fi", "Bluetooth", "GPS antenna", "Modem"]), ("sound", "Sound", ["Amplifier", "Microphone front", "Microphone rear"]),
        ("display", "Screens", ["Main screen", "Screen rotation"]), ("usb", "USB and storage", ["USB front", "USB rear", "Storage"]),
      ]
      let made = groups.map { id, name, checks -> Row in
        let list = checks.map { ["check": $0, "name": $0, "original": NSNull(), "failing": $0 == "Left camera"] as Row }
        return ["group": id, "name": name, "failing": id == "camera" ? 1 : 0, "checks": list]
      }
      sections["headUnit"]?["checks"] = ["state": "ok", "total": 19, "failing": 1, "groups": made] as Row
      let dates = ["2026-11-08", "2026-11-14", "2026-11-19", "2026-11-25", "2026-12-01", "2026-12-06", "2026-12-11", "2026-12-16", "2026-12-20"]
      let days = dates.enumerated().map { i, day -> Row in
        ["day": day, "capacity": ((78.4 - Double(i) * 0.05) * 10).rounded() / 10, "soh": 100, "cycles": 30 + i * 2, "spread": 4 + i % 3]
      }
      let trend: Row = ["label": "Trend", "value": "over 40 days · capacity -0.4 Ah · health +0 % · +16 cycles", "warn": false]
      sections["battery"]?["history"] = ["days": days, "trend": trend] as Row
      if let read = sections["faults"]?.rows("reads").last?.int("at") {
        let erased: Row = ["module": "7F1", "unit": "Airbags (SRS)", "code": "U0114-87", "title": "Lost contact with the seat controller", "lastAt": read, "erased": true]
        let gone = (sections["faults"]?.rows("gone") ?? []) + [erased]
        sections["faults"]?["gone"] = gone
      }
    }

    private func heal() {
      let glance = (sections["overview"]?.rows("glance") ?? []).map { $0.merging(["warn": false]) { $1 } }
      sections["overview"]?.merge([
        "verdict": ["level": "fine", "title": "Your car is fine", "detail": "33 control units answered and none sees a problem. 13 notes about the past."] as Row,
        "issues": [Row](),
        "glance": glance,
      ]) { $1 }
      let old = (sections["faults"]?.rows("codes") ?? []).filter { $0.str("state") == "history" }
      let units = Set(old.map { $0.str("module") }).count
      let stories = (sections["faults"]?.rows("stories") ?? []).filter { $0.str("story") == "contact" }.map {
        $0.merging(["state": "history", "words": "\(old.count) codes from \(units) units", "units": units, "codes": old.count]) { $1 }
      }
      sections["faults"]?.merge([
        "codes": old, "stories": stories, "counts": ["active": 0, "pending": 0, "stored": 0, "history": old.count] as Row, "silent": [String](),
        "units": ["total": 34, "answered": 34, "clean": 32, "silent": 0, "notAsked": 0] as Row,
      ]) { $1 }
      func calm(_ row: Row) -> Row {
        ["active", "pending", "stored", "silent"].contains(row.str("state")) ? row.merging(["state": "fine", "words": "Fine now"]) { $1 } : row
      }
      for key in ["areas", "units"] {
        let rows = (sections["units"]?.rows(key) ?? []).map(calm)
        sections["units"]?[key] = rows
      }
    }

    private func quieten() {
      for key in ["battery", "tyres", "engine", "service", "headUnit"] {
        for (field, value) in sections[key] ?? [:] {
          guard var block = value as? Row, block["state"] != nil else { continue }
          if field == "stream" { block.merge(["state": "failed", "why": "The battery did not speak for a minute."]) { $1 } } else {
            block = block.mapValues { $0 is [Any] ? [Any]() as Any : $0 is String || type(of: $0) == Bool.self ? $0 : NSNull() }
            block["state"] = "none"
          }
          sections[key]?[field] = block
        }
      }
      sections["battery"]?.merge(["cells": NSNull(), "probes": NSNull(), "history": ["days": [Row](), "trend": NSNull()] as Row]) { $1 }
      sections["engine"]?.merge(["state": "none", "values": Row(), "light": NSNull(), "readiness": NSNull(), "results": NSNull(), "more": [Row](), "raw": [Row]()]) { $1 }
      sections["service"]?.merge(["state": "none", "days": NSNull(), "km": NSNull(), "text": NSNull(), "soon": false, "warnings": NSNull(), "entries": [String]()]) { $1 }
      let curves = (sections["consumption"]?.rows("curves") ?? []).map { $0.merging(["state": "none", "points": [Any](), "average": NSNull(), "min": NSNull(), "max": NSNull()]) { $1 } }
      sections["consumption"]?["curves"] = curves
    }
  }
#endif
