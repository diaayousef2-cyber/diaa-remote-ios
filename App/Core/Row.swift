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
