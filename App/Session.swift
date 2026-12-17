import CoreBluetooth

import CryptoKit

import Network

import SwiftUI

import UserNotifications

enum Page: String, CaseIterable, Identifiable {
  case cars = "Cars"
  case controls = "Control center"
  case status = "Status"
  case screen = "Screen"
  case cameras = "Cameras"
  case companion = "Companion"
  case trips = "Trips"
  case charging = "Charging"
  case automations = "Automations"
  case logs = "Logs"
  case restart = "Maintenance"
  case settings = "Settings"
  var id: String { rawValue }
  var icon: String {
    switch self {
    case .cars: return "car.2"
    case .controls: return "switch.2"
    case .status: return "gauge.with.dots.needle.67percent"
    case .screen: return "display"
    case .cameras: return "camera"
    case .companion: return "arrow.left.arrow.right"
    case .trips: return "point.topleft.down.to.point.bottomright.curvepath"
    case .charging: return "bolt.car"
    case .automations: return "bolt.badge.clock"
    case .logs: return "list.bullet.rectangle"
    case .restart: return "wrench.and.screwdriver"
    case .settings: return "gearshape"
    }
  }
  func available(_ a: Access) -> Bool {
    switch self {
    case .cars, .settings, .companion: return true
    case .cameras: return a.permits("camera.list")
    default: return a.allowed.contains(String(describing: self))
    }
  }
}
final class Session: NSObject, ObservableObject, CBCentralManagerDelegate {
  @Published var cars = [Car]()
  @Published var nearby = [String: NWEndpoint]()
  @Published var radios = [UUID: CBPeripheral]()
  @Published var connection = "Offline"
  @Published var issue = ""
  @Published var notice = ""
  @Published var radioState = "Scan for nearby cars"
  @Published var hello = Row()
  @Published var welcome = Row()
  @Published var charge = Row()
  @Published var status = Row()
  @Published var controls = Row()
  @Published var access = Access()
  @Published var page: Page? = .cars
  @Published var pairing = false
  @Published var history = [String]()
  @Published var busy = Set<Int>()
  @Published private(set) var loadingPanels = Set<String>()
  @Published var cameraList = [Row]()
  @Published var stream = 0
  @Published var stats = ""
  @Published var picture = false
  @Published private(set) var videoReady = false
  let player = Player()
  let companion = CompanionClient()
  var link: Link?, central: CBCentralManager?, browser: NWBrowser?
  private var networkMonitor: NWPathMonitor?
  private var receivedPath = false
  private var handoff: Link?
  private var handoffHello = Row(), handoffWelcome = Row()
  private var handoffDeadline: TimeInterval?
  private var handoffPinnedCar: Car?
  private var handoffCandidates = [(NWEndpoint, String)]()
  private var networkHintPending = false
  private var refreshNetworkHint = false
  private var triedWiFi = Set<String>()
  private var promotedWiFi = false
  var active: Car?, expected: Car?, target: NWEndpoint?, candidate: Car?
  var ready: Bool { !welcome.isEmpty }
  var ble: Bool { link?.peer != nil }
  var budgetedBLE: Bool { ble && welcome.flag("bleBudget") }
  private var batteryPanelVisible = false
  var pin: String { link?.pin ?? "" }
  var panelChanges = [String: [Int: Row]]()
  var extraIcons = [String: Row]()
  var flushScheduled = false
  var verifiedPair: (id: String, pin: String, code: String)?
  var awaitingPair = false
  var addNetwork: Bool {
    pairing && !ble && cars.contains { $0.id == hello.str("id") && $0.pin.isEmpty }
  }
  var pendingRadio: Car?
  private var closingRadios = Set<UUID>()
  private var radioReconnectDeadline: TimeInterval?
  var watched = Set<String>()
  var generation = 0, serial = 10, attempt = 0
  private var lastTraffic: TimeInterval = 0
  private var loginDeadline: TimeInterval?
  private var deadlineTimer: Timer?
  private var scheduledDeadline: TimeInterval?
  private var monitorInForeground = true
  private var scanTimer: Timer?
  var retry: DispatchWorkItem?, resumeCar: Car?
  struct Pending {
    let type: String
    var deadline: TimeInterval
    let reply: (Row) -> Void
    var changesCar: Bool {
      type.hasPrefix("control.") || type.hasPrefix("restart.") || type.hasSuffix(".set")
        || [
          "unpair", "logs.clear", "trips.place.remove", "automations.save", "automations.enable",
          "automations.delete", "automations.done", "screen.power",
        ].contains(type)
    }
    var companionRequest: Bool {
      type.hasPrefix("clipboard.") || type.hasPrefix("files.") || type.hasPrefix("capture.")
    }
  }
  var waiting = [Int: Pending]()
  @Published var openingVideo = false
  @Published var cameraVideo = false
  var restartDeadline: TimeInterval?
  var retryCar: Car?
  @Published var recovery: (String, String, String)?
  var wantsRadio = false
  private let pairingStore: PairingStore
  private var loadedPairings = false

  var streamEpoch = 0
  private var streamSource: Page?
  var cancelScreenTouches: (() -> Void)?
  @Published var formatLabel = ""
  init(pairingStore: PairingStore = PairingStore()) {
    self.pairingStore = pairingStore
    super.init()
    _ = loadPairings()
    player.recover = { [weak self] in
      guard let self, self.stream > 0 else { return }
      if self.videoReady { self.videoReady = false }
      self.send("stream.keyframe", ["stream": self.stream])
    }
  }
  private func loadPairings() -> Bool {
    do {
      cars = try pairingStore.load()
      loadedPairings = true
      return true
    } catch {
      issue = "Could not read saved cars from app storage."
      return false
    }
  }
  func log(_ line: String) {
    history.insert(Date().formatted(date: .omitted, time: .standard) + "  " + line, at: 0)
    if history.count > 300 { history.removeLast() }
  }
  func discover() {
    guard monitorInForeground, !ready || ble || page == .cars else {
      browser?.cancel()
      browser = nil
      if !nearby.isEmpty { nearby.removeAll() }
      return
    }
    if ble && ready && networkMonitor == nil { monitorHandoff() }
    guard browser == nil else { return }
    let b = NWBrowser(for: .bonjour(type: "_diaatool._tcp", domain: nil), using: .tcp)
    browser = b
    b.browseResultsChangedHandler = { [weak self, weak b] results, _ in
      guard let self, let b, self.browser === b else { return }
      var found = [String: NWEndpoint]()
      for result in results {
        if case .service(let name, _, _, _) = result.endpoint { found[name] = result.endpoint }
      }
      self.nearby = found
      self.offerDiscoveredWiFi()
    }
    b.start(queue: .main)
  }

  private func monitorHandoff() {
    let paths = NWPathMonitor()
    networkMonitor = paths
    // The monitor delivers the initial path too. Use that for the first address request.
    receivedPath = false
    paths.pathUpdateHandler = { [weak self, weak paths] _ in
      guard let self, let paths, self.networkMonitor === paths else { return }
      if self.receivedPath { self.triedWiFi.removeAll() }
      self.receivedPath = true
      self.offerDiscoveredWiFi()
      self.requestWiFiHints()
    }
    paths.start(queue: .main)
  }

  private func offerDiscoveredWiFi() {
    guard ble, ready, let car = handoffPinnedCar ?? active, !car.pin.isEmpty,
      let endpoint = nearby[car.name] else { return }
    enqueueWiFi(endpoint, host: "", car: car)
  }

  private func requestWiFiHints() {
    guard ble, ready, welcome.flag("wifiHandoff"), let saved = active else { return }
    // A path change can overtake a reply already queued on the radio.
    if networkHintPending || !busy.isEmpty { refreshNetworkHint = true; return }
    refreshNetworkHint = false
    networkHintPending = true
    let owner = generation
    send("wifi.endpoints") { [weak self] row in
      guard let self, self.generation == owner else { return }
      self.networkHintPending = false
      guard self.ble, !self.refreshNetworkHint, row.str("type") == "wifi.endpoints.result" else { return }
      var car = saved
      let pin = row.str("fingerprint").replacingOccurrences(of: ":", with: "").lowercased()
      guard pin.count == 64, pin.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
        car.pin.isEmpty || car.pin == pin
      else { return }
      car.pin = pin
      self.handoffPinnedCar = car
      if let endpoint = self.nearby[car.name] { self.enqueueWiFi(endpoint, host: "", car: car) }
      for host in (row["addresses"] as? [String] ?? []).prefix(6) {
        guard let address = IPv4Address(host) else { continue }
        self.enqueueWiFi(.hostPort(host: .ipv4(address), port: 47800), host: host, car: car)
      }
    }
  }

  private func enqueueWiFi(_ endpoint: NWEndpoint, host: String, car: Car) {
    guard handoffCandidates.count < 7, triedWiFi.insert(String(describing: endpoint)).inserted else { return }
    handoffCandidates.append((endpoint, host))
    handoffPinnedCar = car
    startWiFiAttempt()
  }

  private func startWiFiAttempt() {
    guard ble, handoff == nil, !handoffCandidates.isEmpty, let car = handoffPinnedCar else { return }
    let (endpoint, host) = handoffCandidates.removeFirst()
    let probe = Link()
    handoff = probe
    probe.host = host
    handoffDeadline = ProcessInfo.processInfo.systemUptime + 4
    probe.failure = { [weak self, weak probe] _ in
      guard let self, self.handoff === probe else { return }
      self.finishHandoffAttempt()
    }
    probe.packet = { [weak self, weak probe] packet in
      guard let self, let probe, self.handoff === probe, case .message(let row) = packet else { return }
      switch row.str("type") {
      case "hello":
        guard probe.pin == car.pin, row.str("id") == car.id, row.int("protocol") == 1,
          !row.str("nonce").isEmpty, self.handoffHello.isEmpty
        else { self.finishHandoffAttempt(); return }
        self.handoffHello = row
        guard probe.send(self.authentication(for: car, challenge: row, radio: false)) else {
          self.finishHandoffAttempt()
          return
        }
      case "welcome":
        guard !self.handoffHello.isEmpty, row.int("re") == 1 else { self.finishHandoffAttempt(); return }
        self.handoffWelcome = row
        self.handoffDeadline = ProcessInfo.processInfo.systemUptime + 80
        self.scheduleDeadline()
        self.promoteWiFiIfReady()
      case "ping": probe.send(["type": "pong", "time": row.int("time")])
      case "bye", "denied", "error": self.finishHandoffAttempt()
      default: break
      }
    }
    probe.open(endpoint, expected: car.pin)
    scheduleDeadline()
  }

  private func finishHandoffAttempt() {
    handoff?.close(nil)
    handoff = nil
    handoffHello = [:]
    handoffWelcome = [:]
    handoffDeadline = nil
    startWiFiAttempt()
    scheduleDeadline()
  }

  private func discardHandoff() {
    networkMonitor?.cancel()
    networkMonitor = nil
    handoff?.close(nil)
    handoff = nil
    handoffHello = [:]
    handoffWelcome = [:]
    handoffDeadline = nil
    handoffPinnedCar = nil
    handoffCandidates.removeAll()
    triedWiFi.removeAll()
  }

  private func promoteWiFiIfReady() {
    guard ble, let old = link, let next = handoff, !handoffWelcome.isEmpty,
      waiting.isEmpty, busy.isEmpty, old.radioIdle, var car = handoffPinnedCar
    else { return }
    let newHello = handoffHello, newWelcome = handoffWelcome
    handoff = nil
    discardHandoff()
    car.pin = next.pin
    if !next.host.isEmpty { car.host = next.host }
    _ = remember(car)
    companion.disconnect()
    generation += 1
    link = next
    active = car
    expected = car
    target = nil
    promotedWiFi = true
    loginDeadline = nil
    radioReconnectDeadline = nil
    hello = newHello
    welcome = newWelcome
    access = Access(newWelcome)
    watched.removeAll()
    next.failure = { [weak self] reason in self?.fail(reason) }
    next.receiving = { [weak self] in self?.receivedTraffic() }
    next.packet = { [weak self] in self?.handle($0) }
    old.close(central)
    receivedTraffic()
    connection = car.name + " · Wi-Fi"
    log("Switched to Wi-Fi")
    companion.connect(self)
    watches()
    scheduleDeadline()
  }
  func scan() {
    if !wantsRadio { radios.removeAll() }
    wantsRadio = true
    if central == nil {
      central = CBCentralManager(delegate: self, queue: .main)
    } else if let central {
      centralManagerDidUpdateState(central)
    }
  }
  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    if central.state == .poweredOn {
      if let car = pendingRadio, let uuid = UUID(uuidString: car.radio),
        let p = central.retrievePeripherals(withIdentifiers: [uuid]).first
      {
        pendingRadio = nil
        connect(peer: p, car: car, automatic: true)
        return
      }
      if wantsRadio {
        radioState = "Searching for DiaaTool…"
        central.scanForPeripherals(withServices: [Link.service])
        scanTimer?.invalidate()
        let timer = Timer(timeInterval: 30, repeats: false) { [weak self] _ in
          guard let self else { return }
          if self.pendingRadio != nil { self.connection = "Bluetooth car not found" }
          self.stopScan()
        }
        scanTimer = timer
        RunLoop.main.add(timer, forMode: .common)
      }
    } else {
      scanTimer?.invalidate()
      scanTimer = nil
      closingRadios.removeAll()
      radioReconnectDeadline = nil
      radioState =
        central.state == .unauthorized ? "Allow Bluetooth in Settings" : "Waiting for Bluetooth"
      radios.removeAll()
      if ble {
        let savedCar = active ?? expected
        reset()
        pendingRadio = savedCar
        wantsRadio = true
        connection = radioState
      } else if pendingRadio != nil {
        connection = radioState
      }
    }
  }
  func stopScan() {
    scanTimer?.invalidate()
    scanTimer = nil
    if central?.state == .poweredOn { central?.stopScan() }
    wantsRadio = false
    pendingRadio = nil
    radioState = "Scan for nearby cars"
  }
  func centralManager(
    _ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any],
    rssi: NSNumber
  ) {
    guard wantsRadio, c === central else { return }
    radios[p.identifier] = p
    if let car = pendingRadio, car.radio == p.identifier.uuidString {
      pendingRadio = nil
      connect(peer: p, car: car, automatic: true)
    }
  }
  func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
    guard c === central, let link, link.peer === p else { return }
    guard p.state == .connected, p.delegate !== link else { return }
    closingRadios.remove(p.identifier)
    radioReconnectDeadline = nil
    scheduleDeadline()
    p.delegate = link
    p.discoverServices([Link.service])
  }
  func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
    radioEnded(c, p, reason: error?.localizedDescription ?? "Bluetooth connection failed")
  }
  func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?)
  {
    radioEnded(c, p, reason: error?.localizedDescription ?? "Bluetooth disconnected")
  }
  private func radioEnded(_ c: CBCentralManager, _ p: CBPeripheral, reason: String) {
    guard c === central else { return }
    let previous = closingRadios.remove(p.identifier) != nil
    guard link?.peer === p else { return }
    if previous {
      guard c.state == .poweredOn else { return }
      connection = "Connecting via Bluetooth…"
      radioReconnectDeadline = nil
      loginDeadline = ProcessInfo.processInfo.systemUptime + 45
      scheduleDeadline()
      if p.state != .connecting { c.connect(p) }
    } else {
      guard p.state != .connecting && p.state != .connected else { return }
      fail(reason)
    }
  }
  func connect(
    host: String = "", endpoint: NWEndpoint? = nil, peer: CBPeripheral? = nil, car: Car? = nil,
    automatic: Bool = false
  ) {
    guard loadedPairings || loadPairings() else { return }
    if !automatic {
      attempt = 0
      page = .cars
    }
    reset()
    stopScan()
    issue = ""
    let l = Link()
    link = l
    expected = car
    target = endpoint
    l.host = host
    l.peer = peer
    connection = "Connecting…"
    lastTraffic = ProcessInfo.processInfo.systemUptime
    loginDeadline = lastTraffic + (peer == nil ? 30 : 45)
    scheduleDeadline()
    l.failure = { [weak self] e in self?.fail(e, retry: !e.hasPrefix("Certificate changed")) }
    l.packet = { [weak self] in self?.handle($0) }
    l.receiving = { [weak self] in self?.receivedTraffic() }
    l.radioDrained = { [weak self] in self?.promoteWiFiIfReady() }
    if let peer {
      guard let central, central.state == .poweredOn else {
        fail("Turn on Bluetooth, then scan again.", retry: false)
        return
      }
      if peer.state == .disconnecting { closingRadios.insert(peer.identifier) }
      if closingRadios.contains(peer.identifier) {
        radioReconnectDeadline = lastTraffic + 2
        scheduleDeadline()
      }
      connection = "Connecting via Bluetooth…"
      central.connect(peer)
    } else {
      guard !host.isEmpty || endpoint != nil else {
        fail("Enter the car address", retry: false)
        return
      }
      l.open(
        endpoint ?? .hostPort(host: NWEndpoint.Host(host), port: 47800), expected: car?.pin ?? "")
    }
  }
  func saved(_ car: Car, automatic: Bool = false) {
    if !car.radio.isEmpty
      && (car.pin.isEmpty || UserDefaults.standard.bool(forKey: "radio." + car.id))
    {
      reset()
      pendingRadio = car
      connection = "Connecting via Bluetooth…"
      scan()
    } else if !car.host.isEmpty {
      connect(host: car.host, car: car, automatic: automatic)
    } else if !car.pin.isEmpty {
      connect(
        endpoint: .service(
          name: car.name, type: "_diaatool._tcp", domain: "local.", interface: nil), car: car,
        automatic: automatic)
    } else {
      issue = "This pairing has no available link. Select the car again."
    }
  }
  func reset() {
    retry?.cancel()
    retry = nil
    retryCar = nil
    discardHandoff()
    networkHintPending = false
    refreshNetworkHint = false
    promotedWiFi = false
    radioReconnectDeadline = nil
    endScreenInput()
    generation += 1
    companion.disconnect()
    verifiedPair = nil
    awaitingPair = false
    pendingRadio = nil
    watched = []
    panelChanges = [:]
    extraIcons = [:]
    if central?.state == .poweredOn, let peer = link?.peer, peer.state != .disconnected {
      closingRadios.insert(peer.identifier)
    }
    link?.close(central)
    link = nil
    loginDeadline = nil
    cancelDeadline()
    active = nil
    candidate = nil
    expected = nil
    let interrupted = waiting
    waiting.removeAll()
    busy = []
    loadingPanels = []
    welcome = [:]
    hello = [:]
    charge = [:]
    controls = [:]
    status = [:]
    access = Access()
    pairing = false
    connection = "Offline"
    discover()
    cameraList = []
    stopVideo()
    let reason = "Connection ended. Check the car before repeating a change."
    for request in interrupted.values { request.reply(["type": "error", "message": reason]) }
    if interrupted.values.contains(where: { $0.changesCar }) {
      notice = reason
      log(reason)
    }
    scheduleDeadline()
  }
  func disconnect() {
    resumeCar = nil
    stopScan()
    reset()
    page = .cars
    UserDefaults.standard.removeObject(forKey: "lastCar")
  }
  func fail(_ reason: String, retry allowed: Bool = true) {
    let car = active ?? expected
    let fallback = promotedWiFi
    let peer = link?.peer
    let endpoint = target
    let host = link?.host ?? ""
    let wasPairing = pairing
    reset()
    log(reason)
    guard allowed, let car, !wasPairing else {
      issue = reason
      page = .cars
      return
    }
    if fallback && !car.radio.isEmpty { saved(car, automatic: true); return }
    attempt = min(attempt + 1, 5)
    connection = "Reconnecting · \(reason)"
    let id = generation
    let job = DispatchWorkItem { [weak self] in
      guard let self, self.generation == id else { return }
      var address = endpoint
      if peer == nil, let found = self.nearby[car.name], self.attempt % 2 == 0 { address = found }
      self.connect(host: host, endpoint: address, peer: peer, car: car, automatic: true)
    }
    retryCar = car
    retry = job
    DispatchQueue.main.asyncAfter(deadline: .now() + Double(1 << attempt), execute: job)
  }
  private func cancelDeadline() {
    deadlineTimer?.invalidate()
    deadlineTimer = nil
    scheduledDeadline = nil
  }
  func monitorForeground(_ foreground: Bool) {
    monitorInForeground = foreground
    if !foreground {
      discover()
      discardHandoff()
    }
    scheduleDeadline()
  }
  private func scheduleDeadline() {
    guard monitorInForeground else {
      cancelDeadline()
      return
    }
    var next = restartDeadline ?? .infinity
    if let handoffDeadline { next = min(next, handoffDeadline) }
    if let radioReconnectDeadline { next = min(next, radioReconnectDeadline) }
    if link != nil {
      if ready { next = min(next, lastTraffic + 50) }
      if let loginDeadline { next = min(next, loginDeadline) }
      for request in waiting.values { next = min(next, request.deadline) }
    }
    guard next.isFinite else {
      cancelDeadline()
      return
    }
    if scheduledDeadline == next { return }
    cancelDeadline()
    scheduledDeadline = next
    let timer = Timer(
      timeInterval: max(0.001, next - ProcessInfo.processInfo.systemUptime), repeats: false
    ) { [weak self] _ in self?.tick() }
    timer.tolerance = 0.2
    deadlineTimer = timer
    RunLoop.main.add(timer, forMode: .common)
  }
  private func receivedTraffic() {
    lastTraffic = ProcessInfo.processInfo.systemUptime
    // Keep an idle watchdog without rescheduling it for every video frame or BLE fragment.
    if ready, waiting.isEmpty, restartDeadline == nil, let scheduledDeadline,
      lastTraffic >= scheduledDeadline - 5
    {
      scheduleDeadline()
    }
  }
  func tick() {
    cancelDeadline()
    defer {
      if refreshNetworkHint && !networkHintPending && busy.isEmpty { requestWiFiHints() }
      promoteWiFiIfReady()
      scheduleDeadline()
    }
    let now = ProcessInfo.processInfo.systemUptime
    if let deadline = handoffDeadline, now >= deadline {
      finishHandoffAttempt()
    }
    if let deadline = radioReconnectDeadline, now >= deadline {
      radioReconnectDeadline = nil
      if let central, let peer = link?.peer, central.state == .poweredOn {
        if peer.state == .connected { centralManager(central, didConnect: peer) }
        else if peer.state != .connecting { central.connect(peer) }
      }
    }
    if let end = restartDeadline, end <= now {
      restartDeadline = nil
      if recovery != nil {
        recovery = nil
        notice = "Restart could not be verified. Check the car before trying again."
      }
    }
    guard link != nil else { return }
    if let loginDeadline, now >= loginDeadline {
      if let peer = link?.peer, peer.state == .disconnected { closingRadios.remove(peer.identifier) }
      fail(hello.isEmpty ? "The receiver did not send a greeting." : "Pairing or sign-in timed out.")
      return
    }
    if ready && now >= lastTraffic + 50 {
      fail("The receiver stopped responding.")
      return
    }
    let owner = generation
    for (id, entry) in waiting where entry.deadline <= now {
      guard generation == owner else { break }
      guard waiting.removeValue(forKey: id) != nil else { continue }
      if budgetedBLE && entry.type.hasPrefix("control.") { link?.controlActive(false) }
      let reason =
        entry.changesCar
        ? "No confirmation. Check the car before repeating a change."
        : "Receiver did not answer \(entry.type)."
      entry.reply(["type": "error", "message": reason])
      if entry.type != "ping" && !entry.companionRequest { issue = reason }
      if entry.changesCar {
        notice = reason
        log(reason)
      }
    }
  }
  func pair(_ code: String) {
    guard pairing, addNetwork || code.range(of: "^[0-9]{6}$", options: .regularExpression) != nil
    else { return }
    if !ble {
      let identity = (hello.str("id"), pin, code)
      let host = link?.host ?? ""
      let destination = target
      connect(host: host, endpoint: destination)
      verifiedPair = identity
      return
    }
    submitCode(code)
  }
  func submitCode(_ code: String) {
    pairing = false
    awaitingPair = true
    connection = "Pairing…"
    loginDeadline = ProcessInfo.processInfo.systemUptime + 25
    scheduleDeadline()
    link?.send([
      "type": "pair", "id": 1, "platform": "ios", "name": UIDevice.current.name, "code": code,
      "bleBudget": ble, "controlDeltas": true,
    ])
  }
  func remember(_ car: Car) -> Bool {
    if cars.contains(car) { return true }
    return persist(cars.filter { $0.id != car.id } + [car])
  }
  func persist(_ updated: [Car]) -> Bool {
    do {
      try pairingStore.save(updated)
      cars = updated
      return true
    } catch {
      issue = "Could not save changes to your paired cars."
      return false
    }
  }
  func restartIdentity(_ info: Row, _ key: String) -> String? {
    if key == "process" {
      let value = info.str(key)
      return value.isEmpty ? nil : value
    }
    guard key == "boot", let n = info[key] as? NSNumber, n.int64Value >= 0 else { return nil }
    return n.stringValue
  }
  func acceptedRestart(_ command: String, _ result: Row) {
    guard let car = active, result.str("type") == command + ".accepted" else { return }
    let key = command == "restart.app" ? "process" : "boot"
    recovery = (car.id, key, restartIdentity(welcome, key) ?? "")
    restartDeadline = ProcessInfo.processInfo.systemUptime + 120
    scheduleDeadline()
    notice = "Restart accepted. Waiting for a new identity…"
  }
  func forget(_ car: Car) {
    func remove() {
      if persist(cars.filter { $0.id != car.id }) {
        companion.forget(car.id)
        if active?.id == car.id { disconnect() }
      }
    }
    if active?.id == car.id {
      send("unpair") { r in if r.flag("ok") { remove() } }
    } else {
      if expected?.id == car.id || retryCar?.id == car.id || pendingRadio?.id == car.id
        || candidate?.id == car.id
      {
        disconnect()
      }
      remove()
      guard !cars.contains(where: { $0.id == car.id }) else { return }
      notice = "Removed locally. Revoke this device on the car to finish."
    }
  }
  func send(_ type: String, _ body: Row = [:], reply: ((Row) -> Void)? = nil) {
    guard ready, access.permits(type), let link else {
      reply?(["type": "error", "message": "Feature unavailable on this link"])
      return
    }
    var row = body
    row["type"] = type
    if ble && (type == "clipboard.send" || type == "clipboard.file.send"),
      (try? Wire.encode(row).count).map({ $0 > 2048 }) ?? true
    {
      reply?(["type": "error", "message": "Use Wi-Fi for longer clipboard text."])
      return
    }
    var requestID: Int?
    if let reply {
      guard let id = reserve(type, reply) else { return }
      requestID = id
      row["id"] = id
    }
    if budgetedBLE && type.hasPrefix("control.") { link.controlActive(true) }
    if !link.send(row) {
      if budgetedBLE && type.hasPrefix("control.") { link.controlActive(false) }
      let error: Row = ["type": "error", "message": "Could not queue the request. Try again shortly."]
      if let requestID { waiting.removeValue(forKey: requestID)?.reply(error) }
      scheduleDeadline()
    }
  }
  private func reserve(_ type: String, _ reply: @escaping (Row) -> Void) -> Int? {
    guard waiting.count < 96 else {
      reply(["type": "error", "message": "Wait for the receiver"])
      return nil
    }
    repeat { serial = serial >= Int(Int32.max) ? 11 : serial + 1 }
    while waiting[serial] != nil
    waiting[serial] = Pending(
      type: type, deadline: ProcessInfo.processInfo.systemUptime + (ble ? 75 : 15), reply: reply)
    scheduleDeadline()
    return serial
  }
  func uploadChunk(offset: Int, bytes: Data, reply: @escaping (Row) -> Void) {
    guard ready, access.permits("files.write"), let link else {
      reply(["type": "error", "message": "Wi-Fi disconnected"])
      return
    }
    guard let id = reserve("files.write", reply) else { return }
    if !link.sendFile(id, offset: offset, bytes: bytes) {
      waiting.removeValue(forKey: id)?.reply(["type": "error", "message": "Could not send file chunk"])
      scheduleDeadline()
    }
  }
  func handle(_ packet: Packet) {
    defer {
      if refreshNetworkHint && !networkHintPending && busy.isEmpty { requestWiFiHints() }
      promoteWiFiIfReady()
    }
    receivedTraffic()
    guard let link else { return }
    switch packet {
    case .video(let id, let flags, let data):
      if access.video, id == stream, stream > 0 {
        player.feed(data, flags: flags)
        if !videoReady && !player.waiting { videoReady = true }
      }
    case .file(let id, let offset, let bytes):
      guard ready, access.permits("files.read"), waiting[id]?.type == "files.read" else { return }
      waiting.removeValue(forKey: id)?.reply(["type": "files.chunk", "offset": offset, "bytes": bytes])
      scheduleDeadline()
    case .message(let r):
      let type = r.str("type")
      if type == "wifi.available" {
        triedWiFi.removeAll()
        requestWiFiHints()
        return
      }
      if type == "ping" {
        link.send(["type": "pong", "time": r.int("time")])
        return
      }
      if type == "bye" || type == "denied" {
        let reason = r.str("reason")
        fail(reason, retry: type == "bye" && (recovery != nil || reason.hasPrefix("No answer for ")))
        return
      }
      if type == "error" {
        if !ready {
          fail(r.str("message"), retry: false)
          return
        }
        if waiting[r.int("re")]?.companionRequest != true {
          issue = r.str("message")
          log(issue)
        }
      }
      if !ready {
        switch type {
        case "hello":
          guard hello.isEmpty, r.int("protocol") == 1, !r.str("id").isEmpty,
            !r.str("nonce").isEmpty,
            expected == nil || expected?.id == r.str("id")
          else {
            fail("Unexpected receiver", retry: false)
            return
          }
          hello = r
          loginDeadline = lastTraffic + (ble ? 60 : 15)
          defer { scheduleDeadline() }
          var saved = cars.first(where: { $0.id == r.str("id") })
          if !ble {
            if let verified = verifiedPair {
              verifiedPair = nil
              guard verified.id == r.str("id"), !verified.pin.isEmpty, verified.pin == pin else {
                fail("Receiver changed during pairing", retry: false)
                return
              }
              if saved == nil {
                submitCode(verified.code)
                return
              }
              saved?.pin = pin
            } else if saved?.pin.isEmpty != false {
              // Give the owner time to compare all 32 bytes outside the login deadline.
              link.close(central)
              loginDeadline = nil
              pairing = true
              connection = "Verify receiver"
              return
            }
          }
          if let car = saved {
            guard
              ble
                ? (car.radio.isEmpty || car.radio == link.peer?.identifier.uuidString)
                : (!car.pin.isEmpty && car.pin == pin)
            else {
              fail(
                "Saved identity does not match this link. Verify it on the car before re-pairing.",
                retry: false)
              return
            }
            expected = car
            candidate = car
            link.send(authentication(for: car, challenge: r, radio: ble))
          } else {
            pairing = true
            connection = "Verify and pair"
          }
        case "paired":
          guard awaitingPair, !hello.isEmpty, !pairing, candidate == nil, !r.str("device").isEmpty,
            r.str("token").count >= 32
          else {
            fail("Invalid pairing", retry: false)
            return
          }
          let paired = Car(
            id: hello.str("id"), name: hello.str("name"), device: r.str("device"),
            token: r.str("token"), pin: pin, host: link.host,
            radio: link.peer?.identifier.uuidString ?? "")
          // The one-time code is consumed. Preserve the issued token even if welcome never arrives.
          guard remember(paired) else {
            reset()
            return
          }
          candidate = paired
          expected = paired
          awaitingPair = false
        case "welcome":
          guard var car = candidate else {
            fail("Unexpected welcome", retry: false)
            return
          }
          if let p = link.peer { car.radio = p.identifier.uuidString }
          if !link.host.isEmpty { car.host = link.host }
          guard remember(car) else {
            reset()
            return
          }
          active = car
          attempt = 0
          welcome = r
          access = Access(r, ble: ble)
          link.budgetedBLE = budgetedBLE
          loginDeadline = nil
          companion.connect(self)
          connection = car.name + " · " + (ble ? "Bluetooth LE" : "Wi-Fi")
          let defaults = UserDefaults.standard
          if defaults.string(forKey: "lastCar") != car.id { defaults.set(car.id, forKey: "lastCar") }
          if defaults.bool(forKey: "radio." + car.id) != ble { defaults.set(ble, forKey: "radio." + car.id) }
          log(connection)
          if let (id, key, old) = recovery {
            if id != car.id {
              recovery = nil
              restartDeadline = nil
              notice = "Previous car’s restart was not verified."
            } else if let value = restartIdentity(r, key), !old.isEmpty, value != old {
              notice = "Restart verified"
              recovery = nil
              restartDeadline = nil
            } else if restartDeadline == nil {
              restartDeadline = lastTraffic + 120
            }
          }
          if page == .cars || page?.available(access) != true {
            page = Page.controls.available(access) ? .controls : .cars
          }
          watches()
          offerDiscoveredWiFi()
          scheduleDeadline()
        default: break
        }
        return
      }
      let pending = waiting.removeValue(forKey: r.int("re"))
      if budgetedBLE && pending?.type.hasPrefix("control.") == true { link.controlActive(false) }
      if type == "stream.opened", pending == nil {
        let late = r.int("stream")
        if late > 0 && late != stream { send("stream.stop", ["stream": late]) }
        return
      }
      pending?.reply(r)
      if pending != nil { scheduleDeadline() }
      guard self.link === link else { return }
      switch type {
      case "clipboard.incoming", "clipboard.file.incoming", "files.offers", "files.install", "capture.finished":
        companion.event(r)
      case "controls", "statuscenter":
        if !ble || watched.contains(type) && (!budgetedBLE || pending?.type == type + ".get") {
          updatePanel(type, r)
        }
      case "control", "control.delta":
        let item = r.obj("control")
        let name = item.str("center") == "status" ? "statuscenter" : "controls"
        guard !ble || watched.contains(name) else { return }
        let id = item.int("id")
        panelChanges[name, default: [:]][id] = mergeControl(panelChanges[name]?[id] ?? [:], item)
        if !r.obj("icons").isEmpty {
          extraIcons[name, default: [:]].merge(r.obj("icons")) { _, v in v }
        }
        if !flushScheduled {
          flushScheduled = true
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) { [weak self] in
            self?.flushPanels()
          }
        }
      case "control.ran": if !r.flag("ok") { issue = r.str("reason") }
      case "controls.changed", "statuscenter.changed":
        let panelName = String(type.prefix(while: { $0 != "." }))
        if watched.contains(panelName) {
          if budgetedBLE {
            cancelPanelRead(panelName)
            updatePanel(panelName, [:])
          }
          requestPanel(panelName)
        } else if panelName == "controls" {
          controls = [:]
        } else {
          status = [:]
        }
      case "charge": if watched.contains("charge") { updateCharge(r) }
      case "cameras": cameraList = r.rows("cameras")
      case "stream.format" where r.int("stream") == stream:
        videoReady = false
        formatLabel = "\(r.str("codec").uppercased()) · \(r.int("width")) × \(r.int("height"))"
        player.configure(r.str("codec") == "h265")
        player.aspect = CGFloat(max(1, r.int("width"))) / CGFloat(max(1, r.int("height")))
      case "stream.stats" where r.int("stream") == stream:
        stats = "\(r.int("fps")) fps · \(r.int("kbps")) kb/s"
      case "stream.ended" where r.int("stream") == stream:
        issue = r.str("reason")
        stopVideo()
      case "video.paused": stats = "Paused · slow link"
      case "restart.failed":
        restartDeadline = nil
        recovery = nil
        notice = ""
        issue = r.str("message")
        scheduleDeadline()
      default: break
      }
    }
  }
  func flushPanels() {
    flushScheduled = false
    for (name, updates) in panelChanges {
      var panel = name == "controls" ? controls : status
      guard !panel.isEmpty else { continue }
      panel["controls"] = panel.rows("controls").map { row in
        guard let update = updates[row.int("id")] else { return row }
        return mergeControl(row, update)
      }
      if let icons = extraIcons[name] {
        panel["icons"] = panel.obj("icons").merging(icons) { _, v in v }
      }
      if name == "controls" { controls = panel } else { status = panel }
    }
    panelChanges.removeAll()
    extraIcons.removeAll()
  }

  private func authentication(for car: Car, challenge: Row, radio: Bool) -> Row {
    let nonce = UUID().uuidString
    let proof = HMAC<SHA256>.authenticationCode(
      for: Data("diaatool-auth\n\(challenge.str("nonce"))\n\(nonce)".utf8),
      using: SymmetricKey(data: Data(car.token.utf8)))
    return ["type": "auth", "id": 1, "device": car.device, "nonce": nonce, "proof": hex(proof),
      "bleBudget": radio, "controlDeltas": true]
  }

  func requestPanel(_ name: String, offset: Int = 0) {
    guard !ble || watched.contains(name), !loadingPanels.contains(name) else { return }
    loadingPanels.insert(name)
    var args: Row = offset > 0 ? ["offset": offset] : [:]
    let panel = name == "controls" ? controls : status
    let layout = panel.str("layout")
    if offset == 0 && !layout.isEmpty {
      args["layout"] = layout
      if budgetedBLE { args["shown"] = panel.rows("controls").count }
    }
    send(name + ".get", args) { [weak self] _ in
      self?.loadingPanels.remove(name)
    }
  }

  private func cancelPanelRead(_ name: String) {
    let type = name + ".get"
    waiting = waiting.filter { $0.value.type != type }
    loadingPanels.remove(name)
    scheduleDeadline()
  }

  private func updatePanel(_ name: String, _ page: Row) {
    var panel = page
    let rows = page.rows("controls")
    if page.flag("refresh") {
      let previous = name == "controls" ? controls : status
      guard previous.str("layout") == page.str("layout") else { return }
      let readings = Dictionary(rows.map { ($0.int("id"), $0) }, uniquingKeysWith: { _, latest in latest })
      for id in readings.keys { panelChanges[name]?[id] = nil }
      panel = previous
      panel["controls"] = previous.rows("controls").map { row in
        readings[row.int("id")].map { mergeControl(row, $0) } ?? row
      }
      if let running = page["automations"] { panel["automations"] = running }
    } else if budgetedBLE && page.int("offset") > 0 {
      let previous = name == "controls" ? controls : status
      var controls = previous.rows("controls")
      var ids = Set(controls.map { $0.int("id") })
      controls += rows.filter { ids.insert($0.int("id")).inserted }
      var groups = previous.rows("groups")
      for group in page.rows("groups") {
        if let i = groups.firstIndex(where: { $0.int("id") == group.int("id") }) {
          var members = groups[i].rows("controls")
          var existing = Set(members.map { $0.int("control") })
          members += group.rows("controls").filter { existing.insert($0.int("control")).inserted }
          groups[i]["controls"] = members
        } else { groups.append(group) }
      }
      panel["controls"] = controls
      panel["groups"] = groups
    } else {
      panelChanges[name] = nil
      extraIcons[name] = nil
    }
    if name == "controls" { controls = panel } else { status = panel }
  }

  func showBatteryPanel(_ visible: Bool) {
    guard batteryPanelVisible != visible else { return }
    batteryPanelVisible = visible
    watches()
  }

  func watches() {
    guard ready else { return }
    discover()
    let defaults = UserDefaults.standard
    let showStatus = page == .status || !ble && (defaults.object(forKey: "strip") as? Bool ?? true) && !picture
    let showCharge = page == .charging && batteryPanelVisible || !ble && defaults.bool(forKey: "alerts")
    let changes = [
      ("controls", page == .controls), ("statuscenter", showStatus), ("charge", showCharge),
    ]
    for (name, on) in changes where !on && watched.contains(name) {
      watched.remove(name)
      if name == "charge" { charge = [:] }
      else if ble {
        cancelPanelRead(name)
        panelChanges[name] = nil
        extraIcons[name] = nil
      }
      send(name + ".watch", ["on": false])
    }
    for (name, on) in changes where on && !watched.contains(name) && access.permits(name + ".watch") {
      watched.insert(name)
      send(name + ".watch", ["on": true])
      if name != "charge" { requestPanel(name) }
    }
  }
  func updateCharge(_ row: Row) {
    let previous = charge
    charge = row
    guard UserDefaults.standard.bool(forKey: "alerts"), previous.int("state") == 1,
      row.flag("plugged"), !row.flag("paused"), [2, 4, 5, 6, 7, 8, 9].contains(row.int("state"))
    else { return }
    let held =
      row.flag("latched")
      || (row.int("state") == 9 && row.int("limit") > 0 && row.int("soc") >= row.int("limit") - 1)
    let phrase =
      held
      ? "Charge limit reached"
      : (5...8).contains(row.int("state"))
        ? "Charging fault · " + row.str("stateName")
        : row.int("state") == 9 ? "Waiting for schedule" : "Charging finished"
    notice = phrase + " · " + row.label("soc") + "%"
    let content = UNMutableNotificationContent()
    content.title = active?.name ?? "Diaa Remote"
    content.body = notice
    content.sound = .default
    UNUserNotificationCenter.current().add(
      .init(identifier: "charge", content: content, trigger: nil), withCompletionHandler: nil)
  }
  func play(_ camera: String? = nil, quality: Int = 0) {
    let source: Page = camera == nil ? .screen : .cameras
    let command = camera == nil ? "screen.start" : "camera.start"
    guard access.permits(command), page == source, !openingVideo, stream == 0 else { return }
    stopVideo()
    streamSource = source
    openingVideo = true
    let epoch = streamEpoch
    var args: Row = [
      "codecs": UserDefaults.standard.bool(forKey: "avc") ? ["h264"] : ["h265", "h264"]
    ]
    if let camera { args["camera"] = camera }
    if quality > 0 { args["maxSize"] = quality }
    send(command, args) { [weak self] r in
      guard let self else { return }
      if self.streamEpoch == epoch { self.openingVideo = false }
      guard r.str("type") == "stream.opened", r.int("stream") > 0 else { return }
      if self.streamEpoch != epoch || self.page != source {
        if self.stream != r.int("stream") { self.send("stream.stop", ["stream": r.int("stream")]) }
        return
      }
      self.cameraVideo = camera != nil
      self.stream = r.int("stream")
      self.picture = camera != nil
    }
  }
  func pageChanged() {
    if let streamSource, page != streamSource { stopVideo() }
    watches()
    companion.pageChanged()
  }
  func openScreenControl() {
    guard streamSource == .screen, stream > 0, page == .screen else { return }
    picture = true
  }
  func closeFullScreen() {
    if streamSource == .cameras {
      stopVideo()
    } else {
      endScreenInput()
      picture = false
    }
  }
  func videoPresentationChanged() {
    if !picture {
      if streamSource == .cameras { stopVideo() } else { endScreenInput() }
    }
    watches()
  }
  private func endScreenInput() {
    let cancel = cancelScreenTouches
    cancelScreenTouches = nil
    cancel?()
  }
  func stopVideo() {
    endScreenInput()
    streamEpoch += 1
    openingVideo = false
    if stream > 0 { send("stream.stop", ["stream": stream]) }
    stream = 0
    picture = false
    streamSource = nil
    if videoReady { videoReady = false }
    stats = ""
    formatLabel = ""
    player.clear()
  }
}
