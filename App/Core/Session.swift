import Foundation
import Observation

/// The app's one session with one car: which car, over which link, what it allows, and everything
/// the views show of it. Finding the car and moving between Wi-Fi and Bluetooth happen by
/// themselves. Used on the main thread only.
@Observable final class Session {
  let controls = Panel(.control)
  let status = Panel(.status)
  let charge = ChargeModel()
  let video = VideoSession()
  let companion = CompanionClient()
  let scenes = SceneStore()
  let signals = SignalModel()
  let health = HealthModel()
  let voice = VoiceModel()
  let sounds = SoundModel()
  let places = PlaceModel()
  let home = HomeStore()
  let homeData = HomeData()

  private(set) var connection = Connection.offline
  private(set) var car: Car?
  private(set) var cars = [Car]()
  private(set) var found = [FoundCar]()
  private(set) var pairing: PairingPrompt?
  private(set) var allowed = Set<String>() {
    didSet {
      // A short loss of the link takes no controls away.
      let now = !allowed.isEmpty && !allowed.contains("touch")
      if viewOnly != now, !allowed.isEmpty { viewOnly = now }
    }
  }
  /// What this link could do if the owner's switch in the car were on.
  private(set) var off = Set<String>()
  /// The owner lets nobody control the car's screen from afar: it is only shown.
  private(set) var viewOnly = false
  private(set) var canStream = false
  private(set) var place: ParkedPlace?
  private(set) var bluetoothProblem: String?
  private(set) var roundTrip: Int?
  private(set) var bytesReceived = 0
  private(set) var bytesSent = 0
  private(set) var log = [String]()
  private(set) var toasts = [Toast]()
  private(set) var restarting: String?
  /// DiaaTool's version on the car, once connected.
  private(set) var carVersion = ""

  /// Views that show the round trip and the traffic, each under a name of its own: one may lie over another.
  @ObservationIgnored private var measurers = Set<String>()
  var measuring: Bool { !measurers.isEmpty }
  func measure(_ on: Bool, for name: String) {
    let was = measuring
    if on { measurers.insert(name) } else { measurers.remove(name) }
    if was != measuring { measure() }
  }

  /// The error code of a request whose connection ended.
  static let gone = "disconnected"

  @ObservationIgnored let services: Services
  @ObservationIgnored let commands = Commander()
  /// Counts the links that carried the session, to tell late work from current.
  @ObservationIgnored private(set) var epoch = 0
  private var line: Line?
  /// Links being left: their open requests still end on them.
  @ObservationIgnored private var leaving = [Line]()
  @ObservationIgnored private var finder: Finder?
  @ObservationIgnored private var login: Login?
  @ObservationIgnored private var learning: Login?
  /// The app is in front.
  @ObservationIgnored private var active = false
  /// The car to be connected to, while the person wants one.
  @ObservationIgnored private var wanted: String?
  @ObservationIgnored private var discovering = false
  @ObservationIgnored private var serviceList = [CarService]()
  @ObservationIgnored private var radioList = [(id: String, name: String)]()
  /// Cars whose pairing no longer holds: found again, they are paired anew.
  @ObservationIgnored private var stale = Set<String>()
  /// Cars whose Bluetooth was looked for in this run already.
  @ObservationIgnored private var learned = Set<String>()
  @ObservationIgnored private var tickets = [String: Ticket]()
  @ObservationIgnored private var goal: PairGoal?
  /// A code was sent and the car has not answered yet.
  @ObservationIgnored private var pairingBusy = false
  @ObservationIgnored private var restart: Restart?
  @ObservationIgnored private var pathWas = NetPath()
  @ObservationIgnored private var countedReceived = 0
  @ObservationIgnored private var countedSent = 0

  private struct PairGoal {
    enum Way { case service(String), address(String), radio(String) }
    let way: Way
    var id = "", name = "", pin = "", code: String?
    var kind: LinkKind { if case .radio = way { return .bluetooth } else { return .wifi } }

    init(_ way: Way, name: String) {
      self.way = way
      self.name = name
    }
  }

  private struct Restart {
    let car: String
    let key: String
    let before: String
    let headUnit: Bool
  }

  init(_ services: Services) {
    self.services = services
    controls.attach(self)
    status.attach(self)
    charge.attach(self)
    video.attach(self)
    companion.attach(self)
    scenes.attach(self)
    signals.attach(self)
    health.attach(self)
    voice.attach(self)
    sounds.attach(self)
    places.attach(self)
    home.attach(self)
    homeData.attach(self)
    commands.attach(self)
    services.wifi.onPath = { [weak self] in self?.pathChanged($0) }
    services.wifi.onServices = { [weak self] in self?.heard($0) }
    services.radio.onFound = { [weak self] in self?.heard(peripheral: $0, name: $1) }
    services.radio.onProblem = { [weak self] in self?.radioChanged() }
  }

  var now: Double { services.timers.now }
  var online: Bool { line != nil }
  var kind: LinkKind? { line?.kind }

  func can(_ capability: String) -> Bool { allowed.contains(capability) && (capability != "cameras" || canStream) }
  /// It can be used here, or could be with the owner's switch on.
  func offers(_ capability: String) -> Bool { can(capability) || off.contains(capability) }

  // MARK: the app's life

  func start() {
    guard !active else { return }
    if let data = services.storage.read(Self.carsFile), let saved = try? JSONDecoder().decode([Car].self, from: data) {
      cars = saved
    }
    active = true
    preferencesChanged()
    guard let last = cars.max(by: { ($0.lastConnected ?? .distantPast) < ($1.lastConnected ?? .distantPast) }) else { return }
    show(last)
    if services.preference(Pref.automatic) { connect(last) }
  }

  /// Nothing lives in the background; back in front, everything is there again at once.
  func foreground(_ on: Bool) {
    guard active != on else { return }
    active = on
    if on {
      if discovering { browse() }
      if let id = wanted, let car = cars.first(where: { $0.id == id }) { find(car, prefer: car.lastKind) }
      measure()
      return
    }
    home.save()
    homeData.save()
    end()
    login?.cancel()
    login = nil
    pairingBusy = false
    goal?.code = nil
    services.wifi.browse(false, for: "discover")
    services.radio.scan(false, for: "discover")
    services.radio.scan(false, for: "learn")
    services.wifi.watch(false)
    for (name, ticket) in tickets where !name.hasPrefix("toast") && name != "restart" {
      ticket.cancel()
      tickets[name] = nil
    }
    connection = wanted == nil ? .offline : .waiting("Paused")
  }

  func discover(_ on: Bool) {
    guard discovering != on else { return }
    discovering = on
    if on {
      if active { browse() }
      return
    }
    services.wifi.browse(false, for: "discover")
    services.radio.scan(false, for: "discover")
    serviceList = []
    radioList = []
    if !found.isEmpty { found = [] }
  }

  private func browse() {
    services.wifi.browse(true, for: "discover")
    services.radio.scan(true, for: "discover")
    radioChanged()
  }

  private func heard(_ list: [CarService]) {
    if discovering {
      serviceList = list
      listFound()
    }
    finder?.heard(list)
  }

  private func heard(peripheral id: String, name: String) {
    if discovering, !radioList.contains(where: { $0.id == id && $0.name == name }) {
      radioList.removeAll { $0.id == id }
      radioList.append((id, name))
      listFound()
    }
    finder?.heard(peripheral: id)
    learnHeard(id)
  }

  private func listFound() {
    var next = [FoundCar]()
    for service in serviceList {
      let saved = cars.contains { $0.id == service.id && !stale.contains($0.id) }
      next.append(FoundCar(id: "wifi:" + service.name, name: service.name, kind: .wifi, saved: saved))
    }
    for radio in radioList {
      let car = cars.first { $0.radio == radio.id && !stale.contains($0.id) }
      let name = car?.name ?? (radio.name.isEmpty ? "DiaaTool car" : radio.name)
      next.append(FoundCar(id: "ble:" + radio.id, name: name, kind: .bluetooth, saved: car != nil))
    }
    if found != next { found = next }
  }

  private func radioChanged() {
    let problem = services.radio.problem
    if bluetoothProblem != problem {
      bluetoothProblem = problem
      if problem == nil { finder?.again() }
    }
    if problem != nil, !radioList.isEmpty {
      radioList = []
      listFound()
    }
  }

  // MARK: connecting

  func connect(_ car: Car) {
    guard let car = cars.first(where: { $0.id == car.id }) else { return }
    if online, self.car?.id == car.id { return }
    cancelPairing()
    end()
    wanted = car.id
    find(car, prefer: car.lastKind)
  }

  func connect(_ found: FoundCar) {
    if found.kind == .wifi {
      let name = String(found.id.dropFirst(5))
      let id = serviceList.first { $0.name == name }?.id ?? ""
      if !stale.contains(id), let car = cars.first(where: { $0.id == id && !$0.pin.isEmpty }) { return connect(car) }
      meet(PairGoal(.service(name), name: found.name))
    } else {
      let id = String(found.id.dropFirst(4))
      if let car = cars.first(where: { $0.radio == id && !stale.contains($0.id) }) { return connect(car) }
      meet(PairGoal(.radio(id), name: found.name))
    }
  }

  func connect(address: String) {
    let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !address.isEmpty else { return toast("Enter the car's address", .warning) }
    if let car = cars.first(where: { $0.addresses.contains(address) && !stale.contains($0.id) }) { return connect(car) }
    meet(PairGoal(.address(address), name: address))
  }

  func disconnect() {
    wanted = nil
    cancelPairing()
    end()
    connection = .offline
  }

  /// Looks for a car on every way it could be reached.
  private func find(_ car: Car, prefer: LinkKind, showing state: Connection = .searching) {
    guard active else { return }
    finder?.stop()
    show(car)
    connection = state
    services.wifi.watch(true)
    pathWas = services.wifi.path
    let others = Set(cars.filter { $0.id != car.id && !$0.radio.isEmpty }.map(\.radio))
    let search = Finder(car, mode: .full, prefer: prefer, others: others, services: services)
    search.hurry = restart != nil
    finder = search
    // What is shown while no link stands: the search, or since its first round why it goes on.
    var resting = state
    search.onTry = { [weak self] kind in
      guard let self, !self.online else { return }
      if case .connecting = self.connection {
        if kind == nil { self.connection = resting }
      } else if let kind {
        self.connection = .connecting(kind)
      }
    }
    search.onFound = { [weak self] login, car, welcome in self?.adopt(login, car, welcome) }
    search.onRound = { [weak self] why in
      resting = .waiting(why)
      self?.connection = resting
    }
    search.onStop = { [weak self] refusal in
      guard let self else { return }
      self.finder = nil
      self.wanted = nil
      if case .version = refusal {} else { self.stale.insert(car.id) }
      self.connection = .offline
      self.toast(refusal.message, .error)
      self.listFound()
    }
    search.start()
  }

  /// Quietly looks for the car on Wi-Fi while Bluetooth carries the session.
  private func seekWifi() {
    guard active, let car, let line, line.kind == .bluetooth, !car.pin.isEmpty, services.wifi.path.reachesLan else { return }
    if let finder { return finder.again(car) }
    let search = Finder(car, mode: .wifi, prefer: .wifi, others: [], services: services)
    finder = search
    search.onFound = { [weak self] login, car, welcome in self?.adopt(login, car, welcome) }
    search.onStop = { [weak self] refusal in
      self?.finder = nil
      if refusal.isFinal { self?.note("Wi-Fi: " + refusal.message) }
    }
    search.start()
  }

  private func pathChanged(_ path: NetPath) {
    guard path != pathWas else { return }
    pathWas = path
    guard active else { return }
    if line == nil { finder?.again() } else { seekWifi() }
  }

  // MARK: pairing

  /// Greets a car this phone has no pairing with (or not over this link).
  private func meet(_ goal: PairGoal) {
    guard active else { return }
    login?.cancel()
    wanted = nil
    end()
    self.goal = goal
    if goal.code == nil { pairing = nil }
    connection = .connecting(goal.kind)
    let link: Transport
    switch goal.way {
    case .service(let name): link = services.wifi.link(service: name)
    case .address(let address): link = services.wifi.link(address: address)
    case .radio(let id): link = services.radio.link(peripheral: id)
    }
    let login = Login(link, services: services, reach: goal.kind == .wifi ? 10 : 20)
    self.login = login
    login.decide = { [weak self] in self?.greeted($0) ?? .stop(.stranger) }
    login.onPaired = { [weak self] car in self?.paired(car) }
    login.onWrongCode = { [weak self] why in
      self?.pairingBusy = false
      self?.goal?.code = nil
      self?.toast(why.isEmpty ? "That code was not accepted" : why, .error)
    }
    login.onWelcome = { [weak self] login, car, welcome in
      guard let self else { return login.transport.close() }
      self.login = nil
      self.goal = nil
      self.pairing = nil
      self.pairingBusy = false
      self.stale.remove(car.id)
      self.wanted = car.id
      self.adopt(login, car, welcome)
    }
    login.onEnd = { [weak self] login, refusal in
      guard let self, self.login === login else { return }
      self.login = nil
      self.pairingBusy = false
      self.connection = .offline
      if self.pairing != nil {
        // The prompt stays while the person reads: the link is made again with the code.
        if self.goal?.code == nil { return }
        if case .unreachable(let why) = refusal {
          self.goal?.code = nil
          return self.toast(why, .error)
        }
      }
      if case .denied = refusal, let id = self.goal?.id, !id.isEmpty { self.stale.insert(id) }
      self.pairing = nil
      self.goal = nil
      self.toast(refusal.message, .error)
      self.listFound()
    }
    login.start()
  }

  private func greeted(_ login: Login) -> Login.Step {
    guard var goal else { return .stop(.stranger) }
    let id = login.hello.str("id"), name = login.hello.str("name"), pin = login.transport.pin
    if let code = goal.code {
      // Only the very car whose name and fingerprint were on screen gets the code.
      guard goal.id == id, goal.pin == pin else { return .stop(.stranger) }
      return .pair(code: code)
    }
    goal.id = id
    goal.name = name
    goal.pin = pin
    self.goal = goal
    var needsCode = true
    if var saved = cars.first(where: { $0.id == id && !stale.contains(id) }) {
      if goal.kind == .bluetooth {
        saved.radio = login.transport.address
        return .prove(saved)
      }
      if saved.pin == pin { return .prove(saved) }
      needsCode = !saved.pin.isEmpty
    }
    pairing = PairingPrompt(
      carName: name, kind: goal.kind, fingerprint: goal.kind == .wifi ? Self.fingerprint(pin) : nil, needsCode: needsCode)
    // The car waits a minute over Bluetooth but only seconds over Wi-Fi: there it is met again with the code.
    return goal.kind == .bluetooth ? .hold : .stop(.known)
  }

  static func fingerprint(_ pin: String) -> String {
    let text = Array(pin.uppercased())
    return stride(from: 0, to: text.count, by: 2).map { String(text[$0..<min($0 + 2, text.count)]) }.joined(separator: ":")
  }

  func pair(code: String) {
    let code = code.filter { !$0.isWhitespace }
    guard pairing?.needsCode == true, !pairingBusy, var goal else { return }
    guard code.count == 6, code.allSatisfy({ $0.isASCII && $0.isNumber }) else {
      return toast("Enter the six digits shown on the car", .warning)
    }
    goal.code = code
    self.goal = goal
    if let login, !login.ended, !login.hello.isEmpty { login.pair(code) } else { meet(goal) }
    pairingBusy = login != nil
  }

  /// The person compared the fingerprint of a car that is already paired over Bluetooth.
  func trustFingerprint() {
    guard let prompt = pairing, !prompt.needsCode, let goal, var car = cars.first(where: { $0.id == goal.id }) else { return }
    car.pin = goal.pin
    if case .address(let address) = goal.way { _ = car.learn(addresses: [address]) }
    keep(car)
    cancelPairing()
    connect(car)
  }

  func cancelPairing() {
    guard login != nil || pairing != nil else { return }
    login?.cancel()
    login = nil
    goal = nil
    pairing = nil
    pairingBusy = false
    if !online, finder == nil { connection = .offline }
  }

  private func paired(_ fresh: Car) {
    var car = fresh
    if let old = cars.first(where: { $0.id == car.id }) {
      // What was known of the other link stays, unless it is what no longer held.
      if car.radio.isEmpty { car.radio = old.radio }
      if car.pin.isEmpty, !stale.contains(car.id) { car.pin = old.pin }
      _ = car.learn(addresses: car.addresses + old.addresses)
    }
    stale.remove(car.id)
    keep(car)
  }

  func forget(_ car: Car) {
    let id = car.id
    if self.car?.id == id, let line {
      // The car forgets this device too; its answer or the end of the link is enough.
      wanted = nil
      line.ask(["type": "unpair"], within: 3) { [weak self] _ in self?.remove(id) }
    } else {
      remove(id)
      toast("Removed here. Also remove this device in DiaaTool's Remote tab on the car.", .info)
    }
  }

  private func remove(_ id: String) {
    if car?.id == id || wanted == id { disconnect() }
    cars.removeAll { $0.id == id }
    stale.remove(id)
    learned.remove(id)
    saveCars()
    companion.forget(id)
    if car?.id == id { show(nil) }
    for file in Panel.files(id) + [Self.placeFile(id), SceneStore.file(id), SignalModel.file(id), HomeStore.file(id), HomeData.file(id)] { services.storage.write(file, nil) }
    listFound()
  }

  // MARK: cars on disk

  private static let carsFile = "cars.json"
  private static func placeFile(_ car: String) -> String { "place-\(FileNames.safe(car))" }

  private func keep(_ car: Car) {
    if let index = cars.firstIndex(where: { $0.id == car.id }) {
      guard cars[index] != car else { return }
      cars[index] = car
    } else {
      cars.append(car)
    }
    if self.car?.id == car.id { self.car = car }
    saveCars()
    if discovering { listFound() }
  }

  private func saveCars() { services.storage.write(Self.carsFile, try? JSONEncoder().encode(cars)) }

  /// Shows a car: all that is known of it, at once.
  private func show(_ next: Car?) {
    let id = next?.id ?? ""
    let other = car?.id != next?.id
    if car != next { car = next }
    controls.open(car: id)
    status.open(car: id)
    scenes.open(car: id)
    signals.open(car: id)
    health.open(car: id)
    home.open(car: id)
    homeData.open(car: id)
    guard other else { return }
    charge.forget()
    place = next.flatMap { services.storage.read(Self.placeFile($0.id)) }
      .flatMap { try? JSONDecoder().decode(ParkedPlace.self, from: $0) }
  }

  // MARK: a link that logged in

  private func adopt(_ login: Login, _ known: Car, _ welcome: Row) {
    finder?.stop()
    finder = nil
    let previous = line
    let next = Line(login.transport, welcome: welcome, timers: services.timers)
    epoch += 1
    line = next
    var car = cars.first { $0.id == known.id } ?? known
    if !login.hello.str("name").isEmpty { car.name = login.hello.str("name") }
    if next.kind == .bluetooth {
      car.radio = login.transport.address
    } else {
      car.pin = known.pin
      _ = car.learn(addresses: [login.transport.address])
    }
    learn(welcome.obj("links"), &car)
    car.lastKind = next.kind
    // Near enough to know which car was last: not a file for every connection.
    let newest = cars.filter { $0.id != car.id }.compactMap(\.lastConnected).max() ?? .distantPast
    let last = car.lastConnected ?? .distantPast
    if last <= newest || Date().timeIntervalSince(last) > 3600 { car.lastConnected = Date() }
    show(car)
    keep(car)
    allowed = next.allowed
    off = Set(welcome.texts("off"))
    canStream = next.video
    carVersion = login.hello.str("version")
    connection = .online(next.kind)
    note("\(car.name) over \(next.kind == .wifi ? "Wi-Fi" : "Bluetooth")")
    next.lost = { [weak self] reason in self?.lost(reason) }
    next.event = { [weak self] row in self?.handle(row) }
    if let previous {
      companion.end()
      video.disconnected()
      charge.end()
      signals.end()
      health.end()
      voice.end()
      sounds.end()
      places.end()
      leave(previous)
    }
    next.transport.router = next.video ? video.router : nil
    next.transport.ear = next.kind == .wifi ? voice.ear : nil
    services.wifi.watch(next.kind == .bluetooth)
    pathWas = services.wifi.path
    verifyRestart(car, welcome)
    // The panel being looked at first: over Bluetooth the other waits behind it.
    for panel in [controls, status].sorted(by: { $0.wanted > $1.wanted })
    where can(panel.center == .control ? "controls" : "status") { panel.begin() }
    charge.begin()
    video.connected()
    companion.begin()
    signals.begin()
    health.begin()
    places.begin()
    homeData.begin()
    askPlace()
    measure()
    if next.kind == .bluetooth { seekWifi() } else { learnRadio(welcome.obj("links")) }
  }

  /// Leaves a link for a better one: what is still open on it ends there, nothing new goes on it.
  private func leave(_ old: Line) {
    old.event = nil
    old.transport.router = nil
    old.transport.ear = nil
    let gone: () -> Void = { [weak self, weak old] in
      guard let self, let old else { return }
      self.leaving.removeAll { $0 === old }
      self.count(old)
    }
    guard !old.isIdle else {
      count(old)
      return old.close()
    }
    leaving.append(old)
    old.lost = { _ in gone() }
    old.idle = { [weak old] in
      gone()
      old?.close()
    }
  }

  /// What the car says about its links. While it has no network it says nothing of use: what is
  /// known stays.
  private func learn(_ links: Row, _ car: inout Car) {
    _ = car.learn(addresses: links.texts("addresses"))
    let pin = links.str("fingerprint").replacingOccurrences(of: ":", with: "").lowercased()
    // A pin is only taken where none is known: a changed one needs the person's eyes.
    if car.pin.isEmpty, pin.count == 64, pin.allSatisfy({ $0.isASCII && $0.isHexDigit }) { car.pin = pin }
  }

  private func lost(_ reason: String) {
    guard let old = line else { return }
    count(old)
    epoch += 1
    line = nil
    note("Connection lost: \(reason)")
    ended()
    guard let car, wanted == car.id else {
      connection = .offline
      return
    }
    switch reason {
    case "Disconnected on the car":
      wanted = nil
      connection = .offline
      toast("Disconnected on the car", .info)
    case "Unpaired on the car":
      wanted = nil
      stale.insert(car.id)
      connection = .offline
      toast("This device was removed on the car. Pair it again to connect.", .warning)
    default:
      // The other link takes over at once.
      find(car, prefer: old.kind == .wifi && !car.radio.isEmpty ? .bluetooth : .wifi, showing: .waiting(reason))
    }
  }

  /// Ends every link and search on purpose.
  private func end() {
    finder?.stop()
    finder = nil
    let old = leaving
    leaving = []
    old.forEach { $0.close() }
    guard let line else { return }
    count(line)
    epoch += 1
    self.line = nil
    line.close()
    ended()
  }

  /// No link any more: everything shows what is last known.
  private func ended() {
    learning?.cancel()
    learning = nil
    services.radio.scan(false, for: "learn")
    tickets.removeValue(forKey: "learn")?.cancel()
    let unsure = commands.reset()
    controls.end()
    status.end()
    charge.end()
    video.disconnected()
    companion.end()
    signals.end()
    health.end()
    voice.end()
    sounds.end()
    places.end()
    homeData.end()
    if !allowed.isEmpty { allowed = [] }
    if !off.isEmpty { off = [] }
    if canStream { canStream = false }
    if roundTrip != nil { roundTrip = nil }
    if unsure, active { toast("The connection ended before the car confirmed. Check the car before repeating it.", .warning) }
  }

  // MARK: Bluetooth of a car paired over Wi-Fi

  /// Once per run: who among the Bluetooth cars around is this one, so it can take over later.
  private func learnRadio(_ links: Row) {
    guard let car, car.radio.isEmpty, links.flag("ble"), !learned.contains(car.id) else { return }
    after("learn", 3) { [weak self] in
      guard let self, self.line?.kind == .wifi else { return }
      self.learned.insert(car.id)
      self.services.radio.scan(true, for: "learn")
      self.after("learn", 12) { [weak self] in self?.services.radio.scan(false, for: "learn") }
    }
  }

  private func learnHeard(_ peripheral: String) {
    guard line?.kind == .wifi, let car, car.radio.isEmpty, tickets["learn"] != nil, learned.contains(car.id), learning == nil,
      !cars.contains(where: { $0.radio == peripheral })
    else { return }
    let login = Login(services.radio.link(peripheral: peripheral), services: services, reach: 12)
    learning = login
    login.decide = { [weak self] login in
      if let self, login.hello.str("id") == car.id, var known = self.cars.first(where: { $0.id == car.id }) {
        known.radio = login.transport.address
        self.keep(known)
        self.note("Bluetooth is ready to take over")
      }
      return .stop(.known)
    }
    login.onEnd = { [weak self] _, _ in
      guard let self else { return }
      self.learning = nil
      if self.car?.radio.isEmpty == false {
        self.tickets.removeValue(forKey: "learn")?.cancel()
        self.services.radio.scan(false, for: "learn")
      }
    }
    login.start()
  }

  // MARK: requests

  @MainActor func request(_ type: String, _ body: Row = [:]) async throws -> Row {
    try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Row, Error>) in
      ask(type, body) { reply.resume(with: $0.mapError { $0 as Error }) }
    }
  }

  /// Answered exactly once: the car's answer, its error, the end of the connection or a time-out.
  func ask(_ type: String, _ body: Row = [:], starting: ((Int) -> Void)? = nil, _ answer: @escaping Line.Answer) {
    guard let line else { return answer(.failure(RemoteError(code: Self.gone, message: "Not connected to the car"))) }
    if let refusal = refusal(type) { return answer(.failure(refusal)) }
    var row = body
    row["type"] = type
    line.ask(row, within: patience(type, line.kind), starting: starting, answer)
  }

  /// Fire and forget.
  func send(_ type: String, _ body: Row = [:]) {
    guard let line, refusal(type) == nil else { return }
    var row = body
    row["type"] = type
    var rank = Rank.normal
    if type == "input.touch" {
      let finger = row.int("pointer")
      rank = row.str("action") == "move" ? .move(finger) : .touch(finger)
    }
    _ = line.post(row, rank: rank)
  }

  func sendChunk(offset: Int, bytes: Data, _ answer: @escaping Line.Answer) {
    guard let line, line.kind == .wifi, can("files") else {
      return answer(.failure(RemoteError(code: Self.gone, message: "Wi-Fi disconnected")))
    }
    line.sendFile(offset: offset, bytes: bytes, within: 30, answer)
  }

  /// Where voice goes: only ever Wi-Fi.
  var voiceLink: Transport? { line?.kind == .wifi ? line?.transport : nil }

  private func refusal(_ type: String) -> RemoteError? {
    let family = String(type.prefix { $0 != "." })
    let needed: String
    var picture = false
    switch family {
    case "control": needed = "controls"
    case "charge", "charging", "car": needed = "charging"
    case "input": needed = "touch"
    case "screen":
      picture = type != "screen.power"
      needed = picture ? "screen" : "touch"
    case "camera":
      needed = "cameras"
      picture = true
    case "stream": return canStream ? nil : unavailable
    case "clipboard": needed = type.hasPrefix("clipboard.file") ? "textFiles" : "clipboard"
    case "files", "capture": needed = "files"
    case "talk", "listen": return type.hasSuffix(".stop") || allowed.contains(family) ? nil : missing(family)
    case "trips", "logs", "automations", "restart", "weather", "signals", "backup", "sounds", "location": needed = family
    case "health": needed = type == "health.watch" ? "health" : "diagnostics"
    default: return nil
    }
    return allowed.contains(needed) && (!picture || canStream) ? nil : missing(needed)
  }

  private func missing(_ name: String) -> RemoteError {
    off.contains(name) ? RemoteError(code: "off", message: OwnerSwitch.line(name)) : unavailable
  }

  private var unavailable: RemoteError {
    RemoteError(
      code: "unavailable",
      message: kind == .bluetooth ? "This needs Wi-Fi; the car is connected over Bluetooth." : "The car does not offer this.")
  }

  private func patience(_ type: String, _ kind: LinkKind) -> Double {
    if type.hasPrefix("control.") || type.hasPrefix("restart.") || type == "screen.power" { return 30 }
    // The car packs its whole vault first.
    if type.hasPrefix("backup.") { return 240 }
    // A unit may be asked for it first, after whatever else the car is reading.
    if type == "health.moment" { return 75 }
    if type.hasPrefix("files.") || type.hasPrefix("capture.") { return 60 }
    // The first catalog is some kilobytes, and the radio has its own pace.
    return kind == .bluetooth ? (type == "panel.watch" ? 60 : 40) : 15
  }

  // MARK: what the car says by itself

  private func handle(_ row: Row) {
    let type = row.str("type")
    switch type {
    case "values":
      let rows = row.rows("values")
      controls.read(rows)
      status.read(rows)
    case "panel.changed": (row.str("center") == "status" ? status : controls).changed()
    case "charge": charge.read(row)
    case "signals.values": signals.read(row)
    case "health.data": health.event(row)
    case "talk.ended", "listen.ended": voice.event(row)
    case "sounds.ended": sounds.event(row)
    case "location.opened": places.event(row)
    case "allows.changed":
      let now = Set(row.texts("allows")), closed = Set(row.texts("off"))
      if off != closed { off = closed }
      guard now != allowed else { return }
      allowed = now
      voice.allowedChanged()
      health.allowedChanged()
      sounds.allowedChanged()
      places.begin()
      homeData.begin()
    case "links.changed":
      guard var car else { return }
      learn(row.obj("links"), &car)
      keep(car)
      // Also with nothing new in it: the car's Wi-Fi may just have come back.
      seekWifi()
    case "restart.failed":
      endRestart()
      toast(row.str("message").isEmpty ? "The restart failed" : row.str("message"), .error)
    case "error": note(row.str("message"))
    default:
      if type.hasPrefix("stream.") || type.hasPrefix("video.") {
        video.event(row)
      } else if type.hasPrefix("clipboard.") || type.hasPrefix("files.") || type.hasPrefix("capture.") {
        companion.event(row)
      }
    }
  }

  private func askPlace() {
    guard can("charging"), let car else { return }
    ask("car.place") { [weak self] result in
      guard let self, self.car?.id == car.id, case .success(let row) = result, let lat = row.num("lat"), let lon = row.num("lon"),
        abs(lat) <= 90, abs(lon) <= 180
      else { return }
      let place = ParkedPlace(
        lat: lat, lon: lon, at: Date(timeIntervalSince1970: (row.num("at") ?? 0) / 1000), parked: row.flag("parked"))
      guard place != self.place else { return }
      self.place = place
      self.services.storage.write(Self.placeFile(car.id), try? JSONEncoder().encode(place))
    }
  }

  // MARK: controls

  func press(_ item: PanelItem) { commands.press(item) }
  func select(_ item: PanelItem, state: Int) { commands.select(item, state: state) }
  func step(_ item: PanelItem, by count: Int) { commands.step(item, by: count) }
  func slide(_ item: PanelItem, to value: Int, ended: Bool) { commands.slide(item, to: value, ended: ended) }

  // MARK: restarting

  /// Returns when the car agreed. Whether it really restarted shows at the next login: its process
  /// or boot is another one then.
  @MainActor func restart(headUnit: Bool) async throws {
    guard restart == nil else { throw RemoteError(code: "busy", message: "A restart is already under way.") }
    guard let car, let line else { throw RemoteError(code: Self.gone, message: "Not connected to the car") }
    let key = headUnit ? "boot" : "process"
    restart = Restart(car: car.id, key: key, before: Self.identity(line.welcome, key), headUnit: headUnit)
    restarting = headUnit ? "Restarting the head unit" : "Restarting DiaaTool"
    do {
      _ = try await request(headUnit ? "restart.headunit" : "restart.app", ["confirmed": true])
    } catch {
      // The link may end before the agreement arrives: then the next login tells.
      guard (error as? RemoteError)?.code == Self.gone else {
        endRestart()
        throw error
      }
    }
    guard restart != nil else { return }
    finder?.hurry = true
    after("restart", headUnit ? 240 : 120) { [weak self] in
      guard let self, self.restart != nil else { return }
      self.endRestart()
      self.toast("The restart could not be confirmed. Check the car before trying again.", .warning)
    }
  }

  private static func identity(_ welcome: Row, _ key: String) -> String {
    welcome.has(key) ? String(describing: welcome[key]!) : ""
  }

  private func verifyRestart(_ car: Car, _ welcome: Row) {
    guard let plan = restart, plan.car == car.id else { return }
    let value = Self.identity(welcome, plan.key)
    guard !value.isEmpty, !plan.before.isEmpty, value != plan.before else { return }
    endRestart()
    toast(plan.headUnit ? "The head unit has restarted" : "DiaaTool has restarted", .success)
  }

  private func endRestart() {
    restart = nil
    if restarting != nil { restarting = nil }
    finder?.hurry = false
    tickets.removeValue(forKey: "restart")?.cancel()
  }

  // MARK: measuring

  private func count(_ line: Line) {
    let now = line.transport.traffic.now
    countedReceived += now.received
    countedSent += now.sent
  }

  private func measure() {
    tickets.removeValue(forKey: "measure")?.cancel()
    guard measuring, active else {
      if roundTrip != nil { roundTrip = nil }
      return
    }
    let now = line?.transport.traffic.now ?? (received: 0, sent: 0)
    if bytesReceived != countedReceived + now.received { bytesReceived = countedReceived + now.received }
    if bytesSent != countedSent + now.sent { bytesSent = countedSent + now.sent }
    if let line, !line.waits(for: "ping") {
      let asked = self.now
      line.ask(["type": "ping", "time": 0], within: 10) { [weak self] result in
        guard let self, self.measuring, case .success = result else { return }
        self.roundTrip = Int(((self.now - asked) * 1000).rounded())
      }
    }
    after("measure", line?.kind == .bluetooth ? 3 : 1) { [weak self] in self?.measure() }
  }

  // MARK: notices

  func toast(_ text: String, _ kind: Toast.Kind = .info) {
    guard !text.isEmpty else { return }
    if kind == .error || kind == .warning { note(text) }
    // Said again, it takes the place of the first.
    if let last = toasts.last, last.text == text, last.kind == kind { dismiss(last) }
    let toast = Toast(id: UUID(), kind: kind, text: text)
    toasts.append(toast)
    if toasts.count > 3 { dismiss(toasts[0]) }
    after("toast" + toast.id.uuidString, kind == .error ? 5 : 3.5) { [weak self] in self?.dismiss(toast) }
  }

  func dismiss(_ toast: Toast) {
    tickets.removeValue(forKey: "toast" + toast.id.uuidString)?.cancel()
    toasts.removeAll { $0.id == toast.id }
  }

  private static let clock: DateFormatter = {
    let clock = DateFormatter()
    clock.locale = Locale(identifier: "en_US_POSIX")
    clock.dateFormat = "HH:mm:ss"
    return clock
  }()

  /// A line in the connection log, newest last.
  func note(_ line: String) {
    if log.count >= 300 { log.removeFirst(50) }
    log.append(Self.clock.string(from: Date()) + "  " + line)
  }

  /// Settings that change what is asked of the car.
  func preferencesChanged() { charge.watch(services.preference(Pref.alerts), for: Pref.alerts) }

  private func after(_ name: String, _ seconds: Double, _ work: @escaping () -> Void) {
    tickets.removeValue(forKey: name)?.cancel()
    tickets[name] = services.timers.after(seconds) { [weak self] in
      self?.tickets[name] = nil
      work()
    }
  }
}
