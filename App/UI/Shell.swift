import SwiftUI
import UIKit

enum Page: String, CaseIterable, Identifiable, Hashable {
  case home, controls, status, live, charging, share, trips, automations, logs, maintenance, settings,
    destination, scenes, garage

  var id: String { rawValue }

  var title: String {
    switch self {
    case .home: return "Home"
    case .controls: return "Controls"
    case .status: return "Status"
    case .live: return "Live"
    case .charging: return "Charging"
    case .share: return "Share"
    case .trips: return "Trips"
    case .automations: return "Automations"
    case .logs: return "Logs"
    case .maintenance: return "Maintenance"
    case .settings: return "Settings"
    case .destination: return "Send destination"
    case .scenes: return "Scenes"
    case .garage: return "Cars & connection"
    }
  }

  var symbol: String {
    switch self {
    case .home: return "car.fill"
    case .controls: return "switch.2"
    case .status: return "gauge.with.dots.needle.67percent"
    case .live: return "play.rectangle.fill"
    case .charging: return "bolt.car.fill"
    case .share: return "arrow.up.arrow.down.circle.fill"
    case .trips: return "point.topleft.down.to.point.bottomright.curvepath.fill"
    case .automations: return "wand.and.stars"
    case .logs: return "list.bullet.rectangle.fill"
    case .maintenance: return "wrench.and.screwdriver.fill"
    case .settings: return "gearshape.fill"
    case .destination: return "mappin.and.ellipse"
    case .scenes: return "sparkles.rectangle.stack.fill"
    case .garage: return "door.garage.closed"
    }
  }

  var note: String {
    switch self {
    case .share: return "Text, links, files and photos between phone and car"
    case .trips: return "Drives, routes, energy and records"
    case .automations: return "What the car does by itself"
    case .logs: return "What DiaaTool did and when"
    case .maintenance: return "Restart the app or the head unit"
    case .destination: return "Search a place and send it to the car"
    case .scenes: return "Several controls with one tap"
    case .charging: return "Limit, schedule and progress"
    case .garage: return "Link quality, other cars, pairing"
    case .settings: return "Theme, haptics, notices"
    case .live: return "The car's screen and cameras"
    case .home, .controls, .status: return ""
    }
  }

  var tint: Color {
    switch self {
    case .home, .controls, .garage: return .dAccent
    case .status, .trips, .share: return .dBlue
    case .live, .scenes: return .dPurple
    case .charging: return .dSuccess
    case .automations: return .dPurple
    case .destination, .maintenance: return .dWarning
    case .logs, .settings: return .dMuted
    }
  }

  /// What the car permits on the current link.
  func permitted(_ session: Session) -> Bool {
    switch self {
    case .home, .settings, .garage: return true
    case .controls, .scenes: return session.can("controls")
    case .status: return session.can("status")
    case .live: return session.canStream && (session.can("screen") || session.can("cameras"))
    case .charging: return session.can("charging")
    case .share: return session.can("clipboard") || session.can("textFiles") || session.can("files")
    case .trips: return session.can("trips")
    case .automations: return session.can("automations")
    case .logs: return session.can("logs")
    case .maintenance: return session.can("restart")
    case .destination: return session.can("clipboard")
    }
  }
}

/// Where the person is. Pages stay where they were left; `granted` survives short losses of the link, so
/// nothing jumps while the app changes between Wi-Fi and Bluetooth.
@Observable
final class Router {
  enum Slot: Hashable {
    case page(Page)
    case more
  }

  private(set) var granted: Set<Page>
  private(set) var tabs: [Page] = [.home, .controls, .status, .live]
  var slot: Slot = .page(.home) {
    didSet { if slot != oldValue { arrange() } }
  }
  var more: [Page] = []
  /// The page of the split view.
  var selected: Page = .home
  /// The connection sheet.
  var connection: Bool = false

  private static let key = "pages"

  init() {
    let kept = UserDefaults.standard.stringArray(forKey: Self.key)?.compactMap(Page.init(rawValue:))
    granted = Set(kept ?? Page.allCases)
    arrange()
  }

  func open(_ page: Page) {
    selected = page
    if tabs.contains(page) {
      slot = .page(page)
    } else {
      more = [page]
      slot = .more
    }
  }

  /// Takes over what the current link permits; while there is no link the last answer stays.
  func refresh(_ session: Session) {
    guard session.online else { return }
    let now = Set(Page.allCases.filter { $0.permitted(session) })
    guard now != granted else { return }
    granted = now
    UserDefaults.standard.set(now.map(\.rawValue).sorted(), forKey: Self.key)
    arrange()
  }

  func shows(_ page: Page) -> Bool { granted.contains(page) }

  /// Live has the fourth place over Wi-Fi, Charging over Bluetooth. The page being looked at never leaves.
  private func arrange() {
    var next: [Page] = [.home, .controls, .status].filter { granted.contains($0) || slot == .page($0) }
    if slot == .page(.live) || slot == .page(.charging) {
      next.append(slot == .page(.live) ? .live : .charging)
    } else if granted.contains(.live) {
      next.append(.live)
    } else if granted.contains(.charging) {
      next.append(.charging)
    }
    if next != tabs { tabs = next }
  }

  /// Pages of the "More" list, in groups.
  var extras: [[Page]] {
    let groups: [[Page]] = [
      [.scenes, .charging, .live, .destination], [.share, .trips, .automations],
      [.logs, .maintenance], [.garage, .settings],
    ]
    return groups.map { $0.filter { shows($0) && !tabs.contains($0) } }.filter { !$0.isEmpty }
  }
}

#if DEBUG
  /// "-show <what>" opens a state a screenshot could not reach by a page alone.
  enum Demo {
    static let show: String = {
      let arguments = ProcessInfo.processInfo.arguments
      guard let at = arguments.firstIndex(of: "-show"), arguments.indices.contains(at + 1) else { return "" }
      return arguments[at + 1]
    }()
    static func scroll(_ proxy: ScrollViewProxy, _ sections: [PanelSection]) async {
      guard let name = after("scroll"), let section = sections.first(where: { $0.name == name }) else { return }
      try? await Task.sleep(for: .seconds(1))
      proxy.scrollTo(section.id, anchor: .top)
    }
    /// What follows "<word>:".
    static func after(_ word: String) -> String? {
      show.hasPrefix(word + ":") ? String(show.dropFirst(word.count + 1)) : nil
    }
  }
#endif

// MARK: - Root

struct RootView: View {
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router
  @Environment(\.scenePhase) private var phase
  @Environment(\.horizontalSizeClass) private var width
  @AppStorage(Pref.keepAwake) private var keepAwake = false

  private var isNew: Bool { session.cars.isEmpty && !session.online }
  private var split: Bool { UIDevice.current.userInterfaceIdiom == .pad && width == .regular }

  var body: some View {
    @Bindable var router = router
    ZStack {
      if isNew {
        NavigationStack { GaragePage(welcome: true) }.transition(.opacity)
      } else if split {
        SplitShell().transition(.opacity)
      } else {
        TabShell().transition(.opacity)
      }
    }
    .animation(.dSmooth, value: isNew)
    .sheet(isPresented: $router.connection) { ConnectionSheet() }
    .toastHost()
    .onChange(of: phase) { _, now in
      if now == .active { session.foreground(true) }
      if now == .background { session.foreground(false) }
      holdAwake()
    }
    .onChange(of: session.connection, initial: true) { _, _ in
      withAnimation(.dSmooth) { router.refresh(session) }
      holdAwake()
    }
    .onChange(of: session.allowed) { _, _ in withAnimation(.dSmooth) { router.refresh(session) } }
    .onChange(of: keepAwake) { _, _ in holdAwake() }
    .onChange(of: session.pairing != nil) { _, asks in
      if asks && !isNew { router.connection = true }
    }
  }

  private func holdAwake() {
    UIApplication.shared.isIdleTimerDisabled = keepAwake && session.online && phase == .active
  }
}

struct TabShell: View {
  @Environment(Router.self) private var router
  @Environment(Session.self) private var session

  var body: some View {
    @Bindable var router = router
    TabView(selection: $router.slot) {
      ForEach(router.tabs) { page in
        NavigationStack { PageView(page: page, root: true) }
          .tabItem { Label(page.title, systemImage: page.symbol) }
          .tag(Router.Slot.page(page))
      }
      NavigationStack(path: $router.more) {
        MorePage()
          .navigationDestination(for: Page.self) { page in PageView(page: page, root: false) }
      }
      .tabItem { Label("More", systemImage: "ellipsis.circle.fill") }
      .tag(Router.Slot.more)
    }
    .onChange(of: router.slot) { _, _ in Haptic.select() }
  }
}

struct SplitShell: View {
  @Environment(Router.self) private var router
  @Environment(Session.self) private var session

  private static let groups: [[Page]] = [
    [.home, .controls, .status, .live], [.scenes, .charging, .destination, .share],
    [.trips, .automations, .logs, .maintenance], [.garage, .settings],
  ]

  var body: some View {
    let selection = Binding<Page?>(
      get: { router.selected }, set: { page in if let page { router.selected = page } })
    NavigationSplitView {
      List(selection: selection) {
        ForEach(Self.groups, id: \.self) { group in
          Section {
            ForEach(group.filter { router.shows($0) }) { page in
              Label(page.title, systemImage: page.symbol).tag(page)
            }
          }
        }
      }
      .navigationTitle(session.car?.name ?? "Diaa")
      .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 320)
    } detail: {
      NavigationStack { PageView(page: router.selected, root: true) }.id(router.selected)
    }
    .onChange(of: router.selected) { _, _ in Haptic.select() }
  }
}

/// One page inside a navigation stack, with the connection pill.
struct PageView: View {
  let page: Page
  let root: Bool
  @Environment(Session.self) private var session

  var body: some View {
    // Another car has other items: its pages begin anew.
    shown
      .id(session.car?.id ?? "")
      .toolbar {
        ToolbarItem(placement: root ? .topBarLeading : .topBarTrailing) { ConnectionPill() }
      }
      .navigationBarTitleDisplayMode(.inline)
  }

  @ViewBuilder private var shown: some View {
    #if DEBUG
      content.defaultScrollAnchor(Demo.show == "bottom" ? .bottom : nil)
    #else
      content
    #endif
  }

  @ViewBuilder private var content: some View {
    switch page {
    case .home: HomePage()
    case .controls: ControlsPage()
    case .status: StatusPage()
    case .live: LivePage()
    case .charging: ChargingPage()
    case .share: SharePage()
    case .trips: TripsPage()
    case .automations: AutomationsPage()
    case .logs: LogsPage()
    case .maintenance: MaintenancePage()
    case .settings: SettingsPage()
    case .destination: DestinationPage()
    case .scenes: ScenesPage()
    case .garage: GaragePage()
    }
  }
}

struct MorePage: View {
  @Environment(Router.self) private var router

  var body: some View {
    List {
      ForEach(router.extras, id: \.self) { group in
        Section {
          ForEach(group) { page in
            NavigationLink(value: page) { MoreRow(page: page) }
          }
        }
        .listRowBackground(Color.dSurface)
      }
    }
    .scrollContentBackground(.hidden)
    .pageBackground()
    .navigationTitle("More")
    .toolbar { ToolbarItem(placement: .topBarLeading) { ConnectionPill() } }
    .animation(.dSmooth, value: router.extras)
  }
}

private struct MoreRow: View {
  let page: Page
  var body: some View {
    HStack(spacing: 14) {
      Image(systemName: page.symbol)
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(page.tint)
        .frame(width: 36, height: 36)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(page.tint.opacity(0.15)))
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(page.title).foregroundStyle(Color.dText)
        if !page.note.isEmpty { Text(page.note).font(.footnote).foregroundStyle(Color.dMuted) }
      }
    }
    .padding(.vertical, 3)
  }
}

// MARK: - Connection pill

extension Connection {
  var busy: Bool {
    switch self {
    case .searching, .connecting, .waiting: return true
    case .offline, .online: return false
    }
  }
  var symbol: String {
    switch self {
    case .online(let kind), .connecting(let kind): return kind.symbol
    case .searching: return "dot.radiowaves.left.and.right"
    case .waiting: return "arrow.triangle.2.circlepath"
    case .offline: return "wifi.slash"
    }
  }
  var tint: Color {
    switch self {
    case .online(let kind): return kind == .wifi ? .dAccent : .dBlue
    case .connecting, .searching, .waiting: return .dWarning
    case .offline: return .dMuted
    }
  }
  var words: String {
    switch self {
    case .online(let kind): return "Connected over " + kind.words
    case .connecting(let kind): return "Connecting over " + kind.words + "…"
    case .searching: return "Looking for the car…"
    case .waiting(let why): return why
    case .offline: return "Not connected"
    }
  }
}

extension LinkKind {
  var symbol: String { self == .wifi ? "wifi" : "antenna.radiowaves.left.and.right" }
  var words: String { self == .wifi ? "Wi-Fi" : "Bluetooth" }
}

struct ConnectionPill: View {
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router
  @Environment(\.accessibilityReduceMotion) private var reduce

  var body: some View {
    let link = session.connection
    Button {
      router.connection = true
    } label: {
      HStack(spacing: 6) {
        Image(systemName: link.symbol)
          .contentTransition(.symbolEffect(.replace))
          .symbolEffect(.pulse, options: .repeating, isActive: link.busy && !reduce)
          .frame(minWidth: 20)
        StatusDot(color: link.tint, pulsing: link.busy, size: 6)
      }
      .font(.system(size: 14, weight: .semibold))
      .foregroundStyle(link.tint)
      .padding(.horizontal, 4)
      .animation(.dBouncy, value: link)
    }
    .accessibilityLabel("Connection")
    .accessibilityValue(link.words)
    .accessibilityHint("Shows the link and your cars")
  }
}

struct ConnectionSheet: View {
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    NavigationStack {
      GaragePage()
        .toolbar {
          ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
    }
    .toastHost()
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
  }
}

// MARK: - Toasts

extension Toast.Kind {
  var symbol: String {
    switch self {
    case .info: return "info.circle.fill"
    case .success: return "checkmark.circle.fill"
    case .warning: return "exclamationmark.triangle.fill"
    case .error: return "xmark.octagon.fill"
    }
  }
  var tint: Color {
    switch self {
    case .info: return .dBlue
    case .success: return .dSuccess
    case .warning: return .dWarning
    case .error: return .dDanger
    }
  }
}

private struct ToastStack: View {
  @Environment(Session.self) private var session

  var body: some View {
    let shown: [Toast] = Array(session.toasts.suffix(3))
    VStack(spacing: 8) {
      ForEach(shown) { toast in
        ToastBanner(toast: toast) { session.dismiss(toast) }
          .transition(.move(edge: .top).combined(with: .opacity))
      }
    }
    .padding(.horizontal, 12)
    .padding(.top, 4)
    .animation(.dBouncy, value: shown)
    .onChange(of: shown.last?.id) { _, id in
      guard id != nil, let toast = shown.last else { return }
      switch toast.kind {
      case .success: Haptic.success()
      case .warning: Haptic.warning()
      case .error: Haptic.error()
      case .info: Haptic.tap()
      }
      UIAccessibility.post(notification: .announcement, argument: toast.text)
    }
  }
}

private struct ToastBanner: View {
  let toast: Toast
  let close: () -> Void
  @State private var drag: CGFloat = 0

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: toast.kind.symbol).font(.title3).foregroundStyle(toast.kind.tint)
        .symbolEffect(.bounce, value: toast.id)
      Text(toast.text).font(.subheadline.weight(.medium)).foregroundStyle(Color.dText)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 13)
    .frame(maxWidth: 480)
    .glass(RoundedRectangle(cornerRadius: 24, style: .continuous))
    .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
    .offset(y: drag)
    .gesture(
      DragGesture()
        .onChanged { value in
          let y: CGFloat = value.translation.height
          drag = y < 0 ? y : y / 6
        }
        .onEnded { value in
          if value.translation.height < -16 || value.predictedEndTranslation.height < -60 {
            close()
          } else {
            withAnimation(.dBouncy) { drag = 0 }
          }
        }
    )
    .accessibilityElement(children: .combine)
    .accessibilityAction(named: "Dismiss") { close() }
  }
}

extension View {
  /// Messages of the session, from the top like system banners. Sheets need their own.
  func toastHost() -> some View { overlay(alignment: .top) { ToastStack() } }
}
