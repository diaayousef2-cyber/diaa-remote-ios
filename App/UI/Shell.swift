import SwiftUI
import UIKit

enum Page: String, CaseIterable, Identifiable, Hashable {
  case home, controls, status, live
  case talk, charging, trips, destination, weather, health, seats
  case scenes, automations, signals, sounds
  case themes, share
  case features, logs, backup, maintenance
  case garage, settings

  /// The parts of the sidebar and of More. A new page only needs a case, its group and its words.
  enum Group: String, CaseIterable {
    case main = "Now"
    case voice = "Outside speaker"
    case car = "Car"
    case rules = "Behaviour"
    case media = "Pictures and files"
    case tool = "DiaaTool"
    case app = "This app"
  }

  var group: Group {
    switch self {
    case .home, .controls, .status, .live: return .main
    case .talk, .sounds: return .voice
    case .charging, .trips, .destination, .weather, .health, .seats: return .car
    case .scenes, .automations, .signals: return .rules
    case .themes, .share: return .media
    case .features, .logs, .backup, .maintenance: return .tool
    case .garage, .settings: return .app
    }
  }

  var id: String { rawValue }

  var title: String {
    switch self {
    case .home: return "Home"
    case .controls: return "Controls"
    case .status: return "Status"
    case .live: return "Live"
    case .talk: return "Speak through the car"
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
    case .weather: return "Weather"
    case .health: return "Diagnostics"
    case .seats: return "Seats"
    case .signals: return "Signals"
    case .sounds: return "Sounds outside"
    case .themes: return "Themes"
    case .features: return "DiaaTool settings"
    case .backup: return "Backup"
    }
  }

  var symbol: String {
    switch self {
    case .home: return "car.fill"
    case .controls: return "switch.2"
    case .status: return "gauge.with.dots.needle.67percent"
    case .live: return "play.rectangle.fill"
    case .talk: return "megaphone.fill"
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
    case .weather: return "cloud.sun.fill"
    case .health: return "stethoscope"
    case .seats: return "carseat.left.fill"
    case .signals: return "waveform.path.ecg"
    case .sounds: return "speaker.wave.3.fill"
    case .themes: return "photo.on.rectangle.angled"
    case .features: return "slider.horizontal.3"
    case .backup: return "externaldrive.fill"
    }
  }

  /// What it is for, in the words of the current link.
  func note(files: Bool) -> String {
    switch self {
    case .share: return files ? "Text, files and photos, both ways" : "Text and links, both ways"
    case .trips: return "Drives, routes, energy and records"
    case .automations: return "What the car does by itself"
    case .logs: return "What DiaaTool did and when"
    case .maintenance: return "Restart the app or the head unit"
    case .destination: return "Search or paste a place; it opens on the car"
    case .scenes: return "Several controls with one tap"
    case .charging: return "Limit, schedule and progress"
    case .garage: return "Link quality, other cars, pairing"
    case .settings: return "Theme, haptics, notices"
    case .live: return "The car's screen and cameras"
    case .talk: return "Your voice outside or inside, and the cabin's sound"
    case .weather: return "Now, the next hours and warnings"
    case .health: return "Is the car fine? Codes, battery, tyres and more"
    case .seats: return "Saved seats and mirrors"
    case .signals: return "Any reading of the car, live"
    case .sounds: return "Play a sound now, or choose one for each moment"
    case .themes: return "Moving wallpapers and their playlist"
    case .features: return "Blind spot, split screen, sleep and more"
    case .backup: return "Save and bring back DiaaTool"
    case .home, .controls, .status: return ""
    }
  }

  var tint: Color {
    switch self {
    case .home, .controls, .garage, .signals, .features: return .dAccent
    case .status, .trips, .share, .weather, .seats: return .dBlue
    case .live, .scenes, .themes, .backup: return .dPurple
    case .health: return .dDanger
    case .sounds, .talk: return .dWarning
    case .charging: return .dSuccess
    case .automations: return .dPurple
    case .destination: return .dDanger
    case .maintenance: return .dWarning
    case .logs, .settings: return .dMuted
    }
  }

  /// Behind a white symbol, the same in light and dark.
  var vivid: Color {
    switch self {
    case .home, .controls, .garage, .signals, .features: return Color(rgb: 0x138F7C)
    case .status, .trips, .share, .weather, .seats: return Color(rgb: 0x2F7FD0)
    case .live, .scenes, .automations, .themes, .backup: return Color(rgb: 0x7E57D1)
    case .health: return Color(rgb: 0xC94F4C)
    case .sounds, .talk: return Color(rgb: 0xB8730F)
    case .charging: return Color(rgb: 0x25935A)
    case .destination: return Color(rgb: 0xC94F4C)
    case .maintenance: return Color(rgb: 0xB8730F)
    case .logs, .settings: return Color(rgb: 0x5D7480)
    }
  }

  /// What the car permits on the current link.
  func permitted(_ session: Session) -> Bool {
    switch self {
    case .home, .settings, .garage: return true
    case .controls, .scenes: return session.can("controls")
    case .status: return session.can("status")
    case .live: return session.canStream && (session.offers("screen") || session.offers("cameras"))
    case .charging: return session.can("charging")
    case .talk: return session.offers("talk") || session.offers("listen")
    case .share: return session.can("clipboard") || session.can("textFiles") || session.can("files")
    case .trips: return session.can("trips")
    case .automations: return session.can("automations")
    case .logs: return session.can("logs")
    case .maintenance: return session.can("restart")
    case .destination: return session.offers("location")
    case .sounds: return session.offers("sounds")
    case .weather, .health, .seats, .signals, .themes, .features, .backup: return session.can(rawValue)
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
  /// Live opens with its cameras.
  var camera: Bool = false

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

  /// Permitted pages by group; those with a tab of their own are left out for More.
  func pages(_ group: Page.Group, withoutTabs: Bool) -> [Page] {
    Page.allCases.filter { $0.group == group && shows($0) && !(withoutTabs && tabs.contains($0)) }
  }
}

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
    .onChange(of: session.allowed) { _, _ in
      withAnimation(.dSmooth) { router.refresh(session) }
    }
    // The app in front and the car reached, in whichever order.
    .onChange(of: phase == .active && session.can("location"), initial: true) { _, now in if now { ClipWatch.shared.look(session) } }
    .onChange(of: session.off) { _, _ in withAnimation(.dSmooth) { router.refresh(session) } }
    .onChange(of: keepAwake) { _, _ in holdAwake() }
    .onChange(of: session.voice.busy) { _, _ in holdAwake() }
    .onChange(of: session.video.source != nil) { _, _ in holdAwake() }
    .onChange(of: session.pairing != nil) { _, asks in
      if asks && !isNew { router.connection = true }
    }
  }

  /// While a picture plays, if the owner wants that, and while somebody talks or listens: locked, the phone would end that.
  private func holdAwake() {
    UIApplication.shared.isIdleTimerDisabled = (keepAwake && session.video.source != nil || session.voice.busy) && session.online && phase == .active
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
  @State private var columns = NavigationSplitViewVisibility.automatic

  var body: some View {
    let selection = Binding<Page?>(
      get: { router.selected }, set: { page in if let page { router.selected = page } })
    NavigationSplitView(columnVisibility: $columns) {
      List(selection: selection) {
        ForEach(Page.Group.allCases, id: \.self) { group in
          let pages: [Page] = router.pages(group, withoutTabs: false)
          if !pages.isEmpty {
            Section(group.rawValue) {
              ForEach(pages) { page in SidebarRow(page: page).tag(page) }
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
    #if DEBUG
      .onAppear { if DemoCar.arguments.contains("-wide") { columns = .detailOnly } }
    #endif
  }
}

/// One page inside a navigation stack, with the connection pill.
struct PageView: View {
  let page: Page
  let root: Bool
  @Environment(Session.self) private var session

  var body: some View {
    // Another car has other items: its pages begin anew.
    content
      .id(session.car?.id ?? "")
      .toolbar {
        ToolbarItem(placement: root ? .topBarLeading : .topBarTrailing) { ConnectionPill() }
      }
      .navigationBarTitleDisplayMode(.inline)
  }

  @ViewBuilder private var content: some View {
    switch page {
    case .home: HomePage()
    case .controls: ControlsPage()
    case .status: StatusPage()
    case .live: LivePage()
    case .charging: ChargingPage()
    case .talk: TalkPage()
    case .share: SharePage()
    case .trips: TripsPage()
    case .automations: AutomationsPage()
    case .logs: LogsPage()
    case .maintenance: MaintenancePage()
    case .settings: SettingsPage()
    case .destination: DestinationPage()
    case .scenes: ScenesPage()
    case .garage: GaragePage()
    case .weather: WeatherPage()
    case .health: DiagnosticsPage()
    case .seats: SeatsPage()
    case .signals: SignalsPage()
    case .sounds: SoundsPage()
    case .themes: ThemesPage()
    case .features: FeaturesPage()
    case .backup: BackupPage()
    }
  }
}

private struct SidebarRow: View {
  let page: Page
  var body: some View {
    Label {
      Text(page.title)
    } icon: {
      Image(systemName: page.symbol).foregroundStyle(page.tint)
    }
  }
}

/// Everything without a tab of its own, as tiles in groups.
struct MorePage: View {
  @Environment(Router.self) private var router

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        ForEach(Array(Page.Group.allCases.enumerated()), id: \.element) { index, group in
          let pages: [Page] = router.pages(group, withoutTabs: true)
          if !pages.isEmpty { MoreGroup(name: group.rawValue, pages: pages).appearStagger(index) }
        }
      }
      .padding(Metrics.margin)
      .frame(maxWidth: 860).frame(maxWidth: .infinity)
      .animation(.dSmooth, value: router.granted)
      .animation(.dSmooth, value: router.tabs)
    }
    .pageBackground()
    .navigationTitle("More")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { ToolbarItem(placement: .topBarLeading) { ConnectionPill() } }
  }
}

private struct MoreGroup: View {
  let name: String
  let pages: [Page]

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      CardTitle(title: name)
      Tiles {
        ForEach(pages) { page in
          NavigationLink(value: page) { MoreTile(page: page) }
            .buttonStyle(PressableStyle())
            .transition(.dArrive)
        }
      }
    }
  }
}

private struct MoreTile: View {
  let page: Page
  @Environment(Session.self) private var session
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Image(systemName: page.symbol)
        .font(.system(size: 19, weight: .semibold))
        .foregroundStyle(.white)
        .frame(width: 42, height: 42)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(page.vivid.gradient))
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 3) {
        Text(page.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
        Text(page.note(files: session.can("files"))).font(.caption).foregroundStyle(Color.dMuted)
      }
      .multilineTextAlignment(.leading)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .padding(14)
    .cardSurface(tint: page.tint)
    .accessibilityElement(children: .combine)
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
    .sheetSizes()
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
