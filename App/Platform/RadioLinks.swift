import CoreBluetooth
import Foundation

/// The car over Bluetooth LE. The system's Bluetooth starts with the first use, so the question
/// for permission comes when it is needed. Everything of it happens on the main queue except the
/// packets, which go to their link's own queue at once.
final class RadioLinks: NSObject, RadioService, CBCentralManagerDelegate {
  static let service = CBUUID(string: "6b1f4c9e-2d3a-4f8b-a5c7-9e0d1b2c3f40")
  static let write = CBUUID(string: "6b1f4c9e-2d3a-4f8b-a5c7-9e0d1b2c3f41")
  static let notify = CBUUID(string: "6b1f4c9e-2d3a-4f8b-a5c7-9e0d1b2c3f42")

  private(set) var problem: String?
  var onProblem: (() -> Void)?
  var onFound: ((String, String) -> Void)?

  private var central: CBCentralManager?
  private var owners = Owners()
  private var known = [UUID: CBPeripheral]()
  private var ports = [UUID: GattPort]()
  /// Peripherals whose last connection is still being taken down: the next one waits for that.
  private var closing = Set<UUID>()

  @discardableResult private func ready() -> Bool {
    if central == nil {
      central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }
    return central?.state == .poweredOn
  }

  // MARK: finding

  func scan(_ on: Bool, for owner: String) {
    guard owners.set(on, owner) else { return }
    if on {
      if ready() { startScan() }
    } else if !owners.any, central?.state == .poweredOn {
      central?.stopScan()
    }
  }

  /// Asking again reports everything in reach anew.
  private func startScan() { central?.scanForPeripherals(withServices: [Self.service]) }

  func centralManager(
    _ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber
  ) {
    known[peripheral.identifier] = peripheral
    let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
    onFound?(peripheral.identifier.uuidString, name)
  }

  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    let before = problem
    switch central.state {
    case .poweredOn: problem = nil
    case .poweredOff: problem = "Bluetooth is off"
    case .unauthorized: problem = "Allow Bluetooth in Settings"
    case .resetting: problem = "Bluetooth is restarting"
    case .unsupported: problem = "This device has no Bluetooth LE"
    default: return
    }
    if central.state == .poweredOn {
      if owners.any { startScan() }
      for port in ports.values { connect(port) }
    } else {
      closing.removeAll()
      known.removeAll()
      let open = ports
      ports.removeAll()
      open.values.forEach { $0.ended(problem ?? "Bluetooth is not ready") }
    }
    if before != problem { onProblem?() }
  }

  // MARK: links

  func link(peripheral id: String) -> Transport {
    let port = GattPort(UUID(uuidString: id) ?? UUID(), self)
    return RadioLink(port, address: id)
  }

  fileprivate func open(_ port: GattPort) {
    // A newer link to the same car takes its place.
    if let old = ports[port.id] {
      close(old)
      old.ended("Replaced by a newer connection")
    }
    ports[port.id] = port
    if ready() { connect(port) } else if let problem { fail(port, problem) }
  }

  private func fail(_ port: GattPort, _ reason: String) {
    guard ports[port.id] === port else { return }
    ports[port.id] = nil
    port.ended(reason)
  }

  private func connect(_ port: GattPort) {
    guard let central, central.state == .poweredOn, port.peripheral == nil, !closing.contains(port.id) else { return }
    guard let peripheral = known[port.id] ?? central.retrievePeripherals(withIdentifiers: [port.id]).first else {
      return fail(port, "This phone has not met the car over Bluetooth yet")
    }
    known[port.id] = peripheral
    port.peripheral = peripheral
    if peripheral.state == .disconnecting {
      port.peripheral = nil
      closing.insert(port.id)
      return
    }
    // Waits as long as it takes, at no cost: the radio's own controller watches for the car.
    central.connect(peripheral)
  }

  fileprivate func close(_ port: GattPort) {
    guard ports[port.id] === port else { return }
    ports[port.id] = nil
    guard let central, central.state == .poweredOn, let peripheral = port.peripheral else { return }
    if peripheral.delegate === port { peripheral.delegate = nil }
    if peripheral.state == .connected || peripheral.state == .disconnecting { closing.insert(port.id) }
    central.cancelPeripheralConnection(peripheral)
    guard closing.contains(port.id) else { return }
    // The system does not always report the end of a connection it was asked to end.
    let id = port.id
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.closed(id) }
  }

  /// The last connection is gone: a link that waited for that may begin.
  private func closed(_ id: UUID) {
    guard closing.remove(id) != nil, let port = ports[id] else { return }
    connect(port)
  }

  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    guard let port = ports[peripheral.identifier], port.peripheral === peripheral else {
      return central.cancelPeripheralConnection(peripheral)
    }
    port.connected()
  }

  func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
    gone(peripheral, error?.localizedDescription ?? "Bluetooth could not connect")
  }

  func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
    gone(peripheral, error?.localizedDescription ?? "Bluetooth was disconnected")
  }

  private func gone(_ peripheral: CBPeripheral, _ reason: String) {
    let id = peripheral.identifier
    if closing.contains(id) { return closed(id) }
    // The end of an attempt given up earlier can arrive after the next one began.
    guard let port = ports[id], port.peripheral === peripheral, peripheral.state != .connecting, peripheral.state != .connected
    else { return }
    fail(port, reason)
  }
}

/// One connection to the car's GATT service, as packets.
private final class GattPort: NSObject, PacketPort, CBPeripheralDelegate {
  let id: UUID
  let queue = DispatchQueue(label: "com.diaa.remote.ble", qos: .userInitiated)
  var peripheral: CBPeripheral?
  private weak var owner: RadioLinks?
  private var writing: CBCharacteristic?
  private var onConnected: (() -> Void)?
  private var onSubscribed: (() -> Void)?
  private var onAnswered: (() -> Void)?
  private var onPacket: ((Data) -> Void)?
  private var onClosed: ((String) -> Void)?

  // Read on `queue`, written on the main queue.
  private let lock = NSLock()
  private var target: (CBPeripheral, CBCharacteristic)?

  init(_ id: UUID, _ owner: RadioLinks) {
    self.id = id
    self.owner = owner
  }

  func open(
    connected: @escaping () -> Void, subscribed: @escaping () -> Void, answered: @escaping () -> Void,
    packet: @escaping (Data) -> Void, closed: @escaping (String) -> Void
  ) {
    onConnected = connected
    onSubscribed = subscribed
    onAnswered = answered
    onPacket = packet
    onClosed = closed
    owner?.open(self)
  }

  // MARK: on the link's queue

  private var now: (CBPeripheral, CBCharacteristic)? {
    lock.lock()
    defer { lock.unlock() }
    return target
  }

  var packetSize: Int {
    guard let (peripheral, _) = now else { return 0 }
    // With a response the system allows more than a packet, and cuts it up itself: never wanted.
    return min(peripheral.maximumWriteValueLength(for: .withoutResponse), peripheral.maximumWriteValueLength(for: .withResponse))
  }

  var canWriteNow: Bool { now?.0.canSendWriteWithoutResponse ?? false }

  func write(_ packet: Data, response: Bool) {
    guard let (peripheral, characteristic) = now else { return }
    peripheral.writeValue(packet, for: characteristic, type: response ? .withResponse : .withoutResponse)
  }

  // MARK: on the main queue

  func close() {
    // Called from wherever the last holder let go.
    if Thread.isMainThread { finish() } else { DispatchQueue.main.async { self.finish() } }
  }

  private func finish() {
    forget()
    owner?.close(self)
  }

  private func forget() {
    onConnected = nil
    onSubscribed = nil
    onAnswered = nil
    onPacket = nil
    onClosed = nil
    lock.lock()
    target = nil
    lock.unlock()
  }

  func ended(_ reason: String) {
    let report = onClosed
    if peripheral?.delegate === self { peripheral?.delegate = nil }
    peripheral = nil
    forget()
    queue.async { report?(reason) }
  }

  func connected() {
    guard let peripheral, let onConnected else { return }
    queue.async(execute: onConnected)
    peripheral.delegate = self
    peripheral.discoverServices([RadioLinks.service])
  }

  /// This connection is of no use: the car is asked for a new one.
  private func broken(_ reason: String) {
    let report = onClosed
    finish()
    queue.async { report?(reason) }
  }

  func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    guard let service = peripheral.services?.first(where: { $0.uuid == RadioLinks.service }) else {
      return broken(error?.localizedDescription ?? "DiaaTool's receiver is not running on the car")
    }
    peripheral.discoverCharacteristics([RadioLinks.write, RadioLinks.notify], for: service)
  }

  func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
    writing = service.characteristics?.first { $0.uuid == RadioLinks.write }
    guard writing != nil, let notify = service.characteristics?.first(where: { $0.uuid == RadioLinks.notify }) else {
      return broken(error?.localizedDescription ?? "The car's Bluetooth service is not complete")
    }
    peripheral.setNotifyValue(true, for: notify)
  }

  /// The car's receiver went away or came anew (it restarted): begin again.
  func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidated: [CBService]) {
    if invalidated.contains(where: { $0.uuid == RadioLinks.service }) { broken("The car's receiver restarted") }
  }

  func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
    guard characteristic.uuid == RadioLinks.notify else { return }
    guard error == nil, characteristic.isNotifying, let writing else {
      return broken(error?.localizedDescription ?? "The car ended the Bluetooth session")
    }
    lock.lock()
    target = (peripheral, writing)
    lock.unlock()
    if let onSubscribed { queue.async(execute: onSubscribed) }
  }

  func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
    guard characteristic.uuid == RadioLinks.notify, let packet = characteristic.value, let onPacket else { return }
    queue.async { onPacket(packet) }
  }

  func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
    if let error { return broken(error.localizedDescription) }
    if let onAnswered { queue.async(execute: onAnswered) }
  }
}
