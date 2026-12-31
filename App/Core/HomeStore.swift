import Foundation
import Observation

/// Home's widgets for the current car on this device. Kept on disk only when the owner changed them, once
/// per round of changes.
@Observable final class HomeStore {
  private(set) var layout = HomeLayout([])
  private(set) var editing = false
  /// Whether something can be taken back.
  private(set) var canUndo = false
  /// The owner's own, not the one everybody starts with.
  private(set) var own = false

  /// An iPad starts with another one.
  @ObservationIgnored var pad = false {
    didSet { if pad != oldValue, !own { layout = .standard(pad: pad) } }
  }
  @ObservationIgnored private weak var session: Session?
  @ObservationIgnored private var car = ""
  @ObservationIgnored private var past = [(layout: HomeLayout, own: Bool)]()
  @ObservationIgnored private var unsaved = false

  static let depth = 60
  static func file(_ car: String) -> String { "home-\(FileNames.safe(car))" }

  func attach(_ session: Session) { self.session = session }

  func open(car id: String) {
    guard car != id else { return }
    finish()
    car = id
    let saved = id.isEmpty ? nil : session?.services.storage.read(Self.file(id)).flatMap(HomeLayout.init(data:))
    layout = saved ?? .standard(pad: pad)
    own = saved != nil
  }

  func edit() {
    guard !editing else { return }
    editing = true
  }

  func finish() {
    save()
    past = []
    if canUndo { canUndo = false }
    if editing { editing = false }
  }

  /// Also when the app leaves in the middle of a round.
  func save() {
    guard unsaved, !car.isEmpty else { return }
    unsaved = false
    session?.services.storage.write(Self.file(car), own ? layout.data : nil)
  }

  func change(_ work: (inout HomeLayout) -> Void) {
    var next = layout
    work(&next)
    guard next != layout else { return }
    remember()
    layout = next
    own = true
    unsaved = true
  }

  /// While a finger drags, places change without a step of their own to take back.
  func slide(_ id: String, to index: Int) {
    var next = layout
    next.move(id, to: index)
    if next != layout { layout = next }
  }

  /// The end of that drag, from the order it began with.
  func dropped(from before: HomeLayout) {
    guard before != layout else { return }
    remember(before)
    own = true
    unsaved = true
  }

  func undo() {
    guard let last = past.popLast() else { return }
    layout = last.layout
    own = last.own
    unsaved = true
    canUndo = !past.isEmpty
  }

  func reset() {
    let standard = HomeLayout.standard(pad: pad)
    guard own else { return }
    remember()
    layout = standard
    own = false
    unsaved = true
  }

  private func remember(_ before: HomeLayout? = nil) {
    past.append((before ?? layout, own))
    if past.count > Self.depth { past.removeFirst() }
    if !canUndo { canUndo = true }
  }
}
