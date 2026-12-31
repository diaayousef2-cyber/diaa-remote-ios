import Foundation

func item(_ row: Row, _ reading: Row = [:]) -> PanelItem {
  let item = PanelItem(PanelItem.Spec(["id": 1, "name": "X"].merging(row) { $1 }, placed: true)!)
  if !reading.isEmpty { item.read(reading, whole: true) }
  return item
}

func modelTests() {
  // Values in words.
  let temperature = item(["kind": "gauge", "min": -40, "max": 85, "unit": "°C", "decimals": 1], ["v": 235])
  equal(temperature.text, "23.5°C")
  equal(temperature.text(for: -5), "-0.5°C")
  equal(item(["kind": "gauge", "unit": "km"], ["v": 98]).text, "98 km")
  equal(item(["kind": "gauge", "unit": "%"], ["v": 42]).text, "42%")
  equal(item(["kind": "gauge", "names": [["name": "Eco", "value": 2] as Row]], ["v": 2]).text, "Eco")
  equal(item(["kind": "gauge"], ["v": NSNull()]).text, "—")
  // No reading any more: a dash, never the one before.
  let gone = item(["kind": "gauge", "art": "power", "unit": "kW"], ["v": 12, "live": ["power": 12] as Row])
  gone.read(["v": NSNull(), "live": ["power": NSNull()] as Row], whole: false)
  check(gone.text == "—" && gone.value == nil && gone.live.isEmpty && Readout.describe(gone).headline == "—")
  equal(item(["kind": "button", "states": [["name": "Off"] as Row, ["name": "On"] as Row]], ["s": 1]).text, "On")
  let slider = item(["kind": "slider", "min": 10, "max": 105, "step": 10], ["v": 50])
  equal([slider.snap(54), slider.snap(56), slider.snap(-4), slider.snap(104), slider.snap(.nan)], [50, 60, 10, 105, 10])
  check(abs(slider.fraction - 40.0 / 95) < 0.001)

  // Every icon the car sends can be drawn.
  for center in ["control", "status"] {
    for (key, icon) in panelRow(center).obj("catalog").obj("icons") { check(Glyph(icon as! Row) != nil, "icon \(key)") }
  }
  equal(try? SymbolPath.parse("M1 2h3v4l1-1zM0 0"), [.move(CGPoint(x: 1, y: 2)), .line(CGPoint(x: 4, y: 2)), .line(CGPoint(x: 4, y: 6)), .line(CGPoint(x: 5, y: 5)), .close, .move(.zero)])
  throwsError("no start") { _ = try SymbolPath.parse("L1 2") }

  // Pictures in words.
  func words(_ art: String, _ live: Row) -> (headline: String, tone: Tone, rows: [ReadoutRow]) {
    Readout.describe(item(["kind": "gauge", "art": art], ["v": 0, "live": live]))
  }
  let car = words("car", ["lock": 1, "door_fl": 1, "door_rr": 0, "trunk": 3, "win_rl": 40])
  equal(car.headline, "Unlocked")
  equal(car.rows.map(\.value), ["Open: FL", "—", "Moving", "RL 40%", "—", "—"])
  equal(words("tyres", ["p_fl": 252, "p_rr": 188, "t_fl": 31]).headline, "Lowest 188 kPa")
  equal(words("tyres", ["p_rr": 188]).tone, .alert)
  equal(words("power", ["volt": 400, "amp": -25.5]).headline, "-10.2 kW")
  equal(words("gear", ["gear": 4]).headline, "D")
  equal([words("parking", [:]).headline, words("parking", ["fl": 1023]).headline, words("belts", [:]).headline], ["—", "Nothing near", "—"])
  equal(words("battery", ["level": 64.5, "charging": 1, "limit": 80, "to_limit": 42, "to_full": 184]).rows.suffix(2).map { $0.label + " " + $0.value }, ["80% in 42 min", "Full in 3 h 5 min"])
  equal(Readout.left(["charging": 1, "limit": 80, "to_limit": 0, "to_full": 90]), "80% any moment")
  equal(Readout.left(["charging": 1, "to_full": 90]), "Full in 1 h 30 min")
  equal(Readout.left(["charging": 0, "to_full": 90]), nil)
  equal(words("parking", ["fl": 1023, "rr": 45]).headline, "Nearest 45 cm")
  equal(Readout.number(-0.2), "0")
  for art in ["energy_flow", "car", "tyres", "battery", "fuel", "speed", "gear", "climate", "lights", "parking", "belts", "power", "seats", "range", "air", "slope", "pedals", "dial"] { _ = words(art, [:]) }

  // The end of a charge, said once and only when it matters.
  func reading(_ state: Int, _ soc: Double, plugged: Bool = true, latched: Bool = false, paused: Bool = false) -> ChargeEnd.Reading {
    .init(state: state, stateName: "S", plugged: plugged, soc: soc, limit: 80, latched: latched, paused: paused)
  }
  let charging = reading(1, 79)
  equal(ChargeEnd.notice(from: charging, to: reading(9, 80))?.title, "Charged to 80%")
  equal(ChargeEnd.notice(from: charging, to: reading(4, 99.5))?.text, "The battery is full (99.5%)")
  equal(ChargeEnd.notice(from: charging, to: reading(6, 50))?.fault, true)
  equal(ChargeEnd.notice(from: nil, to: reading(4, 99)), nil)
  equal(ChargeEnd.notice(from: charging, to: reading(4, 70, plugged: false)), nil)
  equal(ChargeEnd.notice(from: charging, to: reading(13, 70, paused: true)), nil)

  // A trip's way, also across the date line.
  equal(TripRoute([[1_000_000, 2_000_000, 1_500_000, 2_500_000]] as [Any])?.segments[0].count, 2)
  let line = TripRoute([[0, 179_000_000, 0, -179_000_000]] as [Any])
  check(line.map { abs($0.longitudeSpan - 2.5) < 0.001 && abs(abs($0.center.longitude) - 180) < 0.001 } ?? false)
  check(TripRoute([[1, 2, 3]] as [Any]) == nil && TripRoute([] as [Any]) == nil && TripRoute([[91_000_000, 0]] as [Any]) == nil)

  // Touches.
  let area = TouchMap.image(in: CGRect(x: 0, y: 0, width: 200, height: 200), aspect: 2)
  equal(area, CGRect(x: 0, y: 50, width: 200, height: 100))
  equal(TouchMap.normalized(CGPoint(x: 100, y: 100), in: area, starting: true), CGPoint(x: 0.5, y: 0.5))
  check(TouchMap.normalized(CGPoint(x: 100, y: 10), in: area, starting: true) == nil)
  equal(TouchMap.normalized(CGPoint(x: 100, y: 10), in: area, starting: false), CGPoint(x: 0.5, y: 0))

  // A table for a spreadsheet.
  equal(csv([["m": "=2+2", "n": "a\"b"], ["n": 4, "x": NSNull()]]), "\"m\",\"n\",\"x\"\r\n\"'=2+2\",\"a\"\"b\",\r\n,4,")

  // Where a car can be.
  var known = Car(id: "c", name: "C", device: "", token: "", pin: "", addresses: ["192.168.1.2"], radio: "")
  check(!known.learn(addresses: []))
  check(!known.learn(addresses: ["8.8.8.8", "fe80::1", "x"]))
  check(known.learn(addresses: ["10.0.0.4", "192.168.1.2"]))
  equal(known.addresses, ["10.0.0.4", "192.168.1.2"])
  _ = known.learn(addresses: (1...20).map { "10.0.0.\($0)" })
  equal(known.addresses.count, 8)
  equal(NetPath(own: ["172.20.10.1"]).guests.count, 13)
  equal(NetPath(own: ["172.20.10.3"], gateways: ["172.20.10.1"]).guests.count, 0)
  equal(NetPath(own: ["192.168.8.7"], gateways: ["192.168.8.1"]).guesses, ["192.168.8.1"])
  equal(NetPath(own: ["192.168.8.7"]).guesses, ["192.168.8.1"])

  // Files keep their order: the last write of a name is what is read.
  let folder = URL(fileURLWithPath: "build/store-test")
  try? FileManager.default.removeItem(at: folder)
  let files = FileStorage(folder)
  files.write("a", Data([1]))
  files.write("a", Data([2]))
  equal(files.read("a"), Data([2]))
  files.write("a", nil)
  equal(files.read("a"), nil)
  equal(FileNames.safe("../x:1"), "x1")
}
