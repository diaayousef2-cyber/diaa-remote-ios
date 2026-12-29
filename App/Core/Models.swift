import Foundation

enum LinkKind: String, Codable { case wifi, bluetooth }

enum Connection: Equatable {
  case offline, searching
  case connecting(LinkKind)
  case online(LinkKind)
  /// Not connected and trying by itself: why.
  case waiting(String)
}

/// A paired car: how to prove it is us, and every way it was ever reached.
struct Car: Codable, Identifiable, Equatable {
  var id: String
  var name: String
  var device: String
  var token: String
  /// SHA-256 of its certificate (64 lowercase hex); "" until known.
  var pin: String
  /// Addresses it was reached at or said it has, newest first.
  var addresses: [String]
  /// Its Bluetooth peripheral on this phone; "" until known.
  var radio: String
  var lastConnected: Date?
  var lastKind: LinkKind = .wifi

  static let maxAddresses = 8

  /// The addresses with these first; whether that changed anything.
  mutating func learn(addresses new: [String]) -> Bool {
    let old = addresses
    var seen = Set<String>()
    addresses = Array((new.filter(NetPath.isLocal) + old).filter { seen.insert($0).inserted }.prefix(Self.maxAddresses))
    return addresses != old
  }
}

struct FoundCar: Identifiable, Equatable {
  let id: String
  let name: String
  let kind: LinkKind
  let saved: Bool
}

struct PairingPrompt: Equatable {
  let carName: String
  let kind: LinkKind
  /// "AA:BB…" to compare with the car; nil over Bluetooth.
  let fingerprint: String?
  let needsCode: Bool
}

struct ParkedPlace: Codable, Equatable {
  var lat: Double
  var lon: Double
  var at: Date
  var parked: Bool
}

struct Toast: Identifiable, Equatable {
  enum Kind { case info, success, warning, error }
  let id: UUID
  var kind: Kind
  var text: String
}

/// UserDefaults keys (also for @AppStorage) with their defaults.
enum Pref {
  static let theme = "theme"  // 0 system, 1 light, 2 dark
  static let automatic = "automatic"  // true: connect at launch
  static let avc = "avc"  // false
  static let mouse = "mouse"  // true
  static let alerts = "alerts"  // false: say when charging ends
  static let favorites = "favorites"
  static let sounds = "sounds"  // outside sounds at hand, per car
  static let haptics = "haptics"  // true
  static let keepAwake = "keepAwake"  // false
  static let clipPlaces = "clipPlaces"  // true: a copied location goes to the car by itself
  static let clipNumbers = "clipNumbers"  // true: digits on the clipboard are worth a look

  static let defaults: [String: Any] = [
    theme: 0, automatic: true, avc: false, mouse: true, alerts: false, haptics: true, keepAwake: false, clipPlaces: true, clipNumbers: true,
  ]
}
