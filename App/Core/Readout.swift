import Foundation

enum Tone { case normal, good, warn, alert }

struct ReadoutRow: Identifiable, Equatable {
  let label: String
  let value: String
  var tone = Tone.normal
  var id: String { label }
}

/// A status item's picture in words and numbers: the meaning of each part lives here only.
enum Readout {
  private static let none = "—"

  /// Where charging stops: "80%" of a battery's limit.
  private static func goal(_ live: [String: Double]) -> String { live["limit"].map { "\(number($0))%" } ?? "Limit" }

  /// The time left on a battery's picture, the limit first; nil while it is unknown.
  static func left(_ live: [String: Double]) -> String? {
    guard live["charging"] == 1 else { return nil }
    if let left = live["to_limit"], left >= 0 { return goal(live) + (left < 1 ? " any moment" : " in " + ChargeEta.words(Int(left))) }
    return live["to_full"].flatMap { $0 < 0 ? nil : $0 < 1 ? "Full any moment" : "Full in " + ChargeEta.words(Int($0)) }
  }

  static func describe(_ item: PanelItem) -> (headline: String, tone: Tone, rows: [ReadoutRow]) {
    let live = item.live
    var rows = [ReadoutRow]()
    var headline = ""
    var tone = Tone.normal
    func row(_ label: String, _ value: String, _ tone: Tone = .normal) { rows.append(ReadoutRow(label: label, value: value, tone: tone)) }

    switch item.art {
    case "energy_flow":
      headline = energy(live["state"] ?? (live.isEmpty ? item.value.map(Double.init) : nil))
    case "car":
      let lock = live["lock"]
      headline = lock == 2 ? "Locked" : lock == 1 ? "Unlocked" : none
      tone = lock == 1 ? .warn : lock == 2 ? .good : .normal
      let doors = openDoors(live)
      row("Doors", doors.isEmpty ? (doorsKnown(live) ? "Closed" : none) : "Open: " + doors.joined(separator: " "), doors.isEmpty ? .normal : .warn)
      let hood = live["hood"].map { $0 > 0 }
      row("Hood", openClosed(hood), hood == true ? .warn : .normal)
      let trunk = live["trunk"]
      row("Tailgate", trunk == 1 ? "Open" : trunk == 2 ? "Closed" : trunk == 3 ? "Moving" : none, trunk == 1 || trunk == 3 ? .warn : .normal)
      let windows = openWindows(live)
      let windowsKnown = ["win_fl", "win_fr", "win_rl", "win_rr"].contains { live[$0] != nil }
      row("Windows", !windowsKnown ? none : windows.isEmpty ? "Closed" : windows.joined(separator: " · "), windows.isEmpty ? .normal : .warn)
      let roof = live["roof"].map { $0 > 0 }
      row("Sunroof", openClosed(roof), roof == true ? .warn : .normal)
      row("Sunshade", unit(live["sunshade"], "%"))
    case "tyres":
      for (key, name) in [("fl", "Front left"), ("fr", "Front right"), ("rl", "Rear left"), ("rr", "Rear right")] {
        let p = live["p_" + key], t = live["t_" + key]
        row(name, p == nil && t == nil ? none : unit(p, " kPa") + " · " + unit(t, "°C"), low(p) ? .alert : .normal)
      }
      if let lowest = lowestTyre(live) {
        headline = "Lowest \(number(lowest)) kPa"
        tone = low(lowest) ? .alert : .normal
      }
    case "battery":
      headline = unit(live["level"], "%")
      let charging = live["charging"] == 1
      tone = charging ? .good : (live["level"] ?? 100) < 15 ? .warn : .normal
      row("Range", unit(live["range"], " km"))
      row("Charging", live["charging"] == nil ? none : charging ? "Charging" : "Not charging", charging ? .good : .normal)
      if charging, let left = live["to_limit"], left >= 0 { row(goal(live) + " in", ChargeEta.words(Int(left)), .good) }
      if charging, let left = live["to_full"], left >= 0 { row("Full in", ChargeEta.words(Int(left)), .good) }
    case "fuel":
      headline = unit(live["level"], "%")
      tone = (live["level"] ?? 100) < 12 ? .warn : .normal
      row("Range", unit(live["range"], " km"))
    case "speed": headline = unit(live["speed"], " km/h")
    case "gear": headline = gear(live["gear"])
    case "climate":
      let on = live["power"].map { $0 > 0 }
      headline = on == nil ? none : on == true ? "On · " + unit(live["set"], "°C") : "Off"
      tone = on == true ? .good : .normal
      row("Set", unit(live["set"], "°C"))
      row("Fan", live["fan"].map { $0 == 0 ? "Off" : "Speed " + number($0) } ?? none)
      row("A/C", onOff(live["ac"]))
      row("Inside", unit(live["inside"], "°C"))
      row("Outside", unit(live["outside"], "°C"))
    case "lights":
      row("Low beam", onOff(live["low"]))
      row("High beam", onOff(live["high"]), live["high"] == 1 ? .good : .normal)
      row("Side lights", onOff(live["side"]))
      row("Fog", onOff(live["fog"]))
      row("Rear fog", onOff(live["rear_fog"]))
      let turn = live["turn"]
      let words = turn == 2 ? "Left" : turn == 4 ? "Right" : turn == 6 ? "Hazard" : turn == nil ? none : "Off"
      row("Turn signals", words, turn == 2 || turn == 4 || turn == 6 ? .warn : .normal)
    case "parking":
      var nearest: Double?
      for (key, name) in [
        ("fl", "Front left"), ("flm", "Front mid-left"), ("frm", "Front mid-right"), ("fr", "Front right"), ("l", "Left"),
        ("r", "Right"), ("rl", "Rear left"), ("rr", "Rear right"),
      ] {
        guard let cm = live[key] else {
          row(name, none)
          continue
        }
        let near = cm < 1023
        if near { nearest = min(nearest ?? cm, cm) }
        row(name, near ? number(cm) + " cm" : "Clear", !near ? .normal : cm < 60 ? .alert : .warn)
      }
      headline = nearest.map { "Nearest \(number($0)) cm" } ?? (live.isEmpty ? none : "Nothing near")
      tone = nearest.map { $0 < 60 ? .alert : .warn } ?? .normal
    case "belts":
      for (key, name) in [
        ("driver", "Driver"), ("passenger", "Passenger"), ("rl", "Rear left"), ("rm", "Rear middle"), ("rr", "Rear right"),
      ] {
        let belt = live[key]
        row(name, belt == nil ? none : belt == 1 ? "Buckled" : "Not buckled", belt == 1 ? .good : .normal)
      }
      let driver = live["driver"]
      headline = driver == nil ? none : driver == 1 ? "Driver buckled" : "Driver not buckled"
      tone = driver != nil && driver != 1 ? .warn : .normal
    case "power":
      let kw = live["power"] ?? live["volt"].flatMap { volt in live["amp"].map { volt * $0 / 1000 } }
      headline = kw.map { number($0, 1) + " kW" } ?? none
      row("Voltage", unit(live["volt"], " V"))
      row("Current", live["amp"].map { number($0, 1) + " A" } ?? none)
    case "seats":
      row("Driver heat", level(live["heat_d"]))
      row("Driver cooling", level(live["vent_d"]))
      row("Passenger heat", level(live["heat_p"]))
      row("Passenger cooling", level(live["vent_p"]))
      row("Wheel heat", live["wheel"].map { $0 == 2 ? "On" : "Off" } ?? none)
    case "range":
      let ev = live["ev"], fuel = live["fuel"]
      let total = live["total"] ?? (ev == nil && fuel == nil ? nil : (ev ?? 0) + (fuel ?? 0))
      headline = unit(total, " km")
      row("Electric", unit(ev, " km"))
      row("Fuel", unit(fuel, " km"))
    case "air":
      row("Inside PM2.5", unit(live["inside"], " µg/m³"), (live["inside"] ?? 0) > 75 ? .warn : .normal)
      row("Outside PM2.5", unit(live["outside"], " µg/m³"), (live["outside"] ?? 0) > 75 ? .warn : .normal)
    case "slope": headline = live["slope"].map { number($0, 1) + "°" } ?? item.text
    case "pedals":
      row("Accelerator", unit(live["accelerator"], "%"))
      row("Brake", unit(live["brake"], "%"))
    default: headline = item.text
    }
    return (headline, tone, rows)
  }

  static func energy(_ state: Double?) -> String {
    guard let state else { return none }
    switch Int(state) {
    case 0: return "Idle"
    case 1...3: return "Electric"
    case 4...6: return "Regenerating"
    case 7...9, 11...13, 19...22, 30...33: return "Hybrid"
    case 10: return "Series hybrid"
    case 17: return "Engine drive"
    case 14...16, 18: return "Engine charging"
    case 23...29: return "Engine on"
    default: return none
    }
  }

  static func gear(_ gear: Double?) -> String {
    guard let gear else { return none }
    return [1: "P", 2: "R", 3: "N", 4: "D"][gear] ?? number(gear)
  }

  static func number(_ value: Double, _ decimals: Int = 0) -> String {
    guard value.isFinite else { return none }
    return PanelItem.decimal(value, decimals == 0 || abs(value - value.rounded()) < 0.05 ? 0 : decimals)
      .replacingOccurrences(of: "^-0$", with: "0", options: .regularExpression)
  }

  static func unit(_ value: Double?, _ unit: String) -> String { value.map { number($0) + unit } ?? none }

  /// Every door was read: only then "all closed" can be said.
  static func doorsKnown(_ live: [String: Double]) -> Bool { ["door_fl", "door_fr", "door_rl", "door_rr"].allSatisfy { live[$0] != nil } }

  static func openDoors(_ live: [String: Double]) -> [String] {
    [("door_fl", "FL"), ("door_fr", "FR"), ("door_rl", "RL"), ("door_rr", "RR")].filter { (live[$0.0] ?? 0) > 0 }.map(\.1)
  }

  static func openWindows(_ live: [String: Double]) -> [String] {
    [("win_fl", "FL"), ("win_fr", "FR"), ("win_rl", "RL"), ("win_rr", "RR")].compactMap { key, name in
      live[key].flatMap { $0 > 0 ? "\(name) \(number($0))%" : nil }
    }
  }

  static func lowestTyre(_ live: [String: Double]) -> Double? {
    ["p_fl", "p_fr", "p_rl", "p_rr"].compactMap { live[$0] }.filter { $0 > 0 }.min()
  }

  /// Below 200 kPa a tyre needs air; 0 is a sensor that has not spoken yet.
  static func low(_ pressure: Double?) -> Bool { pressure.map { $0 > 0 && $0 < 200 } ?? false }

  private static func onOff(_ value: Double?) -> String { value.map { $0 > 0 ? "On" : "Off" } ?? none }
  private static func openClosed(_ open: Bool?) -> String { open.map { $0 ? "Open" : "Closed" } ?? none }
  private static func level(_ value: Double?) -> String { value.map { $0 == 2 ? "Low" : $0 == 3 ? "High" : "Off" } ?? none }
}

/// Something about the car its owner may want to look after.
struct CarIssue: Identifiable, Equatable {
  let id: String
  /// An SF Symbol's name.
  let icon: String
  let text: String
  let tone: Tone
}

enum CarCheck {
  /// The status items it is worked out from; show them to keep it live.
  static let arts = ["car", "tyres", "battery", "fuel"]

  static func issues(_ status: Panel) -> [CarIssue] {
    var out = [CarIssue]()
    func add(_ id: String, _ icon: String, _ text: String, _ tone: Tone) { out.append(CarIssue(id: id, icon: icon, text: text, tone: tone)) }
    if let live = status.item(art: "car")?.live {
      let doors = Readout.openDoors(live)
      if !doors.isEmpty { add("doors", "car.side.front.open", (doors.count == 1 ? "Door open: " : "Doors open: ") + doors.joined(separator: " "), .warn) }
      if (live["hood"] ?? 0) > 0 { add("hood", "car.side.front.open", "Hood open", .warn) }
      if live["trunk"] == 1 { add("trunk", "car.side.rear.open", "Tailgate open", .warn) }
      let windows = Readout.openWindows(live)
      if !windows.isEmpty { add("windows", "car.window.right", "Windows open: " + windows.joined(separator: " · "), .warn) }
      if (live["roof"] ?? 0) > 0 { add("roof", "sun.max", "Sunroof open", .warn) }
      if live["lock"] == 1 { add("lock", "lock.open", "Unlocked", .warn) }
    }
    if let live = status.item(art: "tyres")?.live {
      let low = [("fl", "FL"), ("fr", "FR"), ("rl", "RL"), ("rr", "RR")].compactMap { key, name in
        live["p_" + key].flatMap { Readout.low($0) ? "\(name) \(Readout.number($0))" : nil }
      }
      if !low.isEmpty { add("tyres", "tirepressure", "Low tyre: " + low.joined(separator: " · ") + " kPa", .alert) }
    }
    if let live = status.item(art: "battery")?.live, let level = live["level"], level < 15, live["charging"] != 1 {
      add("battery", "battery.25percent", "Battery at \(Readout.number(level))%", level < 8 ? .alert : .warn)
    }
    if let level = status.item(art: "fuel")?.live["level"], level < 12 {
      add("fuel", "fuelpump", "Fuel at \(Readout.number(level))%", .warn)
    }
    return out
  }
}
