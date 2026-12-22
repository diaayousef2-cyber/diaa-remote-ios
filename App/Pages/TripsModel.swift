import CoreLocation
import Observation
import SwiftUI

struct Trip: Identifiable {
  let row: Row
  let id: Int
  let start: Date
  let end: Date
  let duration: Int
  let km: Double?
  let kwh: Double?
  let fuel: Double?
  let cost: Double?
  let currency: String
  let from: String
  let to: String
  let parked: Bool
  let socStart: Double?
  let socEnd: Double?
  /// x and y from 0 to 100, y down; empty when the car has no positions.
  let outline: [Int]

  init(_ row: Row) {
    self.row = row
    id = row.int("id")
    start = Words.date(row.int("start"))
    end = Words.date(row.int("end"))
    duration = row.int("duration")
    km = row.num("km")
    kwh = row.num("kwh")
    fuel = row.num("fuel")
    cost = row.num("cost")
    currency = row.str("currency")
    from = row.str("from")
    to = row.str("to")
    parked = row.flag("parked")
    socStart = row.num("socStart")
    socEnd = row.num("socEnd")
    let line = row.ints("outline")
    outline = OutlineShape.fits(line) ? line : []
  }

  /// kWh per 100 km, only where it says something.
  var consumption: Double? {
    guard !parked, let km, km >= 0.5, let kwh else { return nil }
    return kwh / km * 100
  }

  var title: String {
    if parked { return from.isEmpty ? "Parked" : "Parked at " + from }
    let ends = [from, to].filter { !$0.isEmpty }
    if ends.isEmpty { return "Drive" }
    if from == to { return "Round trip from " + from }
    if to.isEmpty { return "From " + from }
    if from.isEmpty { return "To " + to }
    return from + " to " + to
  }
}

/// A drive with everything the car knows about it.
struct TripDetail {
  let trip: Trip
  let route: RouteLine?
  let recordedRoute: Bool
  let moving: Int
  let stopped: Int
  let maxSpeed: Double?
  let climb: Double?
  let descent: Double?
  let note: String
  let editable: Bool

  init(_ row: Row) {
    trip = Trip(row)
    route = TripRoute(row["routeE6"]).map(RouteLine.init)
    recordedRoute = row["routeE6"] != nil
    moving = row.int("moving")
    stopped = row.int("stopped")
    maxSpeed = row.num("maxSpeed")
    climb = row.num("climb")
    descent = row.num("descent")
    note = row.str("note")
    editable = row.flag("editable")
  }
}

/// A route measured once, so a place along it is found by its distance.
struct RouteLine {
  let route: TripRoute
  let segments: [[CLLocationCoordinate2D]]
  private let points: [CLLocationCoordinate2D]
  private let distance: [Double]
  private let segment: [Int]

  init(_ route: TripRoute) {
    self.route = route
    segments = route.segments.map { part in
      part.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
    }
    var points = [CLLocationCoordinate2D]()
    var distance = [Double]()
    var segment = [Int]()
    var total = 0.0
    for (i, part) in segments.enumerated() {
      for (j, point) in part.enumerated() {
        if j > 0, let last = points.last { total += Self.meters(last, point) }
        points.append(point)
        distance.append(total)
        segment.append(i)
      }
    }
    self.points = points
    self.distance = distance
    self.segment = segment
  }

  var length: Double { distance.last ?? 0 }
  var start: CLLocationCoordinate2D { points[0] }
  var end: CLLocationCoordinate2D { points[points.count - 1] }

  struct Spot {
    let at: CLLocationCoordinate2D
    let heading: Double
    /// What was driven until here.
    let done: [[CLLocationCoordinate2D]]
  }

  func spot(_ part: Double) -> Spot {
    let goal = min(1, max(0, part)) * length
    var low = 0
    var high = distance.count - 1
    while low < high {
      let middle = (low + high) / 2
      if distance[middle] < goal { low = middle + 1 } else { high = middle }
    }
    let next = low
    let before = max(0, next - 1)
    var at = points[next]
    if next > 0, segment[before] == segment[next], distance[next] > distance[before] {
      let f = (goal - distance[before]) / (distance[next] - distance[before])
      at = CLLocationCoordinate2D(
        latitude: points[before].latitude + (points[next].latitude - points[before].latitude) * f,
        longitude: points[before].longitude + (points[next].longitude - points[before].longitude) * f)
    }
    var done = [[CLLocationCoordinate2D]]()
    var i = 0
    while i < next {
      if i == 0 || segment[i] != segment[i - 1] { done.append([]) }
      done[done.count - 1].append(points[i])
      i += 1
    }
    if !done.isEmpty, segment[before] == segment[next] { done[done.count - 1].append(at) }
    return Spot(
      at: at, heading: Self.heading(points[before], points[next]), done: done.filter { $0.count > 1 })
  }

  private static func meters(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
    let y = (b.latitude - a.latitude) * 111_320
    let x = (b.longitude - a.longitude) * 111_320 * cos(a.latitude * .pi / 180)
    return (x * x + y * y).squareRoot()
  }

  private static func heading(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
    let x = (b.longitude - a.longitude) * cos(a.latitude * .pi / 180)
    let degrees = atan2(x, b.latitude - a.latitude) * 180 / .pi
    return degrees < 0 ? degrees + 360 : degrees
  }
}

enum TripPeriod: String, CaseIterable {
  case week, month, year, all

  var title: String { self == .all ? "All" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

  var component: Calendar.Component? {
    switch self {
    case .week: return .weekOfYear
    case .month: return .month
    case .year: return .year
    case .all: return nil
    }
  }
}

/// Trips of the current car, kept while the app runs.
@MainActor @Observable final class TripsModel {
  static let shared = TripsModel()

  private(set) var trips = [Trip]()
  private(set) var totals = Row()
  private(set) var live: Trip?
  private(set) var state = LoadState.idle
  private(set) var moreState = LoadState.idle
  private(set) var details = [Int: TripDetail]()
  private(set) var places = [Row]()
  private(set) var placesState = LoadState.idle
  private(set) var range = Row()
  var period = TripPeriod.month
  var anchor = Date()

  @ObservationIgnored private var cursor = Row()
  @ObservationIgnored private var car = ""
  @ObservationIgnored private var version = 0
  @ObservationIgnored private var loaded = ""

  private init() {}

  private(set) var canGoOn = false

  private var wanted: String { period.rawValue + (period == .all ? "" : Words.wire(anchor, "yyyy-MM-dd")) }

  func use(_ session: Session) {
    let id = session.car?.id ?? ""
    guard id != car else { return }
    car = id
    version += 1
    trips = []
    totals = [:]
    live = nil
    details = [:]
    places = []
    range = [:]
    cursor = [:]
    canGoOn = false
    loaded = ""
    state = .idle
    placesState = .idle
  }

  func load(_ session: Session, force: Bool = false) async {
    use(session)
    let key = wanted
    guard force || loaded != key, session.can("trips") else { return }
    version += 1
    let mine = version
    if loaded != key {
      withAnimation(.dSmooth) {
        trips = []
        totals = [:]
      }
    }
    canGoOn = false
    state = .loading
    moreState = .idle
    do {
      let answer = try await session.request("trips.get", body)
      guard mine == version else { return }
      withAnimation(.dSmooth) {
        trips = answer.rows("rows").map(Trip.init)
        totals = answer.obj("totals")
        let now = answer.obj("live")
        live = now.isEmpty ? nil : Trip(now)
        take(answer)
        state = .ready
      }
      loaded = key
    } catch {
      if mine == version { state = Task.isCancelled ? .idle : .failed(error.localizedDescription) }
    }
  }

  func more(_ session: Session) async {
    guard canGoOn, moreState != .loading else { return }
    let mine = version
    moreState = .loading
    do {
      let answer = try await session.request("trips.get", body.merging(cursor) { _, new in new })
      guard mine == version else { return }
      let known = Set(trips.map(\.id))
      withAnimation(.dSmooth) {
        trips += answer.rows("rows").map(Trip.init).filter { !known.contains($0.id) }
        take(answer)
      }
      moreState = .idle
    } catch {
      if mine == version { moreState = .failed(error.localizedDescription) }
    }
  }

  private var body: Row {
    period == .all
      ? ["period": "all"]
      : ["period": period.rawValue, "anchor": Words.wire(anchor, "yyyy-MM-dd")]
  }

  private func take(_ answer: Row) {
    canGoOn = answer.has("nextId") && answer.int("nextId") > 0
    cursor = canGoOn ? ["beforeId": answer.int("nextId"), "beforeTime": answer.int("nextTime")] : [:]
  }

  func detail(_ id: Int, _ session: Session) async throws {
    guard details[id] == nil else { return }
    let owner = car
    let answer = try await session.request("trips.detail", ["trip": id])
    if owner == car { withAnimation(.dSmooth) { details[id] = TripDetail(answer) } }
  }

  func note(_ text: String, trip id: Int, _ session: Session) async throws {
    let answer = try await session.request(
      "trips.note.set", ["trip": id, "settings": ["note": text]])
    if answer.int("id") == id { details[id] = TripDetail(answer) }
  }

  func loadRange(_ session: Session) async {
    guard let answer = try? await session.request("trips.range") else { return }
    withAnimation(.dSmooth) { range = answer.obj("range") }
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
