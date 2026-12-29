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
/// an app reads what another one copied, so nothing is read unless the clipboard looks like a link or numbers.
@MainActor final class ClipWatch {
  static let shared = ClipWatch()
  /// The clipboard as it was last looked at: the same one is never read twice.
  private var seen = -1
  private var busy = false

  /// What this app put there itself is no news.
  static func own() { shared.seen = UIPasteboard.general.changeCount }

  /// Only for an app in front: call it when it comes there and when the car is reached.
  func look(_ session: Session) {
    guard !busy, session.online, session.can("location"), UserDefaults.standard.bool(forKey: Pref.clipPlaces)
    else { return }
    let board = UIPasteboard.general, count = board.changeCount
    guard count != seen else { return }
    busy = true
    Task {
      defer { busy = false }
      let likely = await Self.likely(board)
      guard board.changeCount == count else { return }
      guard let likely else { return }
      guard likely else { return seen = count }
      // Gone meanwhile: looked at again when the car is back, without a question for nothing.
      guard session.online, session.can("location") else { return }
      seen = count
      if let text = await Self.text(board) { session.places.clipboard(text) }
    }
  }

  /// Told by iOS without reading the clipboard, and so without its question; nil when it did not say.
  static func likely(_ board: UIPasteboard) async -> Bool? {
    if board.contains(pasteboardTypes: ["com.apple.mapkit.map-item"]) || board.hasURLs { return true }
    guard board.hasStrings else { return false }
    let looks: Set<PartialKeyPath<UIPasteboard.DetectedValues>> = [\.probableWebURL, \.links, \.number]
    guard let found = try? await board.detectedPatterns(for: looks) else { return nil }
    return !found.isEmpty
  }

  private static func text(_ board: UIPasteboard) async -> String? {
    guard let item = board.itemProviders.first else { return nil }
    if let text = await load(NSString.self, item) { return text as String }
    return await load(NSURL.self, item)?.absoluteString
  }

  private static func load<T: NSItemProviderReading>(_ type: T.Type, _ item: NSItemProvider) async -> T? {
    guard item.canLoadObject(ofClass: type) else { return nil }
    return await withCheckedContinuation { done in _ = item.loadObject(ofClass: type) { value, _ in done.resume(returning: value as? T) } }
  }
}
