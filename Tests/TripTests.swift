import Foundation

/// JSON as it would come over the link: whole numbers as Int.
private func plain(_ value: Any) -> Any {
  if let row = value as? [String: Any] { return row.mapValues(plain) }
  if let list = value as? [Any] { return list.map(plain) }
  if let number = value as? NSNumber, !(value is String) {
    if CFLike.isBool(number) { return number.boolValue }
    let decimal = number.doubleValue
    return decimal == decimal.rounded() && abs(decimal) < 9e15 ? Int(decimal) as Any : decimal
  }
  return value
}

private enum CFLike {
  static func isBool(_ number: NSNumber) -> Bool { String(cString: number.objCType) == "c" }
}

func tripTests() {
  days()
  vectors()
  tracks()
  broken()
  demo()
}

private func days() {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: "UTC")!
  var dice = Dice(state: 5)
  for _ in 0..<3000 {
    let number = Int.random(in: 10_957...47_846, using: &dice), day = TripDay(number)
    let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: Date(timeIntervalSince1970: Double(number) * 86_400))
    equal([day.parts.year, day.parts.month, day.parts.day], [parts.year!, parts.month!, parts.day!])
    equal(day.weekday, (parts.weekday! + 5) % 7 + 1)
    equal(TripDay(day.text), day)
    let start = Int.random(in: 1...7, using: &dice), week = day.week(from: start)
    check(week.weekday == start && week <= day && day.number - week.number < 7)
    let by = Int.random(in: -30...30, using: &dice), month = day.month(by)
    check(month.parts.day == 1 && month.month(-by) == day.month())
  }
  for text in ["2026-02-29", "2026-13-01", "1999-01-01", "2026-1-01", "2026-01-32", "", "2026-01-1x", "26-01-01"] { check(TripDay(text) == nil, text) }
  let from = TripDay("2026-03-01")!, to = TripDay("2026-03-31")!
  equal(TripQuery(.month).moved(1, from: from, to: to), TripQuery(.month, day: TripDay("2026-04-01")))
  equal(TripQuery(.month).moved(-1, from: from, to: to), TripQuery(.month, day: TripDay("2026-02-28")))
  equal(TripQuery(from: to, to: from).moved(1, from: from, to: to), TripQuery(from: TripDay("2026-04-01")!, to: TripDay("2026-05-01")!))
  equal(TripQuery(.all).moved(1, from: from, to: to), nil)
}

private func vectors() {
  let file = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "Tests/Vectors/trips.json"))) as! [String: Any]
  let cases = (file["cases"] as! [[String: Any]]).map { (plain($0["request"]!) as! Row, plain($0["answer"]!) as! Row) }
  check(cases.count > 10)
  for (request, answer) in cases {
    switch request.str("type") {
    case "trips.stats":
      guard let stats = TripStats(answer) else {
        check(false, "\(request)")
        continue
      }
      // The request this app would send for it.
      var query = TripQuery(TripQuery.Kind(rawValue: request.str("period"))!, day: TripDay(request.str("day")))
      if query.kind == .custom { query = TripQuery(from: TripDay(request.str("from"))!, to: TripDay(request.str("to"))!) }
      check(same(query.row, request.filter { $0.key != "type" }), "\(query.row)")
      equal(stats.bars.keys.count, answer.obj("bars").texts("starts").count)
      // Its bars add up to its totals, and nothing unknown becomes 0.
      for metric in [TripMetric.distance, .power, .fuel, .cost] {
        let bars = stats.bars.values(metric).compactMap { $0 }, whole = metric.value(stats.totals)
        if metric != .distance { equal(whole == nil, bars.isEmpty) }
        if let whole { check(abs(bars.reduce(0, +) - whole) < 0.02 * Double(max(1, bars.count)), "\(metric)") }
      }
      equal(stats.before != nil, query.kind != .all)
      for i in stats.bars.keys.indices {
        if let days = stats.days(of: i) { check(days.from >= stats.from && days.to <= stats.to && days.from <= days.to) } else { equal(stats.unit, .hour) }
      }
      // The bars cover every day of the period, once.
      if stats.unit != .hour {
        let all = stats.bars.keys.indices.compactMap(stats.days)
        equal(all.reduce(0) { $0 + $1.to.number - $1.from.number + 1 }, stats.to.number - stats.from.number + 1)
      }
    case "trips.days": equal(TripColumns(answer, keys: "days", most: 400).keys.count, answer.texts("days").count)
    case "trips.list":
      let trips = answer.rows("rows").map(Trip.init), known = Set(TripColumns(answer.obj("days"), keys: "days", most: 400).keys)
      check(trips.allSatisfy { $0.id > 0 && $0.day.map { known.contains($0.text) } == true && ($0.outline.isEmpty || $0.outline.count >= 4) })
    default:
      let track = TripTrack(answer)
      check(track != nil && track!.count == (answer["t"] as! [Any]).count && track!.alongWay)
    }
  }
}

private func tracks() {
  let track = TripTrack([
    "trip": 1, "t": [0, 10, 20, 30, 40], "km": [0, 1, 1, 3, 4], "lat": [10_000_000, 10_010_000, 10_010_000, NSNull(), 10_040_000],
    "lon": [20_000_000, 20_000_000, 20_000_000, NSNull(), 20_000_000], "height": [10, 10, 10, 10, 10],
  ])!
  equal(track.place, [0, 0.25, 0.25, 0.75, 1])
  equal([track.index(at: 0), track.index(at: 0.1), track.index(at: 0.2), track.index(at: 0.9), track.index(at: 2)], [0, 0, 1, 4, 4])
  check(abs((track.position(at: 0.125)?.lat ?? 0) - 10.005) < 1e-6)
  equal(track.position(at: 0.125)?.heading, 0)
  // The gap ends a line.
  let fast = TripTrack([
    "t": [0, 60, 120, 180, 240], "km": [0, 1, 1, 3, 4], "lat": [10_000_000, 10_010_000, 10_010_000, NSNull(), 10_040_000],
    "lon": [20_000_000, 20_000_000, 20_000_000, NSNull(), 20_000_000], "speed": [0, 70, 0, 100, 0],
  ])!
  // Between two steps of its counter the speed says how far the car came.
  equal(fast.place.map { ($0 * 100).rounded() }, [0, 21, 41, 71, 100])
  equal(fast.lines, [0..<3])
  equal(fast.tones(.speed).map { $0.map { ($0 * 130).rounded() } }, [0, 70, 0, 100, 0])
  check(track.scale(.height) == nil && track.tones(.height).allSatisfy { $0 == nil })
  check(!track.has(.battery) && fast.has(.speed))
  check(TripTrack(["t": [0], "km": [0]]) == nil && TripTrack(["t": [5, 5], "km": [0, 0]]) == nil && TripTrack([:]) == nil)
  // A car that stayed: along time.
  equal(TripTrack(["t": [0, 50, 100], "km": [0, 0, 0]])?.place, [0, 0.5, 1])
}

/// Whatever comes, what is made of it can be shown.
private func broken() {
  var dice = Dice(state: 21)
  let junk: [Any] = [NSNull(), -1, 0, 7, 1e300, -5.5, true, "x", "2026-01-01", Int.max, Int.min, [Any](), [1, "a", NSNull()] as [Any], Row()]
  func spoil(_ value: Any) -> Any {
    if Int.random(in: 0..<14, using: &dice) == 0 { return junk.randomElement(using: &dice)! }
    if let row = value as? Row { return row.mapValues(spoil) }
    if let list = value as? [Any] { return list.map(spoil) }
    return value
  }
  let far = DemoTrips.all.first { ($0.num("km") ?? 0) > 100 }!.int("id")
  let stats = DemoTrips.answer("trips.stats", ["period": "month"])!, track = DemoTrips.answer("trips.track", ["trip": far])!
  let list = DemoTrips.answer("trips.list", ["period": "all"])!
  for _ in 0..<800 {
    if let made = TripStats(spoil(stats) as? Row ?? [:]) {
      check(made.from <= made.to && (made.totals.electric.map { (0...1).contains($0) } ?? true))
      for metric in TripMetric.allCases {
        equal(made.bars.values(metric).count, made.bars.keys.count)
        _ = (made.change(metric), made.average(metric))
      }
      for i in made.bars.keys.indices { _ = (made.query(of: i), made.bars.sums(i)) }
    }
    if let made = TripTrack(spoil(track) as? Row ?? [:]) {
      check(made.place.allSatisfy { (0...1).contains($0) } && zip(made.place, made.place.dropFirst()).allSatisfy { $0 <= $1 })
      for shade in TripTrack.Shade.allCases { check(made.tones(shade).count == made.count && made.tones(shade).allSatisfy { $0.map { (0...1).contains($0) } ?? true }) }
      check(made.lines.allSatisfy { $0.count > 1 && $0.allSatisfy { made.lat[$0] != nil && made.lon[$0] != nil } })
      for part in stride(from: -0.1, through: 1.1, by: 0.1) {
        check((0..<made.count).contains(made.index(at: part)))
        if let at = made.position(at: part) { check(abs(at.lat) <= 90 && abs(at.lon) <= 180 && (0...360).contains(at.heading)) }
      }
    }
    for row in (spoil(list) as? Row ?? [:]).rows("rows") { _ = Trip(row).title }
  }
}

/// The demo car keeps the protocol's own rules.
private func demo() {
  for query in [TripQuery(.week), TripQuery(.month), TripQuery(.year), TripQuery(.all), TripQuery(from: TripDay.of(Date()) - 60, to: TripDay.of(Date()) - 3)] {
    let stats = TripStats(DemoTrips.answer("trips.stats", query.row)!)!
    check(abs(stats.bars.km.reduce(0, +) - stats.totals.km) < 1 && stats.bars.drives.reduce(0, +) == stats.totals.drives)
    var rows = [Trip](), next: String?
    repeat {
      let page = DemoTrips.answer("trips.list", query.row.merging(next.map { ["before": $0] } ?? [:]) { $1 })!
      rows += page.rows("rows").map(Trip.init)
      next = page["next"] as? String
    } while next != nil
    equal(rows.filter { !$0.parked }.count, stats.totals.drives)
    equal(Set(rows.map(\.id)).count, rows.count)
  }
}
