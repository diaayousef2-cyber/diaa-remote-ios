import MapKit
import SwiftUI

/// The car at a glance, from the last known readings at once and live a moment later. Every card has the
/// car read only what it shows, only while it is on screen.
struct HomePage: View {
  @Environment(Session.self) private var session
  @State private var width: CGFloat = 0

  var body: some View {
    let status = session.status
    ScrollView {
      Group {
        if status.phase != .ready && session.controls.phase != .ready {
          PanelWaiting(loading: status.phase == .loading || session.connection.busy)
        } else if width > 760 {
          HStack(alignment: .top, spacing: 16) {
            LazyVStack(spacing: 14) { glance }.frame(maxWidth: .infinity)
            LazyVStack(spacing: 14) { rest }.frame(maxWidth: .infinity)
          }
        } else {
          LazyVStack(spacing: 14) {
            glance
            rest
          }
        }
      }
      .padding(Metrics.margin)
    }
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    .pageBackground()
    .navigationTitle(session.car?.name ?? "Home")
    .navigationBarTitleDisplayMode(.inline)
  }

  @ViewBuilder private var glance: some View {
    // Cards that come and go bring the room above them along.
    VStack(spacing: 0) {
      HeroCard(panel: session.status).appearStagger(0)
      IssuesCard(panel: session.status)
      ChargeCard(model: session.charge)
    }
  }

  @ViewBuilder private var rest: some View {
    VStack(spacing: 0) {
      QuickActions().appearStagger(1)
      DrivingCard(panel: session.status)
    }
    ScenesRow().appearStagger(2)
    TalkCard()
    VStack(spacing: 0) {
      OverviewCards()
      GlanceGrid(panel: session.status).appearStagger(3)
    }
    if let place = session.place { PlaceCard(place: place, name: session.car?.name ?? "Car").appearStagger(4) }
  }
}

/// A card with nothing to say: it takes no room, but stays on screen so that it can appear.
struct Nothing: View {
  var body: some View { Color.clear.frame(height: 0).accessibilityHidden(true) }
}

extension View {
  /// The whole card is a button to that page.
  fileprivate func opens(_ page: Page, _ router: Router) -> some View {
    Button { router.open(page) } label: { self }.buttonStyle(PressableStyle(scale: 0.98))
  }
}

// MARK: - The car

private struct HeroCard: View {
  let panel: Panel
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router

  var body: some View {
    let car: PanelItem? = panel.item(art: "car")
    let lights: PanelItem? = panel.item(art: "lights")
    let battery: PanelItem? = panel.item(art: "battery")
    let climate: PanelItem? = panel.item(art: "climate")
    let ids: [Int] = [car, lights, battery, climate].compactMap { $0?.id }
    let pose = CarPose(car: car, lights: lights)
    let dim: Bool = car.map { !$0.current } ?? true
    VStack(spacing: 10) {
      HStack(alignment: .center, spacing: 0) {
        BatteryRing(item: battery).frame(maxWidth: .infinity)
        CarView(pose: pose, beams: true)
          .frame(height: 330)
          // Room for the headlights, which nothing else needs.
          .padding(.top, -34)
          .opacity(dim ? 0.75 : 1)
          .animation(.dSmooth, value: dim)
        ClimateGlance(item: climate).frame(maxWidth: .infinity)
      }
      .environment(\.layoutDirection, .leftToRight)
      HeroState(pose: pose, known: car?.live.isEmpty == false)
      age
    }
    .padding(.vertical, 6)
    .contentShape(Rectangle())
    .onTapGesture { router.open(.status) }
    .watches(panel, ids, for: "home.hero")
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
    .accessibilityHint("Opens Status")
  }

  @ViewBuilder private var age: some View {
    if !panel.live {
      Group {
        if let date = panel.updated {
          AgeText(date: date, prefix: "Last known, ")
        } else {
          Text(session.connection.words)
        }
      }
      .font(.footnote).foregroundStyle(Color.dMuted).transition(.opacity)
    }
  }
}

private struct HeroState: View {
  let pose: CarPose
  let known: Bool

  private var open: Int {
    let doors: Int = pose.doors.filter { $0 > 0 }.count
    return doors + (pose.hood > 0 ? 1 : 0) + (pose.trunk > 0 ? 1 : 0)
  }
  private var windows: Int { pose.windows.filter { $0 > 0.02 }.count }

  var body: some View {
    if known {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) { chips }
        VStack(spacing: 8) { chips }
      }
      .animation(.dSmooth, value: pose)
    }
  }

  @ViewBuilder private var chips: some View {
    if pose.lock > 0 {
      HeroChip(
        symbol: pose.lock == 2 ? "lock.fill" : "lock.open.fill",
        text: pose.lock == 2 ? "Locked" : "Unlocked", tint: pose.lock == 2 ? .dSuccess : .dWarning)
    }
    HeroChip(
      symbol: open == 0 ? "car.side.fill" : "car.side.front.open.fill",
      text: open == 0 ? "All closed" : "\(open) open", tint: open == 0 ? .dSuccess : .dWarning)
    if windows > 0 {
      HeroChip(
        symbol: "window.vertical.open", text: windows == 1 ? "1 window" : "\(windows) windows",
        tint: .dBlue)
    }
  }
}

private struct HeroChip: View {
  let symbol: String
  let text: String
  let tint: Color
  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: symbol).contentTransition(.symbolEffect(.replace))
      Text(text).contentTransition(.numericText())
    }
    .font(.footnote.weight(.semibold))
    .lineLimit(1)
    .foregroundStyle(tint)
    .padding(.horizontal, 12).padding(.vertical, 7)
    .background(Capsule().fill(tint.opacity(0.14)))
  }
}

private struct BatteryRing: View {
  let item: PanelItem?
  var body: some View {
    let live: [String: Double] = item?.live ?? [:]
    let level: Double? = live["level"]
    let charging: Bool = live["charging"] == 1
    VStack(spacing: 8) {
      RingGauge(value: (level ?? 0) / 100, tint: BatteryArt.tone(level, charging: charging), lineWidth: 8) {
        VStack(spacing: 0) {
          if charging {
            Image(systemName: "bolt.fill").font(.caption2).foregroundStyle(Color.dElectric).transition(.dMorph)
          }
          RollingText(text: Show.percent(level), size: 19)
        }
        .padding(.horizontal, 6)
        .dynamicTypeSize(...DynamicTypeSize.large)
      }
      .frame(width: 80, height: 80)
      VStack(spacing: 0) {
        RollingText(text: live["range"].map { Show.whole($0) + " km" } ?? "–", size: 16, weight: .semibold)
        Text("electric").font(.caption2).foregroundStyle(Color.dMuted)
      }
    }
    .animation(.dSmooth, value: charging)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Battery")
    .accessibilityValue(Show.whole(level) + " percent" + (charging ? ", charging" : ""))
  }
}

private struct ClimateGlance: View {
  let item: PanelItem?
  var body: some View {
    let live: [String: Double] = item?.live ?? [:]
    let on: Bool = (live["power"] ?? 0) != 0
    let fan: Double = on ? max(0, live["fan"] ?? 0) : 0
    let tint: Color = !on ? .dMuted : live["ac"] == 1 ? .dCool : .dAccent
    VStack(spacing: 8) {
      Fan(level: fan, tint: tint).frame(width: 72, height: 72).padding(4)
      VStack(spacing: 0) {
        RollingText(text: Show.number(live["inside"]) + "°", size: 16, weight: .semibold)
        Text("inside").font(.caption2).foregroundStyle(Color.dMuted)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Inside")
    .accessibilityValue(Show.number(live["inside"]) + " degrees, climate " + (on ? "on" : "off"))
  }
}

// MARK: - What needs attention

private struct IssuesCard: View {
  let panel: Panel
  @Environment(Router.self) private var router

  var body: some View {
    let issues: [CarIssue] = CarCheck.issues(panel)
    let ids: [Int] = CarCheck.arts.compactMap { panel.item(art: $0)?.id }
    Group {
      if issues.isEmpty {
        // Keeps its readings coming, so that the card can appear.
        Nothing()
      } else {
        Card("Needs attention", systemImage: "exclamationmark.triangle.fill", tint: .dWarning) {
          ForEach(issues) { issue in
            HStack(spacing: 12) {
              Image(systemName: issue.icon).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(issue.tone.color)
                .frame(width: 34, height: 34)
                .background(Circle().fill(issue.tone.color.opacity(0.15)))
              Text(issue.text).font(.subheadline.weight(.medium)).foregroundStyle(Color.dText)
              Spacer(minLength: 0)
            }
            .transition(.dArrive)
          }
        }
        .opens(.status, router)
        .padding(.top, 14)
        .transition(.dArrive)
      }
    }
    .animation(.dSmooth, value: issues.map(\.id))
    .watches(panel, ids, for: "home.issues")
  }
}

// MARK: - Charging

private struct ChargeCard: View {
  let model: ChargeModel
  @Environment(Router.self) private var router

  var body: some View {
    Group {
      if model.known && model.plugged {
        Button {
          router.open(.charging)
        } label: {
          card
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .padding(.top, 14)
        .transition(.dArrive)
      } else {
        Nothing()
      }
    }
    .animation(.dSmooth, value: model.plugged)
    .watches(model)
  }

  private var card: some View {
    Card {
      HStack(spacing: 12) {
        Image(systemName: "ev.charger.fill").font(.title2)
          .foregroundStyle(model.charging ? Color.dElectric : Color.dMuted)
        FlowDots(active: model.charging, tint: model.charging ? .dElectric : .dMuted)
        Image(systemName: "bolt.car.fill").font(.title2)
          .foregroundStyle(model.charging ? Color.dElectric : Color.dMuted)
      }
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 2) {
          Text(model.stateName.isEmpty ? "Plugged in" : model.stateName)
            .font(.headline).foregroundStyle(Color.dText)
          Text(subtitle).font(.footnote.monospacedDigit()).foregroundStyle(Color.dMuted)
            .contentTransition(.numericText())
        }
        Spacer(minLength: 8)
        RollingText(text: Show.percent(model.soc), size: 28)
      }
    }
  }

  private var subtitle: String {
    var parts: [String] = []
    if model.charging, let power = model.power { parts.append(Show.number(power) + " kW") }
    if model.charging, let time = Show.duration(hours: model.fullHours, minutes: model.fullMinutes) {
      parts.append("full in " + time)
    }
    if let limit = model.limit, limit > 0, limit < 100 { parts.append("limit \(limit)%") }
    return parts.isEmpty ? "Tap for charging" : parts.joined(separator: "  ·  ")
  }
}

// MARK: - Favourites and scenes

private struct QuickActions: View {
  @Environment(Session.self) private var session
  @Environment(\.dynamicTypeSize) private var type
  @State private var arranging = false

  var body: some View {
    let panel = session.controls
    let pinned: [PanelItem] = Favorites.shared.items(session)
    let buttons: [PanelItem] = pinned.filter { $0.kind == .button }
    let others: [PanelItem] = pinned.filter { $0.kind != .button }
    let least: CGFloat = type.isAccessibilitySize ? 130 : 74
    if panel.phase == .ready {
      Card {
        HStack {
          CardTitle(title: "Quick controls", systemImage: "star.fill")
          Spacer()
          Button("Edit") { arranging = true }.font(.footnote.weight(.semibold))
        }
        if !buttons.isEmpty {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: least), spacing: 8)], spacing: 14) {
            ForEach(buttons) { item in QuickButton(item: item, panel: panel, owner: "home.quick") }
          }
        }
        if !others.isEmpty {
          Tiles(minimum: 140) {
            ForEach(others) { item in ControlTile(item: item, panel: panel, owner: "home.quick") }
          }
        }
        if pinned.isEmpty {
          Text("Pin controls here: hold any control and add it to favourites.")
            .font(.footnote).foregroundStyle(Color.dMuted)
        }
      }
      .animation(.dSmooth, value: pinned.map(\.id))
      .sheet(isPresented: $arranging) { FavoritesSheet() }
    }
  }
}

private struct ScenesRow: View {
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router

  var body: some View {
    let store = session.scenes
    if session.controls.phase == .ready {
      Card {
        HStack {
          CardTitle(title: "Scenes", systemImage: "sparkles")
          Spacer()
          Button(store.scenes.isEmpty ? "Create" : "All") { router.open(.scenes) }
            .font(.footnote.weight(.semibold))
        }
        if store.scenes.isEmpty {
          Text("Set several controls with one tap.").font(.footnote).foregroundStyle(Color.dMuted)
        } else {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
              ForEach(store.scenes) { scene in
                Button {
                  runScene(scene, session)
                } label: {
                  VStack(spacing: 6) {
                    SceneButton(scene: scene, size: 54)
                    Text(scene.name).font(.caption.weight(.medium)).foregroundStyle(Color.dText).lineLimit(1)
                  }
                  .frame(width: 76)
                }
                .buttonStyle(PressableStyle(scale: 0.92))
                .accessibilityLabel("Run " + scene.name)
              }
            }
            .padding(.vertical, 4)
          }
        }
      }
    }
  }
}

// MARK: - Driving

private struct DrivingCard: View {
  let panel: Panel
  var body: some View {
    let gear: PanelItem? = panel.item(art: "gear")
    let now: Int = Int(gear?.live["gear"] ?? 0)
    let driving: Bool = now >= 2 && gear?.current == true
    let speed: PanelItem? = driving ? panel.item(art: "speed") : nil
    let power: PanelItem? = driving ? panel.item(art: "power") : nil
    let ids: [Int] = [gear, speed, power].compactMap { $0?.id }
    Group {
      if driving {
        Card("On the move", systemImage: "road.lanes") {
          GearArt(gear: now).frame(height: 60)
          HStack(spacing: 14) {
            if let speed { SpeedArt(item: speed).frame(height: 140) }
            if let power { PowerArt(item: power).frame(height: 140) }
          }
        }
        .padding(.top, 14)
        .transition(.dArrive)
      } else {
        Nothing()
      }
    }
    .animation(.dSmooth, value: driving)
    .watches(panel, ids, for: "home.driving")
  }
}

// MARK: - Range and tyres

private struct GlanceGrid: View {
  let panel: Panel
  @Environment(Router.self) private var router

  var body: some View {
    let range: PanelItem? = panel.item(art: "range")
    let tyres: PanelItem? = panel.item(art: "tyres")
    VStack(spacing: 14) {
      if let range {
        Card("Range", systemImage: "road.lanes") { RangeArt(item: range).frame(height: 96) }
          .opacity(range.current ? 1 : 0.7)
          .opens(.status, router)
          .watches(panel, [range.id], for: "home.range")
      }
      if let tyres {
        Card("Tyres", systemImage: "tirepressure") { TyreRow(live: tyres.live) }
          .opacity(tyres.current ? 1 : 0.7)
          .opens(.status, router)
          .watches(panel, [tyres.id], for: "home.tyres")
      }
    }
  }
}

private struct TyreRow: View {
  let live: [String: Double]
  private static let names = ["Front left", "Front right", "Rear left", "Rear right"]

  var body: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 10) {
      ForEach(0..<4, id: \.self) { i in
        let kpa: Double? = live["p_" + CarPose.wheels[i]]
        let tone: Color = TyresArt.tone(kpa)
        HStack(spacing: 10) {
          Capsule().fill(tone).frame(width: 5, height: 34)
          VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
              RollingText(text: Show.whole(kpa), size: 18, weight: .semibold)
              Text("kPa").font(.caption2).foregroundStyle(Color.dMuted)
            }
            Text(Self.names[i]).font(.caption2).foregroundStyle(Color.dMuted)
          }
          Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
      }
    }
    .environment(\.layoutDirection, .leftToRight)
  }
}

// MARK: - Where it is parked

private struct PlaceCard: View {
  let place: ParkedPlace
  let name: String

  var body: some View {
    Card {
      HStack {
        CardTitle(title: place.parked ? "Parked here" : "Last seen here", systemImage: "mappin.and.ellipse")
        Spacer()
        AgeText(date: place.at).font(.footnote).foregroundStyle(Color.dMuted)
      }
      MapPicture(lat: place.lat, lon: place.lon).frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      HStack(spacing: 10) {
        Button {
          openDirections()
        } label: {
          Label("Directions", systemImage: "figure.walk").frame(maxWidth: .infinity)
        }
        .buttonStyle(PillButtonStyle(prominent: true))
        ShareLink(item: link) { Image(systemName: "square.and.arrow.up") }
          .buttonStyle(PillButtonStyle())
          .accessibilityLabel("Share the place")
      }
    }
  }

  private var link: URL {
    let at = String(format: "%.6f,%.6f", locale: Locale(identifier: "en_US_POSIX"), place.lat, place.lon)
    return URL(string: "https://maps.apple.com/?ll=" + at + "&q=" + at) ?? URL(fileURLWithPath: "/")
  }

  private func openDirections() {
    let point = CLLocationCoordinate2D(latitude: place.lat, longitude: place.lon)
    let item = MKMapItem(placemark: MKPlacemark(coordinate: point))
    item.name = name
    item.openInMaps(launchOptions: [
      MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking
    ])
  }
}

/// A still picture of the map: a live map would cost far more for a card.
private struct MapPicture: View {
  let lat: Double
  let lon: Double
  @Environment(\.colorScheme) private var scheme
  @State private var image: UIImage?
  @State private var width: CGFloat = 0

  private struct Key: Equatable {
    let lat: Double
    let lon: Double
    let dark: Bool
    let width: Int
  }

  var body: some View {
    ZStack {
      Color.dSurfaceAlt
      if let image {
        Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
      } else {
        Image(systemName: "map").font(.title).foregroundStyle(Color.dMuted.opacity(0.6))
      }
      Image(systemName: "car.circle.fill").font(.system(size: 34))
        .foregroundStyle(Color.dOnAccent, Color.dAccent)
        .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
    }
    .frame(maxWidth: .infinity)
    .clipped()
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    .task(id: Key(lat: lat, lon: lon, dark: scheme == .dark, width: Int(width))) { await load() }
    .accessibilityLabel("Map of where the car is")
  }

  private func load() async {
    guard width > 40 else { return }
    let options = MKMapSnapshotter.Options()
    options.region = MKCoordinateRegion(
      center: CLLocationCoordinate2D(latitude: lat, longitude: lon), latitudinalMeters: 420,
      longitudinalMeters: 420)
    options.size = CGSize(width: width, height: 150)
    options.traitCollection = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
    guard let shot = try? await MKMapSnapshotter(options: options).start(), !Task.isCancelled else { return }
    withAnimation(.dSmooth) { image = shot.image }
  }
}
