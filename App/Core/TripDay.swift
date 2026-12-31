import Foundation

/// A calendar day as the car names it: "2026-12-28". No clock and no time zone, so days can be counted.
struct TripDay: Hashable, Comparable, Identifiable {
  /// Days since 1970-01-01.
  let number: Int
  var id: Int { number }

  init(_ number: Int) { self.number = number }

  init?(_ text: String) {
    let parts = text.split(separator: "-", omittingEmptySubsequences: false)
    guard text.utf8.count == 10, parts.count == 3, parts[0].count == 4, parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
      let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]), (2000...2100).contains(year), (1...12).contains(month),
      (1...Self.length(year, month)).contains(day)
    else { return nil }
    self.init(year, month, day)
  }

  init(_ year: Int, _ month: Int, _ day: Int) {
    let y = month <= 2 ? year - 1 : year, era = y >= 0 ? y / 400 : (y - 399) / 400
    let inEra = y - era * 400, ofYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
    number = era * 146_097 + inEra * 365 + inEra / 4 - inEra / 100 + ofYear - 719_468
  }

  var parts: (year: Int, month: Int, day: Int) {
    let z = number + 719_468, era = z >= 0 ? z / 146_097 : (z - 146_096) / 146_097
    let inEra = z - era * 146_097
    let y = (inEra - inEra / 1460 + inEra / 36_524 - inEra / 146_096) / 365
    let ofYear = inEra - (365 * y + y / 4 - y / 100), m = (5 * ofYear + 2) / 153
    let month = m + (m < 10 ? 3 : -9)
    return (y + era * 400 + (month <= 2 ? 1 : 0), month, ofYear - (153 * m + 2) / 5 + 1)
  }

  var text: String {
    let p = parts
    return String(format: "%04d-%02d-%02d", p.year, p.month, p.day)
  }

  /// 1 Monday to 7 Sunday.
  var weekday: Int { ((number + 3) % 7 + 7) % 7 + 1 }

  static func length(_ year: Int, _ month: Int) -> Int {
    switch month {
    case 2: return year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28
    case 4, 6, 9, 11: return 30
    default: return 31
    }
  }

  static func < (a: TripDay, b: TripDay) -> Bool { a.number < b.number }
  static func + (a: TripDay, days: Int) -> TripDay { TripDay(a.number + days) }
  static func - (a: TripDay, days: Int) -> TripDay { TripDay(a.number - days) }

  /// The first day of its month, moved by whole months.
  func month(_ by: Int = 0) -> TripDay {
    let p = parts, months = p.year * 12 + p.month - 1 + by
    return TripDay(months / 12, months % 12 + 1, 1)
  }
  /// The first day of its week.
  func week(from start: Int) -> TripDay { self - (weekday - start + 7) % 7 }

  /// Noon there, in this phone's zone: only for writing it out.
  var date: Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    let p = parts
    return calendar.date(from: DateComponents(year: p.year, month: p.month, day: p.day, hour: 12)) ?? Date(timeIntervalSince1970: Double(number) * 86_400)
  }

  /// The day a moment falls on in a time zone.
  static func of(_ date: Date, _ zone: TimeZone = .current) -> TripDay {
    TripDay(Int(((date.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: date))) / 86_400).rounded(.down)))
  }
}

/// The days one looks at. The car knows what week and month it is; nothing here is taken from the phone.
struct TripQuery: Hashable {
  enum Kind: String, CaseIterable { case week, month, year, all, custom }
  var kind = Kind.month
  /// Any day in the week, month or year; nil is the running one.
  var day: TripDay?
  /// Only for two chosen dates, both included.
  var from: TripDay?
  var to: TripDay?

  init(_ kind: Kind = .month, day: TripDay? = nil) {
    self.kind = kind
    self.day = day
  }
  init(from: TripDay, to: TripDay) {
    kind = .custom
    self.from = min(from, to)
    self.to = max(from, to)
  }

  var row: Row {
    var row: Row = ["period": kind.rawValue]
    if [.week, .month, .year].contains(kind), let day { row["day"] = day.text }
    if kind == .custom, let from, let to {
      row["from"] = from.text
      row["to"] = to.text
    }
    return row
  }

  /// The period beside this one, given the days it was; nil where there is none.
  func moved(_ way: Int, from first: TripDay, to last: TripDay) -> TripQuery? {
    switch kind {
    case .all: return nil
    case .custom:
      let length = last.number - first.number + 1
      return TripQuery(from: first + way * length, to: last + way * length)
    case .week, .month, .year: return TripQuery(kind, day: way < 0 ? first - 1 : last + 1)
    }
  }
}
