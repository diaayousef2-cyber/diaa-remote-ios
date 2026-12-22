import Foundation

/// Finds one car on every way it could be reached and signs in on the first that is really it.
/// Cheap by design: the last good way first, the others staggered behind it, no polling (a wait
/// between rounds that grows, cut short when the phone's networks change), and Bluetooth by a
/// pending connection instead of scanning.
final class Finder {
  enum Mode {
    /// Everything, until found.
    case full
    /// Wi-Fi only, quietly, while Bluetooth carries the session.
    case wifi
  }

  private enum Target: Hashable { case address(String), service(String) }

  let mode: Mode
  private(set) var car: Car
  private let services: Services
  private let prefer: LinkKind
  /// Peripherals that belong to other saved cars.
  private let others: Set<String>

  /// A link to something stands and is being signed in on; nil when it led nowhere.
  var onTry: ((LinkKind?) -> Void)?
  var onFound: ((Login, Car, Row) -> Void)?
  /// A round without success (the search goes on) and what is known about why.
  var onRound: ((String) -> Void)?
  /// The search is over without the car: trying again cannot help (full), or not for now (wifi).
  var onStop: ((Refusal) -> Void)?

  private var queue = [Target]()
  private var tried = Set<Target>()
  private var running = [Login]()
  private var targets = [ObjectIdentifier: Target]()
  private var radio: Login?
  private var scanned = Set<String>()
  private var strangers = Set<String>()
  private var scanning = false
  private var round = 0
  private var problem: Refusal?
  private var timers = [String: Ticket]()
  private var stopped = false
  private var announced = [CarService]()

  /// Rounds follow closely while a restart is waited for.
  var hurry = false

  init(_ car: Car, mode: Mode, prefer: LinkKind, others: Set<String>, services: Services) {
    self.car = car
    self.mode = mode
    self.prefer = prefer
    self.others = others
    self.services = services
  }

  func start() {
    if mode == .full { services.wifi.browse(true, for: "finder") }
    begin()
  }

  func stop() {
    guard !stopped else { return }
    stopped = true
    timers.values.forEach { $0.cancel() }
    timers.removeAll()
    scan(false)
    if mode == .full { services.wifi.browse(false, for: "finder") }
    running.forEach { $0.cancel() }
    running.removeAll()
    radio?.cancel()
    radio = nil
  }

  /// The phone's networks changed, or the car said where it is: look again now.
  func again(_ newer: Car? = nil) {
    guard !stopped else { return }
    if let newer { car = newer }
    round = 0
    timers.removeValue(forKey: "round")?.cancel()
    begin()
  }

  func heard(_ list: [CarService]) {
    announced = list
    guard !stopped, services.wifi.path.reachesLan else { return }
    for service in list where isOurs(service) {
      let target = Target.service(service.name)
      if tried.contains(target) || queue.contains(target) { continue }
      queue.insert(target, at: 0)
      pump()
    }
  }

  private func isOurs(_ service: CarService) -> Bool {
    service.id == car.id || service.id.isEmpty && service.name == car.name
  }

  // MARK: rounds

  private func begin() {
    guard !stopped else { return }
    problem = nil
    tried = Set(running.compactMap { targets[ObjectIdentifier($0)] })
    let path = services.wifi.path
    var wifi = [Target]()
    if path.reachesLan {
      let known = car.addresses.filter(NetPath.isLocal)
      wifi = known.filter(path.near).map(Target.address)
      wifi += announced.filter(isOurs).map { .service($0.name) }
      wifi += path.guesses.map(Target.address)
      wifi += known.filter { !path.near($0) }.map(Target.address)
      wifi += path.guests.map(Target.address)
    }
    var seen = tried
    queue = wifi.filter { seen.insert($0).inserted }
    if mode == .wifi { return pump() }
    let first = prefer == .wifi && !queue.isEmpty
    // Bluetooth waits its turn first, so a round is never over before it began.
    if first && round == 0 {
      after("radio", 1) { [weak self] in self?.startRadio() }
      pump()
    } else {
      after("wifi", round > 0 ? 0.05 : 0.5) { [weak self] in self?.pump() }
      startRadio()
    }
  }

  private func after(_ name: String, _ seconds: Double, _ work: @escaping () -> Void) {
    timers.removeValue(forKey: name)?.cancel()
    timers[name] = services.timers.after(seconds) { [weak self] in
      self?.timers[name] = nil
      work()
    }
  }

  private func pump() {
    guard !stopped, timers["wifi"] == nil else { return }
    var sweeping = false
    if case .address(let next)? = queue.first { sweeping = services.wifi.path.guests.contains(next) }
    guard !queue.isEmpty, running.count < (sweeping ? 6 : 3) else { return settle() }
    let target = queue.removeFirst()
    tried.insert(target)
    let link: Transport
    switch target {
    case .address(let address): link = services.wifi.link(address: address)
    case .service(let name): link = services.wifi.link(service: name)
    }
    let login = attempt(link, reach: sweeping ? 2.5 : 5)
    targets[ObjectIdentifier(login)] = target
    running.append(login)
    login.start()
    guard !stopped, !queue.isEmpty else { return }
    after("next", 0.15) { [weak self] in self?.pump() }
  }

  private func attempt(_ link: Transport, reach: Double?) -> Login {
    let login = Login(link, services: services, reach: reach)
    login.onOpened = { [weak self, weak login] in if let login { self?.onTry?(login.kind) } }
    login.decide = { [weak self] login in
      guard let self, login.hello.str("id") == self.car.id else { return .stop(.stranger) }
      return .prove(self.car)
    }
    login.onWelcome = { [weak self] login, car, welcome in
      guard let self, !self.stopped else { return login.transport.close() }
      self.running.removeAll { $0 === login }
      if self.radio === login { self.radio = nil }
      let found = self.onFound
      self.stop()
      found?(login, car, welcome)
    }
    login.onEnd = { [weak self] login, refusal in self?.ended(login, refusal) }
    return login
  }

  private func ended(_ login: Login, _ refusal: Refusal) {
    guard !stopped else { return }
    targets[ObjectIdentifier(login)] = nil
    if refusal.isFinal, problem?.isFinal != true { problem = refusal }
    // The car itself said no: no other way to it will differ.
    if case .denied = refusal { return give(refusal) }
    if login.opened, radio === login || radio?.opened != true, !running.contains(where: { $0 !== login && $0.opened }) { onTry?(nil) }
    if login === radio {
      radio = nil
      if refusal == .stranger { strangers.insert(login.transport.address) }
      return settle()
    }
    running.removeAll { $0 === login }
    pump()
  }

  // MARK: Bluetooth

  private func startRadio() {
    guard !stopped, mode == .full else { return }
    if radio == nil, !car.radio.isEmpty, !strangers.contains(car.radio) {
      connect(car.radio, reach: nil)
      guard !stopped else { return }
    }
    // Not known yet, or (once) not found under what it was known as: listen for a moment who is there.
    if (car.radio.isEmpty || round == 1) && services.radio.problem == nil { scan(true) }
    settle()
  }

  private func connect(_ peripheral: String, reach: Double?) {
    let login = attempt(services.radio.link(peripheral: peripheral), reach: reach)
    radio = login
    login.start()
  }

  func heard(peripheral id: String) {
    guard scanning, !stopped, id != car.radio, !others.contains(id), !strangers.contains(id), !scanned.contains(id)
    else { return }
    // One at a time; a waiting connection to a peripheral that is not here makes room.
    if let radio {
      guard !radio.opened, radio.transport.address == car.radio else { return }
      radio.cancel()
    }
    scanned.insert(id)
    scan(false)
    connect(id, reach: 12)
  }

  private func scan(_ on: Bool) {
    guard scanning != on else { return }
    scanning = on
    services.radio.scan(on, for: "finder")
    if on {
      scanned.removeAll()
      after("scan", 10) { [weak self] in
        self?.scan(false)
        self?.settle()
      }
    } else {
      timers.removeValue(forKey: "scan")?.cancel()
    }
  }

  // MARK: the end of a round

  private var trying: Bool {
    // A radio connection that only waits for the car to come near does not hold up a round.
    let radioBusy = radio.map { $0.opened || $0.transport.address != car.radio } ?? false
    return !queue.isEmpty || !running.isEmpty || scanning || radioBusy || timers["radio"] != nil || timers["wifi"] != nil
  }

  private func settle() {
    guard !stopped, !trying, timers["round"] == nil else { return }
    // What Wi-Fi says for good may still leave Bluetooth, which gets one round to answer.
    if let problem, problem.isFinal, radio == nil || round > 0 { return give(problem) }
    if mode == .wifi {
      // The network may have just come up: once more, then not until something changes.
      guard round == 0, services.wifi.path.reachesLan, !car.addresses.isEmpty else {
        return give(.unreachable("Not on this network"))
      }
      round = 1
      return after("round", 6) { [weak self] in self?.begin() }
    }
    let waits: [Double] = hurry ? [2, 3, 4, 5] : [2, 4, 8, 15, 30, 60]
    let wait = waits[min(round, waits.count - 1)]
    round += 1
    after("round", wait) { [weak self] in self?.begin() }
    onRound?(reason)
  }

  private var reason: String {
    if !services.wifi.path.reachesLan, let problem = services.radio.problem { return "\(problem), and there is no Wi-Fi" }
    return "\(car.name.isEmpty ? "The car" : car.name) is not in reach"
  }

  private func give(_ refusal: Refusal) {
    let report = onStop
    stop()
    report?(refusal)
  }
}
