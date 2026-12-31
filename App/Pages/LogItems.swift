import SwiftUI

enum LogLevel: Int, CaseIterable {
  case error, warning, good, info, detail

  /// From the car's words ("ERROR", "WARN"…) and logcat's letters.
  init(_ text: String) {
    switch text.uppercased().first {
    case "E", "F": self = .error
    case "W": self = .warning
    case "S", "O": self = .good
    case "D", "V", "T": self = .detail
    default: self = .info
    }
  }

  var title: String {
    switch self {
    case .error: return "Errors"
    case .warning: return "Warnings"
    case .good: return "Successes"
    case .info: return "Information"
    case .detail: return "Details"
    }
  }
  var symbol: String {
    switch self {
    case .error: return "xmark.octagon.fill"
    case .warning: return "exclamationmark.triangle.fill"
    case .good: return "checkmark.circle.fill"
    case .info: return "info.circle.fill"
    case .detail: return "ellipsis.circle.fill"
    }
  }
  var tint: Color {
    switch self {
    case .error: return .dDanger
    case .warning: return .dAmber
    case .good: return .dSuccess
    case .info: return .dBlue
    case .detail: return .dMuted
    }
  }
}

/// One line of any log.
struct LogItem {
  let row: Row
  let date: Date?
  let level: LogLevel
  let source: String
  let text: String

  init(_ row: Row) {
    self.row = row
    let time = row.int("time")
    date = time > 0 ? Words.date(time) : nil
    level = LogLevel(row.str("level"))
    source = row.str("source")
    text = row.str("text")
  }

  /// A line of Android's log: "04-12 18:30:05.123  1234  1250 E Tag: words", or its short form
  /// "E/Tag( 1234): words". Anything else is kept as it is.
  init(line: String, year: Int) {
    row = ["text": line]
    let whole = NSRange(line.startIndex..., in: line)
    func part(_ match: NSTextCheckingResult, _ i: Int) -> String {
      Range(match.range(at: i), in: line).map { String(line[$0]) } ?? ""
    }
    if let match = Self.long?.firstMatch(in: line, range: whole) {
      let stamp = "\(year)-" + part(match, 1)
      var found = Words.date(stamp, "yyyy-MM-dd HH:mm:ss")
      // Lines of last December, read in January.
      if let date = found, date.timeIntervalSinceNow > 86400 {
        found = Calendar.current.date(byAdding: .year, value: -1, to: date)
      }
      date = found
      level = LogLevel(part(match, 2))
      source = part(match, 3).trimmingCharacters(in: .whitespaces)
      text = part(match, 4)
    } else if let match = Self.short?.firstMatch(in: line, range: whole) {
      date = nil
      level = LogLevel(part(match, 1))
      source = part(match, 2).trimmingCharacters(in: .whitespaces)
      text = part(match, 3)
    } else {
      date = nil
      level = .detail
      source = ""
      text = line
    }
  }

  private static let long = try? NSRegularExpression(
    pattern: #"^(\d\d-\d\d \d\d:\d\d:\d\d)\.\d+\s+(?:\S+\s+)?\d+\s+\d+\s+([VDIWEF])\s+(.*?)\s*: ?(.*)$"#)
  private static let short = try? NSRegularExpression(
    pattern: #"^([VDIWEF])/(.*?)\(\s*\d+\): ?(.*)$"#)

  /// Which part of DiaaTool or the car speaks, as a picture.
  var look: (symbol: String, tint: Color) {
    let name = source.lowercased()
    for (words, symbol, tint) in Self.sources where words.contains(where: { name.contains($0) }) {
      return (symbol, tint)
    }
    return (level.symbol, level.tint)
  }

  private static let sources: [([String], String, Color)] = [
    (["automation", "script", "rule"], "wand.and.stars", .dPurple),
    (["remote", "wifi", "wi-fi", "network", "connect"], "wifi", .dBlue),
    (["bluetooth", "ble", "bt"], "antenna.radiowaves.left.and.right", .dBlue),
    (["charg", "battery", "energy"], "bolt.fill", .dElectric),
    (["signal", "detect", "scan"], "waveform.path.ecg", .dAccent),
    (["trip", "gps", "location"], "point.topleft.down.to.point.bottomright.curvepath.fill", .dBlue),
    (["face", "camera", "avm", "dvr", "video"], "video.fill", .dDanger),
    (["seat"], "carseat.left.fill", .dHeat),
    (["sound", "audio", "avas", "media"], "speaker.wave.2.fill", .dAmber),
    (["weather"], "cloud.sun.fill", .dSky),
    (["theme"], "paintpalette.fill", .dPurple),
    (["window", "activity", "display", "surface"], "display", .dAccent),
  ]
}

/// The same line said several times in a row is one row with a counter.
struct LogGroup: Identifiable {
  let id: Int
  let item: LogItem  // the newest of them
  var count = 1
  var oldest: Date?

  static func collapse(_ items: [LogItem]) -> [LogGroup] {
    var groups = [LogGroup]()
    for (i, item) in items.enumerated() {
      if let last = groups.last, last.item.text == item.text, last.item.source == item.source,
        last.item.level == item.level
      {
        groups[groups.count - 1].count += 1
        groups[groups.count - 1].oldest = item.date
      } else {
        groups.append(LogGroup(id: i, item: item, oldest: item.date))
      }
    }
    return groups
  }
}

/// How many lines of each level fall into each piece of time.
struct LogBins {
  struct Bar: Identifiable {
    let id: Int
    let bin: Int
    let level: LogLevel
    let count: Int
  }
  let start: Date
  let width: TimeInterval
  let bars: [Bar]
  static let count = 24

  init?(_ items: [LogItem]) {
    let dates = items.compactMap(\.date)
    guard let first = dates.min(), let last = dates.max(), dates.count > 3 else { return nil }
    let span = max(60, last.timeIntervalSince(first) + 1)
    start = first
    width = span / Double(Self.count)
    var counts = [Int: Int]()
    for item in items {
      guard let date = item.date else { continue }
      let bin = min(Self.count - 1, Int(date.timeIntervalSince(first) / width))
      counts[bin * 10 + item.level.rawValue, default: 0] += 1
    }
    bars = counts.sorted { $0.key < $1.key }.compactMap { key, count in
      LogLevel(rawValue: key % 10).map { Bar(id: key, bin: key / 10, level: $0, count: count) }
    }
  }

  func contains(_ date: Date?, in bin: Int) -> Bool {
    guard let date else { return false }
    return min(Self.count - 1, Int(date.timeIntervalSince(start) / width)) == bin
  }

  func words(_ bin: Int) -> String {
    let from = start.addingTimeInterval(width * Double(bin))
    let to = from.addingTimeInterval(width)
    let sameDay = Calendar.current.isDateInToday(from)
    return from.formatted(date: sameDay ? .omitted : .abbreviated, time: .shortened) + " – "
      + to.formatted(date: .omitted, time: .shortened)
  }
}
