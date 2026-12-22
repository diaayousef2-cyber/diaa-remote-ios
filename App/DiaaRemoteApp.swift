import SwiftUI

@main
struct DiaaRemoteApp: App {
  @State private var session: Session
  @State private var router: Router
  @AppStorage(Pref.theme) private var theme = 0
  #if DEBUG
    @State private var tour: Tour
  #endif

  init() {
    let (session, router) = Self.make()
    _session = State(initialValue: session)
    _router = State(initialValue: router)
    #if DEBUG
      _tour = State(initialValue: Tour(session, router))
    #endif
  }

  /// The session starts before the first frame: what was last known is there at once.
  @MainActor static func make() -> (Session, Router) {
    let session = Session.live()
    session.start()
    let router = Router()
    #if DEBUG
      Demo.prepare(session, router)
    #endif
    return (session, router)
  }

  var body: some SwiftUI.Scene {
    WindowGroup {
      root
        .tint(Color.dAccent)
        .preferredColorScheme(theme == 1 ? .light : theme == 2 ? .dark : nil)
    }
  }

  @ViewBuilder private var root: some View {
    #if DEBUG
      RootView().id(tour.step)
        .environment(tour.session)
        .environment(tour.router)
        .task { await tour.run() }
    #else
      RootView()
        .environment(session)
        .environment(router)
    #endif
  }
}
