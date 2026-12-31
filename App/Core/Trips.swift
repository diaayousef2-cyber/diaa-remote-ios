import Foundation

// The car's trips as this app holds them. Every sum is the car's own, over all trips of the period: nothing
// is added up here, and what is missing stays missing.

enum TripLimit { static let bars = 400, days = 400, rows = 200, moments = 1200, events = 100, few = 12 }

/// What a chart can show of a period.
enum TripMetric: String, CaseIterable, Identifiable {
  case distance, power, fuel, cost, time
  var id: String { rawValue }

  func value(_ sums: TripSums) -> Double? {
    switch self {
    case .distance: return sums.km
    case .power: return sums.kwh
    case .fuel: return sums.fuel
    case .cost: return sums.cost
    case .time: return Double(sums.moving) / 3_600_000
    }
  }
}

/// The sums of a period or of a day.
struct TripSums: Equatable {
  var drives = 0, parked = 0
  var live = false
  var km = 0.0, evKm = 0.0
  var kwh: Double?, fuel: Double?, battery: Double?
  var cost: Double?, kwhCost: Double?, fuelCost: Double?
  /// Trips without a price.
  var uncosted = 0
  var kwhPer100: Double?, fuelPer100: Double?, costPer100: Double?
  /// Milliseconds.
  var moving = 0, duration = 0, stood = 0
  var speed: Double?, stoodKwh: Double?, stoodFuel: Double?

  init() {}
  init(_ row: Row) {
    drives = max(0, row.int("drives"))
    parked = max(0, row.int("parked"))
    live = row.flag("live")
    km = max(0, row.num("km") ?? 0)
    evKm = min(km, max(0, row.num("evKm") ?? 0))
    kwh = row.num("kwh")
    fuel = row.num("fuel")
    battery = row.num("battery")
    cost = row.num("cost")
    kwhCost = row.num("kwhCost")
    fuelCost = row.num("fuelCost")
    uncosted = max(0, row.int("uncosted"))
    kwhPer100 = row.num("kwhPer100")
    fuelPer100 = row.num("fuelPer100")
    costPer100 = row.num("costPer100")
    moving = max(0, row.int("moving"))
    duration = max(0, row.int("duration"))
    stood = max(0, row.int("stood"))
    speed = row.num("speed")
    stoodKwh = row.num("stoodKwh")
    stoodFuel = row.num("stoodFuel")
  }

  /// The part driven with the engine off; nil without a way.
  var electric: Double? { km > 0 ? evKm / km : nil }
}

/// One entry per bar or per day in every list.
struct TripColumns: Equatable {
  let keys: [String]
  let drives: [Int], parked: [Int]
  let km: [Double], evKm: [Double]
  let kwh: [Double?], fuel: [Double?], cost: [Double?]
  let moving: [Int]

  init(_ row: Row, keys name: String, most: Int) {
    keys = Array(row.texts(name).prefix(most))
    let count = keys.count
    func list(_ key: String) -> [Double?] {
      let all = (row[key] as? [Any]) ?? []
      return (0..<count).map { $0 < all.count ? ["v": all[$0]].num("v") : nil }
    }
    func whole(_ key: String) -> [Int] { list(key).map { Int(min(1e15, max(0, $0 ?? 0))) } }
    drives = whole("drives")
    parked = whole("parked")
    km = list("km").map { max(0, $0 ?? 0) }
    evKm = zip(list("evKm"), km).map { min($1, max(0, $0 ?? 0)) }
    kwh = list("kwh")
    fuel = list("fuel")
    cost = list("cost")
    moving = whole("moving")
  }

  func values(_ metric: TripMetric) -> [Double?] {
    switch metric {
    case .distance: return km
    case .power: return kwh
    case .fuel: return fuel
    case .cost: return cost
    case .time: return moving.map { Double($0) / 3_600_000 }
    }
  }

  func sums(_ i: Int) -> TripSums {
    var sums = TripSums()
    guard keys.indices.contains(i) else { return sums }
    sums.drives = drives[i]
    sums.parked = parked[i]
    sums.km = km[i]
    sums.evKm = evKm[i]
    sums.kwh = kwh[i]
    sums.fuel = fuel[i]
    sums.cost = cost[i]
    sums.moving = moving[i]
    return sums
  }
}

/// Everything about a period.
struct TripStats {
  enum Unit: String { case hour, day, week, month, year }
  struct Best: Identifiable, Equatable {
    /// longest, thriftiest, cheapest or costliest
    let id: String
    let value: Double
    let trip: Int
    let start: Date
    let km: Double?
    let from: String, to: String
  }
  struct Way: Identifiable, Equatable {
    let id: Int
    let km: Double
    let from: String, to: String
    let trips: Int
    let moving: Int
    let kwhPer100: Double?, fuelPer100: Double?, cost: Double?
    let last: Int
    let best: Int?
  }

  let from: TripDay, to: TripDay, today: TripDay
  /// 1 Monday to 7 Sunday.
  let weekStart: Int
  let zone: TimeZone
  let first: TripDay?, last: TripDay?
  let currency: String
  let totals: TripSums
  let before: (from: TripDay, to: TripDay, sums: TripSums)?
  let unit: Unit
  let bars: TripColumns
  let records: [Best]
  let ways: [Way]

  init?(_ row: Row) {
    guard let from = TripDay(row.str("from")), let to = TripDay(row.str("to")), from <= to else { return nil }
    self.from = from
    self.to = to
    today = TripDay(row.str("today")) ?? to
    weekStart = (1...7).contains(row.int("weekStart")) ? row.int("weekStart") : 1
    zone = TimeZone(identifier: row.str("zone")) ?? .current
    first = TripDay(row.str("firstDay"))
    last = TripDay(row.str("lastDay"))
    currency = String(row.str("currency").prefix(12))
    totals = TripSums(row.obj("totals"))
    let earlier = row.obj("before")
    if let a = TripDay(earlier.str("from")), let b = TripDay(earlier.str("to")), a <= b { before = (a, b, TripSums(earlier)) } else { before = nil }
    let chart = row.obj("bars")
    unit = Unit(rawValue: chart.str("unit")) ?? .day
    bars = TripColumns(chart, keys: "starts", most: TripLimit.bars)
    var seen = Set<String>()
    records = row.rows("records").compactMap { one in
      let kind = one.str("kind"), trip = one.obj("trip")
      guard ["longest", "thriftiest", "cheapest", "costliest"].contains(kind), seen.insert(kind).inserted, let value = one.num("value"), trip.int("id") > 0
      else { return nil }
      return Best(
        id: kind, value: value, trip: trip.int("id"), start: Date(timeIntervalSince1970: (trip.num("start") ?? 0) / 1000), km: trip.num("km"),
        from: trip.str("from"), to: trip.str("to"))
    }
    ways = row.rows("routes").prefix(TripLimit.few).enumerated().compactMap { i, one in
      guard one.int("last") > 0, one.int("trips") > 1 else { return nil }
      return Way(
        id: i, km: max(0, one.num("km") ?? 0), from: one.str("from"), to: one.str("to"), trips: one.int("trips"), moving: max(0, one.int("moving")),
        kwhPer100: one.num("kwhPer100"), fuelPer100: one.num("fuelPer100"), cost: one.num("cost"), last: one.int("last"), best: one.whole("best"))
    }
  }

  /// How far this period is above (or below) the one before, as a part of it.
  func change(_ metric: TripMetric) -> Double? {
    guard let before, let now = metric.value(totals), let then = metric.value(before.sums), then > 0 else { return nil }
    return now / then - 1
  }

  /// The days of a bar, both included; nil for the hours of a single day.
  func days(of bar: Int) -> (from: TripDay, to: TripDay)? {
    guard unit != .hour, bars.keys.indices.contains(bar), let start = TripDay(bars.keys[bar]) else { return nil }
    let next = bar + 1 < bars.keys.count ? TripDay(bars.keys[bar + 1]).map { $0 - 1 } : to
    return (start, max(start, min(next ?? to, to)))
  }

  /// To open a bar: its month, week or day.
  func query(of bar: Int) -> TripQuery? {
    guard let days = days(of: bar) else { return nil }
    switch unit {
    case .year: return days.from.parts.month == 1 && days.from.parts.day == 1 ? TripQuery(.year, day: days.from) : TripQuery(from: days.from, to: days.to)
    case .month: return days.from.parts.day == 1 ? TripQuery(.month, day: days.from) : TripQuery(from: days.from, to: days.to)
    default: return TripQuery(from: days.from, to: days.to)
    }
  }

  /// The mean of the bars that have a value and are not in the future.
  func average(_ metric: TripMetric) -> Double? {
    let known = zip(bars.keys, bars.values(metric)).filter { TripDay(String($0.0.prefix(10))).map { $0 <= today } ?? true }.compactMap(\.1).filter { $0 != 0 }
    return known.count > 1 ? known.reduce(0, +) / Double(known.count) : nil
  }
}

// MARK: - A trip

struct Trip: Identifiable {
  let row: Row
  let id: Int
  let day: TripDay?
  let start: Date, end: Date
  /// Milliseconds.
  let duration: Int, moving: Int
  let km: Double?, evKm: Double?, kwh: Double?, fuel: Double?
  let kwhPer100: Double?, fuelPer100: Double?
  let cost: Double?, costPer100: Double?
  let currency: String
  let from: String, to: String
  let parked: Bool
  let socStart: Double?, socEnd: Double?
  /// x and y from 0 to 100, y down; empty when the car has no positions.
  let outline: [Int]

  init(_ row: Row) {
    self.row = row
    id = row.int("id")
    start = Date(timeIntervalSince1970: (row.num("start") ?? 0) / 1000)
    end = Date(timeIntervalSince1970: (row.num("end") ?? 0) / 1000)
    day = TripDay(row.str("day"))
    duration = max(0, row.int("duration"))
    moving = max(0, row.int("moving"))
    km = row.num("km")
    evKm = row.num("evKm")
    kwh = row.num("kwh")
    fuel = row.num("fuel")
    kwhPer100 = row.num("kwhPer100")
    fuelPer100 = row.num("fuelPer100")
    cost = row.num("cost")
    costPer100 = row.num("costPer100")
    currency = row.str("currency")
    from = row.str("from")
    to = row.str("to")
    parked = row.flag("parked")
    socStart = row.num("socStart")
    socEnd = row.num("socEnd")
    let line = row.ints("outline").prefix(400).map { min(100, max(0, $0)) }
    outline = line.count >= 4 && line.count.isMultiple(of: 2) ? line : []
  }

  /// The part driven with the engine off.
  var electric: Double? {
    guard !parked, let km, km > 0, let evKm else { return nil }
    return min(1, max(0, evKm / km))
  }

  var title: String { parked ? (from.isEmpty ? "Parked" : "Parked at " + from) : Trip.way(from, to) }

  static func way(_ from: String, _ to: String) -> String {
    if from.isEmpty && to.isEmpty { return "Drive" }
    if from == to { return "Round trip from " + from }
    if to.isEmpty { return "From " + from }
    if from.isEmpty { return "To " + to }
    return from + " to " + to
  }
}

/// What was measured along a trip: moments with everything known then.
struct TripTrack {
  struct Event: Identifiable, Equatable {
    enum Kind: String { case refuel, charge, stop }
    let id: Int
    let kind: Kind
    let at: Date
    /// While parked before the trip.
    let before: Bool
    let duration: Int
    let from: Double?, to: Double?, kwh: Double?, fuel: Double?
    /// Degrees; nil without a position.
    let lat: Double?, lon: Double?
  }
  enum Curve: String, CaseIterable, Identifiable {
    case speed, height, use, battery
    var id: String { rawValue }
  }

  let trip: Int
  let live: Bool
  /// Seconds since the start, never going back.
  let t: [Double]
  let km: [Double]
  let speed: [Double?], soc: [Double?], height: [Double?], kwh: [Double?], fuel: [Double?], use: [Double?]
  let engine: [Bool]
  /// Degrees; nil without a position.
  let lat: [Double?], lon: [Double?]
  let events: [Event]
  /// 0 to 1 for each moment: along the way, or along time for a car that stayed.
  let place: [Double]
  let alongWay: Bool

  init?(_ row: Row) {
    func list(_ key: String, _ count: Int) -> [Double?] {
      let all = (row[key] as? [Any]) ?? []
      return (0..<count).map { $0 < all.count ? ["v": all[$0]].num("v") : nil }
    }
    let count = min(TripLimit.moments, (row["t"] as? [Any])?.count ?? 0)
    guard count > 1 else { return nil }
    /// Gaps keep the last value, and nothing goes back.
    func rising(_ values: [Double?]) -> [Double] {
      var last = 0.0
      return values.map {
        last = max(last, $0 ?? last)
        return last
      }
    }
    trip = row.int("trip")
    live = row.flag("live")
    t = rising(list("t", count))
    km = rising(list("km", count))
    speed = list("speed", count)
    soc = list("soc", count)
    height = list("height", count)
    kwh = list("kwh", count)
    fuel = list("fuel", count)
    use = list("use", count)
    engine = list("engine", count).map { ($0 ?? 0) > 0 }
    let a = list("lat", count).map { $0.flatMap { abs($0) <= 90_000_000 ? $0 / 1_000_000 : nil } }
    let b = list("lon", count).map { $0.flatMap { abs($0) <= 180_000_000 ? $0 / 1_000_000 : nil } }
    lat = zip(a, b).map { $1 == nil ? nil : $0 }
    lon = zip(a, b).map { $0 == nil ? nil : $1 }
    alongWay = km[count - 1] - km[0] >= 0.2
    // The car counts its way in steps of 0.1 km; between them the speed says how far it came.
    var driven = [0.0]
    for i in 1..<count {
      let pace = (max(0, speed[i - 1] ?? 0) + max(0, speed[i] ?? speed[i - 1] ?? 0)) / 2
      driven.append(driven[i - 1] + min(400, pace) * (t[i] - t[i - 1]) / 3600)
    }
    let axis = !alongWay ? t : driven[count - 1] >= 0.1 ? driven : km
    let first = axis[0], span = axis[count - 1] - first
    guard span > 0, span.isFinite else { return nil }
    place = axis.map { min(1, max(0, ($0 - first) / span)) }
    events = row.rows("events").prefix(TripLimit.events).enumerated().compactMap { i, one in
      Event.Kind(rawValue: one.str("kind")).map {
        Event(
          id: i, kind: $0, at: Date(timeIntervalSince1970: (one.num("at") ?? 0) / 1000), before: one.flag("before"), duration: max(0, one.int("duration")),
          from: one.num("from"), to: one.num("to"), kwh: one.num("kwh"), fuel: one.num("fuel"),
          lat: one.num("lat").flatMap { abs($0) <= 90_000_000 ? $0 / 1_000_000 : nil }, lon: one.num("lon").flatMap { abs($0) <= 180_000_000 ? $0 / 1_000_000 : nil })
      }
    }
  }

  var count: Int { t.count }

  func values(_ curve: Curve) -> [Double?] {
    switch curve {
    case .speed: return speed
    case .height: return height
    case .use: return use
    case .battery: return soc
    }
  }

  /// A curve with something to draw.
  func has(_ curve: Curve) -> Bool { values(curve).lazy.compactMap { $0 }.prefix(2).count == 2 }

  /// The moment nearest to a place from 0 to 1.
  func index(at part: Double) -> Int {
    let goal = min(1, max(0, part))
    var low = 0, high = place.count - 1
    while low < high {
      let middle = (low + high) / 2
      if place[middle] < goal { low = middle + 1 } else { high = middle }
    }
    return low > 0 && goal - place[low - 1] < place[low] - goal ? low - 1 : low
  }

  /// Where on the axis a time since the start lies.
  func place(after seconds: Double) -> Double {
    guard let i = t.firstIndex(where: { $0 >= seconds }) else { return 1 }
    return place[i]
  }

  /// Between two moments, for a mark that glides.
  func position(at part: Double) -> (lat: Double, lon: Double, heading: Double)? {
    let goal = min(1, max(0, part)), near = index(at: goal)
    let a = place[near] > goal ? near - 1 : near, b = min(count - 1, a + 1)
    guard a >= 0, let lat1 = lat[a], let lon1 = lon[a] else { return lat[near].flatMap { y in lon[near].map { (y, $0, 0) } } }
    guard b > a, let lat2 = lat[b], let lon2 = lon[b], abs(lon2 - lon1) < 180 else { return (lat1, lon1, 0) }
    let f = place[b] > place[a] ? min(1, max(0, (goal - place[a]) / (place[b] - place[a]))) : 0
    let east = (lon2 - lon1) * cos(lat1 * .pi / 180), degrees = atan2(east, lat2 - lat1) * 180 / .pi
    return (lat1 + (lat2 - lat1) * f, lon1 + (lon2 - lon1) * f, degrees < 0 ? degrees + 360 : degrees)
  }

  // MARK: colours

  enum Shade: String, CaseIterable, Identifiable {
    case speed, use, height
    var id: String { rawValue }
  }

  /// From where to where the shades run: fixed for speed and use, so that trips compare; the way's own for height.
  func scale(_ shade: Shade) -> ClosedRange<Double>? {
    switch shade {
    case .speed: return speed.contains { $0 != nil } ? 0...130 : nil
    case .use: return use.contains { $0 != nil } ? 5...35 : nil
    case .height:
      let known = height.compactMap { $0 }
      guard let low = known.min(), let high = known.max(), high - low >= 5 else { return nil }
      return low...high
    }
  }

  /// How strong each moment is on that scale, 0 to 1; nil where it is not known.
  func tones(_ shade: Shade) -> [Double?] {
    guard let scale = scale(shade) else { return [Double?](repeating: nil, count: count) }
    let values: [Double?] = shade == .speed ? speed : shade == .use ? use : height
    return values.map { $0.map { min(1, max(0, ($0 - scale.lowerBound) / (scale.upperBound - scale.lowerBound))) } }
  }

  /// Moments with a position, one after the other: each run is a line on the map.
  var lines: [Range<Int>] {
    var out = [Range<Int>](), from: Int?
    for i in 0...count {
      if i < count, lat[i] != nil {
        if from == nil { from = i }
      } else if let start = from {
        if i - start > 1 { out.append(start..<i) }
        from = nil
      }
    }
    return out
  }
}
