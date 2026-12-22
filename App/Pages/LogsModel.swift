import Observation
import SwiftUI

/// The car's logs, kept while the app runs.
@MainActor @Observable final class LogsModel {
  static let shared = LogsModel()

  private(set) var entries = [LogEntry]()
  private(set) var next = 0
  private(set) var newest = 0
  private(set) var activityState = LoadState.idle
  private(set) var moreState = LoadState.idle
  private(set) var lines = [LogLine]()
  private(set) var systemState = LoadState.idle
  @ObservationIgnored private var generation = ""
  @ObservationIgnored private var car = ""
  @ObservationIgnored private var version = 0

  private init() {}

  private func use(_ session: Session) {
    let id = session.car?.id ?? ""
    guard id != car else { return }
    car = id
    version += 1
    entries = []
    lines = []
    next = 0
    newest = 0
    activityState = .idle
    systemState = .idle
  }

  func loadActivity(_ session: Session, force: Bool = false) async {
    use(session)
    guard force || activityState != .ready, session.can("logs") else { return }
    version += 1
    let mine = version
    activityState = .loading
    moreState = .idle
    do {
      let answer = try await session.request("logs.activity")
      guard mine == version else { return }
      withAnimation(.dSmooth) {
        entries = numbered(answer.rows("rows"), from: 0)
        next = answer.int("next")
        newest = answer.int("newest")
        generation = answer.str("generation")
        activityState = .ready
      }
    } catch {
      if mine == version { activityState = Task.isCancelled ? .idle : .failed(error.localizedDescription) }
    }
  }

  func moreActivity(_ session: Session) async {
    guard next > 0, moreState != .loading else { return }
    let mine = version
    moreState = .loading
    do {
      let answer = try await session.request("logs.activity", ["before": next])
      guard mine == version else { return }
      entries += numbered(answer.rows("rows"), from: entries.count)
      next = answer.int("next")
      moreState = .idle
    } catch {
      if mine == version { moreState = .failed(error.localizedDescription) }
    }
  }

  private func numbered(_ rows: [Row], from start: Int) -> [LogEntry] {
    rows.enumerated().map { LogEntry(start + $0.offset, $0.element) }
  }

  func loadSystem(_ session: Session, force: Bool = false) async {
    use(session)
    guard force || systemState != .ready, session.can("logs") else { return }
    let owner = car
    systemState = .loading
    do {
      let text = try await session.request("logs.system").str("text")
      guard owner == car else { return }
      let parts = text.split(separator: "\n", omittingEmptySubsequences: true)
      lines = parts.enumerated().map { LogLine($0.offset, String($0.element)) }
      systemState = .ready
    } catch {
      if owner == car { systemState = Task.isCancelled ? .idle : .failed(error.localizedDescription) }
    }
  }

  func clear(_ session: Session) async {
    do {
      _ = try await session.request(
        "logs.clear", ["through": newest, "generation": generation, "confirmed": true])
      Haptic.success()
      session.toast("Activity log cleared", .success)
      await loadActivity(session, force: true)
    } catch {
      Haptic.error()
      session.toast(error.localizedDescription, .error)
    }
  }
}
