#if DEBUG
  import Foundation

  /// The demo car's overview, themes, outside sounds, settings and seats. What is changed stays changed.
  final class DemoPages {
    private var selected = "builtin:aurora"
    private var playlist: Row = [
      "on": true, "shuffle": false, "amount": 1, "unit": "days", "entries": ["builtin:aurora", "builtin:deep_sea", "builtin:nebula", "file:beach"],
      "next": "builtin:deep_sea",
    ]
    private var assigned: Row = ["lock": "lock_chime", "unlock": "unlock_spark", "start": "start_rise", "stop": "none", "reverse": "drive", "key": "key_ping"]
    private var values = [String: Any]()
    private var names = [Int: String]()
    private var switches = [Int: Bool]()
    private var logs: Row = [
      "logs_enabled": true, "log_successful_automations": true, "log_failed_holds": false, "log_scanned_conditions": false,
      "log_detection_errors": true, "log_limit": 2000,
    ]

    private var now: Int { Int(Date().timeIntervalSince1970 * 1000) }

    private func switched(_ rule: Row) -> Row {
      switches[rule.int("automation")].map { on in rule.merging(["enabled": on]) { $1 } } ?? rule
    }

    /// The answer's fields; nil when it is another area's; an error's words after "!".
    func answer(_ type: String, _ row: Row) -> Row? {
      switch type {
      case "overview.get": return overview
      case "themes.list": return ["selected": selected, "items": Self.themes, "playlist": list]
      case "themes.thumb": return Self.picture.isEmpty ? nil : ["theme": row.str("theme"), "jpeg": Self.picture, "width": 1, "height": 1]
      case "themes.apply":
        selected = row.str("theme")
        return ["selected": selected, "passing": playlist.flag("on")]
      case "themes.next":
        let entries = playlist.texts("entries"), at = entries.firstIndex(of: selected) ?? -1
        if !entries.isEmpty { selected = entries[(at + 1) % entries.count] }
        return ["selected": selected]
      case "themes.playlist": return list
      case "themes.playlist.set":
        for key in ["on", "shuffle", "amount", "unit", "entries"] where row[key] != nil { playlist[key] = row[key] }
        return list
      case "sounds.list": return ["groups": Self.sounds, "assigned": assigned, "playing": ""]
      case "sounds.assign":
        assigned[row.str("event")] = row.str("sound")
        return ["assigned": assigned]
      case "features.list": return row.str("section").isEmpty ? ["sections": sections] : section(row.str("section"))
      case "features.set":
        values[row.str("key")] = row["value"]
        return Self.features.compactMap { name, _ in rows(name).first { $0.str("key") == row.str("key") } }.first.map { ["row": $0] }
      case "automations.list":
        guard !DemoCar.arguments.contains("-empty"), var body = DemoData.answer(type, row) else { return nil }
        let words = row.str("filter")
        body["rows"] = body.rows("rows").filter { words.isEmpty || $0.str("name").localizedCaseInsensitiveContains(words) }.map(switched)
        return body
      case "automations.get": return DemoData.answer(type, row).map(switched)
      case "automations.enable":
        switches[row.int("automation")] = row.flag("enabled")
        return DemoData.answer("automations.get", row).map(switched)
      case "logs.settings.get": return logs
      case "logs.settings.set":
        logs.merge(row.obj("settings")) { _, new in new }
        return logs
      case "seats.list": return DemoCar.arguments.contains("-empty") ? seats.merging(["seats": [Row]()]) { $1 } : seats
      case "seats.rename":
        names[row.int("seat")] = row.str("name")
        return ["seat": row.int("seat"), "name": row.str("name")]
      default: return nil
      }
    }

    private var overview: Row {
      let hour = 3_600_000
      return [
        "car": "on", "version": "7.0.0", "sleepMode": false, "playlist": true, "warnings": 1,
        "trip": DemoTrips.all.first { !$0.flag("parked") }.map { $0.merging(["live": false]) { $1 }.filter { ["live", "start", "end", "duration", "km", "from", "to", "socStart", "socEnd"].contains($0.key) } } ?? [:],
        "weather": ["temperature": 29, "code": 1, "family": "partly", "text": "Partly cloudy", "place": "Marina", "at": now - 600_000] as Row,
        "faults": ["at": now - 26 * hour, "active": 1, "pending": 0, "stored": 3, "modules": 2] as Row,
        "service": ["days": 143, "km": 6_320] as Row,
        "automations": [
          "active": true, "on": 7, "running": 1, "failing": 1, "broken": 0, "ranToday": 5, "failedToday": 1,
          "rows": [
            ["automation": 2, "name": "Quiet mode in the garage", "problem": "Line 6: the car refused to set Driving sound", "at": now - 900_000] as Row,
            ["automation": 1, "name": "Cool the cabin before I drive", "at": now - 30_000] as Row,
            ["automation": 6, "name": "Good morning", "at": now - 3 * hour] as Row,
          ],
        ] as Row,
      ]
    }

    // MARK: themes

    private var list: Row {
      var row = playlist
      if row.flag("on") { row["due"] = now + 5 * 3_600_000 }
      return row
    }

    private static let themes: [Row] = [
      ("aurora", "Aurora", "Nature", true, "Northern lights over a still lake"), ("deep_sea", "Deep sea", "Nature", true, "Jellyfish drifting in the dark"),
      ("rain", "Rain on glass", "Nature", true, ""), ("nebula", "Nebula", "Space", true, "Gas and dust, slowly turning"), ("orbit", "Orbit", "Space", true, ""),
      ("ink", "Ink in water", "Art", true, ""), ("mosaic", "Mosaic", "Art", false, ""), ("field", "Magnetic field", "Science", true, ""),
      ("cells", "Living cells", "Science", true, ""), ("city", "Paper city", "Cartoon", true, ""), ("silk", "Silk", "Abstract", true, ""),
    ].map { ["id": "builtin:" + $0.0, "name": $0.1, "category": $0.2, "moving": $0.3, "blurb": $0.4] as Row } + [
      ["id": "file:beach", "name": "Beach evening", "category": "Mine", "moving": true, "detail": "Video · 0:24 · 18 MB"] as Row
    ]

    /// No picture: the cards show their own colours until the car's arrive.
    private static let picture = ""

    // MARK: sounds

    private static let sounds: [Row] = [
      ("lock", "Locking", [("lock_chime", "Chime", "soft", "Two falling notes", false), ("lock_click", "Click", "short", "A dry double click", false)]),
      ("unlock", "Unlocking", [("unlock_spark", "Spark", "bright", "Three rising notes", false)]),
      ("start", "Start", [("start_rise", "Rise", "warm", "A chord that opens", false), ("start_turbine", "Turbine", "bold", "A turbine spooling up", false)]),
      ("reverse", "Reversing", [("reverse_beep", "Beep", "classic", "The usual warning", true)]),
      ("key_alarm", "Key alarm", [("key_ping", "Ping", "urgent", "Repeats until the key is back", true)]),
      ("attention", "Attention", [("horn_soft", "Soft horn", "friendly", "A gentle hello", false)]),
    ].map { kind, name, all in
      ["kind": kind, "name": name, "sounds": all.map { ["sound": $0.0, "name": $0.1, "style": $0.2, "about": $0.3, "loop": $0.4] as Row }] as Row
    }

    // MARK: settings

    private static let features: [(String, String)] = [
      ("panels", "Control and status center"), ("split", "Split screen"), ("blindspot", "Blind spot cameras"), ("themes", "Themes"),
      ("sounds", "Outside speaker"), ("weather", "Weather"), ("wifi", "Wi-Fi keeper"), ("faceid", "Face recognition"), ("sleep", "While the car sleeps"),
      ("links", "Phones and computers"),
    ]

    private var sections: [Row] {
      Self.features.map { id, title in
        var row: Row = ["section": id, "title": title, "icon": id, "count": rows(id).count]
        if !["links", "themes"].contains(id) { row["on"] = id != "faceid" }
        return row
      }
    }

    private func section(_ id: String) -> Row {
      ["section": id, "title": Self.features.first { $0.0 == id }?.1 ?? id, "rows": rows(id)]
    }

    private func rows(_ id: String) -> [Row] {
      var out: [Row]
      switch id {
      case "links":
        out = [
          ["key": "links.wifi", "title": "Wi-Fi receiver", "type": "bool", "value": true, "cutsLink": true, "help": "Phones and computers in the same network"],
          ["key": "links.ble", "title": "Bluetooth receiver", "type": "bool", "value": true, "cutsLink": true],
        ]
      case "themes":
        out = [
          ["key": "themes.fps", "title": "Frame rate", "type": "choice", "value": "30", "choices": [["value": "15", "name": "15"] as Row, ["value": "30", "name": "30"] as Row, ["value": "60", "name": "60"] as Row]],
          ["key": "themes.speed", "title": "Speed", "type": "int", "value": 100, "min": 25, "max": 200, "step": 25, "unit": "%"],
          ["key": "themes.dim", "title": "Dim at night", "type": "bool", "value": true, "help": "From sunset to sunrise"],
        ]
      case "sounds":
        out = [
          ["key": "sounds.volume", "title": "Volume", "type": "int", "value": 55, "min": 0, "max": 100, "step": 5, "unit": "%"],
          ["key": "sounds.quiet", "title": "Quiet hours", "type": "bool", "value": true, "help": "Nothing plays between 22:00 and 07:00"],
          ["key": "sounds.voice", "title": "Driving voice", "type": "choice", "value": "turbine", "choices": ["Off", "Turbine", "Warp", "Engine", "Choir"].map { ["value": $0.lowercased(), "name": $0] as Row }],
          ["key": "sounds.key", "title": "Key alarm", "type": "bool", "value": true, "blocked": "Set a key first"],
        ]
      default:
        out = [
          ["key": id + ".on", "title": "Switched on", "type": "bool", "value": id != "faceid"],
          ["key": id + ".delay", "title": "Delay", "type": "int", "value": 3, "min": 0, "max": 20, "step": 1, "unit": "s"],
        ]
      }
      for i in out.indices { if let set = values[out[i].str("key")] { out[i]["value"] = set } }
      return out
    }

    // MARK: seats

    private var seats: Row {
      let axes: [(String, String, String, Int, Int)] = [
        ("slide", "seat", "Forward / back", 0, 30), ("backrest", "seat", "Backrest", 0, 100), ("height", "seat", "Height", 0, 5), ("cushion", "seat", "Cushion tilt", 0, 5),
        ("left_mirror_h", "left_mirror", "Sideways", 0, 100), ("left_mirror_v", "left_mirror", "Up / down", 0, 100),
        ("right_mirror_h", "right_mirror", "Sideways", 0, 100), ("right_mirror_v", "right_mirror", "Up / down", 0, 100),
      ]
      func values(_ all: [Double]) -> [Row] { zip(axes, all).map { ["axis": $0.0, "value": $1] as Row } }
      func seat(_ id: Int, _ name: String, _ days: Int, _ matches: Bool, _ all: [Double]) -> Row {
        ["seat": id, "name": names[id] ?? name, "savedAt": now - days * 86_400_000, "matches": matches, "summary": "", "axes": values(all)]
      }
      return [
        "seats": [
          seat(1, "Everyday", 40, false, [14, 78, 2.5, 2, 40, 55, 62, 50]), seat(2, "Tall driver", 12, false, [25, 66, 0.5, 3.5, 30, 60, 70, 58]),
          seat(3, "Rest", 3, true, [28, 22, 1, 4.5, 40, 55, 62, 50]),
        ],
        "position": ["axes": values([28, 22, 1, 4.5, 40, 55, 62, 50]), "gear": 1] as Row,
        "axes": axes.map { ["axis": $0.0, "part": $0.1, "label": $0.2, "min": $0.3, "max": $0.4] as Row },
      ]
    }
  }
#endif
