import Foundation
import Observation

enum Center: String, CaseIterable { case control, status }

struct ItemState: Equatable {
  let name: String
  let value: Int
  let icon: String
  let color: Int?
  let lit: Bool

  init(_ row: Row) {
    name = row.str("name")
    value = row.int("value")
    icon = row.str("icon")
    color = row.whole("color")
    lit = row.flag("lit")
  }
}

struct PanelSection: Identifiable {
  let id: Int
  let name: String
  let color: Int?
  let items: [PanelItem]
}

/// One control or status item: what it is never changes; what it shows does, and only the views
/// that show it are drawn again.
@Observable final class PanelItem: Identifiable {
  enum Kind: String { case button, slider, stepper, gauge }

  struct Spec: Equatable {
    var id = 0, name = "", kind = Kind.button, hideName = false, art = ""
    var states = [ItemState](), names = [ItemState](), icon = "", color: Int?, unit = ""
    var min = 0, max = 100, step = 1, decimals = 0, inverted = false, onRelease = false, placed = false

    init?(_ row: Row, placed: Bool) {
      guard let id = row.whole("id"), let kind = Kind(rawValue: row.str("kind")) else { return nil }
      self.id = id
      self.kind = kind
      self.placed = placed
      name = row.str("name")
      hideName = row.flag("hideName")
      art = row.str("art")
      states = row.rows("states").map(ItemState.init)
      names = row.rows("names").map(ItemState.init)
      icon = kind == .button ? states.first?.icon ?? "" : row.str("icon")
      color = row.whole("color")
      unit = row.str("unit")
      min = row.int("min")
      max = Swift.max(min, row.has("max") ? row.int("max") : 100)
      step = Swift.max(1, row.has("step") ? row.int("step") : 1)
      decimals = Swift.min(6, Swift.max(0, row.int("decimals")))
      inverted = row.flag("inverted")
      onRelease = row.flag("onRelease")
    }
  }

  @ObservationIgnored let spec: Spec
  var id: Int { spec.id }
  var name: String { spec.name }
  var kind: Kind { spec.kind }
  var hideName: Bool { spec.hideName }
  var art: String { spec.art }
  var states: [ItemState] { spec.states }
  var names: [ItemState] { spec.names }
  var icon: String { spec.icon }
  var color: Int? { spec.color }
  var unit: String { spec.unit }
  var min: Int { spec.min }
  var max: Int { spec.max }
  var step: Int { spec.step }
  var decimals: Int { spec.decimals }
  var inverted: Bool { spec.inverted }
  var onRelease: Bool { spec.onRelease }
  var placed: Bool { spec.placed }

  private(set) var state = 0
  /// The state was ever read or asked for; before that no button says "Off".
  private(set) var stated = false
  private(set) var value: Int?
  private(set) var live = [String: Double]()
  /// Read from the car on this connection (else it is what was last known).
  private(set) var current = false
  private(set) var busy = false
  private(set) var failure: String?

  /// What the car last said, while the item shows what was asked of it.
  @ObservationIgnored private var carState = 0
  @ObservationIgnored private var carStated = false
  @ObservationIgnored private var carValue: Int?
  /// The item shows a request, not the car's reading.
  @ObservationIgnored private(set) var asked = false
  /// A finger is on it: nothing the car says moves it.
  @ObservationIgnored var held = false

  init(_ spec: Spec) { self.spec = spec }

  var currentState: ItemState? { stated && states.indices.contains(state) ? states[state] : nil }
  var named: ItemState? { value.flatMap { value in names.first { $0.value == value } } }
  var text: String {
    if kind == .button { return currentState?.name ?? "—" }
    return value.map { text(for: $0) } ?? "—"
  }

  func text(for value: Int) -> String {
    if let name = names.first(where: { $0.value == value })?.name { return name }
    let number = decimals == 0 ? String(value) : PanelItem.decimal(Double(value) / pow(10, Double(decimals)), decimals)
    guard let first = unit.first else { return number }
    return number + (first.isLetter ? " " : "") + unit
  }

  /// A fixed number of decimals, always with a point, as the car writes them.
  static func decimal(_ value: Double, _ places: Int) -> String {
    String(format: "%.\(places)f", locale: Locale(identifier: "en_US_POSIX"), value)
  }

  func snap(_ value: Double) -> Int {
    guard value.isFinite else { return min }
    let bounded = Swift.min(Double(max), Swift.max(Double(min), value))
    let steps = ((bounded - Double(min)) / Double(step)).rounded()
    let snapped = min + Int(steps) * step
    // The top is always reachable, also when the steps do not end on it.
    if snapped > max || Double(max) - bounded < bounded - Double(Swift.min(snapped, max)) { return max }
    return snapped
  }

  /// Where the value is between the ends, 0 to 1 (0 while unknown).
  var fraction: Double {
    guard let value, max > min else { return 0 }
    return Swift.min(1, Swift.max(0, Double(value - min) / Double(max - min)))
  }

  // MARK: what the car says

  func read(_ row: Row, whole: Bool, current now: Bool = true) {
    if let index = row.whole("s") {
      carState = index
      carStated = true
    }
    if row["v"] != nil { carValue = row.whole("v") }
    if whole || row["live"] is Row {
      var parts = whole ? [:] : live
      for (key, value) in row.obj("live") { parts[key] = (value as? Int).map(Double.init) ?? value as? Double }
      if parts != live { live = parts }
    }
    if !asked || !busy && !held { settle() }
    if current != now { current = now }
  }

  func stale() {
    if current { current = false }
    if busy { busy = false }
    held = false
    settle()
  }

  /// What the car said last, in the form it says it.
  var reading: Row {
    var row: Row = ["id": id]
    if kind == .button { row["s"] = carStated ? carState : NSNull() } else { row["v"] = carValue ?? NSNull() }
    if !art.isEmpty { row["live"] = live }
    return row
  }

  // MARK: what is asked of it

  func show(state index: Int? = nil, value wanted: Int? = nil, busy running: Bool = true) {
    asked = true
    if failure != nil { failure = nil }
    if let index {
      if state != index { state = index }
      if !stated { stated = true }
    }
    if let wanted, value != wanted { value = wanted }
    if busy != running { busy = running }
  }

  func done() { if busy { busy = false } }

  func failed(_ message: String) {
    if busy { busy = false }
    failure = message
    settle()
  }

  func forgive() { if failure != nil { failure = nil } }

  /// Shows the car's own reading.
  func settle() {
    asked = false
    if state != carState { state = carState }
    if stated != carStated { stated = carStated }
    if value != carValue { value = carValue }
  }

  /// Whether the car's reading is what is shown.
  var agrees: Bool { kind == .button ? state == carState && stated == carStated : value == carValue }
}

/// The control or the status center: its catalog (kept on disk) and what its items read. Only the
/// items on screen are read in the car.
@Observable final class Panel {
  enum Phase { case empty, loading, ready }

  let center: Center
  private(set) var phase = Phase.empty
  /// The current connection has answered.
  private(set) var live = false
  private(set) var automationsRunning = true
  private(set) var sections = [PanelSection]()
  private(set) var library = [PanelItem]()
  private(set) var items = [Int: PanelItem]()
  /// When the shown values were read, if on an earlier connection.
  private(set) var updated: Date?

  @ObservationIgnored private weak var session: Session?
  @ObservationIgnored private var car = ""
  @ObservationIgnored private var hash = ""
  @ObservationIgnored private var icons = Row()
  @ObservationIgnored private var glyphs = [String: Glyph?]()
  @ObservationIgnored private var owners = [Int: Set<String>]()
  /// The items the car was last told are on screen.
  @ObservationIgnored private var told = [Int]()
  @ObservationIgnored private var connected = false
  @ObservationIgnored private var asking = false
  @ObservationIgnored private var askAgain = false
  /// The panel was edited on the car while nobody looked at it here.
  @ObservationIgnored private var outdated = false
  /// Waits for the rest of a burst of edits.
  @ObservationIgnored private var editing: Ticket?
  /// Tells the answers of this connection from an earlier one's.
  @ObservationIgnored private var turn = 0
  /// Items read whole since the connection or the catalog began.
  @ObservationIgnored private var seen = Set<Int>()
  @ObservationIgnored private var timer: Ticket?
  @ObservationIgnored private var due = 0.0
  @ObservationIgnored private var unsaved = false

  init(_ center: Center) { self.center = center }

  func attach(_ session: Session) { self.session = session }

  // MARK: for the views

  func symbol(_ key: String) -> Glyph? {
    if let known = glyphs[key] { return known }
    let glyph = Glyph(icons.obj(key))
    glyphs[key] = .some(glyph)
    return glyph
  }

  func appear(_ id: Int, for owner: String) {
    let fresh = owners[id] == nil
    owners[id, default: []].insert(owner)
    if fresh { flush(within: 0.12) }
  }

  func disappear(_ id: Int, for owner: String) {
    guard owners[id]?.remove(owner) != nil, owners[id]?.isEmpty == true else { return }
    owners[id] = nil
    flush(within: 0.6)
  }

  func item(art: String) -> PanelItem? {
    for section in sections { if let item = section.items.first(where: { $0.art == art }) { return item } }
    return nil
  }

  /// A placed item by its name, as scenes and favourites find it after the car's panel changed.
  func item(named name: String) -> PanelItem? {
    items.values.filter { $0.name == name }.min { ($0.placed ? 0 : 1, $0.id) < ($1.placed ? 0 : 1, $1.id) }
  }

  // MARK: what is on screen

  private func flush(within delay: Double) {
    guard connected, let session else { return }
    let at = session.now + delay
    if timer != nil && due <= at { return }
    timer?.cancel()
    due = at
    timer = session.services.timers.after(delay) { [weak self] in
      self?.timer = nil
      self?.tellVisible()
    }
  }

  /// How many of its items are looked at.
  var wanted: Int { owners.count }

  private var visible: [Int] { owners.keys.filter { items[$0]?.placed == true }.sorted() }

  private func tellVisible() {
    // While the catalog is asked for, its answer decides which items there are.
    guard connected, !asking, live, let session else { return }
    let ids = visible
    if outdated, !owners.isEmpty { return ask() }
    guard ids != told else { return }
    told = ids
    session.send("panel.watch", ["center": center.rawValue, "items": ids])
  }

  // MARK: the session's side

  func begin() {
    connected = true
    turn += 1
    seen.removeAll()
    told = []
    asking = false
    askAgain = false
    outdated = false
    if phase == .empty { phase = .loading }
    ask()
  }

  /// Asks for the panel: its catalog when the car has another one, and what the shown items read.
  private func ask() {
    guard connected, let session else { return }
    if asking {
      askAgain = true
      return
    }
    asking = true
    outdated = false
    editing?.cancel()
    editing = nil
    let ids = visible
    told = ids
    let mine = turn
    session.ask("panel.watch", ["center": center.rawValue, "have": hash, "items": ids]) { [weak self] result in
      guard let self, self.connected, self.turn == mine else { return }
      self.asking = false
      switch result {
      case .success(let row): self.answer(row)
      case .failure(let error):
        guard error.code != Session.gone else { return }
        if self.phase == .loading { self.phase = .empty }
        self.session?.note("\(self.center.rawValue) panel: \(error.message)")
      }
      if self.askAgain {
        self.askAgain = false
        self.ask()
      }
    }
  }

  /// The owner added, edited, moved or removed something on the car. Followed at once while anyone
  /// looks (a burst of edits as one), else when somebody does again.
  func changed() {
    guard connected, let session else { return }
    guard !owners.isEmpty || sections.isEmpty else {
      outdated = true
      return
    }
    guard editing == nil else { return }
    editing = session.services.timers.after(0.15) { [weak self] in
      self?.editing = nil
      self?.ask()
    }
  }

  private func answer(_ row: Row) {
    let catalog = row.obj("catalog")
    if !catalog.isEmpty {
      hash = row.str("hash")
      seen.removeAll()
      load(catalog)
      if let data = try? Pack.encode(["hash": hash, "catalog": catalog]) {
        session?.services.storage.write(file("panel"), data)
      }
    }
    if row["automations"] != nil, automationsRunning != row.flag("automations") {
      automationsRunning = row.flag("automations")
    }
    if phase != .ready { phase = .ready }
    if !live { live = true }
    if updated != nil { updated = nil }
    read(row.rows("values"))
    // Items that came with the new catalog, or came on screen meanwhile.
    tellVisible()
  }

  /// Whether every reading was for this panel's items (the car does not say which panel they are of).
  func read(_ rows: [Row]) {
    for row in rows {
      guard let id = row.whole("id"), let item = items[id] else { continue }
      item.read(row, whole: seen.insert(id).inserted)
      unsaved = true
    }
  }

  func end() {
    guard connected else { return }
    connected = false
    asking = false
    askAgain = false
    timer?.cancel()
    timer = nil
    editing?.cancel()
    editing = nil
    if live { live = false }
    if phase == .loading { phase = .empty }
    for item in items.values { item.stale() }
    guard unsaved, let session else { return }
    unsaved = false
    let now = Date()
    updated = now
    let rows = items.values.filter { $0.placed && ($0.kind == .button || $0.value != nil || !$0.live.isEmpty) }.map(\.reading)
    if let data = try? Pack.encode(["at": Int(now.timeIntervalSince1970), "values": rows]) {
      session.services.storage.write(file("values"), data)
    }
  }

  /// Shows this car's panel as it was last known; nothing for a car never seen.
  func open(car id: String) {
    guard car != id else { return }
    car = id
    hash = ""
    icons = [:]
    glyphs = [:]
    items = [:]
    sections = []
    library = []
    owners = [:]
    updated = nil
    phase = .empty
    guard !id.isEmpty, let storage = session?.services.storage else { return }
    if let data = storage.read(file("panel")), let saved = try? Pack.decode(data), !saved.obj("catalog").isEmpty {
      hash = saved.str("hash")
      load(saved.obj("catalog"))
      phase = .ready
      if let data = storage.read(file("values")), let last = try? Pack.decode(data) {
        for row in last.rows("values") { row.whole("id").flatMap { items[$0] }?.read(row, whole: true, current: false) }
        updated = Date(timeIntervalSince1970: Double(last.int("at")))
      }
    }
  }

  static func files(_ car: String) -> [String] {
    Center.allCases.flatMap { center in ["panel", "values"].map { "\($0)-\(center.rawValue)-\(FileNames.safe(car))" } }
  }

  private func file(_ kind: String) -> String { "\(kind)-\(center.rawValue)-\(FileNames.safe(car))" }

  private func load(_ catalog: Row) {
    icons = catalog.obj("icons")
    glyphs = [:]
    let groups = catalog.rows("groups"), placed = catalog.ints("placed")
    let shown = Set(placed).union(groups.flatMap { $0.ints("items") })
    var next = [Int: PanelItem]()
    var order = [PanelItem]()
    for row in catalog.rows("items") {
      guard let spec = PanelItem.Spec(row, placed: shown.contains(row.int("id"))), next[spec.id] == nil else { continue }
      // An item that stayed the same stays itself: its views, a finger on it and a command under way.
      let old = items[spec.id]
      let item = old.flatMap { $0.spec == spec ? $0 : nil } ?? PanelItem(spec)
      // An edited one shows what was last read until the car says it anew.
      if let old, old !== item, old.kind == item.kind { item.read(old.reading, whole: true, current: false) }
      next[spec.id] = item
      order.append(item)
    }
    items = next
    var sections = groups.map { group in
      PanelSection(id: group.int("id"), name: group.str("name"), color: group.whole("color"),
        items: Self.unique(group.ints("items")).compactMap { next[$0] })
    }.filter { !$0.items.isEmpty }
    let others = Self.unique(placed).compactMap { next[$0] }
    if !others.isEmpty { sections.append(PanelSection(id: -1, name: sections.isEmpty ? "" : "Other", color: nil, items: others)) }
    self.sections = sections
    library = order.filter { !$0.placed }
  }

  private static func unique(_ ids: [Int]) -> [Int] {
    var seen = Set<Int>()
    return ids.filter { seen.insert($0).inserted }
  }
}
