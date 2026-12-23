import Foundation
import Observation

/// The car's diagnostics, live for what is on screen and nothing else. It only ever reads: codes are erased
/// and sensors written on the car alone.
@Observable final class HealthModel {
  enum Read: String { case all, faults, battery, engine, tyres, headUnit }
  enum Moment: Equatable {
    case reading
    case known(FaultMoment)
    case failed(String)
  }

  let overview = HealthOverview()
  let faults = HealthFaults()
  let units = HealthUnits()
  let battery = HealthBattery()
  let tyres = HealthTyres()
  let engine = HealthEngine()
  let service = HealthService()
  let consumption = HealthConsumption()
  let headUnit = HealthHeadUnit()

  /// What the car is doing for its diagnostics, whoever started it.
  private(set) var job = HealthJob()
  /// Sections told over the link that stands now; what is shown of the others is from before.
  private(set) var current = Set<HealthSection>()
  /// Sections with something to show at all.
  private(set) var known = Set<HealthSection>()
  /// How the last read ended, or why one could not start.
  private(set) var notice: HealthNotice?
  /// Counts the reads of this phone that ended, for the finger.
  private(set) var finished = 0
  /// A read was asked for and the car has not begun yet.
  private(set) var asking: Read?
  /// The job is worth a word: this phone's at once, another's when it takes a while.
  private(set) var telling = false
  /// The car would not show a section, also when asked again.
  private(set) var problem: String?
  /// Everything is there, not only the short form of Bluetooth. A short loss of the link changes nothing.
  private(set) var whole = false
  private var moments = [String: Moment]()

  @ObservationIgnored private weak var session: Session?
  @ObservationIgnored private var car = ""
  /// Pages on screen with what they show, the last one in front.
  @ObservationIgnored private var pages = [(name: UUID, sections: [HealthSection])]()
  /// What the car was last asked to show; nil when it is unsure what it took.
  @ObservationIgnored private var told: [HealthSection]? = []
  @ObservationIgnored private var tries = 0
  @ObservationIgnored private var state = Row()
  @ObservationIgnored private var tickets = [String: Ticket]()

  private var parts: [HealthSection: HealthPart] {
    [
      .overview: overview, .faults: faults, .units: units, .battery: battery, .tyres: tyres, .engine: engine, .service: service,
      .consumption: consumption, .headUnit: headUnit,
    ]
  }

  func attach(_ session: Session) { self.session = session }

  func open(car id: String) {
    guard car != id else { return }
    car = id
    parts.values.forEach { $0.forget() }
    known = []
    moments = [:]
    rest()
  }

  // MARK: what may be done

  /// The link that stands now gives everything.
  private var full: Bool { session?.can("diagnostics") ?? false }
  /// A read may start now.
  var ready: Bool { full && !job.running && !job.asleep && asking == nil && !current.isEmpty }
  var following: Bool { job.following && job.yours }
  /// Several follow together, so another's following is no hindrance.
  var mayFollow: Bool { full && !job.asleep && asking == nil && current.contains(.engine) && (!job.running || job.following) }

  // MARK: watching

  /// A page came on screen, or shows something else now.
  func show(_ sections: [HealthSection], for page: UUID) {
    if let at = pages.firstIndex(where: { $0.name == page }) {
      pages[at].sections = sections
    } else {
      pages.append((page, sections))
    }
    soon()
  }

  func hide(_ page: UUID) {
    pages.removeAll { $0.name == page }
    soon()
  }

  /// One page goes as the next comes: the car hears only of the change. Leaving waits a little longer, since
  /// an empty watch ends this phone's read.
  private func soon() { after("tell", pages.isEmpty ? 0.3 : 0.06) { [weak self] in self?.tell() } }

  private var wanted: [HealthSection] {
    guard let session, let page = pages.last, session.can("health") else { return [] }
    let whole = full
    return HealthSection.allCases.filter { page.sections.contains($0) && (whole || $0.short) }
  }

  private func tell() {
    tickets.removeValue(forKey: "tell")?.cancel()
    guard let session, session.online, session.can("health") else { return }
    let wanted = wanted
    guard wanted != told else { return }
    told = wanted
    let epoch = session.epoch
    session.ask("health.watch", ["sections": wanted.map(\.rawValue)]) { [weak self, weak session] result in
      guard let self, let session, session.epoch == epoch, self.told == wanted else { return }
      guard case .failure(let error) = result else {
        self.tries = 0
        if self.problem != nil { self.problem = nil }
        return
      }
      // Too many requests at once, most likely: again in a moment, and with words when that does not help.
      // Also when leaving: the car would go on reading for nobody.
      self.told = nil
      self.tries += 1
      if self.tries > 3 { self.problem = wanted.isEmpty ? nil : error.message } else {
        self.after("tell", 1.5 * Double(self.tries)) { [weak self] in self?.tell() }
      }
    }
  }

  /// The same once more: the car then starts anew what failed.
  func again() {
    told = nil
    tries = 0
    if problem != nil { problem = nil }
    tell()
  }

  // MARK: reading

  func read(_ what: Read) {
    guard ready, let session else { return }
    if tickets["tell"] != nil { tell() }
    asking = what
    if notice != nil { notice = nil }
    session.ask("health.read", ["what": what.rawValue]) { [weak self] result in
      guard let self, self.asking == what else { return }
      switch result {
      case .success:
        // The job's own words follow within half a second; a very short one may be over before.
        self.after("asking", 2) { [weak self] in self?.asking = nil }
      case .failure(let error):
        self.asking = nil
        self.refused(error)
      }
    }
  }

  func follow(_ on: Bool) {
    guard let session, on ? mayFollow : full else { return }
    if tickets["tell"] != nil { tell() }
    if notice != nil { notice = nil }
    session.ask("health.follow", ["on": on]) { [weak self] result in
      if case .failure(let error) = result { self?.refused(error) }
    }
  }

  /// Ends what this phone started; the car leaves the rest alone.
  func cancel() {
    guard full else { return }
    session?.ask("health.cancel") { _ in }
  }

  func dismiss() { notice = nil }

  private func refused(_ error: RemoteError) {
    guard error.code != Session.gone else { return }
    notice = HealthNotice(error.message, .warn)
    finished += 1
  }

  func moment(_ code: FaultCode) -> Moment? { moments[code.id] }

  func readMoment(_ code: FaultCode) {
    guard full, let session, moments[code.id] != .reading else { return }
    if case .known = moments[code.id] { return }
    moments[code.id] = .reading
    let owner = car, id = code.id
    session.ask("health.moment", ["module": code.module, "code": code.code]) { [weak self] result in
      guard let self, self.car == owner, self.moments[id] == .reading else { return }
      switch result {
      case .success(let row): self.moments[id] = .known(FaultMoment(row))
      case .failure(let error): self.moments[id] = .failed(error.message)
      }
    }
  }

  // MARK: what the car says

  func begin() {
    if whole != full { whole = full }
    if !pages.isEmpty { tell() }
  }

  /// What the owner or the link allows is another now.
  func allowedChanged() {
    if whole != full { whole = full }
    soon()
  }

  func end() { rest() }

  private func rest() {
    for ticket in tickets.values { ticket.cancel() }
    tickets = [:]
    told = []
    tries = 0
    state = [:]
    if !current.isEmpty { current = [] }
    if job != HealthJob() { job = HealthJob() }
    if asking != nil { asking = nil }
    if telling { telling = false }
    if problem != nil { problem = nil }
    if notice != nil { notice = nil }
  }

  func event(_ row: Row) {
    let whole = row.flag("whole"), data = row.obj("data")
    if row.str("section") == "state" { return hear(data, whole: whole) }
    guard let section = HealthSection(rawValue: row.str("section")), let part = parts[section] else { return }
    // A change of something this link never told whole says nothing.
    guard whole || current.contains(section) else { return }
    let read = faults.report.readAt
    part.read(data, whole: whole)
    // The first word of a page may be an old reading; only one that comes while it is watched is live.
    if section == .engine, !whole, engine.motorAt != nil, data["motorAt"] != nil { engine.heardMotor(Date()) }
    if section == .faults, faults.report.readAt != read { moments = moments.filter { $1 == .reading } }
    if !current.contains(section) { current.insert(section) }
    if !known.contains(section) { known.insert(section) }
  }

  private func hear(_ data: Row, whole: Bool) {
    state = whole ? data : state.merging(data) { $1 }
    let was = job, now = HealthJob(state)
    if was != now { job = now }
    if now.running, asking != nil {
      tickets.removeValue(forKey: "asking")?.cancel()
      asking = nil
    }
    if whole || data["message"] != nil {
      let next = HealthNotice(state["message"] as? Row)
      if notice != next { notice = next }
    }
    if was.running, was.yours, !now.running, !was.following { finished += 1 }
    tellOfJob(now)
  }

  private func tellOfJob(_ job: HealthJob) {
    guard job.running else {
      tickets.removeValue(forKey: "telling")?.cancel()
      if telling { telling = false }
      return
    }
    guard !telling else { return }
    if job.yours { telling = true } else if tickets["telling"] == nil {
      // The car freshens what it knows whenever a page opens: a second or two nobody needs to hear of.
      after("telling", 3.5) { [weak self] in
        guard let self, self.job.running else { return }
        self.telling = true
      }
    }
  }

  private func after(_ name: String, _ seconds: Double, _ work: @escaping () -> Void) {
    guard let session else { return }
    tickets.removeValue(forKey: name)?.cancel()
    tickets[name] = session.services.timers.after(seconds) { [weak self] in
      self?.tickets[name] = nil
      work()
    }
  }
}
