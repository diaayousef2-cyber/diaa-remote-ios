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
    #endif
    _session = State(initialValue: session)
    _router = State(initialValue: router)
  }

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
