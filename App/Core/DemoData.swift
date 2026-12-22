#if DEBUG
  import Foundation

  /// What the demo car answers on the data pages: enough of everything to look at each picture.
  /// `answer` gives the body of "<type>.result" (for files.* it already has its "result" part).
  enum DemoData {
    static func answer(_ type: String, _ request: Row) -> Row? {
      switch type {
      case "trips.get": return trips(request)
      case "trips.detail": return detail(request.int("trip"))
      case "trips.range":
        let range: Row = [
          "trips:range-electric": 92, "trips:range-fuel": 731, "trips:range-total": 823, "trips:range-margin": 34,
        ]
        return ["range": range]
      case "charging.history": return ["rows": events]
      case "charging.schedule.get":
        return [
          "margin": 3, "enabled": true, "repeat": "daily", "onceStart": "", "onceEndOn": false, "onceEnd": "",
          "dailyStart": "23:30", "dailyEnd": "06:15",
        ]
      case "automations.list": return ["rows": rules, "next": 0, "gestures": gestures, "active": true]
      case "automations.get": return rule(request.int("automation"))
      case "logs.activity": return ["rows": activity, "next": 0, "newest": 400, "generation": "demo"]
      case "logs.system": return ["text": system]
      case "files.settings": return ["result": ["folder": true, "dvr": true] as Row]
      case "files.list":
        let dvr = request.str("source") == "dvr"
        return ["result": ["rows": files(dvr), "next": 0, "configured": true] as Row]
      case "files.thumb": return thumb(request.str("item"))
      case "weather.get": return weather
      case "weather.refresh": return ["started": true]
      case "health.get": return health
      case "health.scan": return ["started": true]
      case "health.cancel": return ["ok": true]
      case "signals.search": return search(request)
      case "signals.info": return info(request.int("signal"))
      case "signals.watch": return ["watching": (request["ids"] as? [Any])?.count ?? 0]
      case "backup.export":
        return ["item": "00000000-0000-4000-8000-0000000000b1", "name": "DiaaTool-backup.zip", "size": 0]
      default: return nil
      }
    }

    private static var now: Int { Int(Date().timeIntervalSince1970 * 1000) }
    private static let minute = 60_000, hour = 3_600_000

    // MARK: trips

    private struct Way {
      let from: String, to: String
      let km: Double
      let bend: Double
    }
    private static let ways = [
      Way(from: "Home", to: "Office", km: 18.4, bend: 0.5), Way(from: "Office", to: "Home", km: 19.1, bend: -0.6),
      Way(from: "Home", to: "Mall", km: 7.2, bend: 1.3), Way(from: "Mall", to: "Home", km: 6.9, bend: -1.1),
      Way(from: "Home", to: "Beach", km: 142.6, bend: 0.9), Way(from: "Gym", to: "", km: 3.4, bend: 2.0),
    ]

    /// x and y from 0 to 100, y down, both ends on the edge of the square.
    private static func outline(_ way: Way) -> [Int] {
      var points = [(Double, Double)]()
      for i in 0..<30 {
        let t = Double(i) / 29
        let x = t * 1.2 + 0.18 * sin(t * 9 * way.bend), y = way.bend * sin(t * 3.4) + 0.12 * cos(t * 14)
        points.append((x, y))
      }
      let xs = points.map { $0.0 }, ys = points.map { $0.1 }
      let left = xs.min()!, top = ys.min()!
      let size = max(xs.max()! - left, ys.max()! - top)
      let padX = (size - (xs.max()! - left)) / 2, padY = (size - (ys.max()! - top)) / 2
      return points.flatMap { point -> [Int] in
        let x = (point.0 - left + padX) / size * 100, y = (point.1 - top + padY) / size * 100
        return [Int(x.rounded()), Int(y.rounded())]
      }
    }

    /// Two or three drives on most days of the last five weeks, newest first, with parked time between.
    private static let all: [Row] = {
      var rows = [Row]()
      var id = 400
      let start = now
      for day in 0..<35 where day % 7 != 5 {
        let pairs = day % 6 == 3 ? [4] : day % 3 == 0 ? [3, 2, 1, 0] : [1, 0]
        for (n, w) in pairs.enumerated() {
          let way = ways[w]
          let heavy = 1 + 0.35 * sin(Double(day * 3 + n)), kwh = way.km * 0.17 * heavy
          let fuel = way.km > 100 ? way.km * 0.045 : 0
          let length = Int(way.km * (way.km > 100 ? 0.8 : 1.7)) * minute + 4 * minute
          let begin = start - day * 24 * hour - n * 3 * hour - 2 * hour
          let soc = 86 - n * 9
          rows.append([
            "id": id, "start": begin, "end": begin + length, "duration": length, "km": tenth(way.km),
            "kwh": tenth(kwh), "fuel": tenth(fuel), "parked": false, "socStart": soc,
            "socEnd": max(9, soc - Int(kwh * 2.4)), "cost": tenth(kwh * 0.3 + fuel * 2.9), "currency": "AED",
            "from": way.from, "to": way.to, "outline": outline(way),
          ])
          id -= 1
          if n + 1 < pairs.count {
            rows.append([
              "id": id, "start": begin - 2 * hour, "end": begin, "duration": 2 * hour, "km": 0,
              "kwh": n == 0 ? 0.4 : 0, "fuel": 0, "parked": true, "from": ways[pairs[n + 1]].to, "to": "",
              "currency": "AED",
            ])
            id -= 1
          }
        }
      }
      return rows
    }()

    private static func tenth(_ v: Double) -> Double { (v * 10).rounded() / 10 }

    private static func trips(_ request: Row) -> Row {
      let before = request.int("beforeId")
      let page = all.filter { before == 0 || $0.int("id") < before }
      let rows = Array(page.prefix(24)), more = page.count > 24
      var out: Row = [
        "rows": rows, "live": NSNull(), "nextId": more ? rows.last!.int("id") : NSNull() as Any,
        "nextTime": more ? rows.last!.int("start") : NSNull() as Any,
      ]
      if before == 0 {
        let drives = all.filter { !$0.flag("parked") }
        func sum(_ key: String) -> Double { tenth(all.compactMap { $0.num(key) }.reduce(0, +)) }
        out["totals"] = [
          "drives": drives.count, "parked": all.count - drives.count,
          "duration": drives.map { $0.int("duration") }.reduce(0, +), "km": sum("km"), "kwh": sum("kwh"),
          "fuel": sum("fuel"),
        ] as Row
      }
      return out
    }

    private static func detail(_ id: Int) -> Row? {
      guard var row = all.first(where: { $0.int("id") == id }) else { return nil }
      let length = row.int("duration"), line = row.ints("outline")
      var route = [Int]()
      for i in stride(from: 0, to: line.count, by: 2) {
        route += [25_260_000 - line[i + 1] * 1_500, 55_160_000 + line[i] * 1_700]
      }
      row["routeE6"] = route.isEmpty ? [[Int]]() : [route]
      row["route"] = [Double]()
      row["moving"] = length * 86 / 100
      row["stopped"] = length * 14 / 100
      row["maxSpeed"] = 118
      row["climb"] = 42
      row["descent"] = 38
      row["note"] = ""
      row["editable"] = true
      return row
    }

    // MARK: charging

    private static var events: [Row] {
      let list: [(Int, Bool, String)] = [
        (12, true, "Charging started, limit 80%"), (14, true, "Charger connected"),
        (9 * 60, true, "Held at 80%"), (11 * 60, true, "Charging resumed by the schedule"),
        (26 * 60, false, "Charging stopped: the charger reported a fault"), (27 * 60, true, "Paused by you"),
        (50 * 60, true, "Charging finished, battery full"),
      ]
      return list.map { ["time": now - $0.0 * minute, "ok": $0.1, "text": $0.2] }
    }

    // MARK: automations

    private static let gestures: [Row] = [
      ["code": 10_001, "name": "3 fingers down"], ["code": 10_002, "name": "3 fingers left"],
      ["code": 10_003, "name": "Edge swipe up"],
    ]

    private static func made(
      _ id: Int, _ name: String, _ kind: String, _ on: Bool, _ actions: [String], _ conditions: [String],
      section: String = "GENERAL", runs: String = "AWAKE", trigger: String = "", error: String = "",
      more: Int = 0, running: Bool = false, done: Bool = false
    ) -> Row {
      [
        "automation": id, "name": name, "kind": kind, "section": section, "runWhen": runs, "enabled": on,
        "running": running, "tracksDone": kind == "ONE_TIME", "done": done, "error": error,
        "triggerName": trigger, "actions": actions, "more": more, "conditions": conditions,
      ]
    }

    private static let rules: [Row] = [
      made(1, "Cool the cabin before I drive", "NORMAL", true, ["SetSignal", "Delay", "ShowMessage"], ["Inside > 35°", "Gear is P"], running: true),
      made(2, "Quiet mode in the garage", "NORMAL", true, ["SetControl", "DrivingSound", "StopOutside"], ["Speed < 10", "Hold 3s"]),
      made(3, "Stop at 80% on weekdays", "NORMAL", false, ["ChargeLimit", "Charging", "Log"], ["Mon to Fri", "Charging"], runs: "ALWAYS"),
      made(4, "My seat when I sit down", "NORMAL", true, ["SetSeat", "SetControl", "ShowMessage"], ["Door closed"], section: "FACE"),
      made(5, "First start of the month", "ONE_TIME", true, ["Ask", "LaunchApp"], ["Day is 1"], done: true),
      made(6, "Good morning", "STARTUP", true, ["PlaySound", "WifiConnect", "WeatherUpdate", "ThemePlaylist", "SetSignal", "Delay", "LaunchApp", "SetControl"], [], more: 3),
      made(7, "Check the tyres", "TIMED", true, ["WaitUntil", "ShowMessage"], ["Pressure < 210"]),
      made(8, "Voice key opens the 360", "BUTTON", true, ["Tap", "SendKey"], [], trigger: "Voice button"),
      made(9, "Blind spot on demand", "GESTURE", false, ["BlindSpot"], [], trigger: "3 fingers left", error: "Line 4: SetSignl is not a function"),
    ]

    private static func rule(_ id: Int) -> Row? {
      guard var row = rules.first(where: { $0.int("automation") == id }) else { return nil }
      let script = [
        "// \(row.str("name"))", "when", "    @\"Gear\" = #\"P\" and Hold(3s)", "do",
        id == 9 ? "    SetSignl(@\"AVAS\", #\"Off\")" : "    SetSignal(@\"AVAS\", #\"Off\")",
        "    $count = $count + 1", "    ShowMessage(\"Ready $count\")",
      ].joined(separator: "\n")
      let kind = row.str("kind")
      row["revision"] = "demo\(id)"
      row["settings"] = [
        "name": row.str("name"), "kind": kind, "section": row.str("section"), "runWhen": row.str("runWhen"),
        "timer": 600_000, "trigger": kind == "GESTURE" ? 10_002 : 304, "check": 1000, "hold": false,
        "blockTouch": true, "faceUser": row.str("section") == "FACE" ? "Driver" : "", "faceMatch": "CURRENT",
        "script": script,
      ] as Row
      return row
    }

    // MARK: logs

    private static var activity: [Row] {
      let list: [(String, String, String)] = [
        ("INFO", "Remote", "Phone connected over Wi-Fi"), ("SUCCESS", "Automation", "Good morning ran in 1.8 s"),
        ("WARN", "Signals", "Tyre sensor rear left silent for 60 s"),
        ("WARN", "Signals", "Tyre sensor rear left silent for 60 s"),
        ("WARN", "Signals", "Tyre sensor rear left silent for 60 s"), ("INFO", "Charging", "Held at 80%"),
        ("ERROR", "Automation", "Line 4: SetSignl is not a function"), ("INFO", "Trips", "Drive saved: 18.4 km"),
        ("INFO", "FaceID", "Driver recognised"), ("SUCCESS", "Seat", "Driver's seat is in place"),
        ("INFO", "Weather", "Forecast updated"), ("ERROR", "Bluetooth", "Link lost, connecting again"),
      ]
      return (0..<72).map { i in
        let line = list[i % list.count]
        let ago = i * 9 * minute + (i / 12) * 70 * minute
        return ["time": now - ago, "level": line.0, "source": line.1, "text": line.2]
      }
    }

    private static var system: String {
      let format = DateFormatter()
      format.locale = Locale(identifier: "en_US_POSIX")
      format.dateFormat = "MM-dd HH:mm:ss.SSS"
      let list = [
        "W ActivityManager: Slow operation: 212ms so far", "E AudioFlinger: createTrack failed: no free slot",
        "W WifiHAL  : Scan answered late", "E AndroidRuntime: FATAL EXCEPTION: main",
        "W SurfaceFlinger: Missed the frame deadline",
      ]
      return (0..<60).map { i in
        let at = Date().addingTimeInterval(Double(i - 60) * 47)
        return format.string(from: at) + "  1243  1290 " + list[(i * i) % list.count]
      }.joined(separator: "\n")
    }

    // MARK: weather

    private static var weather: Row {
      let zone = TimeZone.current, day = 24 * hour
      let codes: [(String, String, Int)] = [
        ("sun", "Clear", 0), ("partly", "Partly cloudy", 2), ("rain", "Light rain", 61), ("storm", "Thunderstorm", 95), ("cloud", "Overcast", 3),
      ]
      let top = now / hour * hour
      func hourly(_ i: Int) -> Row {
        let code = codes[i < 6 ? 1 : i < 12 ? 2 : i < 15 ? 3 : i < 20 ? 4 : 0]
        let wet = code.0 == "rain" ? 70 : code.0 == "storm" ? 90 : 5
        let heat = 29 + 6 * sin(Double(i) / 4)
        return [
          "at": top + i * hour, "temperature": tenth(heat), "code": code.2, "family": code.0, "text": code.1,
          "feelsLike": tenth(heat + 2), "humidity": 48 + i % 20, "pressure": 1009, "wind": 4.6, "windFrom": 305,
          "gust": 9.2, "cloud": 35, "uv": 7.4, "rain": wet > 50 ? 1.2 : 0, "rainChance": wet, "visibility": 9400,
        ]
      }
      let format = DateFormatter()
      format.locale = Locale(identifier: "en_US_POSIX")
      format.dateFormat = "yyyy-MM-dd"
      let midnight = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 * 1000)
      let days = (0..<8).map { i -> Row in
        let code = codes[(i + 1) % codes.count]
        return [
          "day": format.string(from: Date().addingTimeInterval(Double(i) * 86400)), "min": 22 + i % 3,
          "max": 33 + (i * 5) % 7, "code": code.2, "family": code.0, "text": code.1, "uv": 7,
          "rainChance": code.0 == "rain" ? 65 : code.0 == "storm" ? 90 : 0, "wind": 5, "windFrom": 300,
          "sunrise": midnight + i * day + 6 * hour + 12 * minute, "sunset": midnight + i * day + 18 * hour + 41 * minute,
        ]
      }
      let alert: Row = [
        "kind": "storm", "severity": 2, "at": top + 12 * hour, "title": "Thunderstorm this evening",
        "detail": "Strong gusts and hail are possible for about two hours.",
      ]
      return [
        "enabled": true, "busy": false, "updatedAt": now - 14 * minute, "nextAt": now + 46 * minute, "place": "Marina",
        "position": "GPS", "source": "Demo", "attribution": "Sample data", "zone": zone.identifier, "now": hourly(0),
        "hours": (0..<24).map(hourly), "days": days, "alerts": [alert],
        "air": ["us": 88, "european": 46, "pm25": 27, "pm10": 61] as Row,
      ]
    }

    // MARK: car health

    private static func fault(_ code: String, _ state: String, _ text: String, lamp: Bool = false, sure: String = "exact") -> Row {
      let status = state == "active" ? "Failed in this drive" : "Seen earlier"
      return ["code": code, "state": state, "lamp": lamp, "status": status, "text": text, "sure": sure]
    }

    private static let units: [(String, String, [Row])] = [
      ("7E7", "Battery management", [
        fault("P1A10", "active", "Cell temperature sensor: signal out of range", lamp: true),
        fault("U0110", "stored", "Lost communication with the inverter"),
      ]),
      ("7A6", "Front radar", [fault("C1A67", "pending", "Radar blocked or dirty", sure: "variant")]),
      ("720", "Instrument cluster", []), ("7E0", "Engine control", []), ("7E1", "Motor controller front", []),
      ("7E2", "Motor controller rear", []), ("760", "ABS and ESP", []), ("730", "Power steering", []),
      ("737", "Airbag", []), ("740", "Body control", []), ("744", "Climate control", []), ("750", "Tyre pressure", []),
      ("752", "Door module front left", []), ("753", "Door module front right", []), ("770", "Infotainment", []),
      ("772", "On-board charger", []), ("774", "Tailgate", []), ("7C6", "Parking assist", []), ("7D0", "Telematics", []),
    ]

    private static func line(_ label: String, _ value: String, _ warn: Bool = false) -> Row {
      ["label": label, "value": value, "warn": warn]
    }

    private static func tyre(_ wheel: String, _ sensor: String, _ kpa: Int?) -> Row {
      var row: Row = ["wheel": wheel, "sensor": sensor, "heard": kpa != nil]
      if let kpa { row["kpa"] = kpa }
      return row
    }

    private static var health: Row {
      let modules = units.map { unit -> Row in
        var row: Row = ["module": unit.0, "name": unit.1, "answered": unit.0 != "7D0", "codes": unit.2]
        if unit.0 == "7D0" { row["why"] = "Asleep" }
        return row
      }
      let packs = (0..<18).map { i -> [Row] in
        let volts = 3.302 + 0.004 * sin(Double(i) * 1.7) - (i == 11 ? 0.03 : 0)
        return [
          line("Lowest cell", String(format: "%.3f V", volts), i == 11),
          line("Highest cell", String(format: "%.3f V", volts + 0.006)), line("Temperature", "\(29 + i % 4) °C"),
        ]
      }
      let names = ["ADB", "Storage", "Memory", "Signals service", "Bluetooth", "Wi-Fi", "Cameras", "Clock", "Permissions"]
      let checks = names.map { ["check": $0.lowercased(), "name": $0, "failing": $0 == "Storage"] as Row }
      let lines = [
        line("State of health", "98.6 %"), line("Cell spread", "36 mV", true), line("Pack voltage", "594.2 V"),
        line("Insulation", "4.8 MΩ"), line("Highest temperature", "33 °C"), line("Cycles", "142"),
      ]
      let sensors = [
        tyre("Front left", "3F2A91C0", 252), tyre("Front right", "3F2A91D4", 250), tyre("Rear left", "3F2A9212", 196),
        tyre("Rear right", "3F2A92FE", nil),
      ]
      return [
        "running": false, "asleep": false, "scan": ["at": now - 3 * hour, "modules": modules] as Row,
        "headUnit": ["at": now - 26 * hour, "failing": 1, "checks": checks] as Row,
        "battery": ["at": now - 50 * minute, "answered": true, "lines": lines, "modules": packs] as Row,
        "tyres": ["at": now - 50 * minute, "sensors": sensors] as Row, "service": ["days": 143, "km": 6320] as Row,
      ]
    }

    /// The live messages of a running check, `step` from 0; the 24th is its end.
    static func healthEvent(_ what: String, step: Int) -> Row {
      guard step < 24 else { return ["type": "health.done", "ok": true, "message": "3 codes in 2 control units"] }
      return ["type": "health.progress", "job": what, "done": step, "total": 24, "what": units[step % units.count].1]
    }

    // MARK: signals

    private static let signals: [(Int, String, String, String, Int)] = [
      (1, "Speed", "1012/841", "decimal", 1), (2, "Battery level", "1014/1145", "decimal", 2),
      (3, "Cabin temperature", "1000/501", "decimal", 3), (4, "Motor power", "1012/900", "decimal", 1),
      (5, "Gear", "1011/555", "whole", 1), (6, "Front left door", "1001/300", "whole", 4),
      (7, "Tyre pressure rear left", "1016/947", "whole", 4), (8, "Charging state", "1009/102", "whole", 2),
      (9, "Fan speed", "1000/502", "whole", 3), (10, "Song title", "app:media", "text", 5),
      (11, "Volume", "1002/12", "whole", 5), (12, "Screen brightness", "1003/7", "whole", 5),
    ]
    private static let groups = [
      (1, "Driving"), (2, "Battery and charging"), (3, "Climate"), (4, "Doors and tyres"), (5, "Sound and screen"),
    ]

    private static func search(_ request: Row) -> Row {
      let text = request.str("text").lowercased(), group = request.int("group")
      let found = signals.filter { (text.isEmpty || $0.1.lowercased().contains(text)) && (group == 0 || $0.4 == group) }
      let rows = found.map { ["signal": $0.0, "name": $0.1, "address": $0.2, "type": $0.3, "writable": false] as Row }
      var out: Row = ["rows": rows]
      if text.isEmpty && group == 0 {
        out["groups"] = groups.map { g in
          ["group": g.0, "name": g.1, "count": signals.filter { $0.4 == g.0 }.count] as Row
        }
      }
      return out
    }

    private static func info(_ id: Int) -> Row? {
      guard let signal = signals.first(where: { $0.0 == id }) else { return nil }
      var row: Row = [
        "signal": id, "name": signal.1, "catalogName": signal.1, "address": signal.2, "type": signal.3, "writable": false,
        "states": [Row](), "groups": groups.filter { $0.0 == signal.4 }.map { $0.1 },
      ]
      let states: [Int: [String]] = [5: ["", "P", "R", "N", "D"], 6: ["Closed", "Open"], 8: ["Idle", "Charging", "Stopped"]]
      if let names = states[id] {
        let named = names.enumerated().filter { !$0.element.isEmpty }
        row["states"] = named.map { ["value": $0.offset, "name": $0.element] as Row }
      }
      if id == 1 { row["range"] = [0, 220] }
      return row
    }

    /// The live message for the watched signals, `step` seconds after they were asked for.
    static func signalValues(_ ids: [Int], step: Int) -> Row {
      let t = Double(step)
      let rows = ids.filter { id in signals.contains { $0.0 == id } }.map { id -> Row in
        let value: Any
        switch id {
        case 1: value = tenth(62 + 24 * sin(t / 7))
        case 2: value = tenth(64.5 - t / 30)
        case 3: value = tenth(23.5 + sin(t / 20))
        case 4: value = tenth(40 * cos(t / 7))
        case 5: value = 4
        case 6: value = step / 15 % 2
        case 7: value = 247 + step / 9 % 3
        case 8: value = 0
        case 9: value = 3 + step / 12 % 3
        case 10: value = step / 20 % 2 == 0 ? "Night drive" : "Coast road"
        case 11: value = 14
        default: value = 70 + step / 8 % 5
        }
        return ["signal": id, "value": value]
      }
      return ["type": "signals.values", "values": rows]
    }

    // MARK: files

    private static func files(_ dvr: Bool) -> [Row] {
      let format = DateFormatter()
      format.locale = Locale(identifier: "en_US_POSIX")
      format.dateFormat = "yyyyMMdd_HHmmss"
      return (0..<(dvr ? 8 : 5)).map { i in
        let at = Date().addingTimeInterval(Double(-i * (dvr ? 180 : 7400) - 900))
        let stamp = format.string(from: at)
        let video = dvr || i == 2
        let name = dvr ? "DVR_\(stamp).mp4" : video ? "Screen_\(stamp).mp4" : "Screenshot_\(stamp).png"
        let token = "00000000-0000-4000-8000-0000000000" + (dvr ? "d" : "c") + "\(i)"
        return [
          "item": token, "name": name, "size": video ? 48_000_000 + i * 3_100_000 : 820_000 + i * 41_000,
          "modified": Int(at.timeIntervalSince1970 * 1000),
        ]
      }
    }

    private static func thumb(_ item: String) -> Row? {
      guard let number = item.last?.wholeNumberValue else { return nil }
      let dvr = item.dropLast().hasSuffix("d")
      var result: Row = [
        "jpeg": dvr ? pictures[1 + number % 3] : pictures[0], "width": 320, "height": dvr ? 200 : 180,
      ]
      if dvr || number == 2 { result["duration"] = dvr ? 180_000 : 42_000 }
      return ["result": result]
    }

    private static let pictures = [
      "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",
    ]
  }
#endif
