import Foundation
import UIKit

/// Follows a map's short link to the full one over this phone's internet: https only, only to the servers of
/// such links, and never further than the first full link. Nothing but the link itself is sent.
enum ShortLinks {
  private final class Stop: NSObject, URLSessionTaskDelegate {
    func urlSession(
      _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
      completionHandler done: @escaping (URLRequest?) -> Void
    ) { done(nil) }
  }

  static func expand(_ url: URL, _ done: @escaping (URL?) -> Void) {
    Task { @MainActor in done(await follow(url)) }
  }

  private static func follow(_ url: URL) async -> URL? {
    let setup = URLSessionConfiguration.ephemeral
    setup.timeoutIntervalForRequest = 5
    setup.timeoutIntervalForResource = 7
    setup.httpCookieStorage = nil
    setup.urlCache = nil
    setup.waitsForConnectivity = false
    let web = URLSession(configuration: setup)
    defer { web.invalidateAndCancel() }
    let stop = Stop()
    var now = url
    for _ in 0..<4 {
      var request = URLRequest(url: now)
      request.httpMethod = "HEAD"
      guard let (_, answer) = try? await web.data(for: request, delegate: stop), let answer = answer as? HTTPURLResponse, (300..<400).contains(answer.statusCode),
        let place = answer.value(forHTTPHeaderField: "Location"), let next = URL(string: place, relativeTo: now)?.absoluteURL
      else { return nil }
      switch MapLink.step(to: next) {
      case .found(let full): return full
      case .ask(let short): now = MapLink.question(short.absoluteString) ?? short
      case .nowhere: return nil
      }
    }
    return nil
  }
}

/// Sends a location this phone's clipboard holds to the car when the app opens or comes back. iOS asks before
/// an app reads what another one copied, so nothing is read unless the clipboard looks like a link or coordinates.
@MainActor final class ClipWatch {
  /// What iOS tells of a clipboard without reading it.
  enum Sight {
    case nothing, link
    /// Digits: coordinates, or a code, a price, a phone number. More is not told.
    case number
  }

  static let shared = ClipWatch()
  /// The clipboard as it was last looked at: the same one is never read twice.
  private var seen = -1
  private var busy = false

  /// What this app put there itself is no news.
  static func own() { shared.seen = UIPasteboard.general.changeCount }

  /// Only for an app in front: call it when it comes there and when the car is reached.
  func look(_ session: Session) {
    let store = UserDefaults.standard
    #if DEBUG
      if DemoCar.arguments.contains("-digits") { store.removeObject(forKey: Pref.clipNumbers) }
    #endif
    guard !busy, session.online, session.can("location"), store.bool(forKey: Pref.clipPlaces) else { return }
    let board = UIPasteboard.general, count = board.changeCount
    guard count != seen else { return }
    busy = true
    Task {
      defer { busy = false }
      let sight = await Self.sight(board)
      trace(session, "sight \(sight.map { "\($0)" } ?? "none")")
      guard let sight, board.changeCount == count else { return }
      guard sight == .link || sight == .number && store.bool(forKey: Pref.clipNumbers) else { return seen = count }
      // Gone meanwhile: looked at again when the car is back, without a question for nothing.
      guard session.online, session.can("location") else { return }
      seen = count
      let began = Date()
      let text = await Self.text()
      let place = text.map(MapLink.isPlace) ?? false
      trace(session, "text \(text ?? "nil")")
      #if DEBUG
        if text == nil, DemoCar.arguments.contains("-trace") {
          try? await Task.sleep(for: .seconds(4))
          let state = UIApplication.shared.applicationState.rawValue
          trace(session, "main \(state) \(UIPasteboard.general.string ?? "nil")")
        }
      #endif
      // A quick answer means that iOS did not ask. It asked for digits that were no place: not again, until
      // a read shows that the owner allowed pasting for good.
      let asked = Date().timeIntervalSince(began) > 0.4
      let numbers = !asked || place || sight == .link && store.bool(forKey: Pref.clipNumbers)
      if store.bool(forKey: Pref.clipNumbers) != numbers { store.set(numbers, forKey: Pref.clipNumbers) }
      if let text, place { session.places.clipboard(text) }
    }
  }

  private func trace(_ session: Session, _ text: String) {
    #if DEBUG
      if DemoCar.arguments.contains("-trace") { session.toast(text) }
    #endif
  }

  /// Nil when iOS did not say.
  static func sight(_ board: UIPasteboard) async -> Sight? {
    if board.contains(pasteboardTypes: ["com.apple.mapkit.map-item"]) || board.hasURLs { return .link }
    guard board.hasStrings else { return .nothing }
    let looks: Set<PartialKeyPath<UIPasteboard.DetectedValues>> = [\.probableWebURL, \.links, \.number]
    guard let found = try? await board.detectedPatterns(for: looks) else { return nil }
    return found.contains(\.probableWebURL) || found.contains(\.links) ? .link : found.isEmpty ? .nothing : .number
  }

  /// Waits for the owner's answer when iOS asks, so not on the main thread. (Item providers of the clipboard
  /// answer with nothing here, without iOS asking at all.)
  private static func text() async -> String? {
    await withCheckedContinuation { done in
      DispatchQueue.global(qos: .userInitiated).async {
        let board = UIPasteboard.general
        done.resume(returning: board.hasStrings ? board.string : board.url?.absoluteString)
      }
    }
  }
}
