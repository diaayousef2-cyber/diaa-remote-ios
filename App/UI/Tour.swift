#if DEBUG
  import Observation
  import SwiftUI

  /// Screenshots without a launch for each: the script writes the next state into a file, the app builds it
  /// (a fresh demo car, page, look) and says when it stands still. See Tests/screens.sh.
  ///
  /// A line is "name|look|page|show|flags": look "=" keeps the car and only moves on; flags are demo
  /// arguments without their dash ("busy ble") and "wait<seconds>".
  @MainActor @Observable final class Tour {
    private(set) var session: Session
    private(set) var router: Router
    private(set) var step = 0

    init(_ session: Session, _ router: Router) {
      self.session = session
      self.router = router
    }

    static let folder = ProcessInfo.processInfo.environment["DIAA_SHOTS"].map { URL(fileURLWithPath: $0) }

    func run() async {
      guard let folder = Self.folder else { return }
      let next = folder.appendingPathComponent("next"), ready = folder.appendingPathComponent("ready")
      while !Task.isCancelled {
        if let line = try? String(contentsOf: next, encoding: .utf8) {
          try? FileManager.default.removeItem(at: next)
          let seconds: Double = show(line.trimmingCharacters(in: .whitespacesAndNewlines))
          try? await Task.sleep(for: .seconds(seconds))
          try? Data().write(to: ready)
        }
        try? await Task.sleep(for: .milliseconds(100))
      }
    }

    private func show(_ line: String) -> Double {
      let parts = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
      guard parts.count == 5 else { return 0 }
      let flags = parts[4].split(separator: " ").map(String.init)
      let wait: Double? = flags.first { $0.hasPrefix("wait") }.flatMap { Double($0.dropFirst(4)) }
      if parts[1] == "=" {
        if let page = Page(rawValue: parts[2]) { router.open(page) }
        return wait ?? 1.5
      }
      UserDefaults.standard.set(parts[1] == "light" ? 1 : 2, forKey: Pref.theme)
      var arguments = ["-demo"] + flags.filter { !$0.hasPrefix("wait") }.map { "-" + $0 }
      if !parts[2].isEmpty { arguments += ["-page", parts[2]] }
      if !parts[3].isEmpty { arguments += ["-show", parts[3]] }
      session.foreground(false)
      DemoCar.arguments = arguments
      (session, router) = DiaaRemoteApp.make()
      step += 1
      return wait ?? 2.5
    }
  }
#endif
