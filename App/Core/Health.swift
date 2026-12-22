import Foundation
import Observation

/// The car's own checks: what was found last, and the one running now.
@Observable final class HealthModel {
  struct Progress: Equatable {
    var job: String
    var done = 0
    var total = 0
    var what = ""
  }

  private(set) var report = Row()
  private(set) var loading = false
  private(set) var problem: String?
  private(set) var progress: Progress?
  /// How the last check ended.
  private(set) var ended: (ok: Bool, message: String)?

  @ObservationIgnored private weak var session: Session?
  @ObservationIgnored private var car = ""
  @ObservationIgnored private var mine = false

  func attach(_ session: Session) { self.session = session }

  func open(car id: String) {
    guard car != id else { return }
    car = id
    report = [:]
    problem = nil
    ended = nil
    progress = nil
  }

  func load() {
    guard !loading, let session else { return }
    loading = true
    let owner = car
    session.ask("health.get") { [weak self] result in
      guard let self else { return }
      self.loading = false
      guard owner == self.car else { return }
      switch result {
      case .failure(let error): self.problem = error.message
      case .success(let row):
        self.problem = nil
        self.report = row
        if row.flag("running") {
          if self.progress == nil { self.progress = Progress(job: row.str("job")) }
        } else {
          self.progress = nil
          self.mine = false
        }
      }
    }
  }

  func scan(_ what: String) {
    guard progress == nil, let session else { return }
    progress = Progress(job: what)
    ended = nil
    mine = true
    session.ask("health.scan", ["what": what]) { [weak self] result in
      guard let self, case .failure(let error) = result else { return }
      self.progress = nil
      self.mine = false
      self.ended = (false, error.message)
    }
  }

  func cancel() { session?.ask("health.cancel") { _ in } }

  /// The page is gone: a check this phone started ends with it.
  func leave() { if mine && progress != nil { cancel() } }

  func event(_ row: Row) {
    switch row.str("type") {
    case "health.progress":
      progress = Progress(
        job: row.str("job"), done: max(0, row.int("done")), total: max(0, row.int("total")), what: row.str("what"))
    case "health.done":
      progress = nil
      mine = false
      ended = (row.flag("ok"), row.str("message"))
      load()
    default: break
    }
  }

  func end() {
    if progress != nil { progress = nil }
    mine = false
    loading = false
  }
}
