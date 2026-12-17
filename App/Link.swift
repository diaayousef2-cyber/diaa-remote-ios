import CoreBluetooth

import CryptoKit

import Foundation

import Network

// A Link lives for one connection. All callbacks and writes are serialized on main.
import Security

func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
  bytes.map { String(format: "%02x", $0) }.joined()
}
final class Link: NSObject, CBPeripheralDelegate {
  static let service = CBUUID(string: "6b1f4c9e-2d3a-4f8b-a5c7-9e0d1b2c3f40")
  static let rx = CBUUID(string: "6b1f4c9e-2d3a-4f8b-a5c7-9e0d1b2c3f41")
  static let tx = CBUUID(string: "6b1f4c9e-2d3a-4f8b-a5c7-9e0d1b2c3f42")
  var network: NWConnection?
  var peer: CBPeripheral?
  var receiver: CBCharacteristic?
  private var notifications: CBCharacteristic?
  private var subscribed = false
  private let clock: () -> TimeInterval
  private var lastRadioReply: TimeInterval = 0
  var pending = RadioQueue(), wire = Wire()
  var pin = "", host = ""
  var packet: ((Packet) -> Void)?
  var budgetedBLE = false
  private var handlingControl = false
  func controlActive(_ active: Bool) {
    guard handlingControl != active else { return }
    handlingControl = active
    pump()
  }
  var receiving: (() -> Void)?
  var radioDrained: (() -> Void)?
  var radioIdle: Bool { pending.bytes == 0 && !pending.writing }
  var failure: ((String) -> Void)?
  init(clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
    self.clock = clock
  }
  func close(_ central: CBCentralManager?) {
    packet = nil
    receiving = nil
    radioDrained = nil
    failure = nil
    network?.cancel()
    if let peer {
      peer.delegate = nil
      central?.cancelPeripheralConnection(peer)
    }
  }
  func open(_ endpoint: NWEndpoint, expected: String) {
    let tls = NWProtocolTLS.Options()
    sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
    sec_protocol_options_set_verify_block(
      tls.securityProtocolOptions,
      { [weak self] _, trust, finish in
        guard let self,
          let chain = SecTrustCopyCertificateChain(sec_trust_copy_ref(trust).takeRetainedValue())
            as? [SecCertificate], let leaf = chain.first
        else {
          finish(false)
          return
        }
        self.pin = hex(SHA256.hash(data: SecCertificateCopyData(leaf) as Data))
        finish(expected.isEmpty || expected == self.pin)
      }, .main)
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    let c = NWConnection(to: endpoint, using: NWParameters(tls: tls, tcp: tcp))
    network = c
    c.stateUpdateHandler = { [weak self] state in
      guard let self else { return }
      switch state {
      case .ready: self.receive()
      case .failed(let e):
        self.failure?(
          !expected.isEmpty && !self.pin.isEmpty && expected != self.pin
            ? "Certificate changed. Verify the receiver before pairing again."
            : e.localizedDescription)
      default: break
      }
    }
    c.start(queue: .main)
  }
  private func receive() {
    network?.receive(minimumIncompleteLength: 1, maximumLength: 65536) {
      [weak self] data, _, end, error in
      guard let self, self.packet != nil else { return }
      if let data { self.consume(data) }
      if end || error != nil {
        self.failure?(error?.localizedDescription ?? "Receiver disconnected")
      } else if self.packet != nil {
        self.receive()
      }
    }
  }
  func consume(_ data: Data) {
    guard !data.isEmpty else { return }
    wire.allowBLEFragments = peer != nil
    receiving?()
    do { for frame in try wire.read(data) { packet?(frame) } } catch {
      failure?("Invalid DiaaTool frame")
    }
  }
  @discardableResult
  func send(_ row: Row) -> Bool {
    guard let bytes = try? Wire.encode(row) else { return false }
    if let network {
      network.send(
        content: bytes,
        completion: .contentProcessed { [weak self] e in
          if let e { self?.failure?(e.localizedDescription) }
        })
    } else {
      if row.str("type") == "input.touch", row.str("action") == "move", pending.bytes > 180 {
        return true
      }
      let type = row.str("type")
      let command = type.hasPrefix("control.") || type.hasSuffix(".watch") || type == "clipboard.ready"
      let pieces = budgetedBLE ? Wire.bluetoothFrames(bytes) : [bytes]
      do { try pending.push(pieces, priority: type == "pong", command: command) } catch {
        return false
      }
      if row.str("type") == "pong" { lastRadioReply = clock() }
      pump()
    }
    return true
  }
  @discardableResult
  func sendFile(_ request: Int, offset: Int, bytes: Data) -> Bool {
    guard let network, let content = try? Wire.file(request, offset: offset, bytes: bytes) else {
      return false
    }
    network.send(
      content: content,
      completion: .contentProcessed { [weak self] error in
        if let error { self?.failure?(error.localizedDescription) }
      })
    return true
  }
  private func pump() {
    guard subscribed, let peer, let receiver else { return }
    let mtu = min(
      peer.maximumWriteValueLength(for: .withResponse),
      peer.maximumWriteValueLength(for: .withoutResponse))
    guard mtu > 0 else {
      failure?("Bluetooth write unavailable")
      return
    }
    if let chunk = pending.next(mtu: mtu, holdOrdinary: handlingControl) {
      peer.writeValue(chunk, for: receiver, type: .withResponse)
    }
  }
  func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
    guard p === peer else { return }
    guard error == nil, let service = p.services?.first(where: { $0.uuid == Self.service }) else {
      failure?(error?.localizedDescription ?? "Remote service missing")
      return
    }
    p.discoverCharacteristics([Self.rx, Self.tx], for: service)
  }
  func peripheral(
    _ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?
  ) {
    guard p === peer, service.uuid == Self.service else { return }
    receiver = service.characteristics?.first { $0.uuid == Self.rx }
    guard error == nil, receiver != nil,
      let tx = service.characteristics?.first(where: { $0.uuid == Self.tx })
    else {
      failure?(error?.localizedDescription ?? "Remote characteristics missing")
      return
    }
    notifications = tx
    p.setNotifyValue(true, for: tx)
  }
  func peripheral(
    _ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?
  ) {
    guard p === peer, c === notifications else { return }
    if !subscribed { lastRadioReply = clock() }
    subscribed = error == nil && c.isNotifying
    if subscribed {
      pump()
    } else {
      failure?(error?.localizedDescription ?? "Bluetooth subscription lost")
    }
  }
  func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
    guard p === peer, c === receiver, pending.writing else { return }
    if let error {
      failure?(error.localizedDescription)
      return
    }
    pending.acknowledge()
    pump()
    if radioIdle { radioDrained?() }
  }
  func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
    guard p === peer, c === notifications else { return }
    guard error == nil, let bytes = c.value else {
      failure?(error?.localizedDescription ?? "Bluetooth read failed")
      return
    }
    consume(bytes)
    // A ping cannot pass a partially sent frame. Acknowledge ongoing traffic without adding a timer.
    if !budgetedBLE, subscribed, packet != nil, wire.hasPartialFrame,
      clock() - lastRadioReply >= 5
    {
      send(["type": "pong", "time": 0])
    }
  }
}
