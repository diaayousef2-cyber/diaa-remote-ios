import Foundation
import Observation

/// The battery and charging. The car tells only while someone watches.
@Observable final class ChargeModel {
  private(set) var known = false
  private(set) var plug: Int?  // 1 none, 2 AC, 3 DC, 4 both, 5 V2L
  private(set) var state: Int?
  private(set) var stateName = ""
  private(set) var soc: Double?
  private(set) var power: Double?  // kW
  private(set) var limit: Int?
  private(set) var target: Int?
  private(set) var enabled = false
  private(set) var latched = false
  private(set) var paused = false
  private(set) var plugged = false
  private(set) var scheduled = false
  private(set) var asleep = false
  /// The time left; nil while the car still works it out.
  private(set) var eta: ChargeEta?
  private(set) var planStart: String?
  private(set) var planEnd: String?
  /// The charge this app run saw: a point per change, at most `maxHistory`.
  private(set) var history = [(Date, Double)]()

  static let maxHistory = 720

  @ObservationIgnored private weak var session: Session?
  @ObservationIgnored private var owners = Set<String>()
  @ObservationIgnored private var told = false
  @ObservationIgnored private var fields = Row()
  @ObservationIgnored private var before: ChargeEnd.Reading?
  /// When the car last told the time left, by this phone's clock.
  @ObservationIgnored private var etaAt = Date()

  var charging: Bool { state == ChargeEnd.charging && plugged }

  /// The time left as text, "" when there is nothing to say of it: "80% in 42 min · full in 3 h 10 min".
  func left(_ now: Date = Date(), short: Bool = false) -> String {
    guard charging else { return "" }
    guard let eta, let main = eta.main(now) else { return short ? "" : "Working out the time" }
    guard main.toLimit else { return main.minutes == 0 ? "Full any moment" : "Full in " + ChargeEta.words(main.minutes) }
    let goal = limit.map { "\($0)% " } ?? "Limit "
    let first = goal + (main.minutes == 0 ? "any moment" : "in " + ChargeEta.words(main.minutes))
    guard !short, let full = eta.left(eta.full, now), full > 0 else { return first }
    return first + " · full in " + ChargeEta.words(full)
  }

  func attach(_ session: Session) { self.session = session }

  func watch(_ on: Bool, for owner: String) {
    if on { owners.insert(owner) } else { owners.remove(owner) }
    tell()
  }

  private func tell() {
    guard let session, session.online, session.can("charging"), told == owners.isEmpty else { return }
    told = !owners.isEmpty
    session.send("charge.watch", ["on": told])
  }

  func begin() {
    told = false
    tell()
  }

  func end() {
    told = false
    before = nil
  }

  func forget() {
    end()
    fields = [:]
    history = []
    apply()
    known = false
  }

  func read(_ row: Row) {
    if row.flag("whole") { fields = [:] }
    let told = row.obj("charge")
    for (key, value) in told { fields[key] = value is NSNull ? nil : value }
    if told["eta"] != nil || row.flag("whole") { etaAt = Date() }
    apply()
    if !known { known = true }
    if let soc, history.last?.1 != soc {
      if history.count >= Self.maxHistory { history.removeFirst(Self.maxHistory / 4) }
      history.append((Date(), soc))
    }
    let now = ChargeEnd.Reading(
      state: state, stateName: stateName, plugged: fields["plugged"] as? Bool, soc: soc, limit: limit,
      latched: latched, paused: paused)
    if let session, session.services.preference(Pref.alerts), let notice = ChargeEnd.notice(from: before, to: now) {
      session.toast("\(notice.title). \(notice.text)", notice.fault ? .error : .success)
      session.services.notify(notice.title, notice.text)
    }
    before = now
  }

  private func apply() {
    func put<T: Equatable>(_ path: ReferenceWritableKeyPath<ChargeModel, T>, _ value: T) {
      if self[keyPath: path] != value { self[keyPath: path] = value }
    }
    put(\.plug, fields.whole("plug"))
    put(\.state, fields.whole("state"))
    put(\.stateName, fields.str("stateName"))
    put(\.soc, fields.num("soc").flatMap { (0...100).contains($0) ? $0 : nil })
    put(\.power, fields.num("power"))
    put(\.limit, fields.whole("limit").flatMap { (1...100).contains($0) ? $0 : nil })
    put(\.target, fields.whole("target").flatMap { (1...100).contains($0) ? $0 : nil })
    put(\.enabled, fields.flag("enabled"))
    put(\.latched, fields.flag("latched"))
    put(\.paused, fields.flag("paused"))
    put(\.plugged, fields.flag("plugged"))
    put(\.scheduled, fields.flag("scheduled"))
    put(\.asleep, fields.str("car") == "asleep")
    put(\.eta, charging ? ChargeEta(fields.obj("eta"), etaAt) : nil)
    put(\.planStart, text("planStart"))
    put(\.planEnd, text("planEnd"))
  }

  private func text(_ key: String) -> String? {
    guard fields.has(key) else { return nil }
    let text = fields.str(key)
    return text.isEmpty ? fields.whole(key).map(String.init) : text
  }
}

/// The time left, counted down by this phone's own clock from the moment it was told.
struct ChargeEta: Equatable {
  /// Minutes to the charge limit; nil without one, or when the battery is there.
  let limit: Int?
  /// Minutes to 100 %; with a limit on, how long it would take without it.
  let full: Int?
  /// The schedule pauses charging on the way; the minutes include it.
  let rests: Bool
  let told: Date

  init?(_ row: Row, _ told: Date) {
    func minutes(_ key: String) -> Int? { row.whole(key).flatMap { (0...20_000).contains($0) ? $0 : nil } }
    limit = minutes("limit")
    full = minutes("full")
    rests = row.flag("rests")
    self.told = told
    if limit == nil && full == nil { return nil }
  }

  func left(_ minutes: Int?, _ now: Date) -> Int? {
    minutes.map { max(0, $0 - Int((max(0, now.timeIntervalSince(told)) / 60).rounded(.down))) }
  }

  /// The figure to show first: to the limit when there is one.
  func main(_ now: Date) -> (toLimit: Bool, minutes: Int)? {
    if let left = left(limit, now) { return (true, left) }
    return left(full, now).map { (false, $0) }
  }

  func end(_ minutes: Int?) -> Date? { minutes.map { told.addingTimeInterval(Double($0) * 60) } }

  /// Over an hour in steps of 5 minutes: the estimate is no better.
  static func words(_ minutes: Int) -> String {
    guard minutes > 0 else { return "any moment" }
    guard minutes > 60 else { return minutes == 60 ? "1 h" : "\(minutes) min" }
    let whole = (minutes + 2) / 5 * 5
    return "\(whole / 60) h" + (whole % 60 == 0 ? "" : " \(whole % 60) min")
  }
}

/// When charging ends while we watch, one notice says how and where the battery stands.
enum ChargeEnd {
  static let charging = 1, stopped = 2, ended = 4, waiting = 9

  struct Reading {
    var state: Int?
    var stateName = ""
    var plugged: Bool?
    var soc: Double?
    var limit: Int?
    var latched = false
    var paused = false
    var isCharging: Bool { state == ChargeEnd.charging && plugged != false }
  }

  struct Notice: Equatable {
    let title: String
    let text: String
    var fault = false
  }

  /// Only the end of a charge counts: never the first state heard, not when the charger was taken
  /// out (someone is at the car) and not when it was paused by hand.
  static func notice(from before: Reading?, to now: Reading) -> Notice? {
    guard let before, before.isCharging, !now.isCharging, now.plugged != false, let state = now.state,
      !now.paused || before.paused
    else { return nil }
    let soc = now.soc.map { $0 == $0.rounded() ? "\(Int($0))%" : PanelItem.decimal($0, 1) + "%" } ?? "?"
    let name = now.stateName.isEmpty ? "State \(state)" : now.stateName
    let atLimit = now.limit.map { limit in now.soc.map { $0 >= Double(limit - 1) } ?? false } ?? false
    if now.latched || state == waiting && atLimit {
      let limit = now.limit.map { " (\($0)%)" } ?? ""
      return Notice(title: "Charged to \(soc)", text: "DiaaTool's charge limit\(limit) holds it there")
    }
    switch state {
    case stopped, ended:
      return now.soc ?? 0 >= 99
        ? Notice(title: "Charging finished", text: "The battery is full (\(soc))")
        : Notice(title: "Charging finished", text: "The battery is at \(soc)")
    case waiting: return Notice(title: "Charging stopped at \(soc)", text: "The car waits for its charging schedule")
    case 5...8: return Notice(title: "Charging fault", text: "Charging stopped at \(soc): \(name)", fault: true)
    default: return Notice(title: "Charging stopped at \(soc)", text: name)
    }
  }
}
