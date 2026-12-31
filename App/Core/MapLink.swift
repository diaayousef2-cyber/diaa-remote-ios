import Foundation

/// Whether a text is a location: a map's link, or a pair of coordinates that is the whole text. The car reads
/// it; here it is only told from everything else.
enum MapLink {
  /// Links that say nothing by themselves: where they lead is asked of their server.
  private static let short: Set<String> = [
    "maps.app.goo.gl", "goo.gl", "maps.apple", "osm.org", "her.is", "share.here.com",
  ]

  /// The one map link in a text; nil when there is none, or several different ones.
  static func link(in text: String) -> String? {
    guard text.utf16.count <= 2000 else { return nil }
    var found = Set<String>()
    for word in text.split(whereSeparator: { $0.isWhitespace || "<>\"".contains($0) }) {
      guard let start = ["https://", "http://", "geo:", "google.navigation:"].compactMap({ word.range(of: $0, options: .caseInsensitive)?.lowerBound }).min()
      else { continue }
      var link = String(word[start...])
      while let last = link.last, ".,;!?)]'".contains(last) { link.removeLast() }
      if isMap(link) { found.insert(link) }
    }
    return found.count == 1 ? found.first : nil
  }

  static func isMap(_ link: String) -> Bool {
    let lower = link.lowercased()
    if lower.hasPrefix("geo:") || lower.hasPrefix("google.navigation:") { return lower.contains(where: \.isNumber) || lower.contains("q=") }
    guard let parts = URLComponents(string: link), let host = parts.host?.lowercased(), ["http", "https"].contains(parts.scheme?.lowercased() ?? "")
    else { return false }
    let path = parts.path.lowercased()
    func at(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
    if host == "goo.gl" { return path.hasPrefix("/maps/") }
    if ["maps.app.goo.gl", "her.is", "share.here.com"].contains(host) { return path.count > 1 }
    if host == "maps.apple.com" || host == "maps.apple" || host.hasPrefix("maps.google.") { return path.count > 1 || parts.query?.isEmpty == false }
    // google.com, google.de, google.com.tr and the others
    let names = host.split(separator: ".")
    if let google = names.firstIndex(of: "google"), google <= 1 {
      let rest = names[(google + 1)...]
      return (rest.count == 1 || rest.count == 2 && ["com", "co"].contains(rest.first)) && path.hasPrefix("/maps")
    }
    if at("waze.com") { return path.hasPrefix("/ul") || path.contains("live-map") || path.hasPrefix("/location") }
    if at("openstreetmap.org") { return path.count > 1 || parts.query != nil || parts.fragment?.hasPrefix("map=") == true }
    if host == "osm.org" { return path.count > 1 }
    if at("here.com") { return host.hasPrefix("wego.") || host.hasPrefix("maps.") }
    if at("bing.com") { return path.hasPrefix("/maps") }
    if names.contains("yandex") { return path.hasPrefix("/maps") || path.hasPrefix("/navi") || names.first == "maps" }
    return false
  }

  /// Coordinates that are the whole text: "25.1972, 55.2744", "25.1972° N 55.2744° E", "25°11'50\"N 55°16'28\"E".
  static func isPair(_ text: String) -> Bool {
    let plain = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard (5...80).contains(plain.count) else { return false }
    return pair(plain) != nil
  }

  static func isPlace(_ text: String) -> Bool { link(in: text) != nil || isPair(text) }

  private static let decimal = try! NSRegularExpression(
    pattern: #"^\(?\s*([-+]?\d{1,2}[.]\d{2,})\s*°?\s*([NS])?\s*(?:[,;]\s*|\s+)([-+]?\d{1,3}[.]\d{2,})\s*°?\s*([EW])?\s*\)?$"#, options: .caseInsensitive)
  private static let sexagesimal = try! NSRegularExpression(
    pattern: #"^(\d{1,2})\s*°\s*(\d{1,2}(?:[.]\d+)?)\s*['′’]\s*(?:(\d{1,2}(?:[.]\d+)?)\s*(?:["″”]|''))?\s*([NS])\s*[,;]?\s*(\d{1,3})\s*°\s*(\d{1,2}(?:[.]\d+)?)\s*['′’]\s*(?:(\d{1,2}(?:[.]\d+)?)\s*(?:["″”]|''))?\s*([EW])$"#,
    options: .caseInsensitive)

  /// Latitude and longitude of such a text.
  static func pair(_ text: String) -> (lat: Double, lon: Double)? {
    func parts(_ regex: NSRegularExpression) -> [String]? {
      guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
      return (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]).uppercased() } ?? "" }
    }
    func good(_ lat: Double, _ lon: Double) -> (lat: Double, lon: Double)? { abs(lat) <= 90 && abs(lon) <= 180 ? (lat, lon) : nil }
    if let p = parts(decimal), let lat = Double(p[0]), let lon = Double(p[2]) {
      return good(p[1] == "S" ? -abs(lat) : lat, p[3] == "W" ? -abs(lon) : lon)
    }
    if let p = parts(sexagesimal) {
      func degrees(_ d: String, _ m: String, _ s: String) -> Double? {
        guard let d = Double(d), let m = Double(m), m < 60 else { return nil }
        let s = Double(s) ?? 0
        return s < 60 ? d + m / 60 + s / 3600 : nil
      }
      guard let lat = degrees(p[0], p[1], p[2]), let lon = degrees(p[4], p[5], p[6]) else { return nil }
      return good(p[3] == "S" ? -lat : lat, p[7] == "W" ? -lon : lon)
    }
    return nil
  }

  // MARK: short links

  static func isShort(_ link: String) -> Bool {
    guard let host = URLComponents(string: link)?.host?.lowercased() else { return false }
    return short.contains(host) && isMap(link)
  }

  /// Where to ask: always over https.
  static func question(_ link: String) -> URL? {
    guard isShort(link), var parts = URLComponents(string: link) else { return nil }
    parts.scheme = "https"
    parts.port = nil
    parts.user = nil
    parts.password = nil
    return parts.url
  }

  enum Step: Equatable {
    /// Another short link: ask there.
    case ask(URL)
    case found(URL)
    /// It leads somewhere that is no map.
    case nowhere
  }

  /// What a server's "it is over there" means.
  static func step(to url: URL) -> Step {
    guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return .nowhere }
    // Google asks for consent on the way; the place is in the question.
    if let host = parts.host, host.hasPrefix("consent.google."), let next = parts.queryItems?.first(where: { $0.name == "continue" })?.value,
      let inner = URLComponents(string: next)
    { parts = inner }
    guard let link = parts.string, isMap(link), let full = parts.url, parts.scheme?.lowercased() == "https" else { return .nowhere }
    return isShort(link) ? .ask(full) : .found(full)
  }
}
