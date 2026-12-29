import Foundation

// What Home is made of: widgets in the order the owner gave them, packed into a grid without holes.

/// Every widget there is. The names are what is saved: a renamed one would be lost.
enum WidgetKind: String, CaseIterable {
  case car, battery, range, doors, tyres, climate, driving, attention, place, energy, reading
  case charge, limit
  case control, controls, scene, scenes
  case lastTrip, trips
  case weather, diagnostics, automations, themes, logs
  case live, talk, sounds, send, files
  case page

  /// Where the gallery lists it.
  enum Area: String, CaseIterable {
    case car = "The car"
    case charging = "Battery and charging"
    case controls = "Controls"
    case trips = "Trips"
    case send = "Send to the car"
    case media = "Screen, voice and sound"
    case tool = "DiaaTool"
  }

  var area: Area {
    switch self {
    case .car, .doors, .tyres, .climate, .driving, .attention, .place, .reading: return .car
    case .battery, .range, .energy, .charge, .limit: return .charging
    case .control, .controls, .scene, .scenes: return .controls
    case .lastTrip, .trips: return .trips
    case .send, .files: return .send
    case .live, .talk, .sounds: return .media
    case .weather, .diagnostics, .automations, .themes, .logs, .page: return .tool
    }
  }

  var title: String {
    switch self {
    case .car: return "Car"
    case .battery: return "Battery"
    case .range: return "Range"
    case .doors: return "Doors and locks"
    case .tyres: return "Tyres"
    case .climate: return "Climate"
    case .driving: return "On the move"
    case .attention: return "Needs attention"
    case .place: return "Where it is"
    case .energy: return "Energy flow"
    case .reading: return "Any reading"
    case .charge: return "Charging"
    case .limit: return "Charge limit"
    case .control: return "One control"
    case .controls: return "Quick controls"
    case .scene: return "One scene"
    case .scenes: return "Scenes"
    case .lastTrip: return "Last trip"
    case .trips: return "Trip totals"
    case .weather: return "Weather"
    case .diagnostics: return "Diagnostics"
    case .automations: return "Automations"
    case .themes: return "Theme"
    case .logs: return "Activity"
    case .live: return "Screen or camera"
    case .talk: return "Speak outside"
    case .sounds: return "Sounds outside"
    case .send: return "Send a place or text"
    case .files: return "Send photos and files"
    case .page: return "Shortcut"
    }
  }

  /// One line for the gallery.
  var note: String {
    switch self {
    case .car: return "Doors, lock, lights, battery and cabin in one picture"
    case .battery: return "Charge and electric range"
    case .range: return "Electric, fuel and both together"
    case .doors: return "What is open and whether it is locked"
    case .tyres: return "Pressure of every wheel"
    case .climate: return "Cabin temperature and fan"
    case .driving: return "Speed, gear and power while you drive"
    case .attention: return "Only what is worth a look"
    case .place: return "The parked car on a map, with directions"
    case .energy: return "Where the power goes right now"
    case .reading: return "One item of your status center"
    case .charge: return "Progress, power and the time left"
    case .limit: return "Switch the limit and set where it stops"
    case .control: return "A button, slider or stepper of your control center"
    case .controls: return "Several controls side by side"
    case .scene: return "Run it with one tap"
    case .scenes: return "All of your scenes"
    case .lastTrip: return "Way, distance and time"
    case .trips: return "Distance, energy, fuel and cost of a period"
    case .weather: return "Now and the next hours"
    case .diagnostics: return "Is the car fine?"
    case .automations: return "What ran and what failed"
    case .themes: return "What the car shows, and the next one"
    case .logs: return "What DiaaTool did last"
    case .live: return "Straight to a picture of the car"
    case .talk: return "Your voice on the car's outside speaker"
    case .sounds: return "Play a sound outside with two taps"
    case .send: return "Paste, type or pick a place; the car opens its map"
    case .files: return "From this device into the car"
    case .page: return "Any page of this app"
    }
  }

  /// The sizes it can have, the one it starts with first.
  var sizes: [WidgetSize] {
    switch self {
    case .car: return [.large, .medium]
    case .battery, .doors, .tyres, .climate, .attention, .diagnostics, .themes, .limit, .files, .talk, .live: return [.small, .medium]
    case .range, .driving, .automations, .lastTrip: return [.medium, .small]
    case .reading, .control: return [.small, .medium]
    case .scene, .page: return [.small]
    case .place, .energy: return [.medium, .large]
    case .charge, .trips, .send: return [.medium, .small, .large]
    case .controls, .scenes, .sounds, .logs: return [.medium, .large]
    case .weather: return [.small, .medium, .large]
    }
  }

  /// What the owner chooses for it.
  enum Choice { case none, item, items, scene, period, sound, view, page }
  var choice: Choice {
    switch self {
    case .control, .reading: return .item
    case .controls: return .items
    case .scene: return .scene
    case .trips: return .period
    case .live: return .view
    case .page: return .page
    default: return .none
    }
  }

  /// Asking for more than one makes no sense where nothing differs between them.
  var several: Bool { choice != .none }
}

enum WidgetSize: String, CaseIterable {
  case small, medium, large
  var width: Int { self == .small ? 1 : 2 }
  var height: Int { self == .large ? 2 : 1 }
  var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

struct HomeWidget: Identifiable, Equatable {
  var id = UUID().uuidString
  var kind: WidgetKind
  var size: WidgetSize
  /// Controls or status items, with their names to find them again after the car's panel was rebuilt.
  var items = [Pick]()
  /// A scene, period, camera or page.
  var pick = ""

  struct Pick: Equatable {
    var id: Int
    var name: String
  }

  init(_ kind: WidgetKind, _ size: WidgetSize? = nil, items: [Pick] = [], pick: String = "") {
    self.kind = kind
    self.size = size.flatMap { kind.sizes.contains($0) ? $0 : nil } ?? kind.sizes[0]
    self.items = items
    self.pick = pick
  }

  /// Nil for a widget this version does not know.
  init?(_ row: Row) {
    guard let kind = WidgetKind(rawValue: row.str("kind")) else { return nil }
    self.init(
      kind, WidgetSize(rawValue: row.str("size")),
      items: row.rows("items").prefix(HomeLayout.maxItems).compactMap { item in
        item.whole("id").map { Pick(id: $0, name: String(item.str("name").prefix(80))) }
      }, pick: String(row.str("pick").prefix(200)))
    let name = row.str("id")
    if (1...64).contains(name.utf8.count) { id = name }
  }

  var row: Row {
    var row: Row = ["id": id, "kind": kind.rawValue, "size": size.rawValue]
    if !items.isEmpty { row["items"] = items.map { ["id": $0.id, "name": $0.name] as Row } }
    if !pick.isEmpty { row["pick"] = pick }
    return row
  }
}

/// The owner's order of widgets. Every change can be taken back while Home is edited.
struct HomeLayout: Equatable {
  static let most = 48, maxItems = 8

  private(set) var widgets: [HomeWidget]

  init(_ widgets: [HomeWidget]) {
    var seen = Set<String>()
    self.widgets = Array(widgets.filter { seen.insert($0.id).inserted }.prefix(Self.most))
  }

  init?(data: Data) {
    guard let row = try? Pack.decode(data), row.int("version") == 1, row["widgets"] is [Any] else { return nil }
    self.init(row.rows("widgets").compactMap(HomeWidget.init))
  }

  var data: Data? { try? Pack.encode(["version": 1, "widgets": widgets.map(\.row)]) }

  subscript(_ id: String) -> HomeWidget? { widgets.first { $0.id == id } }
  var full: Bool { widgets.count >= Self.most }

  mutating func add(_ widget: HomeWidget, at index: Int? = nil) {
    guard !full, self[widget.id] == nil else { return }
    widgets.insert(widget, at: min(widgets.count, max(0, index ?? widgets.count)))
  }

  mutating func remove(_ id: String) { widgets.removeAll { $0.id == id } }

  mutating func change(_ widget: HomeWidget) {
    guard let at = widgets.firstIndex(where: { $0.id == widget.id }) else { return }
    widgets[at] = widget
  }

  /// To this place among the others.
  mutating func move(_ id: String, to index: Int) {
    guard let from = widgets.firstIndex(where: { $0.id == id }) else { return }
    let widget = widgets.remove(at: from)
    widgets.insert(widget, at: min(widgets.count, max(0, index)))
  }

  /// The next size this kind has.
  mutating func resize(_ id: String) {
    guard var widget = self[id], let at = widget.kind.sizes.firstIndex(of: widget.size) else { return }
    widget.size = widget.kind.sizes[(at + 1) % widget.kind.sizes.count]
    change(widget)
  }

  static func standard(pad: Bool) -> HomeLayout {
    let shared: [HomeWidget] = [HomeWidget(.car), HomeWidget(.charge), HomeWidget(.send)]
    let phone: [HomeWidget] = [
      HomeWidget(.controls), HomeWidget(.talk), HomeWidget(.weather), HomeWidget(.sounds), HomeWidget(.lastTrip),
      HomeWidget(.trips, pick: "month"), HomeWidget(.diagnostics), HomeWidget(.tyres), HomeWidget(.scenes),
      HomeWidget(.live, .medium, pick: "screen"), HomeWidget(.range), HomeWidget(.automations), HomeWidget(.place),
    ]
    let wide: [HomeWidget] = [
      HomeWidget(.controls, .large), HomeWidget(.lastTrip), HomeWidget(.trips, pick: "month"), HomeWidget(.talk, .medium),
      HomeWidget(.sounds), HomeWidget(.weather, .medium), HomeWidget(.diagnostics), HomeWidget(.tyres), HomeWidget(.scenes),
      HomeWidget(.live, .medium, pick: "screen"), HomeWidget(.place, .large), HomeWidget(.range), HomeWidget(.automations),
    ]
    return HomeLayout(shared + (pad ? wide : phone))
  }
}

// MARK: - The grid

/// A widget's place, counted in cells.
struct HomeCell: Equatable {
  var x = 0, y = 0, width = 1, height = 1

  /// What it looks like there: alone in its row, a small one has the room of a medium one.
  var size: WidgetSize { height > 1 ? .large : width > 1 ? .medium : .small }
}

struct HomeGrid: Equatable {
  let columns: Int
  let cells: [HomeCell]
  let rows: Int

  /// Each widget takes the first place it fits, so later ones fill the holes earlier ones left. What then
  /// is still free beside a widget, it takes too. `wide`: letters are so large that half a row is too little.
  init(_ sizes: [WidgetSize], columns count: Int, wide: Bool = false) {
    let columns = max(1, count)
    var taken = [[Bool]]()
    var cells = [HomeCell]()
    /// Rows before this one are full.
    var first = 0
    func free(_ x: Int, _ y: Int, _ width: Int, _ height: Int) -> Bool {
      for row in y..<(y + height) where row < taken.count {
        for column in x..<(x + width) where taken[row][column] { return false }
      }
      return true
    }
    func take(_ cell: HomeCell) {
      while taken.count < cell.y + cell.height { taken.append([Bool](repeating: false, count: columns)) }
      for row in cell.y..<(cell.y + cell.height) { for column in cell.x..<(cell.x + cell.width) { taken[row][column] = true } }
    }
    for size in sizes {
      let width = min(columns, wide ? 2 : size.width), height = size.height
      var y = first
      var place: HomeCell?
      while place == nil {
        for x in 0...(columns - width) where free(x, y, width, height) {
          place = HomeCell(x: x, y: y, width: width, height: height)
          break
        }
        y += 1
      }
      if let place {
        cells.append(place)
        take(place)
      }
      while first < taken.count, taken[first].allSatisfy({ $0 }) { first += 1 }
    }
    for i in cells.indices {
      var cell = cells[i]
      while cell.x + cell.width < columns, free(cell.x + cell.width, cell.y, 1, cell.height) { cell.width += 1 }
      while cell.x > 0, free(cell.x - 1, cell.y, 1, cell.height) {
        cell.x -= 1
        cell.width += 1
      }
      if cell != cells[i] {
        cells[i] = cell
        take(cell)
      }
    }
    self.columns = columns
    self.cells = cells
    rows = taken.count
  }

  /// Columns for a width: always even, so that two small ones are as wide as a medium one.
  static func columns(_ width: Double, least: Double = 148, gap: Double = 12) -> Int {
    guard width.isFinite, width > 0 else { return 2 }
    return min(8, max(2, Int((width + gap) / (least + gap)) / 2 * 2))
  }
}

extension HomeLayout {
  func grid(columns: Int, wide: Bool = false) -> HomeGrid { HomeGrid(widgets.map(\.size), columns: columns, wide: wide) }

  /// Where among the others a dragged widget belongs so that it lies nearest to the finger; `x` and `y` in
  /// cells, of its middle. It stays where it is until another place is clearly nearer, so nothing flickers.
  func nearest(_ id: String, x: Double, y: Double, columns: Int, wide: Bool = false) -> Int? {
    guard let now = widgets.firstIndex(where: { $0.id == id }) else { return nil }
    var others = widgets.map(\.size)
    let own = others.remove(at: now)
    func distance(_ index: Int) -> Double {
      var sizes = others
      sizes.insert(own, at: index)
      let cell = HomeGrid(sizes, columns: columns, wide: wide).cells[index]
      let dx = Double(cell.x) + Double(cell.width) / 2 - x, dy = Double(cell.y) + Double(cell.height) / 2 - y
      return dx * dx + dy * dy
    }
    let here = distance(now)
    var best = now, least = here
    for index in 0...others.count where index != now {
      let there = distance(index)
      // Of equal places the one that moves fewer others.
      if there < least - 1e-9 || there < least + 1e-9 && best != now && abs(index - now) < abs(best - now) { (best, least) = (index, there) }
    }
    return least < here * 0.7 - 0.02 ? best : now
  }
}
