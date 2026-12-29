import Foundation
import Observation

/// Locations sent to the car's map, and what became of the last one.
@Observable final class PlaceModel {
  enum State: Equatable {
    case sending
    /// Goes out as soon as the car is connected.
    case queued
    case opened(app: String, guidance: Bool)
    /// It opens by itself: when the car starts, or when its camera view closes.
    case waiting(camera: Bool)
    case notUnderstood, noApp, offline
    /// Not sent, or refused: why.
    case refused(String)

    var over: Bool { self != .sending && self != .queued }
  }

  struct Sent: Equatable, Identifiable {
    /// The same for every try of one sending: the car opens it once.
    let id: String
    let title: String
    /// To send it as text after all.
    let text: String
    let at: Date
    /// Found on the clipboard, not sent by hand.
    let auto: Bool
    var state: State
  }

  private(set) var last: Sent?
  /// Somebody looks at `last` where it was sent from: nothing is said on top of it.
  @ObservationIgnored var looking = Set<String>()

  @ObservationIgnored private weak var session: Session?
  @ObservationIgnored private var body = Row()
  @ObservationIgnored private var asking = false
  @ObservationIgnored private var tries = 0
  @ObservationIgnored private var ticket: Ticket?
  /// What was found on the clipboard in this run, per car.
  @ObservationIgnored private var found = Set<String>()

  static let maxText = 2000, maxName = 120

  func attach(_ session: Session) { self.session = session }

  // MARK: sending

  func send(lat: Double, lon: Double, name: String) {
    guard abs(lat) <= 90, abs(lon) <= 180 else { return }
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    var row: Row = ["lat": Self.exact(lat), "lon": Self.exact(lon)]
    if !name.isEmpty { row["name"] = Self.cut(name, Self.maxName) }
    begin(row, title: name.isEmpty ? Self.pair(lat, lon) : name, text: Self.pair(lat, lon), auto: false)
  }

  /// A link or coordinates as they were copied.
  func send(text: String, auto: Bool = false) {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, text.utf16.count <= Self.maxText else { return }
    let title = MapLink.link(in: text).map { URLComponents(string: $0)?.host ?? "A link" } ?? text
    begin(["text": text], title: Self.cut(title, 60), text: text, auto: auto)
  }

  /// A text of this phone's clipboard. True when it is a location that goes out now: once per run and car.
  @discardableResult func clipboard(_ text: String) -> Bool {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let session, session.can("location"), let car = session.car?.id, MapLink.isPlace(text) else { return false }
    guard found.insert(car + "\n" + text).inserted else { return false }
    send(text: text, auto: true)
    return true
  }

  private func begin(_ row: Row, title: String, text: String, auto: Bool) {
    ticket?.cancel()
    ticket = nil
    body = row
    tries = 0
    asking = false
    // Sent by hand, the same place on the clipboard is not sent once more.
    if !auto, let car = session?.car?.id { found.insert(car + "\n" + text) }
    last = Sent(id: UUID().uuidString.lowercased(), title: title, text: text, at: Date(), auto: auto, state: .sending)
    go()
  }

  /// A new link, or the owner's switch was moved.
  func begin() { if last?.state == .queued { go() } }

  /// The link is gone: what had no answer goes out again on the next one, under the same name.
  func end() {
    asking = false
    ticket?.cancel()
    ticket = nil
    if last?.state == .sending { last?.state = .queued }
  }

  func dismiss() { if last?.state.over == true { last = nil } }

  private func go() {
    guard let session, let sent = last, !asking else { return }
    guard session.online else { return put(.queued, sent.id) }
    guard session.can("location") else {
      return put(.refused(session.off.contains("location") ? OwnerSwitch.line("location") : "This car's DiaaTool cannot open places yet."), sent.id)
    }
    put(.sending, sent.id)
    asking = true
    // A short link says nothing, and the car often has no internet to follow it.
    if let link = (body["text"] as? String).flatMap(MapLink.link(in:)), let url = MapLink.question(link) {
      let epoch = session.epoch
      session.services.expand(url) { [weak self, weak session] full in
        guard let self, let session, session.epoch == epoch, self.last?.id == sent.id, self.asking else { return }
        if let full { self.body["text"] = full.absoluteString }
        self.ask(sent.id)
      }
    } else {
      ask(sent.id)
    }
  }

  private func ask(_ id: String) {
    guard let session else { return }
    session.ask("location.open", body.merging(["item": id]) { $1 }) { [weak self] result in
      guard let self, self.last?.id == id else { return }
      self.asking = false
      switch result {
      case .success(let row): self.put(Self.state(row), id)
      case .failure(let error):
        switch error.code {
        case Session.gone: self.put(.queued, id)
        case "rate_limited" where self.tries < 3, "timeout" where self.tries < 1:
          self.tries += 1
          self.ticket = session.services.timers.after(2.2) { [weak self] in self?.go() }
        case "off": self.put(.refused(OwnerSwitch.line("location")), id)
        default: self.put(.refused(error.message), id)
        }
      }
    }
  }

  private static func state(_ row: Row) -> State {
    switch row.str("state") {
    case "opened": return .opened(app: row.str("app"), guidance: row.str("how") == "guidance")
    case "waiting": return .waiting(camera: row.str("why") == "camera")
    case "not_understood": return .notUnderstood
    case "no_app": return .noApp
    case "offline": return .offline
    default: return .refused("The car answered in a way this app does not know.")
    }
  }

  /// `location.opened`: one that waited is on the car's screen now.
  func event(_ row: Row) {
    guard let last, last.id == row.str("item") else { return }
    put(.opened(app: row.str("app"), guidance: false), last.id)
  }

  private func put(_ state: State, _ id: String) {
    guard last?.id == id, last?.state != state else { return }
    last?.state = state
    guard looking.isEmpty, state != .sending, let last else { return }
    if state == .queued && last.auto { return }
    session?.toast(state.words + (last.auto ? " (from your clipboard)" : ""), state.kind)
  }

  // MARK: numbers

  private static func exact(_ value: Double) -> Double { (value * 1_000_000).rounded() / 1_000_000 }

  static func pair(_ lat: Double, _ lon: Double) -> String {
    let posix = Locale(identifier: "en_US_POSIX")
    return String(format: "%.6f", locale: posix, lat) + ", " + String(format: "%.6f", locale: posix, lon)
  }

  private static func cut(_ text: String, _ most: Int) -> String {
    var out = text
    while out.utf16.count > most { out.removeLast() }
    return out
  }
}

extension PlaceModel.State {
  /// What to say of it.
  var words: String {
    switch self {
    case .sending: return "Sending the place"
    case .queued: return "Goes out as soon as the car is connected"
    case .opened(let app, let guidance):
      return (guidance ? "Guidance started" : "Opened") + (app.isEmpty ? " on the car" : " in " + app)
    case .waiting(let camera): return camera ? "Opens when the car's camera view closes" : "Opens when the car starts"
    case .notUnderstood: return "The car found no place in this"
    case .noApp: return "Choose a map app on the car"
    case .offline: return "The car has no internet to read this link"
    case .refused(let why): return why
    }
  }

  var kind: Toast.Kind {
    switch self {
    case .opened: return .success
    case .sending, .queued, .waiting: return .info
    case .notUnderstood, .noApp, .offline: return .warning
    case .refused: return .error
    }
  }
}
