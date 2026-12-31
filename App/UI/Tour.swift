#if DEBUG
  import Observation
  import SwiftUI

  /// Screenshots without a launch for each: the script writes the next state into a file, the app builds it
  /// (a fresh demo car, page, look) and says when it stands still. See Tests/screens.sh.
  ///
  /// A line is "name|look|page|show|flags": look "=" keeps the car and only moves on; flags are demo
  /// arguments without their dash ("busy ble"), "lost" (the car goes away once the page stands) and "wait<seconds>".
  @MainActor @Observable final class Tour {
    private(set) var session: Session
    private(set) var router: Router
    private(set) var step = 0

    init(_ session: Session, _ router: Router) {
      self.session = session
      self.router = router
    }

    /// Pictures are taken: what moves without end moves slowly, or the simulator's screen lags behind the app.
    private(set) static var still = false

    static let folder = ProcessInfo.processInfo.environment["DIAA_SHOTS"].map { URL(fileURLWithPath: $0) }

    func run() async {
      guard let folder = Self.folder else { return }
      let next = folder.appendingPathComponent("next"), ready = folder.appendingPathComponent("ready")
      while !Task.isCancelled {
        if let line = try? String(contentsOf: next, encoding: .utf8) {
          try? FileManager.default.removeItem(at: next)
          let seconds: Double = show(line.trimmingCharacters(in: .whitespacesAndNewlines))
          try? await Task.sleep(for: .seconds(seconds))
          if DemoCar.arguments.contains("-lost") {
            session.disconnect()
            try? await Task.sleep(for: .seconds(1))
          }
          if let part = Demo.after("down").flatMap(Double.init) { Self.scroll(part / 100) }
          if let at = Demo.show.range(of: "+down"), let part = Double(Demo.show[at.upperBound...]) { Self.scroll(part / 100) }
          if Demo.show.hasSuffix("bottom") || Demo.show.hasSuffix("middle") {
            // In steps, as a finger does: what is not built yet has no true height.
            for step in 1...10 {
              Self.scroll(Double(step) / 10 * (Demo.show.hasSuffix("middle") ? 0.5 : 1))
              try? await Task.sleep(for: .milliseconds(200))
            }
          }
          // What the app holds at that moment, next to what the picture shows.
          let power = session.status.item(art: "power")?.live["amp"] ?? 0
          let facts = "\(session.connection.words) found \(session.found.count) pairing \(session.pairing != nil) amp \(power) items \(session.status.items.count)"
          try? Data(facts.utf8).write(to: ready)
        }
        try? await Task.sleep(for: .milliseconds(100))
      }
    }

    /// Moves the page to its end, or part of the way, once everything on it has arrived.
    private static func scroll(_ part: Double) {
      func pages(_ view: UIView) -> [UIScrollView] {
        (view as? UIScrollView).map { [$0] } ?? view.subviews.flatMap(pages)
      }
      let windows = UIApplication.shared.connectedScenes.flatMap { ($0 as? UIWindowScene)?.windows ?? [] }
      let found = windows.flatMap(pages).filter { $0.window != nil && $0.bounds.width > 300 && !$0.isHidden }
      // A page pushed over another leaves that one in the window: the last that can scroll is in front.
      let long = found.filter { $0.bounds.height > 400 && $0.contentSize.height > $0.bounds.height }
      guard let page = long.last ?? found.max(by: { $0.contentSize.height < $1.contentSize.height }) else { return }
      let last = page.contentSize.height + page.adjustedContentInset.bottom - page.bounds.height
      page.setContentOffset(CGPoint(x: 0, y: max(-page.adjustedContentInset.top, last * CGFloat(part))), animated: false)
    }

    private func show(_ line: String) -> Double {
      let parts = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
      guard parts.count == 5 else { return 0 }
      Self.still = parts[0] != "clip"
      let flags = parts[4].split(separator: " ").map(String.init)
      let wait: Double? = flags.first { $0.hasPrefix("wait") }.flatMap { Double($0.dropFirst(4)) }
      if parts[1] == "=" {
        if let page = Page(rawValue: parts[2]) { router.open(page) }
        if !parts[3].isEmpty { DemoCar.arguments += ["-show", parts[3]] }
        return wait ?? 1.5
      }
      UserDefaults.standard.set(parts[1] == "light" ? 1 : 2, forKey: Pref.theme)
      var arguments = ["-demo"] + flags.filter { !$0.hasPrefix("wait") }.map { "-" + $0 }
      if !parts[2].isEmpty { arguments += ["-page", parts[2]] }
      if !parts[3].isEmpty { arguments += ["-show", parts[3]] }
      session.foreground(false)
      DemoCar.arguments = arguments
      // Another car each time: nothing the pages kept of the last one is shown.
      DemoCar.serial += 1
      (session, router) = DiaaRemoteApp.make()
      step += 1
      return wait ?? 2.5
    }
  }
#endif
