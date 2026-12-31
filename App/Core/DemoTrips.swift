#if DEBUG
  import Foundation

  /// Invented drives of the last half year, and what the car says about any period of them.
  enum DemoTrips {
    private static let minute = 60_000, hour = 3_600_000
    private struct Way {
      let from: String, to: String
      let km: Double, bend: Double
    }
    private static let ways = [
      Way(from: "Home", to: "Office", km: 18.4, bend: 0.5), Way(from: "Office", to: "Home", km: 19.1, bend: -0.6),
      Way(from: "Home", to: "Mall", km: 7.2, bend: 1.3), Way(from: "Mall", to: "Home", km: 6.9, bend: -1.1),
      Way(from: "Home", to: "Beach", km: 142.6, bend: 0.9), Way(from: "Gym", to: "", km: 3.4, bend: 2.0),
    ]
    private static let zone = TimeZone.current
    private static var now: Int { Int(Date().timeIntervalSince1970 * 1000) }

    static func tenth(_ v: Double) -> Double { (v * 10).rounded() / 10 }
    private static func cent(_ v: Double) -> Double { (v * 100).rounded() / 100 }

    /// x and y from 0 to 100, y down, both ends on the edge of the square.
    private static func outline(_ way: Way) -> [Int] {
      var points = [(Double, Double)]()
      for i in 0..<30 {
        let t = Double(i) / 29
        let x: Double = t * 1.2 + 0.18 * sin(t * 9 * way.bend), y: Double = way.bend * sin(t * 3.4) + 0.12 * cos(t * 14)
        points.append((x, y))
      }
      let xs = points.map(\.0), ys = points.map(\.1), left = xs.min()!, top = ys.min()!
      let size = max(xs.max()! - left, ys.max()! - top), padX = (size - (xs.max()! - left)) / 2, padY = (size - (ys.max()! - top)) / 2
      return points.flatMap { point -> [Int] in
        let x: Double = (point.0 - left + padX) / size * 100, y: Double = (point.1 - top + padY) / size * 100
        return [Int(x.rounded()), Int(y.rounded())]
      }
    }

    /// Two to four drives on most days, newest first, with parked time between.
    static let all: [Row] = {
      var rows = [Row]()
      var id = 400
      let today = TripDay.of(Date(), zone), midnight = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 * 1000)
      for back in 0..<190 where back % 7 != 5 {
        let pairs = back % 6 == 3 ? [4] : back % 3 == 0 ? [3, 2, 1, 0] : [1, 0]
        for (n, w) in pairs.enumerated() {
          let way = ways[w], heavy = 1 + 0.35 * sin(Double(back * 3 + n)), far = way.km > 100
          let ev = tenth(far ? 88 : way.km), kwh = cent(ev * 0.165 * heavy), fuel = far ? cent((way.km - ev) * 0.062) : 0
          let length = Int(way.km * (far ? 0.8 : 1.7)) * minute + 4 * minute, moving = length * 86 / 100
          let begin: Int = midnight - back * 24 * hour + (18 - n * 3) * hour + (back % 5) * 7 * minute
          // Of today only what is over.
          guard begin + length < now else { continue }
          let soc = 86 - n * 9, power = cent(kwh * 0.3), petrol = cent(fuel * 2.9)
          var drive: Row = [
            "id": id, "day": (today - back).text, "start": begin, "end": begin + length, "duration": length, "moving": moving, "km": way.km, "evKm": ev,
          ]
          drive.merge(["kwh": kwh, "fuel": fuel, "kwhPer100": tenth(kwh / ev * 100), "fuelPer100": tenth(fuel / way.km * 100), "cost": cent(power + petrol)]) { $1 }
          drive.merge(["kwhCost": power, "fuelCost": petrol, "costPer100": cent((power + petrol) / way.km * 100), "currency": "AED", "parked": false]) { $1 }
          drive.merge(["socStart": soc, "socEnd": max(9, soc - Int(kwh * 2.4)), "from": way.from, "to": way.to, "outline": outline(way)]) { $1 }
          rows.append(drive)
          id -= 1
          if n == 0 && pairs.count > 1 {
            var stood: Row = ["id": id, "day": (today - back).text, "start": begin - 2 * hour, "end": begin - hour, "duration": hour, "moving": 0, "km": 0, "evKm": 0]
            stood.merge(["kwh": 0.4, "fuel": 0, "kwhPer100": NSNull(), "fuelPer100": NSNull(), "cost": 0.12, "kwhCost": 0.12, "fuelCost": 0]) { $1 }
            stood.merge(["costPer100": NSNull(), "currency": "AED", "parked": true, "socStart": soc, "socEnd": soc - 1, "from": ways[pairs[n + 1]].to, "to": ""]) { $1 }
            rows.append(stood)
            id -= 1
          }
        }
      }
      return rows
    }()

    private static func day(_ row: Row) -> TripDay { TripDay(row.str("day"))! }

    static func answer(_ type: String, _ request: Row) -> Row? {
      if type == "trips.detail" { return detail(request.int("trip")) }
      if type == "trips.track" { return track(request.int("trip")) }
      let today = TripDay.of(Date(), zone), first = all.last.map(day) ?? today
      guard let (from, to) = span(request, today, first) else { return nil }
      let rows = all.filter { (from...to).contains(day($0)) }
      switch type {
      case "trips.stats":
        let last: Any = all.first.map { day($0).text } ?? NSNull()
        var out: Row = ["period": request.str("period"), "from": from.text, "to": to.text, "today": today.text, "zone": zone.identifier, "weekStart": 1]
        out.merge(["firstDay": first.text, "lastDay": last, "currency": "AED", "totals": sums(rows).merging(["live": DemoCar.arguments.contains("-drive")]) { $1 }, "bars": bars(rows, from, to)]) { $1 }
        out.merge(["records": records(rows), "routes": routes(rows)]) { $1 }
        if request.str("period") != "all", from > first {
          let length = min(to, today).number - from.number + 1, before = (from - (to.number - from.number + 1))
          let start = request.str("period") == "month" ? from.month(-1) : request.str("period") == "year" ? TripDay(from.parts.year - 1, 1, 1) : before
          let end = min(from - 1, start + (length - 1))
          out["before"] = sums(all.filter { (start...end).contains(day($0)) }).merging(["from": start.text, "to": end.text]) { $1 }
        }
        return out
      case "trips.days":
        let days = Array(Set(rows.map(day))).sorted(by: >)
        return columns(days.map { one in rows.filter { day($0) == one } }).merging(["days": days.map(\.text), "next": NSNull()]) { $1 }
      default:
        let before = Int(request.str("before").split(separator: ".").last ?? "") ?? .max
        let left = rows.filter { $0.int("id") < before }, page = Array(left.prefix(24)), days = Array(Set(page.map(day))).sorted(by: >)
        var out: Row = [
          "rows": page, "days": columns(days.map { one in rows.filter { day($0) == one } }).merging(["days": days.map(\.text)]) { $1 },
          "next": left.count > page.count ? "\(page.last!.int("start")).\(page.last!.int("id"))" : NSNull() as Any,
        ]
        if before == .max, DemoCar.arguments.contains("-drive"), (from...to).contains(today) {
          let going: Row = ["id": 900, "day": today.text, "start": now - 11 * minute, "end": now, "duration": 11 * minute, "moving": 9 * minute, "km": 8.3, "evKm": 8.3]
          out["live"] = going.merging(["kwh": 1.4, "fuel": 0, "from": "Home", "to": "", "parked": false, "currency": "AED", "socStart": 71, "socEnd": 66]) { $1 }
        }
        return out
      }
    }

    private static func span(_ request: Row, _ today: TripDay, _ first: TripDay) -> (TripDay, TripDay)? {
      let day = TripDay(request.str("day")) ?? today
      switch request.str("period") {
      case "week":
        let start = day.week(from: 1)
        return (start, start + 6)
      case "month": return (day.month(), day.month(1) - 1)
      case "year": return (TripDay(day.parts.year, 1, 1), TripDay(day.parts.year, 12, 31))
      case "custom":
        guard let from = TripDay(request.str("from")), let to = TripDay(request.str("to")), from <= to else { return nil }
        return (from, to)
      default: return (first, today)
      }
    }

    private static func total(_ rows: [Row], _ key: String) -> Double { rows.compactMap { $0.num(key) }.reduce(0, +) }

    private static func sums(_ rows: [Row]) -> Row {
      let drives = rows.filter { !$0.flag("parked") }, stood = rows.filter { $0.flag("parked") }
      let km = total(rows, "km"), ev = total(rows, "evKm"), kwh = total(rows, "kwh"), moving = total(rows, "moving")
      func some(_ v: Double) -> Any { rows.isEmpty ? NSNull() : cent(v) as Any }
      func per(_ sum: Double, _ way: Double) -> Any { way >= 1 ? cent(sum / way * 100) as Any : NSNull() }
      let pace: Any = moving > 0 ? (km / (moving / 3_600_000)).rounded() as Any : NSNull()
      var out: Row = ["drives": drives.count, "parked": stood.count, "live": false, "km": cent(km), "evKm": cent(ev), "kwh": some(kwh), "fuel": some(total(rows, "fuel"))]
      out.merge(["battery": some(kwh * 1.02), "cost": some(total(rows, "cost")), "kwhCost": some(total(rows, "kwhCost")), "fuelCost": some(total(rows, "fuelCost"))]) { $1 }
      out.merge(["uncosted": 0, "kwhPer100": per(kwh, ev), "fuelPer100": per(total(rows, "fuel"), km), "costPer100": per(total(rows, "cost"), km)]) { $1 }
      out.merge(["moving": Int(moving), "duration": Int(total(rows, "duration")), "speed": pace, "stood": Int(total(stood, "duration"))]) { $1 }
      out.merge(["stoodKwh": cent(total(stood, "kwh")), "stoodFuel": 0]) { $1 }
      return out
    }

    private static func columns(_ groups: [[Row]]) -> Row {
      let all = groups.map(sums)
      return Dictionary(uniqueKeysWithValues: ["drives", "parked", "km", "evKm", "kwh", "fuel", "cost", "moving"].map { key in (key, all.map { $0[key] ?? NSNull() } as [Any] as Any) })
    }

    private static func bars(_ rows: [Row], _ from: TripDay, _ to: TripDay) -> Row {
      let days = to.number - from.number + 1
      if days == 1 {
        let starts = (0..<24).map { from.text + String(format: "T%02d", $0) }
        let groups = (0..<24).map { h in rows.filter { Calendar.current.component(.hour, from: Date(timeIntervalSince1970: Double($0.int("start")) / 1000)) == h } }
        return columns(groups).merging(["unit": "hour", "starts": starts]) { $1 }
      }
      var starts = [from], unit = "day"
      func fill(_ next: (TripDay) -> TripDay) { while next(starts.last!) <= to { starts.append(next(starts.last!)) } }
      if days <= 45 { fill { $0 + 1 } } else if days <= 120 {
        unit = "week"
        fill { $0.week(from: 1) + 7 }
      } else {
        unit = "month"
        fill { $0.month(1) }
      }
      let groups = starts.enumerated().map { i, start in rows.filter { day($0) >= start && (i + 1 == starts.count || day($0) < starts[i + 1]) } }
      return columns(groups).merging(["unit": unit, "starts": starts.map(\.text)]) { $1 }
    }

    private static func records(_ rows: [Row]) -> [Row] {
      let drives = rows.filter { !$0.flag("parked") }
      guard drives.count >= 3 else { return [] }
      func one(_ kind: String, _ key: String, _ some: [Row], most: Bool) -> Row? {
        let sorted = some.sorted { ($0.num(key) ?? 0) < ($1.num(key) ?? 0) }
        guard let row = most ? sorted.last : sorted.first else { return nil }
        let trip: Row = ["id": row.int("id"), "start": row.int("start"), "km": row["km"] ?? 0, "from": row.str("from"), "to": row.str("to")]
        return ["kind": kind, "value": row[key] ?? 0, "trip": trip]
      }
      let long = drives.filter { ($0.num("km") ?? 0) >= 5 }
      return [
        one("longest", "km", drives, most: true), one("thriftiest", "kwhPer100", long, most: false), one("cheapest", "costPer100", long, most: false),
        one("costliest", "cost", drives, most: true),
      ].compactMap { $0 }
    }

    private static func routes(_ rows: [Row]) -> [Row] {
      let drives: [Row] = rows.filter { !$0.flag("parked") }
      let groups: [String: [Row]] = Dictionary(grouping: drives) { $0.str("from") + ">" + $0.str("to") }
      let ways: [[Row]] = groups.values.filter { $0.count > 1 }
      let sorted: [[Row]] = ways.sorted { a, b in a.count == b.count ? a[0].str("from") > b[0].str("from") : a.count > b.count }
      return sorted.prefix(8).map { group -> Row in
        let n = Double(group.count), sum = sums(group)
        let best: Row = group.min { ($0.num("costPer100") ?? 0) < ($1.num("costPer100") ?? 0) } ?? group[0]
        var out: Row = ["km": tenth(total(group, "km") / n), "from": group[0].str("from"), "to": group[0].str("to"), "trips": group.count]
        out.merge(["moving": Int(total(group, "moving") / n), "kwhPer100": sum["kwhPer100"]!, "fuelPer100": sum["fuelPer100"]!]) { $1 }
        out.merge(["cost": cent(total(group, "cost") / n), "last": group[0].int("id"), "best": best.int("id")]) { $1 }
        return out
      }
    }

    // MARK: one trip

    private static func route(_ row: Row) -> [Int] {
      let line = row.ints("outline")
      var out = [Int]()
      for i in stride(from: 0, to: line.count - 1, by: 2) {
        out.append(25_260_000 - line[i + 1] * 1_500)
        out.append(55_160_000 + line[i] * 1_700)
      }
      return out
    }

    private static func detail(_ id: Int) -> Row? {
      guard var row = all.first(where: { $0.int("id") == id }) else { return nil }
      let way = route(row), length = row.int("duration")
      row["routeE6"] = way.isEmpty ? [[Int]]() : [way]
      row["stopped"] = length - row.int("moving")
      row["maxSpeed"] = row.flag("parked") ? NSNull() as Any : 118
      row["climb"] = 42
      row["descent"] = 38
      row["note"] = ""
      row["editable"] = true
      return row
    }

    private static func track(_ id: Int) -> Row? {
      guard let row = all.first(where: { $0.int("id") == id }) else { return nil }
      let way = route(row), seconds = Double(row.int("duration")) / 1000, km = row.num("km") ?? 0, count = 200
      let soc = Double(row.int("socStart")), end = Double(row.int("socEnd")), kwh = row.num("kwh") ?? 0, ev = km > 0 ? (row.num("evKm") ?? 0) / km : 1
      func along(_ part: Double, _ axis: Int) -> Any {
        guard way.count >= 4 else { return NSNull() }
        let at = part * Double(way.count / 2 - 1), i = min(way.count / 2 - 2, Int(at)), f = at - Double(i)
        let a = Double(way[i * 2 + axis]), b = Double(way[i * 2 + 2 + axis])
        return Int((a + (b - a) * f).rounded())
      }
      let parts = (0..<count).map { Double($0) / Double(count - 1) }
      let start = row.int("start"), far = km > 100, burnt = row.num("fuel") ?? 0
      func speed(_ p: Double) -> Double {
        guard km > 0 else { return 0 }
        let swing: Double = 0.75 + 0.45 * sin(p * 21) + 0.25 * sin(p * 57), ends: Double = min(1, p * 14, (1 - p) * 14)
        return max(0, (far ? 96 : 48) * swing * ends).rounded()
      }
      func done(_ p: Double) -> Double { min(1, p / max(0.01, ev)) }
      func use(_ p: Double) -> Any {
        if p > ev || p < 0.03 { return NSNull() }
        let value: Double = 16 + 9 * sin(p * 17) + 5 * sin(p * 41)
        return tenth(value)
      }
      func height(_ p: Double) -> Int { Int(40 + 34 * sin(p * 5) + 9 * sin(p * 23)) }
      let middle = Int(soc * 0.6 + end * 0.4)
      var events: [Row] = [["kind": "stop", "at": start + row.int("duration") * 6 / 10, "before": false, "duration": 4 * minute, "from": middle, "to": middle, "kwh": 0.1, "fuel": 0]]
      if far { events.insert(["kind": "charge", "at": start - 3 * hour, "before": true, "duration": 2 * hour, "from": 41, "to": Int(soc), "kwh": NSNull(), "fuel": NSNull()], at: 0) }
      var out: Row = ["trip": id, "start": start, "live": false, "events": km == 0 ? [Row]() : events]
      out["t"] = parts.map { Int($0 * seconds) }
      out["km"] = parts.map { cent(km * $0) }
      out["lat"] = parts.map { along($0, 0) }
      out["lon"] = parts.map { along($0, 1) }
      out["speed"] = parts.map(speed)
      out["soc"] = parts.map { tenth(soc + (end - soc) * done($0)) }
      out["height"] = parts.map(height)
      out["kwh"] = parts.map { cent(kwh * done($0)) }
      out["fuel"] = parts.map { cent(burnt * max(0, $0 - ev) / max(0.01, 1 - ev)) }
      out["use"] = parts.map(use)
      out["engine"] = parts.map { $0 > ev ? 1 : 0 }
      return out
    }
  }
#endif
