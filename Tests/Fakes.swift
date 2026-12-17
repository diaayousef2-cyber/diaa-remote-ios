protocol ObservableObject {}
@propertyWrapper struct Published<T> { var wrappedValue: T }
protocol CBCentralManagerDelegate {}
protocol CBPeripheralDelegate {}
struct CBUUID: Equatable { let string: String }
final class CBCharacteristic {
  let uuid: CBUUID
  var value: Data?
  var isNotifying = false
  init(_ id: CBUUID) { uuid = id }
}
final class CBService {
  let uuid: CBUUID
  var characteristics: [CBCharacteristic]?
  init(_ id: CBUUID) { uuid = id }
}
final class NWConnection {
  enum Completion { case contentProcessed((Error?) -> Void) }
  func cancel() {}
  func send(content: Data?, completion: Completion) {}
}
class CBPeripheral {
  enum Write { case withResponse, withoutResponse }
  enum State { case disconnected, connecting, connected, disconnecting }
  var state = State.disconnected
  var services: [CBService]?
  var mtu = 20
  var writes = [Data]()
  func discoverCharacteristics(_ ids: [CBUUID], for service: CBService) { requested = ids }
  func setNotifyValue(_ on: Bool, for c: CBCharacteristic) { c.isNotifying = on }
  func maximumWriteValueLength(for type: Write) -> Int { type == .withResponse ? 512 : mtu }
  func writeValue(_ data: Data, for c: CBCharacteristic, type: Write) { writes.append(data) }

  let identifier = UUID()
  weak var delegate: Link?
  var requested = [CBUUID]()
  func discoverServices(_ ids: [CBUUID]) { requested = ids }
}
class CBCentralManager {
  enum State { case poweredOn, poweredOff, unauthorized }
  var state = State.poweredOn
  var scanning = false
  var connectionAttempts = 0
  init(delegate: CBCentralManagerDelegate? = nil, queue: DispatchQueue? = nil) {}
  func scanForPeripherals(withServices: [CBUUID]) { scanning = true }
  func stopScan() { scanning = false }
  func connect(_ p: CBPeripheral) { connectionAttempts += 1 }
  func cancelPeripheralConnection(_ p: CBPeripheral) {}
  func retrievePeripherals(withIdentifiers: [UUID]) -> [CBPeripheral] { [] }
}
class NWBrowser {
  enum Descriptor { case bonjour(type: String, domain: String?) }
  enum Parameters { case tcp }
  struct Result { let endpoint: NWEndpoint }
  var browseResultsChangedHandler: (([Result], Int) -> Void)?
  init(for descriptor: Descriptor, using parameters: Parameters) {}
  func start(queue: DispatchQueue) {}
  func cancel() {}
}
class NWPathMonitor {
  static weak var current: NWPathMonitor?
  var pathUpdateHandler: ((Int) -> Void)?
  func start(queue: DispatchQueue) { Self.current = self }
  func cancel() { if Self.current === self { Self.current = nil } }
}
enum NWEndpoint {
  struct Host: ExpressibleByStringLiteral {
    init(_ value: String) {}
    init(stringLiteral value: String) {}
    static func ipv4(_ address: IPv4Address) -> Host { Host("") }
  }
  case hostPort(host: Host, port: Int)
  case service(name: String, type: String, domain: String, interface: String?)
}
struct IPv4Address { init?(_ address: String) { if address.isEmpty { return nil } } }
class Player {
  var aspect: CGFloat = 1
  var waiting = true
  var recover: (() -> Void)?
  func clear() {}
  func configure(_ hevc: Bool) {}
  func feed(_ data: Data, flags: Int) {}
}
