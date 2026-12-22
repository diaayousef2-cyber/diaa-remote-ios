import SwiftUI

@main
struct DiaaRemoteApp: App {
  @State private var session: Session
  @State private var router: Router
  @AppStorage(Pref.theme) private var theme = 0

  init() {
    UserDefaults.standard.register(defaults: Pref.defaults)
    let session = Session.live()
    // Before the first frame: what was last known is there at once.
    session.start()
    let router = Router()
    #if DEBUG
      let arguments = ProcessInfo.processInfo.arguments
      if let at = arguments.firstIndex(of: "-page"), arguments.indices.contains(at + 1) {
        if arguments[at + 1] == "more" {
          router.slot = .more
        } else if let page = Page(rawValue: arguments[at + 1]) {
          router.open(page)
        }
      }
      if arguments.contains("-demo") { Self.sampleScenes(session) }
      if Demo.show == "connection" { router.connection = true }
    #endif
    _session = State(initialValue: session)
    _router = State(initialValue: router)
  }

  #if DEBUG
    private static func sampleScenes(_ session: Session) {
      let panel = session.controls
      func step(_ id: Int, _ name: String, state: Int? = nil, value: Int? = nil) -> SceneStep {
        SceneStep(control: panel.items[id]?.id ?? id, name: name, state: state, value: value)
      }
      guard session.scenes.scenes.isEmpty else { return }
      session.scenes.save(
        Scene(name: "Cool down", symbol: "snowflake", color: 0x4EA0E6, steps: [
          step(2, "A/C", state: 1), step(7, "Driver temp", value: 19), step(11, "Fan speed", value: 6),
        ]))
      session.scenes.save(
        Scene(name: "Leaving", symbol: "lock.fill", color: 0x3FC8AA, steps: [
          step(28, "All windows", state: 0), step(26, "Doors", state: 1), step(999, "Old control", state: 0),
        ]))
      session.scenes.save(
        Scene(name: "Night drive", symbol: "moon.stars.fill", color: 0xB592F2, steps: [step(74, "Brightness", value: 20)]))
    }
  #endif

  var body: some SwiftUI.Scene {
    WindowGroup {
      RootView()
        .environment(session)
        .environment(router)
        .tint(Color.dAccent)
        .preferredColorScheme(theme == 1 ? .light : theme == 2 ? .dark : nil)
    }
  }
}
