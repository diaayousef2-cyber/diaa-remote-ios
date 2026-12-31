import Foundation

/// One message or a part of one: whole numbers are Int, decimals Double, null is NSNull (or absent).
typealias Row = [String: Any]

extension Dictionary where Key == String, Value == Any {
  func str(_ key: String) -> String { self[key] as? String ?? "" }
  func int(_ key: String) -> Int { Self.whole(self[key]) ?? 0 }
  func num(_ key: String) -> Double? { Self.number(self[key]) }
  func flag(_ key: String) -> Bool { self[key] as? Bool ?? false }
  func rows(_ key: String) -> [Row] { self[key] as? [Row] ?? (self[key] as? [Any])?.compactMap { $0 as? Row } ?? [] }
  func obj(_ key: String) -> Row { self[key] as? Row ?? [:] }
  func has(_ key: String) -> Bool { self[key].map { !($0 is NSNull) } ?? false }
  func texts(_ key: String) -> [String] { (self[key] as? [Any])?.compactMap { $0 as? String } ?? [] }
  func ints(_ key: String) -> [Int] { (self[key] as? [Any])?.compactMap { Self.whole($0) } ?? [] }
  /// A whole number, or nil when it is absent, null or not a number.
  func whole(_ key: String) -> Int? { Self.whole(self[key]) }

  private static func whole(_ value: Any?) -> Int? {
    guard let value, type(of: value) != Bool.self else { return nil }
    if let whole = value as? Int { return whole }
    guard let decimal = value as? Double, decimal.isFinite, abs(decimal) < 9e15 else { return nil }
    return Int(decimal.rounded())
  }
  private static func number(_ value: Any?) -> Double? {
    guard let value, type(of: value) != Bool.self else { return nil }
    if let whole = value as? Int { return Double(whole) }
    return (value as? Double).flatMap { $0.isFinite ? $0 : nil }
  }
}

struct RemoteError: LocalizedError, Equatable {
  let code: String
  let message: String
  init(code: String, message: String) {
    self.code = code
    self.message = message
  }
  init(_ row: Row) { self.init(code: row.str("code"), message: row.str("message").isEmpty ? "The car refused this." : row.str("message")) }
  var errorDescription: String? { message }
}

/// A form's field that is not a number yet.
struct InvalidField: Error { let key: String }

/// Whether two message values are equal; ordered objects count as objects.
func same(_ a: Any?, _ b: Any?) -> Bool {
  func plain(_ value: Any?) -> Any? { (value as? Pack.Pairs).map { Row($0.list, uniquingKeysWith: { $1 }) } ?? value }
  guard let a = plain(a), let b = plain(b) else { return a == nil && b == nil }
  if type(of: a) == Bool.self || type(of: b) == Bool.self {
    return type(of: a) == type(of: b) && a as? Bool == b as? Bool
  }
  if let a = a as? String { return a == b as? String }
  if a is NSNull || b is NSNull { return a is NSNull && b is NSNull }
  if let a = a as? Row {
    guard let b = b as? Row, a.count == b.count else { return false }
    return a.allSatisfy { same($1, b[$0]) }
  }
  if let a = a as? [Any] {
    guard let b = b as? [Any], a.count == b.count else { return false }
    return zip(a, b).allSatisfy { same($0, $1) }
  }
  let x = (a as? Int).map(Double.init) ?? a as? Double, y = (b as? Int).map(Double.init) ?? b as? Double
  return x != nil && x == y
}

/// Rows as a table a spreadsheet opens: one column per field, and no text it would run as a formula.
func csv(_ rows: [Row]) -> String {
  func quote(_ text: String) -> String {
    let risky = text.trimmingCharacters(in: .whitespacesAndNewlines).first.map { "=+-@".contains($0) } ?? false
    return "\"" + (risky ? "'" : "") + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
  }
  func cell(_ value: Any?) -> String {
    guard let value, !(value is NSNull) else { return "" }
    if type(of: value) == Bool.self || value is Int || value is Double { return "\(value)" }
    return quote(value as? String ?? "\(value)")
  }
  let keys = Set(rows.flatMap(\.keys)).sorted()
  let lines = rows.map { row in keys.map { cell(row[$0]) }.joined(separator: ",") }
  return ([keys.map(quote).joined(separator: ",")] + lines).joined(separator: "\r\n")
}
