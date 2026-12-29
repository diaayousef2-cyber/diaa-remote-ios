import CryptoKit
import Foundation
import Network
import Security

/// The car over Wi-Fi: finding it (Bonjour), this phone's own networks, and TLS links to it.
final class WifiLinks: WifiService {
  static let port: UInt16 = 47800

  var onPath: ((NetPath) -> Void)?
  var onServices: (([CarService]) -> Void)?
  private(set) var path = NetPath()
  private var gateways = [String]()
  private var monitor: NWPathMonitor?
  private var browser: NWBrowser?
  private var owners = Owners()
  private var services = [CarService]()

  func watch(_ on: Bool) {
    if !on {
      monitor?.cancel()
      monitor = nil
      return
    }
    // The addresses are known now, without waiting for the monitor.
    path = NetPath(own: Self.addresses(), gateways: gateways)
    guard monitor == nil else { return }
    let monitor = NWPathMonitor()
    self.monitor = monitor
    monitor.pathUpdateHandler = { [weak self, weak monitor] network in
      guard let self, let monitor, self.monitor === monitor else { return }
      self.gateways = network.gateways.compactMap { endpoint in
        if case .hostPort(let host, _) = endpoint, case .ipv4(let address) = host { return Self.text(address) }
        return nil
      }
      let now = NetPath(own: Self.addresses(), gateways: self.gateways)
      self.path = now
      self.onPath?(now)
    }
    monitor.start(queue: .main)
  }

  private static func text(_ address: IPv4Address) -> String { address.rawValue.map { String($0) }.joined(separator: ".") }

  /// IPv4 addresses on Wi-Fi (en…) and on this phone's hotspot (bridge…).
  private static func addresses() -> [String] {
    var out = [String]()
    var first: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&first) == 0 else { return out }
    defer { freeifaddrs(first) }
    var next = first
    while let item = next?.pointee {
      next = item.ifa_next
      guard let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_INET), item.ifa_flags & UInt32(IFF_UP) != 0
      else { continue }
      let name = String(cString: item.ifa_name)
      guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
      let raw = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
      let text = withUnsafeBytes(of: raw) { $0.map { String($0) }.joined(separator: ".") }
      if NetPath.isLocal(text), !out.contains(text) { out.append(text) }
    }
    return out.sorted()
  }

  func browse(_ on: Bool, for owner: String) {
    guard owners.set(on, owner) else { return }
    guard owners.any else {
      browser?.cancel()
      browser = nil
      services = []
      return
    }
    if browser == nil { startBrowser() } else if on, !services.isEmpty { onServices?(services) }
  }

  private func startBrowser() {
    let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_diaatool._tcp", domain: nil), using: .tcp)
    self.browser = browser
    browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
      guard let self, let browser, self.browser === browser else { return }
      var list = [CarService]()
      for result in results {
        guard case .service(let name, _, _, _) = result.endpoint, !list.contains(where: { $0.name == name }) else { continue }
        var id = "", pin = ""
        if case .bonjour(let record) = result.metadata {
          id = record["id"] ?? ""
          pin = record["fp"] ?? ""
        }
        list.append(CarService(name: name, id: id, pin: pin))
      }
      list.sort { $0.name < $1.name }
      guard list != self.services else { return }
      self.services = list
      self.onServices?(list)
    }
    browser.stateUpdateHandler = { [weak self, weak browser] state in
      // The system gave up browsing (its daemon restarted): once more, if still wanted.
      guard case .failed = state, let self, let browser, self.browser === browser else { return }
      browser.cancel()
      self.browser = nil
      DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
        guard let self, self.owners.any, self.browser == nil else { return }
        self.startBrowser()
      }
    }
    browser.start(queue: .main)
  }

  func link(address: String) -> Transport {
    let parts = address.split(separator: ":")
    let host = parts.first.map(String.init) ?? address
    let port = parts.count == 2 ? UInt16(parts[1]) ?? Self.port : Self.port
    return StreamLink(TlsPort(.hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!)), address: host)
  }

  func link(service name: String) -> Transport {
    StreamLink(TlsPort(.service(name: name, type: "_diaatool._tcp", domain: "local.", interface: nil)), address: "")
  }
}

/// TLS over TCP. Any certificate is let through and its hash reported: whether it is the car's is
/// decided before anything about this phone is said.
private final class TlsPort: BytePort {
  let queue = DispatchQueue(label: "com.diaa.remote.wifi", qos: .userInitiated)
  private let endpoint: NWEndpoint
  private var connection: NWConnection?
  private var onData: ((Data) -> Void)?
  private var onClosed: ((String) -> Void)?
  private var pin = ""
  /// Counts the losses of the network under the link; a short one is waited out.
  private var gaps = 0

  init(_ endpoint: NWEndpoint) { self.endpoint = endpoint }

  func open(ready: @escaping (String, String) -> Void, data: @escaping (Data) -> Void, closed: @escaping (String) -> Void) {
    let tls = NWProtocolTLS.Options()
    sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
    sec_protocol_options_set_verify_block(
      tls.securityProtocolOptions,
      { [weak self] _, trust, finish in
        let reference = sec_trust_copy_ref(trust).takeRetainedValue()
        guard let self, let leaf = (SecTrustCopyCertificateChain(reference) as? [SecCertificate])?.first else {
          return finish(false)
        }
        self.pin = SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02x", $0) }.joined()
        finish(true)
      }, queue)
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    tcp.connectionTimeout = 6
    // What is sent and not taken for this long ends the link, instead of minutes.
    tcp.connectionDropTime = 10
    let parameters = NWParameters(tls: tls, tcp: tcp)
    parameters.prohibitedInterfaceTypes = [.cellular]
    parameters.preferNoProxies = true
    let connection = NWConnection(to: endpoint, using: parameters)
    queue.async { [self, connection] in
      guard onClosed == nil else { return }
      onData = data
      onClosed = closed
      self.connection = connection
      connection.stateUpdateHandler = { [weak self, weak connection] state in
        guard let self, let connection else { return }
        switch state {
        case .ready:
          ready(self.pin, Self.address(connection))
          self.receive()
        case .waiting(let error), .failed(let error): self.finish(Self.words(error))
        default: break
        }
      }
      connection.viabilityUpdateHandler = { [weak self] viable in
        guard let self else { return }
        self.gaps += 1
        let gap = self.gaps
        guard !viable else { return }
        self.queue.asyncAfter(deadline: .now() + 1.5) { [weak self] in
          if let self, self.gaps == gap { self.finish("Wi-Fi was lost") }
        }
      }
      connection.start(queue: queue)
    }
  }

  private static func address(_ connection: NWConnection) -> String {
    guard case .hostPort(let host, _)? = connection.currentPath?.remoteEndpoint, case .ipv4(let address) = host else { return "" }
    return address.rawValue.map { String($0) }.joined(separator: ".")
  }

  private static func words(_ error: NWError) -> String {
    if case .posix(let code) = error, code == .ECONNREFUSED { return "DiaaTool's receiver is not running there" }
    return error.localizedDescription
  }

  private func receive() {
    connection?.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, end, error in
      guard let self, self.connection != nil else { return }
      if let data, !data.isEmpty { self.onData?(data) }
      if let error { return self.finish(Self.words(error)) }
      if end { return self.finish("The car ended the connection") }
      self.receive()
    }
  }

  private(set) var waiting = 0

  func write(_ bytes: Data) {
    guard let connection else { return }
    waiting += bytes.count
    connection.send(content: bytes, completion: .contentProcessed { [weak self] error in
      self?.waiting -= bytes.count
      if let error { self?.finish(Self.words(error)) }
    })
  }

  private func finish(_ reason: String) {
    guard let report = onClosed, connection != nil else { return }
    stop()
    report(reason)
  }

  private func stop() {
    connection?.stateUpdateHandler = nil
    connection?.viabilityUpdateHandler = nil
    connection?.cancel()
    connection = nil
    onData = nil
  }

  func close() {
    // Holds this object until it is done; the link may already be gone.
    queue.async { self.stop() }
  }
}
