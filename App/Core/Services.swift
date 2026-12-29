import Foundation

/// A piece of work that will happen later, unless it is cancelled.
protocol Ticket: AnyObject { func cancel() }

protocol Timers: AnyObject {
  /// Seconds that only ever go forward.
  var now: Double { get }
  /// Once, on the main thread.
  func after(_ seconds: Double, _ work: @escaping () -> Void) -> Ticket
}

/// Small files of this app. Reads are for launch and opening a car; writes happen later, in order.
protocol Storage: AnyObject {
  func read(_ name: String) -> Data?
  /// nil removes it.
  func write(_ name: String, _ data: Data?)
}

/// Who needs something that runs only while somebody does.
struct Owners {
  private var names = Set<String>()
  var any: Bool { !names.isEmpty }

  /// Whether this owner came or went.
  mutating func set(_ on: Bool, _ name: String) -> Bool {
    on ? names.insert(name).inserted : names.remove(name) != nil
  }
}

enum FileNames {
  /// A car's id as part of a file name.
  static func safe(_ id: String) -> String {
    let plain = String(id.unicodeScalars.filter { $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0)) }.map(Character.init).prefix(64))
    return plain.isEmpty ? "car" : plain
  }
}

/// The phone's own place in the local networks.
struct NetPath: Equatable {
  /// This phone's IPv4 addresses on Wi-Fi and on its own hotspot (never the cellular one).
  var own = [String]()
  var gateways = [String]()

  var reachesLan: Bool { !own.isEmpty }

  static let hotspotHost = "172.20.10.1"

  static func parts(_ address: String) -> [Int]? {
    let parts = address.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
    guard parts.count == 4, parts.allSatisfy({ $0.map { (0...255).contains($0) } ?? false }) else { return nil }
    return parts.compactMap { $0 }
  }

  /// An IPv4 address of a local network, the only kind a car has.
  static func isLocal(_ address: String) -> Bool {
    guard let p = parts(address) else { return false }
    return p[0] == 10 || p[0] == 192 && p[1] == 168 || p[0] == 172 && (16...31).contains(p[1]) || p[0] == 100 && (64...127).contains(p[1])
  }

  /// Whether an address is on a network this phone is in (a home network is a /24 or close to it).
  func near(_ address: String) -> Bool {
    guard let p = Self.parts(address) else { return false }
    return own.contains { Self.parts($0).map { $0[0] == p[0] && $0[1] == p[1] && $0[2] == p[2] } ?? false }
  }

  /// Where a car can be without anyone having said so.
  var guesses: [String] {
    var out = gateways.filter { Self.isLocal($0) && !own.contains($0) }
    // A car that is the hotspot has the first address of its network, also when no gateway is named.
    for address in own where address != Self.hotspotHost {
      guard let p = Self.parts(address), Self.isLocal(address) else { continue }
      let first = "\(p[0]).\(p[1]).\(p[2]).1"
      if !own.contains(first) && !out.contains(first) { out.append(first) }
    }
    return out
  }

  /// This phone's own hotspot gives its guests these addresses.
  var guests: [String] {
    own.contains(Self.hotspotHost) ? (2...14).map { "172.20.10.\($0)" } : []
  }
}

/// A car's announcement in the local network (Bonjour).
struct CarService: Equatable {
  let name: String
  let id: String
  let pin: String
}

protocol WifiService: AnyObject {
  var path: NetPath { get }
  /// The path changed (only while watching).
  var onPath: ((NetPath) -> Void)? { get set }
  func watch(_ on: Bool)
  var onServices: (([CarService]) -> Void)? { get set }
  /// Owner-counted. Each new owner hears the whole list.
  func browse(_ on: Bool, for owner: String)
  func link(address: String) -> Transport
  func link(service name: String) -> Transport
}

protocol RadioService: AnyObject {
  /// Why Bluetooth cannot be used now; nil when it can (or was not tried yet).
  var problem: String? { get }
  var onProblem: (() -> Void)? { get set }
  /// A peripheral with DiaaTool's service: its id on this phone and its name.
  var onFound: ((String, String) -> Void)? { get set }
  /// Owner-counted. For each new owner everything in reach is reported anew.
  func scan(_ on: Bool, for owner: String)
  /// A link to a peripheral this phone has seen before. It waits, without scanning, until the car
  /// is in reach.
  func link(peripheral id: String) -> Transport
}

/// Everything the session needs from the phone.
struct Services {
  var timers: Timers
  var storage: Storage
  var wifi: WifiService
  var radio: RadioService
  var deviceName: String
  /// HMAC-SHA256 as lowercase hex: key, message.
  var sign: (String, String) -> String
  /// A yes/no setting (Pref) with its default.
  var preference: (String) -> Bool
  /// A system notice: title, text.
  var notify: (String, String) -> Void
  /// The microphone and the speaker, made when somebody first talks or listens.
  var voice: () -> VoiceAudio? = { nil }
  /// The full link behind a short one, found over the phone's own internet; nil when it has none.
  var expand: (URL, @escaping (URL?) -> Void) -> Void = { $1(nil) }
}
