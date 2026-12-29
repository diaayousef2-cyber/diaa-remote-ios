import Foundation

func homeTests() {
  grids()
  layouts()
  data()
}

private func grids() {
  var dice = Dice(state: 3)
  let sizes = WidgetSize.allCases
  for _ in 0..<1500 {
    let columns = Int.random(in: 1...4, using: &dice) * 2, wide = Bool.random(using: &dice)
    let asked = (0..<Int.random(in: 0...20, using: &dice)).map { _ in sizes.randomElement(using: &dice)! }
    let grid = HomeGrid(asked, columns: columns, wide: wide)
    equal(grid.cells.count, asked.count)
    var taken = Set<Int>()
    for (cell, size) in zip(grid.cells, asked) {
      check(cell.x >= 0 && cell.y >= 0 && cell.x + cell.width <= columns && cell.y + cell.height <= grid.rows && cell.width >= min(columns, size.width) && cell.height == size.height)
      for y in cell.y..<(cell.y + cell.height) { for x in cell.x..<(cell.x + cell.width) { check(taken.insert(y * 100 + x).inserted, "two on one place") } }
    }
  }
  equal([HomeGrid.columns(343), HomeGrid.columns(700), HomeGrid.columns(1000), HomeGrid.columns(0), HomeGrid.columns(.nan), HomeGrid.columns(9999)], [2, 4, 6, 2, 2, 8])
}

private func layouts() {
  var dice = Dice(state: 8)
  for pad in [false, true] {
    let layout = HomeLayout.standard(pad: pad)
    check(layout.widgets.allSatisfy { $0.kind.sizes.contains($0.size) } && Set(layout.widgets.map(\.id)).count == layout.widgets.count)
    equal(HomeLayout(data: layout.data!), layout)
    // On its own device nothing is stretched to fill a hole.
    let grid = layout.grid(columns: pad ? 4 : 2)
    check(zip(grid.cells, layout.widgets).allSatisfy { $0.width == $1.size.width }, "a hole in the \(pad ? "iPad" : "iPhone") layout: \(zip(grid.cells, layout.widgets).filter { $0.width != $1.size.width }.map(\.1.kind))")
  }
  // Any changes, in any order, can all be taken back.
  let (world, session, _) = connected(.wifi), home = session.home
  let first = home.layout
  check(!home.own && !first.widgets.isEmpty)
  home.edit()
  for _ in 0..<50 {
    home.change { layout in
      let id = layout.widgets.randomElement(using: &dice)?.id ?? ""
      switch Int.random(in: 0..<4, using: &dice) {
      case 0: layout.add(HomeWidget(WidgetKind.allCases.randomElement(using: &dice)!), at: Int.random(in: 0...60, using: &dice))
      case 1: layout.remove(id)
      case 2: layout.move(id, to: Int.random(in: -3...60, using: &dice))
      default: layout.resize(id)
      }
    }
  }
  let changed = home.layout
  home.finish()
  equal(HomeLayout(data: world.storage.files[HomeStore.file("car-1")]!), changed)
  home.edit()
  home.change { $0.remove($0.widgets[0].id) }
  while home.canUndo { home.undo() }
  equal(home.layout, changed)
  home.reset()
  check(!home.own)
  home.finish()
  check(world.storage.files[HomeStore.file("car-1")] == nil)
  check(HomeLayout(data: Data([1, 2, 3])) == nil)
  // A widget of a later version is left out, the rest stays.
  let later = try! Pack.encode(["version": 1, "widgets": [["kind": "warp", "id": "a"] as Row, ["kind": "tyres", "id": "b", "size": "huge"] as Row]])
  equal(HomeLayout(data: later)?.widgets.map(\.kind), [.tyres])
}

private func data() {
  let (world, session, link) = connected(.wifi) { $0.hold = ["overview.get", "trips.stats", "trips.list", "weather.get"] }, data = session.homeData
  func answer(_ type: String, _ row: Row) { link.say(row.merging(["type": type + ".result", "re": link.last(type).int("id")]) { a, _ in a }) }
  check(link.all("overview.get").isEmpty)
  data.want([.lastTrip, .overview], for: "a")
  data.want([.trips(.month)], for: "b")
  data.want([.overview], for: "c")
  equal(link.all("overview.get").count, 1)
  // One after the other.
  check(link.all("trips.stats").isEmpty)
  let start = 1_767_000_000_000
  answer("overview.get", ["trip": ["start": start, "live": false] as Row])
  world.timers.pass(0.1)
  answer("trips.list", ["rows": [["id": 3, "start": start, "outline": [0, 0, 100, 100]] as Row]])
  equal(link.last("trips.stats").str("period"), "month")
  answer("trips.stats", DemoTrips.answer("trips.stats", ["period": "month"])!)
  check(data.stats[.month] != nil)
  equal(data.outline(of: start), [0, 0, 100, 100])
  equal(data.outline(of: 5), [])
  equal(link.all("trips.list").count, 1)
  // Not again within a minute; later only for who is on screen.
  data.leave("c")
  data.want([.overview], for: "d")
  equal(link.all("overview.get").count, 1)
  world.timers.pass(70)
  data.leave("a")
  data.leave("d")
  data.leave("b")
  data.want([.overview], for: "e")
  equal(link.all("overview.get").count, 2)
  equal(link.all("trips.stats").count, 1)
  // Again by itself while Home stays open, and nothing once it is left.
  answer("overview.get", ["trip": ["start": start, "live": false] as Row])
  world.timers.pass(400)
  check(link.all("overview.get").count > 2)
  data.leave("e")
  let asked = link.all("overview.get").count
  world.timers.pass(1000)
  equal(link.all("overview.get").count, asked)
  // Kept when the app leaves, there when it is opened anew.
  session.foreground(false)
  check(world.storage.files[HomeData.file("car-1")] != nil)
  let next = Session(world.services)
  next.start()
  check(next.homeData.stats[.month] != nil && next.homeData.outline(of: start).count == 4 && next.homeData.overview.obj("trip").int("start") == start)
  next.foreground(false)
}
