import Foundation

/// Switches the control center's items. An item shows what was asked at once and goes back if the
/// car says no. One command per item is under way at a time; what is asked meanwhile waits, and
/// only the newest of it goes.
final class Commander {
  private struct Order {
    let type: String
    let body: Row
  }

  private final class Lane {
    let item: PanelItem
    var next: Order?
    var running = false
    /// The last value sent, so a finger that rests or lifts where it was sends nothing.
    var sent: Int?
    var timer: Ticket?
    init(_ item: PanelItem) { self.item = item }
  }

  private weak var session: Session?
  private var lanes = [Int: Lane]()
  /// A command was under way when its connection ended.
  private var interrupted = false

  func attach(_ session: Session) { self.session = session }

  func press(_ item: PanelItem) {
    guard item.kind == .button else { return }
    if item.states.count > 1 {
      // By its state, not "the next one": it does what the person sees, also from a stale view.
      select(item, state: (item.state + 1) % item.states.count)
    } else {
      guard usable(item), lane(item).running == false else { return }
      item.show(state: item.state)
      order(item, Order(type: "control.press", body: [:]))
    }
  }

  func select(_ item: PanelItem, state: Int) {
    guard item.kind == .button, item.states.indices.contains(state), usable(item) else { return }
    item.show(state: state)
    order(item, Order(type: "control.select", body: ["state": state]))
  }

  func step(_ item: PanelItem, by count: Int) {
    guard item.kind == .stepper || item.kind == .slider, count != 0, usable(item) else { return }
    guard let value = item.value else {
      return order(item, Order(type: "control.step", body: ["direction": count > 0 ? 1 : -1]))
    }
    let (wanted, over) = item.step.multipliedReportingOverflow(by: count)
    let target = item.snap(Double(value) + (over ? (count > 0 ? 1e9 : -1e9) : Double(wanted)))
    guard target != value else { return }
    item.show(value: target)
    order(item, Order(type: "control.slide", body: ["value": target]))
  }

  func slide(_ item: PanelItem, to value: Int, ended: Bool) {
    guard item.kind == .slider || item.kind == .stepper, usable(item) else {
      item.held = false
      return
    }
    let lane = lane(item)
    let target = item.snap(Double(value))
    if !item.held { lane.sent = item.agrees ? item.value : nil }
    item.held = !ended
    item.show(value: target, busy: item.busy)
    if ended || !item.onRelease {
      if lane.sent != target {
        lane.sent = target
        order(item, Order(type: "control.slide", body: ["value": target]), quiet: !ended)
      }
    }
    if ended {
      if lane.running { item.show(value: target) } else { rest(lane) }
    }
  }

  /// One command, answered: for scenes.
  @MainActor func run(_ item: PanelItem, _ type: String, _ body: Row) async throws {
    guard let session else { throw RemoteError(code: Session.gone, message: "Not connected") }
    var row = body
    row["control"] = item.id
    if let state = body["state"] as? Int { item.show(state: state) } else { item.show(value: body["value"] as? Int) }
    do {
      _ = try await session.request(type, row)
      item.done()
      rest(lane(item))
    } catch {
      item.failed(error.localizedDescription)
      forgive(lane(item))
      throw error
    }
  }

  /// The connection ended: what was under way failed by itself, nothing waits on. Whether
  /// anything was under way.
  func reset() -> Bool {
    defer { interrupted = false }
    lanes.values.forEach { $0.timer?.cancel() }
    lanes.removeAll()
    return interrupted
  }

  private func usable(_ item: PanelItem) -> Bool {
    guard let session else { return false }
    guard session.online else {
      session.toast("Not connected to the car", .warning)
      return false
    }
    guard session.can("controls") else {
      session.toast("The car does not share its controls", .warning)
      return false
    }
    return true
  }

  private func lane(_ item: PanelItem) -> Lane {
    if let lane = lanes[item.id], lane.item === item { return lane }
    let lane = Lane(item)
    lanes[item.id] = lane
    return lane
  }

  private func order(_ item: PanelItem, _ order: Order, quiet: Bool = false) {
    let lane = lane(item)
    lane.timer?.cancel()
    lane.timer = nil
    if lane.running { lane.next = order } else { send(lane, order, quiet: quiet) }
  }

  private func send(_ lane: Lane, _ order: Order, quiet: Bool = false) {
    guard let session else { return }
    lane.running = true
    if !quiet { lane.item.show() }
    var body = order.body
    body["control"] = lane.item.id
    session.ask(order.type, body) { [weak self, weak session] result in
      guard let self else { return }
      lane.running = false
      switch result {
      case .success:
        if let next = lane.next {
          lane.next = nil
          self.send(lane, next, quiet: lane.item.held)
        } else {
          lane.item.done()
          if !lane.item.held { self.rest(lane) }
        }
      case .failure(let error):
        lane.next = nil
        lane.sent = nil
        lane.item.held = false
        if error.code == Session.gone {
          self.interrupted = true
          lane.item.done()
          lane.item.settle()
          return
        }
        lane.item.failed(error.message)
        session?.toast("\(lane.item.name): \(error.message)", .error)
        self.forgive(lane)
      }
    }
  }

  /// It was done. The car's own reading follows in a moment; if it does not agree by then, it wins.
  private func rest(_ lane: Lane) {
    guard lane.item.asked else { return }
    if lane.item.agrees { return lane.item.settle() }
    later(lane, 1.5) { $0.settle() }
  }

  private func forgive(_ lane: Lane) { later(lane, 6) { $0.forgive() } }

  private func later(_ lane: Lane, _ seconds: Double, _ work: @escaping (PanelItem) -> Void) {
    lane.timer?.cancel()
    lane.timer = session?.services.timers.after(seconds) { [weak lane] in
      guard let lane else { return }
      lane.timer = nil
      work(lane.item)
    }
  }
}
