import Foundation

/// Why a link did not become a session.
enum Refusal: Equatable {
  /// Nothing there, or it broke off.
  case unreachable(String)
  /// Something else answers here.
  case stranger
  /// Our car answers with a certificate other than the one we know.
  case certificate
  /// The car does not know this phone (any more).
  case denied(String)
  case version(String)
  /// The caller only wanted to know who answers.
  case known

  /// Trying again cannot help: the person has to do something.
  var isFinal: Bool {
    switch self {
    case .certificate, .denied, .version: return true
    default: return false
    }
  }

  var message: String {
    switch self {
    case .unreachable(let why): return why
    case .stranger: return "Another device answered."
    case .certificate: return "The car's certificate changed. Remove the car here and pair it again to be sure it is yours."
    case .denied(let why): return why.isEmpty ? "The car does not know this device. Pair it again." : why
    case .version(let why): return why
    case .known: return ""
    }
  }
}

/// Takes one link from its opening to the car's welcome. Proving who we are never happens before
/// the car named itself and, over Wi-Fi, showed the certificate we know.
final class Login {
  enum Step {
    case prove(Car)
    case pair(code: String)
    /// Keep the link while the person reads or types.
    case hold
    case stop(Refusal)
  }

  let transport: Transport
  private(set) var hello = Row()
  private(set) var ended = false
  private(set) var opened = false
  var kind: LinkKind { transport.kind }

  /// What to do with the car that greets.
  var decide: ((Login) -> Step)?
  var onOpened: (() -> Void)?
  /// The car gave this phone a token: to be kept at once, the code is used up.
  var onPaired: ((Car) -> Void)?
  /// The code was not accepted; another may be tried on this link.
  var onWrongCode: ((String) -> Void)?
  var onWelcome: ((Login, Car, Row) -> Void)?
  var onEnd: ((Login, Refusal) -> Void)?

  private let services: Services
  private var car: Car?
  private var pairing = false
  private var timer: Ticket?

  /// `reach`: seconds to get there; nil waits as long as it takes (Bluetooth does so without cost).
  init(_ transport: Transport, services: Services, reach: Double?) {
    self.transport = transport
    self.services = services
    transport.onEvent = { [weak self] in self?.handle($0) }
    if let reach { limit(reach, "The car did not answer") }
  }

  func start() { transport.open() }

  private func limit(_ seconds: Double, _ why: String) {
    timer?.cancel()
    timer = services.timers.after(seconds) { [weak self] in self?.stop(.unreachable(why)) }
  }

  private func handle(_ event: LinkEvent) {
    guard !ended else { return }
    switch event {
    case .opened:
      guard !opened else { return }
      opened = true
      // The first time, the phone asks its owner to allow the Bluetooth pairing meanwhile.
      limit(kind == .wifi ? 6 : 50, "The car did not greet")
      onOpened?()
    case .closed(let reason): stop(.unreachable(reason))
    case .file: break
    case .message(let row): handle(row)
    }
  }

  private func handle(_ row: Row) {
    switch row.str("type") {
    case "hello":
      guard hello.isEmpty else { return stop(.unreachable("The car greeted twice")) }
      let version = row.int("protocol")
      guard version == 2 else {
        return stop(.version(version < 2 ? "Update DiaaTool on the car to use this app." : "Update this app to use it with the car."))
      }
      guard !row.str("id").isEmpty, !row.str("nonce").isEmpty else { return stop(.stranger) }
      hello = row
      take(decide?(self) ?? .stop(.stranger))
    case "paired":
      let token = row.str("token"), device = row.str("device")
      guard pairing, token.count >= 16, !device.isEmpty else { return stop(.unreachable("The pairing was not valid")) }
      pairing = false
      let paired = Car(
        id: hello.str("id"), name: hello.str("name"), device: device, token: token, pin: transport.pin,
        addresses: kind == .wifi ? [transport.address].filter(NetPath.isLocal) : [],
        radio: kind == .bluetooth ? transport.address : "", lastConnected: nil, lastKind: kind)
      car = paired
      onPaired?(paired)
    case "welcome":
      guard let car else { return stop(.stranger) }
      let report = onWelcome
      finish()
      report?(self, car, row)
    case "denied": stop(.denied(row.str("reason")))
    case "bye": stop(.unreachable(row.str("reason").isEmpty ? "The car ended the connection" : row.str("reason")))
    case "error":
      if pairing {
        pairing = false
        limit(kind == .wifi ? 12 : 55, "Pairing took too long")
        onWrongCode?(row.str("message"))
      } else {
        stop(.unreachable(row.str("message")))
      }
    default: break
    }
  }

  private func take(_ step: Step) {
    switch step {
    case .stop(let refusal): stop(refusal)
    case .hold: limit(55, "Pairing took too long")
    case .pair(let code): pair(code)
    case .prove(let known):
      guard kind == .bluetooth || !known.pin.isEmpty && known.pin == transport.pin else { return stop(.certificate) }
      car = known
      let nonce = UUID().uuidString
      let proof = services.sign(known.token, "diaatool-auth\n\(hello.str("nonce"))\n\(nonce)")
      limit(kind == .wifi ? 12 : 30, "Signing in took too long")
      send(["type": "auth", "id": 1, "device": known.device, "nonce": nonce, "proof": proof])
    }
  }

  func pair(_ code: String) {
    guard !ended, !hello.isEmpty, !pairing else { return }
    pairing = true
    limit(20, "Pairing took too long")
    send(["type": "pair", "id": 1, "code": code, "name": services.deviceName, "platform": "ios"])
  }

  private func send(_ row: Row) {
    guard let packed = try? Pack.encode(row), transport.send(packed, .normal) else {
      return stop(.unreachable("The connection is not usable"))
    }
  }

  private func stop(_ refusal: Refusal) {
    guard !ended else { return }
    let report = onEnd
    cancel()
    report?(self, refusal)
  }

  /// The link lives on in a session.
  private func finish() {
    ended = true
    timer?.cancel()
    timer = nil
    transport.onEvent = nil
    onEnd = nil
    onWelcome = nil
    decide = nil
  }

  /// Ends it without a word to anyone.
  func cancel() {
    guard !ended else { return }
    finish()
    transport.close()
  }
}
