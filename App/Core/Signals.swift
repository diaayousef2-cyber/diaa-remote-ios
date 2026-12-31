import Foundation
import Observation

/// What the car calls a signal: a number or a text, sent back as it came.
enum SignalKey: Hashable, Codable {
  case number(Int)
  case text(String)

  init?(_ value: Any?) {
    if let text = value as? String, !text.isEmpty {
      self = .text(text)
    } else if let value, type(of: value) != Bool.self, let number = value as? Int {
      self = .number(number)
    } else {
      return nil
    }
  }

  var wire: Any {
    switch self {
    case .number(let n): return n
    case .text(let t): return t
    }
  }
}

struct SignalInfo: Codable, Identifiable, Equatable {
  let id: SignalKey
  let name: String
  let address: String
  /// "whole", "decimal" or "text"
  let kind: String

  init?(_ row: Row) {
    guard let id = SignalKey(row["signal"]) else { return nil }
    self.id = id
    name = row.str("name").isEmpty ? row.str("catalogName") : row.str("name")
    address = row.str("address")
    kind = row.str("type")
  }
}

/// The readings of one signal while it is looked at. Its row alone redraws when it changes.
@Observable final class SignalLive {
  struct Point: Equatable {
    let at: Date
    let value: Double
  }
  static let maxPoints = 240

  private(set) var known = false
  /// Read just now and with an answer: the car also says when it could not read it.
  var fresh: Bool { known && (value != nil || text != nil) }
  private(set) var value: Double?
  private(set) var text: String?
  /// Changes only; a flat stretch is two points.
  private(set) var points = [Point]()

  func read(_ raw: Any?, at: Date) {
    if !known { known = true }
    let words = raw as? String
    if text != words { text = words }
    let number = ["v": raw ?? NSNull()].num("v")
    if value != number { value = number }
    guard let number else { return }
    if points.last?.value == number { return }
    if points.count >= Self.maxPoints { points.removeFirst(Self.maxPoints / 4) }
    points.append(Point(at: at, value: number))
  }

  func rest() { if known { known = false } }
}

/// The signals followed on this phone, per car, and their live values. The car is asked to watch only
/// what is on screen; nothing at all once the page is hidden.
@Observable final class SignalModel {
  static let maxWatched = 40

  private(set) var followed = [SignalInfo]()
  @ObservationIgnored private var lives = [SignalKey: SignalLive]()
  @ObservationIgnored private var shown = [SignalKey: Int]()  // on screen, counted
  @ObservationIgnored private var told = Set<SignalKey>()
  @ObservationIgnored private var ticket: Ticket?
  @ObservationIgnored private weak var session: Session?
  @ObservationIgnored private var car = ""

  static func file(_ car: String) -> String { "signals-\(FileNames.safe(car))" }

  func attach(_ session: Session) { self.session = session }

  func open(car id: String) {
    guard car != id else { return }
    car = id
    lives = [:]
    let data = id.isEmpty ? nil : session?.services.storage.read(Self.file(id))
    followed = data.flatMap { try? JSONDecoder().decode([SignalInfo].self, from: $0) } ?? []
  }

  func follows(_ id: SignalKey) -> Bool { followed.contains { $0.id == id } }

  func follow(_ signal: SignalInfo, _ on: Bool) {
    guard on != follows(signal.id) else { return }
    if on { followed.append(signal) } else { followed.removeAll { $0.id == signal.id } }
    store()
  }

  func move(from source: IndexSet, to destination: Int) {
    let moved = source.map { followed[$0] }
    let at = destination - source.count { $0 < destination }
    for index in source.reversed() { followed.remove(at: index) }
    followed.insert(contentsOf: moved, at: min(max(0, at), followed.count))
    store()
  }

  private func store() {
    guard !car.isEmpty else { return }
    session?.services.storage.write(Self.file(car), followed.isEmpty ? nil : try? JSONEncoder().encode(followed))
  }

  func live(_ id: SignalKey) -> SignalLive {
    if let known = lives[id] { return known }
    let made = SignalLive()
    lives[id] = made
    return made
  }

  // MARK: watching

  func appear(_ id: SignalKey) {
    shown[id, default: 0] += 1
    soon()
  }

  func disappear(_ id: SignalKey) {
    guard let count = shown[id] else { return }
    shown[id] = count > 1 ? count - 1 : nil
    soon()
  }

  /// Rows come and go in bunches while scrolling: one message for all, at most about two a second.
  private func soon(_ seconds: Double = 0.45) {
    guard ticket == nil, let session else { return }
    ticket = session.services.timers.after(seconds) { [weak self] in
      self?.ticket = nil
      self?.tell()
    }
  }

  private func tell() {
    guard let session, session.online, session.can("signals") else { return }
    let order = shown.keys.sorted { "\($0)" < "\($1)" }.prefix(Self.maxWatched)
    let wanted = Set(order)
    guard wanted != told else { return }
    told = wanted
    let epoch = session.epoch
    session.ask("signals.watch", ["ids": order.map(\.wire)]) { [weak self, weak session] result in
      guard let self, let session, session.epoch == epoch, case .failure = result, self.told == wanted else { return }
      // Too many requests at once, most likely: once more in a moment.
      self.told = []
      if !wanted.isEmpty { self.soon(1.5) }
    }
  }

  func begin() {
    told = []
    if !shown.isEmpty { soon(0.05) }
  }

  func end() {
    told = []
    for live in lives.values { live.rest() }
  }

  func read(_ row: Row) {
    let now = Date()
    for reading in row.rows("values") {
      guard let id = SignalKey(reading["signal"]), shown[id] != nil || told.contains(id) else { continue }
      live(id).read(reading["value"], at: now)
    }
  }
}
