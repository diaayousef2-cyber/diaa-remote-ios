import Foundation
import Observation

/// What Home's widgets show beyond the car's panels: asked for only while a widget that shows it is on screen,
/// one after the other, and not again within a minute. Kept on disk when the app leaves, so that Home opens with it.
@Observable final class HomeData {
  enum Part: Hashable {
    case overview, weather, lastTrip, theme, log
    case trips(TripQuery.Kind)

    var name: String {
      switch self {
      case .overview: return "overview"
      case .weather: return "weather"
      case .lastTrip: return "lastTrip"
      case .theme: return "theme"
      case .log: return "log"
      case .trips(let kind): return "trips." + kind.rawValue
      }
    }
    /// What the link has to allow for it.
    var needs: String {
      switch self {
      case .overview: return "overview"
      case .weather: return "weather"
      case .lastTrip, .trips: return "trips"
      case .theme: return "themes"
      case .log: return "logs"
      }
    }
  }

  private(set) var overview = Row()
  private(set) var weather = Row()
  /// The way of the last drive: x and y from 0 to 100.
  private(set) var outline = [Int]()
  private var outlineOf = 0
  /// `themes.list` without what no widget shows.
  private(set) var theme = Row()
  private(set) var log = [Row]()
  private(set) var stats = [TripQuery.Kind: TripStats]()
  /// The overview came from the car since this link stands; else it is the one kept from before.
  private(set) var overviewNow = false

  @ObservationIgnored private weak var session: Session?
  @ObservationIgnored private var car = ""
  /// What each part was told last, as it came.
  @ObservationIgnored private var rows = [String: Row]()
  @ObservationIgnored private var asked = [Part: Double]()
  /// Widgets on screen with what they show.
  @ObservationIgnored private var wanted = [String: [Part]]()
  @ObservationIgnored private var queue = [Part]()
  @ObservationIgnored private var busy = false
  @ObservationIgnored private var round: Ticket?
  @ObservationIgnored private var unsaved = false

  static let fresh = 60.0
  /// While Home stays open its widgets are asked for again this often.
  static let every = 180.0
  static func file(_ car: String) -> String { "home-data-\(FileNames.safe(car))" }

  func attach(_ session: Session) { self.session = session }

  func open(car id: String) {
    guard car != id else { return }
    save()
    car = id
    asked = [:]
    queue = []
    busy = false
    let kept = id.isEmpty ? nil : session?.services.storage.read(Self.file(id)).flatMap { try? Pack.decode($0) }
    rows = (kept ?? [:]).compactMapValues { $0 as? Row }
    overview = [:]
    weather = [:]
    outline = []
    theme = [:]
    log = []
    stats = [:]
    for name in rows.keys { show(name) }
  }

  /// When the app leaves: once, and only what changed.
  func save() {
    guard unsaved, !car.isEmpty else { return }
    unsaved = false
    session?.services.storage.write(Self.file(car), try? Pack.encode(rows))
  }

  // MARK: asking

  func want(_ parts: [Part], for widget: String) {
    guard wanted[widget] != parts else { return }
    wanted[widget] = parts
    look()
  }

  func leave(_ widget: String) {
    wanted[widget] = nil
    if wanted.isEmpty { rest() }
  }

  private func rest() {
    round?.cancel()
    round = nil
  }

  /// A link stands, or the owner allows more: what is on screen is asked for.
  func begin() {
    busy = false
    queue = []
    look()
  }

  func end() {
    busy = false
    queue = []
    if overviewNow {
      overviewNow = false
      asked[.overview] = nil
    }
    rest()
  }

  /// The same once more, now: somebody pulled the page down.
  func again() {
    asked = [:]
    look()
  }

  private func look() {
    guard let session, session.online, !wanted.isEmpty else { return }
    if round == nil {
      round = session.services.timers.after(Self.every) { [weak self] in
        self?.round = nil
        self?.look()
      }
    }
    let now = session.now
    var parts = [Part]()
    for part in wanted.values.joined() where !parts.contains(part) && !queue.contains(part) && session.can(part.needs) {
      if let last = asked[part], now - last < Self.fresh { continue }
      parts.append(part)
    }
    // The overview first: it says which trip was the last.
    queue += parts.sorted { ($0 == .overview ? 0 : 1, $0.name) < ($1 == .overview ? 0 : 1, $1.name) }
    next()
  }

  private func next() {
    guard !busy, let session, session.online, !queue.isEmpty else { return }
    let part = queue.removeFirst()
    guard let (type, body) = question(part) else { return next() }
    busy = true
    asked[part] = session.now
    let last = overview.obj("trip").int("start")
    let owner = car, epoch = session.epoch
    session.ask(type, body) { [weak self, weak session] result in
      guard let self, let session, session.epoch == epoch, self.car == owner else { return }
      self.busy = false
      if case .success(let row) = result {
        self.take(part.name, row, last: last)
        if part == .overview && !self.overviewNow { self.overviewNow = true }
      } else { self.asked[part] = session.now - Self.fresh + 10 }
      self.next()
    }
  }

  private func question(_ part: Part) -> (String, Row)? {
    switch part {
    case .overview: return ("overview.get", [:])
    case .weather: return ("weather.get", ["hours": 12])
    case .theme: return ("themes.list", [:])
    case .log: return ("logs.activity", [:])
    case .trips(let kind): return ("trips.stats", TripQuery(kind).row)
    case .lastTrip:
      // Only its day, and only when it is another trip than the one already drawn.
      let trip = overview.obj("trip"), start = trip.int("start")
      guard start > 0, !trip.flag("live"), rows["lastTrip"]?.int("start") != start else { return nil }
      let day = TripDay.of(Date(timeIntervalSince1970: Double(start) / 1000))
      return ("trips.list", TripQuery(from: day - 1, to: day + 1).row)
    }
  }

  private func take(_ name: String, _ row: Row, last start: Int) {
    var kept = row
    switch name {
    case "lastTrip":
      guard let trip = row.rows("rows").first(where: { $0.int("start") == start }) else { return }
      kept = ["start": start, "outline": trip.ints("outline")]
    case "theme":
      let id = row.str("selected"), item = row.rows("items").first { $0.str("id") == id } ?? [:]
      kept = ["selected": id, "item": item, "on": row.obj("playlist").flag("on")]
    case "log":
      kept = ["rows": Array(row.rows("rows").prefix(6))]
    default: break
    }
    kept["type"] = nil
    kept["re"] = nil
    guard !same(rows[name], kept) else { return }
    rows[name] = kept
    unsaved = true
    show(name)
  }

  private func show(_ name: String) {
    let row = rows[name] ?? [:]
    switch name {
    case "overview":
      overview = row
      if wanted.values.contains(where: { $0.contains(.lastTrip) }) {
        asked[.lastTrip] = nil
        look()
      }
    case "weather": weather = row
    case "lastTrip":
      outlineOf = row.int("start")
      outline = row.ints("outline").count >= 4 ? row.ints("outline") : []
    case "theme": theme = row
    case "log": log = row.rows("rows")
    default:
      if name.hasPrefix("trips."), let kind = TripQuery.Kind(rawValue: String(name.dropFirst(6))) { stats[kind] = TripStats(row) }
    }
  }

  /// The way of the trip that began then, once it is known.
  func outline(of start: Int) -> [Int] { outlineOf == start ? outline : [] }

  /// The theme was changed from here.
  func chose(theme id: String) {
    asked[.theme] = nil
    if theme.str("selected") != id { look() }
  }
}
