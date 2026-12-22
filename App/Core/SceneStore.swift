import Foundation
import Observation

/// One control and what it is set to: a button's state, or a value.
struct SceneStep: Codable, Identifiable, Equatable {
  var id = UUID()
  var control: Int
  /// The control's name, to find it again when the car's panel was rebuilt.
  var name: String
  var state: Int?
  var value: Int?
}

struct Scene: Codable, Identifiable, Equatable {
  var id = UUID()
  var name: String
  var symbol: String
  var color: Int
  var steps: [SceneStep]
}

/// This phone's scenes for the current car: controls switched one after another, stopping at the
/// first that fails.
@Observable final class SceneStore {
  private(set) var scenes = [Scene]()
  private(set) var running: UUID?
  /// The step being done, from 0.
  private(set) var progress = 0

  @ObservationIgnored private weak var session: Session?
  @ObservationIgnored private var car = ""

  static func file(_ car: String) -> String { "scenes-\(FileNames.safe(car))" }

  func attach(_ session: Session) { self.session = session }

  func open(car id: String) {
    guard car != id else { return }
    car = id
    let data = id.isEmpty ? nil : session?.services.storage.read(Self.file(id))
    scenes = data.flatMap { try? JSONDecoder().decode([Scene].self, from: $0) } ?? []
  }

  func save(_ scene: Scene) {
    if let index = scenes.firstIndex(where: { $0.id == scene.id }) {
      guard scenes[index] != scene else { return }
      scenes[index] = scene
    } else {
      scenes.append(scene)
    }
    store()
  }

  func remove(_ scene: Scene) {
    scenes.removeAll { $0.id == scene.id }
    store()
  }

  func move(from source: IndexSet, to destination: Int) {
    let moved = source.map { scenes[$0] }
    let at = destination - source.count { $0 < destination }
    for index in source.reversed() { scenes.remove(at: index) }
    scenes.insert(contentsOf: moved, at: min(max(0, at), scenes.count))
    store()
  }

  private func store() {
    guard !car.isEmpty else { return }
    session?.services.storage.write(Self.file(car), try? JSONEncoder().encode(scenes))
  }

  @MainActor func run(_ scene: Scene) async {
    guard running == nil, let session else { return }
    guard session.online else { return session.toast("Not connected to the car", .warning) }
    running = scene.id
    progress = 0
    defer { running = nil }
    for (index, step) in scene.steps.enumerated() {
      progress = index
      guard let item = session.controls.item(for: step) else {
        return session.toast("\(scene.name): \(step.name) is no longer on the car", .error)
      }
      do {
        if let state = step.state, item.kind == .button {
          if item.states.count > 1 {
            guard item.states.indices.contains(state) else {
              return session.toast("\(scene.name): \(step.name) has no such state any more", .error)
            }
            try await session.commands.run(item, "control.select", ["state": state])
          } else {
            try await session.commands.run(item, "control.press", [:])
          }
        } else if let value = step.value {
          try await session.commands.run(item, "control.slide", ["value": item.snap(Double(value))])
        }
      } catch {
        return session.toast("\(scene.name) stopped at \(step.name): \(error.localizedDescription)", .error)
      }
    }
    progress = scene.steps.count
    session.toast("\(scene.name) is done", .success)
  }

}

extension Panel {
  /// The control a step means, also after the car's panel was rebuilt; nil when it is gone.
  func item(for step: SceneStep) -> PanelItem? {
    if let item = items[step.control], item.name == step.name { return item }
    return item(named: step.name) ?? items[step.control]
  }
}
