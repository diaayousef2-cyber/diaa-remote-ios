import SwiftUI

@main
struct DiaaRemoteApp: App {
  @State private var session: Session
  @State private var router: Router
  @AppStorage(Pref.theme) private var theme = 0
  @Environment(\.scenePhase) private var phase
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
    session.home.pad = UIDevice.current.userInterfaceIdiom == .pad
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
        .onChange(of: theme, initial: true) { was, now in Self.wear(now, smoothly: was != now) }
        .onChange(of: phase) { _, _ in Self.wear(theme, smoothly: false) }
    }
  }

  /// The look goes on the windows: sheets, alerts and menus then follow it too, which they do not reliably
  /// do with `preferredColorScheme`, and a change can fade over.
  @MainActor private static func wear(_ theme: Int, smoothly: Bool) {
    let style: UIUserInterfaceStyle = theme == 1 ? .light : theme == 2 ? .dark : .unspecified
    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
      for window in scene.windows where window.overrideUserInterfaceStyle != style {
        guard smoothly else {
          window.overrideUserInterfaceStyle = style
          continue
        }
        UIView.transition(with: window, duration: 0.3, options: [.transitionCrossDissolve, .allowUserInteraction]) {
          window.overrideUserInterfaceStyle = style
        }
      }
    }
  }

  @ViewBuilder private var root: some View {
    #if DEBUG
      RootView().id(tour.step)
        .environment(tour.session)
        .environment(tour.router)
        .environment(\.dynamicTypeSize, DemoCar.arguments.contains("-big") ? .accessibility1 : .large)
        .task { await tour.run() }
    #else
      RootView()
        .environment(session)
        .environment(router)
    #endif
  }
}
