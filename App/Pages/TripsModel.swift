import CoreLocation
import Observation
import SwiftUI

/// A trip with everything the car knows about it.
struct TripDetail {
  let trip: Trip
  /// Its way as recorded, before its curves are there.
  let route: TripRoute?
  let stopped: Int
  let maxSpeed: Double?, climb: Double?, descent: Double?
  let note: String
  let editable: Bool

  init(_ row: Row) {
    trip = Trip(row)
    route = TripRoute(row["routeE6"])
    stopped = max(0, row.int("stopped"))
    maxSpeed = row.num("maxSpeed")
    climb = row.num("climb")
    descent = row.num("descent")
    note = row.str("note")
    editable = row.flag("editable")
  }
}

/// The trips of the current car in the chosen period, kept while the app runs. Its sums are the car's own.
@MainActor @Observable final class TripsModel {
  static let shared = TripsModel()

  /// What a period's first answers held.
  private struct Known {
    var stats: TripStats
    var rows: [Trip]
    var days: [String: TripSums]
    var live: Trip?
    var next: String?
    let at: Date
  }

  /// The chosen period, and the one that is shown: the last one stays until the next is there.
  private(set) var query = TripQuery(.month)
  private(set) var shown: TripQuery?
  private(set) var stats: TripStats?
  private(set) var trips = [Trip]()
  /// The whole day's sums of every day with a loaded trip.
  private(set) var days = [String: TripSums]()
  private(set) var live: Trip?
  private(set) var state = LoadState.idle
  private(set) var moreState = LoadState.idle
  private(set) var canGoOn = false
  private(set) var details = [Int: TripDetail]()
  private(set) var tracks = [Int: TripTrack]()
  private(set) var places = [Row]()
  private(set) var placesState = LoadState.idle
  private(set) var range = Row()
  /// Kilometres of every day ever driven on, by the day's number: for the calendar.
  private(set) var calendar = [Int: Double]()

  @ObservationIgnored private var next: String?
  @ObservationIgnored private var car = ""
  @ObservationIgnored private var version = 0
  @ObservationIgnored private var asking: TripQuery?
  @ObservationIgnored private var known = [TripQuery: Known]()
  @ObservationIgnored private var order = [TripQuery]()
  private static let fresh = 60.0, kept = 10, keptTracks = 12

  private init() {}

  var currency: String { stats?.currency ?? "" }

  func use(_ session: Session) {
    let id = session.car?.id ?? ""
    guard id != car else { return }
    car = id
    version += 1
    asking = nil
    query = TripQuery(.month)
    shown = nil
    stats = nil
    trips = []
    days = [:]
    live = nil
    next = nil
    canGoOn = false
    details = [:]
    tracks = [:]
    places = []
    range = [:]
    calendar = [:]
    known = [:]
    order = []
    state = .idle
    moreState = .idle
    placesState = .idle
  }

  // MARK: a period

  func choose(_ next: TripQuery, _ session: Session) {
    guard next != query else { return }
    query = next
    Haptic.select()
    Task { await load(session) }
  }

  /// The period before or after the one shown; nil where the car has nothing there.
  func neighbour(_ way: Int) -> TripQuery? {
    guard shown == query, let stats, let next = query.moved(way, from: stats.from, to: stats.to) else { return nil }
    if way > 0 && stats.to >= stats.today { return nil }
    if way < 0, let first = stats.first, stats.from <= first { return nil }
    return way < 0 && stats.first == nil ? nil : next
  }

  func load(_ session: Session, force: Bool = false) async {
    use(session)
    guard session.online, session.can("trips") else { return }
    let query = query
    if let known = known[query] {
      if shown != query || stats == nil { show(known, query) }
      if !force, Date().timeIntervalSince(known.at) < Self.fresh { return }
    }
    // Asked for already, by the widget that opened the page.
    guard force || asking != query else { return }
    version += 1
    let mine = version
    state = .loading
    asking = query
    defer { if mine == version { asking = nil } }
    do {
      async let sums = session.request("trips.stats", query.row)
      async let page = session.request("trips.list", query.row)
      let (a, b) = try await (sums, page)
      guard mine == version else { return }
      guard let stats = TripStats(a) else { throw RemoteError(code: "failed", message: "The car's answer could not be read.") }
      let live = b.obj("live")
      let new = Known(
        stats: stats, rows: b.rows("rows").map(Trip.init), days: Self.sums(b.obj("days")), live: live.isEmpty ? nil : Trip(live), next: b["next"] as? String, at: Date())
      keep(new, query)
      show(new, query)
      state = .ready
    } catch {
      if mine == version { state = Task.isCancelled ? .idle : .failed(error.localizedDescription) }
    }
  }

  private func show(_ known: Known, _ query: TripQuery) {
    withAnimation(.dSmooth) {
      stats = known.stats
      trips = known.rows
      days = known.days
      live = known.live
      next = known.next
      canGoOn = known.next != nil
      shown = query
    }
    moreState = .idle
  }

  private func keep(_ new: Known, _ query: TripQuery) {
    known[query] = new
    order.removeAll { $0 == query }
    order.append(query)
    if order.count > Self.kept { known[order.removeFirst()] = nil }
  }

  private static func sums(_ row: Row) -> [String: TripSums] {
    let columns = TripColumns(row, keys: "days", most: TripLimit.days)
    return Dictionary(columns.keys.enumerated().map { ($1, columns.sums($0)) }, uniquingKeysWith: { $1 })
  }

  func more(_ session: Session) async {
    guard let next, let query = shown, moreState != .loading else { return }
    let mine = version
    moreState = .loading
    do {
      let answer = try await session.request("trips.list", query.row.merging(["before": next]) { $1 })
      guard mine == version, shown == query else { return }
      let have = Set(trips.map(\.id))
      withAnimation(.dSmooth) {
        trips += answer.rows("rows").map(Trip.init).filter { !have.contains($0.id) }
        days.merge(Self.sums(answer.obj("days"))) { $1 }
        self.next = answer["next"] as? String
        canGoOn = self.next != nil
      }
      moreState = .idle
    } catch {
      if mine == version { moreState = .failed(error.localizedDescription) }
    }
  }

  // MARK: one trip

  /// `again` for one that is still being driven.
  func detail(_ id: Int, _ session: Session, again: Bool = false) async throws {
    guard again || details[id] == nil else { return }
    let owner = car
    let answer = try await session.request("trips.detail", ["trip": id])
    if owner == car { withAnimation(.dSmooth) { details[id] = TripDetail(answer) } }
  }

  func track(_ id: Int, _ session: Session, again: Bool = false) async {
    guard again || tracks[id] == nil else { return }
    let owner = car
    guard let answer = try? await session.request("trips.track", ["trip": id]), owner == car, let track = TripTrack(answer) else { return }
    if tracks.count >= Self.keptTracks, tracks[id] == nil, let old = tracks.keys.first { tracks[old] = nil }
    withAnimation(.dSmooth) { tracks[id] = track }
  }

  func note(_ text: String, trip id: Int, _ session: Session) async throws {
    let answer = try await session.request("trips.note.set", ["trip": id, "settings": ["note": text]])
    if answer.int("id") == id { details[id] = TripDetail(answer) }
  }

  // MARK: around it

  func loadRange(_ session: Session) async {
    guard let answer = try? await session.request("trips.range") else { return }
    withAnimation(.dSmooth) { range = answer.obj("range") }
  }

  func loadCalendar(_ session: Session) async {
    let owner = car
    var body: Row = TripQuery(.all).row
    // Enough for more than ten years of daily driving, and an end for an answer that never ends.
    for _ in 0..<12 {
      guard let answer = try? await session.request("trips.days", body), owner == car else { return }
      let columns = TripColumns(answer, keys: "days", most: TripLimit.days)
      var found = calendar
      for (i, day) in columns.keys.enumerated() { if let day = TripDay(day) { found[day.number] = columns.km[i] } }
      withAnimation(.dSmooth) { calendar = found }
      guard let last = (answer["next"] as? String).flatMap({ TripDay($0) }), let first = stats?.first ?? TripDay("2000-01-01"), first <= last else { return }
      body = TripQuery(from: first, to: last).row
    }
  }

  func loadPlaces(_ session: Session, force: Bool = false) async {
    use(session)
    guard force || placesState != .ready else { return }
    if places.isEmpty { placesState = .loading }
    do {
      let answer = try await session.request("trips.places")
      withAnimation(.dSmooth) { places = answer.rows("rows") }
      placesState = .ready
    } catch {
      placesState = .failed(error.localizedDescription)
    }
  }
}

// MARK: - Words

extension TripMetric {
  var title: String {
    switch self {
    case .distance: return "Distance"
    case .power: return "Electricity"
    case .fuel: return "Fuel"
    case .cost: return "Cost"
    case .time: return "Driving"
    }
  }
  var symbol: String {
    switch self {
    case .distance: return "road.lanes"
    case .power: return "bolt.fill"
    case .fuel: return "fuelpump.fill"
    case .cost: return "creditcard.fill"
    case .time: return "clock.fill"
    }
  }
  var tint: Color {
    switch self {
    case .distance: return .dAccent
    case .power: return .dElectric
    case .fuel: return .dEngine
    case .cost: return .dPurple
    case .time: return .dBlue
    }
  }
  func unit(_ currency: String) -> String {
    switch self {
    case .distance: return "km"
    case .power: return "kWh"
    case .fuel: return "L"
    case .cost: return currency
    case .time: return ""
    }
  }
  /// Without its unit; a time says it itself.
  func number(_ value: Double?) -> String {
    guard let value else { return "—" }
    switch self {
    case .distance, .power: return Words.number(value, abs(value) >= 100 ? 0 : 1)
    case .fuel: return Words.number(value, 1)
    case .cost: return Words.number(value, 2)
    case .time: return Words.duration(Int((value * 3_600_000).rounded()))
    }
  }
  func words(_ value: Double?, _ currency: String) -> String {
    let unit = unit(currency)
    return number(value) + (value == nil || unit.isEmpty ? "" : " " + unit)
  }
}

extension TripQuery.Kind {
  var title: String {
    switch self {
    case .week: return "Week"
    case .month: return "Month"
    case .year: return "Year"
    case .all: return "All"
    case .custom: return "Dates"
    }
  }
}

/// Days in words, with the year only where it is not this one.
enum TripWords {
  static func span(_ from: TripDay, _ to: TripDay, today: TripDay, kind: TripQuery.Kind = .custom) -> String {
    let a = from.parts, b = to.parts, now = today.parts.year
    if kind == .month { return from.date.formatted(.dateTime.month(.wide).year()) }
    if kind == .year { return String(a.year) }
    if from == to { return day(from, today) }
    let year: String = b.year == now && a.year == now ? "" : " \(b.year)"
    if a.year == b.year && a.month == b.month { return "\(a.day) – " + to.date.formatted(.dateTime.day().month(.abbreviated)) + year }
    let first = from.date.formatted(.dateTime.day().month(.abbreviated)) + (a.year == b.year ? "" : " \(a.year)")
    return first + " – " + to.date.formatted(.dateTime.day().month(.abbreviated)) + year
  }

  static func day(_ day: TripDay, _ today: TripDay) -> String {
    if day == today { return "Today" }
    if day == today - 1 { return "Yesterday" }
    let style = Date.FormatStyle.dateTime.weekday(.wide).day().month(.abbreviated)
    return day.date.formatted(day.parts.year == today.parts.year ? style : style.year())
  }

  /// "12% less"; nil when it is as good as the same.
  static func change(_ part: Double?) -> String? {
    guard let part, part.isFinite else { return nil }
    if abs(part) < 0.005 { return "the same" }
    if part > 4 { return "\(Int((part + 1).rounded())) times" }
    return "\(max(1, Int((abs(part) * 100).rounded())))% " + (part < 0 ? "less" : "more")
  }

  /// What a bar covers, in words.
  static func bar(_ i: Int, _ stats: TripStats) -> String {
    guard stats.bars.keys.indices.contains(i) else { return "" }
    if stats.unit == .hour { return String(stats.bars.keys[i].suffix(2)) + ":00" }
    guard let days = stats.days(of: i) else { return "" }
    switch stats.unit {
    case .day, .hour: return day(days.from, stats.today)
    case .week: return span(days.from, days.to, today: stats.today)
    case .month: return days.from.date.formatted(.dateTime.month(.wide).year())
    case .year: return String(days.from.parts.year)
    }
  }

  /// The letters under the bars: few enough to be read.
  static func label(_ i: Int, _ stats: TripStats) -> String? {
    let keys = stats.bars.keys
    guard keys.indices.contains(i) else { return nil }
    if stats.unit == .hour { return i % 6 == 0 ? String(keys[i].suffix(2)) : nil }
    guard let day = TripDay(keys[i]) else { return nil }
    let few = keys.count <= 12
    switch stats.unit {
    case .day: return few ? day.date.formatted(.dateTime.weekday(.narrow)) : (i % 7 == 0 ? "\(day.parts.day)" : nil)
    case .week: return i % max(1, keys.count / 5) == 0 ? day.date.formatted(.dateTime.day().month(.abbreviated)) : nil
    case .month: return keys.count <= 14 ? day.date.formatted(.dateTime.month(.narrow)) : (i % 6 == 0 ? day.date.formatted(.dateTime.month(.abbreviated)) : nil)
    case .year, .hour: return String(day.parts.year)
    }
  }
}
