#if DEBUG
  import SwiftUI

  /// "-page <page>" and "-show <what>" open a state for a screenshot; "-demo" brings sample scenes.
  @MainActor enum Demo {
    private static func value(_ name: String) -> String? {
      let arguments = DemoCar.arguments
      guard let at = arguments.firstIndex(of: name), arguments.indices.contains(at + 1) else { return nil }
      return arguments[at + 1]
    }

    static var show: String { value("-show") ?? "" }

    /// What follows "<word>:".
    static func after(_ word: String) -> String? {
      let first = show.split(separator: "+").first.map(String.init) ?? ""
      return first.hasPrefix(word + ":") ? String(first.dropFirst(word.count + 1)) : nil
    }

    static func scroll(_ proxy: ScrollViewProxy, _ panel: Panel) async {
      guard let name = after("scroll") else { return }
      try? await Task.sleep(for: .seconds(1))
      guard let section = panel.sections.first(where: { $0.name == name }) else { return }
      proxy.scrollTo(section.id, anchor: .top)
    }

    static func prepare(_ session: Session, _ router: Router) {
      if value("-page") == "more" {
        router.slot = .more
      } else if let page = value("-page").flatMap(Page.init(rawValue:)) {
        router.open(page)
      }
      if show == "connection" { router.connection = true }
      if DemoCar.arguments.contains("-demo") { sampleScenes(session.scenes) }
      if show == "follow" {
        for (id, name) in [(1, "Speed"), (2, "Power"), (4, "Battery"), (5, "Steering angle")] {
          SignalInfo(["signal": id, "name": name, "type": "decimal"]).map { session.signals.follow($0, true) }
        }
      }
    }

    private static func sampleScenes(_ store: SceneStore) {
      guard store.scenes.isEmpty else { return }
      func step(_ id: Int, _ name: String, state: Int? = nil, value: Int? = nil) -> SceneStep {
        SceneStep(control: id, name: name, state: state, value: value)
      }
      let cool = [step(2, "A/C", state: 1), step(7, "Driver temp", value: 19), step(11, "Fan speed", value: 6)]
      let leave = [step(28, "All windows", state: 0), step(26, "Doors", state: 1), step(999, "Old control", state: 0)]
      store.save(Scene(name: "Cool down", symbol: "snowflake", color: 0x4EA0E6, steps: cool))
      store.save(Scene(name: "Leaving", symbol: "lock.fill", color: 0x3FC8AA, steps: leave))
      store.save(Scene(name: "Night drive", symbol: "moon.stars.fill", color: 0xB592F2, steps: [step(74, "Brightness", value: 20)]))
    }
  }
#endif
