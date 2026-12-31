import PhotosUI
import SwiftUI

/// What a widget shows, in the room it has.
struct WidgetView: View {
  let widget: HomeWidget
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    content
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      // Its words have the room of its cell: beyond this size they would not fit.
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
  }

  @ViewBuilder private var content: some View {
    switch widget.kind {
    case .car: CarWidget(size: size)
    case .battery: BatteryWidget(size: size)
    case .range: RangeWidget(size: size)
    case .doors: DoorsWidget(size: size)
    case .tyres: TyresWidget(size: size)
    case .climate: ClimateWidget(size: size)
    case .driving: DrivingWidget(size: size)
    case .attention: AttentionWidget(size: size)
    case .place: PlaceWidget(size: size)
    case .energy: EnergyWidget()
    case .reading: ReadingWidget(pick: widget.items.first)
    case .charge: ChargeWidget(size: size)
    case .limit: LimitWidget(size: size)
    case .control: ControlWidget(pick: widget.items.first, size: size)
    case .controls: ControlsWidget(picks: widget.items, size: size)
    case .scene: SceneWidget(id: widget.pick)
    case .scenes: ScenesWidget(size: size)
    case .lastTrip: LastTripWidget(size: size)
    case .trips: TripsWidget(kind: TripQuery.Kind(rawValue: widget.pick) ?? .month, size: size)
    case .weather: WeatherWidget(size: size)
    case .diagnostics: DiagnosticsWidget(size: size)
    case .automations: AutomationsWidget(size: size)
    case .themes: ThemeWidget(size: size)
    case .logs: LogsWidget(size: size)
    case .live: LiveWidget(cameras: widget.pick == "cameras")
    case .talk: TalkWidget(size: size)
    case .sounds: SoundsWidget(size: size)
    case .send: SendWidget(size: size)
    case .files: FilesWidget(size: size)
    case .page: PageWidget(page: Page(rawValue: widget.pick) ?? .settings)
    }
  }
}

/// What a new widget begins with.
@MainActor enum WidgetDefaults {
  static func made(_ kind: WidgetKind, _ size: WidgetSize?, _ session: Session) -> HomeWidget {
    var widget = HomeWidget(kind, size)
    switch kind.choice {
    case .period: widget.pick = "month"
    case .view: widget.pick = "screen"
    case .page: widget.pick = Page.destination.rawValue
    case .scene: widget.pick = session.scenes.scenes.first?.id.uuidString ?? ""
    case .item:
      let first: PanelItem? = kind == .control ? Favorites.shared.items(session).first ?? session.controls.sections.first?.items.first : session.status.sections.flatMap(\.items).first { !ArtView.known.contains($0.art) }
      widget.items = first.map { [HomeWidget.Pick(id: $0.id, name: $0.name)] } ?? []
    case .none, .items: break
    }
    return widget
  }
}

extension HomeWidget.Pick {
  /// By its number, or by its name after the car's panel was built anew.
  @MainActor func item(in panel: Panel) -> PanelItem? {
    if let item = panel.items[id], item.name == name || panel.item(named: name) == nil { return item }
    return panel.item(named: name)
  }
}

// MARK: - The frame

/// A widget's card: a small title above what it shows, all of it a button where it opens a page.
private struct WidgetCard<Content: View>: View {
  let title: String
  let symbol: String
  var tint: Color = .dAccent
  var glow: Color?
  var page: Page?
  @ViewBuilder let content: Content
  @Environment(Router.self) private var router

  var body: some View {
    if let page, router.shows(page) {
      Button { router.open(page) } label: { card }.buttonStyle(PressableStyle(scale: 0.98)).accessibilityElement(children: .combine)
    } else {
      card
    }
  }

  private var card: some View {
    VStack(alignment: .leading, spacing: 8) {
      if !title.isEmpty {
        HStack(spacing: 6) {
          Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
          Text(title).foregroundStyle(Color.dMuted).lineLimit(1).minimumScaleFactor(0.8)
          Spacer(minLength: 0)
        }
        .font(.footnote.weight(.semibold))
      }
      content.environment(\.nested, true).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .padding(14)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .cardSurface(tint: glow)
    .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
  }
}

/// Nothing to show yet, in one line.
private struct WidgetNote: View {
  let text: String
  var body: some View {
    Text(text).font(.footnote).foregroundStyle(Color.dMuted).fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }
}

private struct WantsData: ViewModifier {
  let data: HomeData
  let parts: [HomeData.Part]
  @State private var name = UUID().uuidString
  func body(content: Content) -> some View {
    content.onAppear { data.want(parts, for: name) }.onDisappear { data.leave(name) }
      .onChange(of: parts) { _, now in data.want(now, for: name) }
  }
}

extension View {
  /// What this view shows of the car's overview, weather or trips: asked for while it is on screen.
  func wants(_ data: HomeData, _ parts: HomeData.Part...) -> some View { modifier(WantsData(data: data, parts: parts)) }
}

/// Why a widget that does something cannot do it now; "" when it can.
@MainActor private func hindrance(_ name: String, _ session: Session) -> String {
  if !session.online { return session.connection.busy ? "Looking for the car" : "Not connected" }
  if session.can(name) { return "" }
  return session.off.contains(name) ? OwnerSwitch.line(name) : session.kind == .bluetooth ? "Needs Wi-Fi" : "Not in this car"
}

// MARK: - The car

private struct CarWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    let panel = session.status
    let car: PanelItem? = panel.item(art: "car"), lights: PanelItem? = panel.item(art: "lights")
    let battery: PanelItem? = panel.item(art: "battery"), climate: PanelItem? = panel.item(art: "climate")
    let pose = CarPose(car: car, lights: lights)
    let known: Bool = car?.live.isEmpty == false
    WidgetCard(title: "", symbol: "", page: .status) {
      if size == .large {
        VStack(spacing: 6) {
          HStack(spacing: 0) {
            BatteryRing(item: battery).frame(maxWidth: .infinity)
            CarView(pose: pose, beams: true).frame(maxHeight: .infinity).padding(.top, -26).opacity(car?.current == true ? 1 : 0.75)
            ClimateGlance(item: climate).frame(maxWidth: .infinity)
          }
          HeroState(pose: pose, known: known, doors: Readout.doorsKnown(car?.live ?? [:]))
          PanelAge(panel: panel)
        }
      } else {
        HStack(spacing: 14) {
          CarView(pose: pose).frame(width: 74).opacity(car?.current == true ? 1 : 0.75)
          VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
              RollingText(text: Show.percent(battery?.live["level"]), size: 28)
              Text(battery?.live["range"].map { Show.whole($0) + " km" } ?? "").font(.subheadline.weight(.medium)).foregroundStyle(Color.dMuted)
            }
            DoorWords(pose: pose, live: car?.live ?? [:])
            Text(climate?.live["inside"].map { Show.number($0) + "° inside" } ?? "").font(.footnote).foregroundStyle(Color.dMuted)
            PanelAge(panel: panel)
          }
          Spacer(minLength: 0)
        }
      }
    }
    .environment(\.layoutDirection, .leftToRight)
    .watches(panel, [car, lights, battery, climate].compactMap { $0?.id }, for: "home")
  }
}

/// When what is shown is not from now.
private struct PanelAge: View {
  let panel: Panel
  @Environment(Session.self) private var session
  var body: some View {
    if !panel.live {
      Group { if let date = panel.updated { AgeText(date: date, prefix: "Last known, ") } else { Text(session.connection.words) } }
        .font(.caption2).foregroundStyle(Color.dMuted).lineLimit(1).transition(.opacity)
    }
  }
}

private struct DoorWords: View {
  let pose: CarPose
  let live: [String: Double]

  var body: some View {
    let open: Int = pose.doors.filter { $0 > 0 }.count + (pose.hood > 0 ? 1 : 0) + (pose.trunk > 0 ? 1 : 0)
    let windows: Int = pose.windows.filter { $0 > 0.02 }.count
    let calm: Bool = open == 0 && windows == 0
    let known: Bool = Readout.doorsKnown(live) || !calm
    // The windows are named only when they were read.
    let whole: Bool = ["win_fl", "win_fr", "win_rl", "win_rr"].allSatisfy { live[$0] != nil }
    VStack(alignment: .leading, spacing: 4) {
      Label(pose.lock == 0 ? "—" : pose.lock == 2 ? "Locked" : "Unlocked", systemImage: pose.lock == 1 ? "lock.open.fill" : "lock.fill")
        .foregroundStyle(pose.lock == 0 ? Color.dMuted : pose.lock == 2 ? .dSuccess : .dWarning)
      Label(
        !known ? "—" : calm ? (whole ? "All closed" : "Doors closed") : open > 0 ? "\(open) open" + (windows > 0 ? ", \(windows) windows" : "") : windows == 1 ? "1 window open" : "\(windows) windows open",
        systemImage: open > 0 ? "car.side.front.open.fill" : "car.side.fill")
        .foregroundStyle(!known ? Color.dMuted : calm ? .dSuccess : .dWarning)
    }
    .font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
  }
}

private struct DoorsWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    let panel = session.status
    let car: PanelItem? = panel.item(art: "car")
    let pose = CarPose(car: car)
    WidgetCard(title: "Doors", symbol: "car.side.front.open.fill", page: .status) {
      HStack(spacing: 16) {
        if size != .small { CarView(pose: pose).frame(width: 60) }
        VStack(alignment: .leading, spacing: 10) {
          if size == .small { Image(systemName: pose.lock == 1 ? "lock.open.fill" : "lock.fill").font(.title).foregroundStyle(pose.lock == 0 ? Color.dMuted : pose.lock == 2 ? .dSuccess : .dWarning) }
          DoorWords(pose: pose, live: car?.live ?? [:])
        }
      }
    }
    .opacity(car?.current == true ? 1 : 0.7)
    .watches(panel, [car?.id].compactMap { $0 }, for: "home")
  }
}

private struct BatteryWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    let panel = session.status
    let item: PanelItem? = panel.item(art: "battery")
    let level: Double? = item?.live["level"], charging: Bool = item?.live["charging"] == 1
    WidgetCard(title: "Battery", symbol: "bolt.batteryblock.fill", tint: .dElectric, page: .charging) {
      if let item, size != .small {
        BatteryArt(item: item)
      } else {
        VStack(alignment: .leading, spacing: 8) {
          RollingText(text: Show.percent(level), size: 32)
          BatteryBar(level: level.map { $0 / 100 }, charging: charging, tint: BatteryArt.tone(level, charging: charging)).frame(height: 24)
          Text(item.flatMap { Readout.left($0.live) } ?? item?.live["range"].map { Show.whole($0) + " km" } ?? " ")
            .font(.footnote.weight(.medium)).foregroundStyle(Color.dMuted).lineLimit(1).minimumScaleFactor(0.7)
        }
      }
    }
    .opacity(item?.current == true ? 1 : 0.7)
    .watches(panel, [item?.id].compactMap { $0 }, for: "home")
  }
}

private struct RangeWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    let panel = session.status
    let item: PanelItem? = panel.item(art: "range")
    let ev: Double? = item?.live["ev"], fuel: Double? = item?.live["fuel"]
    WidgetCard(title: "Range", symbol: "road.lanes", page: .status) {
      if let item, size != .small {
        RangeArt(item: item)
      } else if item != nil {
        VStack(alignment: .leading, spacing: 6) {
          RollingText(text: Show.whole(item?.live["total"] ?? ev.flatMap { ev in fuel.map { ev + $0 } }, " km"), size: 25)
          Label(Show.whole(ev, " km"), systemImage: "bolt.fill").foregroundStyle(Color.dElectric)
          Label(Show.whole(fuel, " km"), systemImage: "fuelpump.fill").foregroundStyle(Color.dEngine)
        }
        .font(.footnote.weight(.semibold)).monospacedDigit()
      } else {
        WidgetNote(text: "Add the range to the car's status center to see it here.")
      }
    }
    .opacity(item?.current == true ? 1 : 0.7)
    .watches(panel, [item?.id].compactMap { $0 }, for: "home")
  }
}

private struct TyresWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    let panel = session.status
    let item: PanelItem? = panel.item(art: "tyres")
    let live: [String: Double] = item?.live ?? [:]
    WidgetCard(title: size == .small ? "Tyres, kPa" : "Tyres", symbol: "tirepressure", tint: .dBlue, page: .status) {
      if size == .small {
        Grid(horizontalSpacing: 10, verticalSpacing: 10) {
          ForEach(0..<2, id: \.self) { row in
            GridRow {
              ForEach(0..<2, id: \.self) { side in
                let kpa: Double? = live["p_" + CarPose.wheels[row * 2 + side]]
                RollingText(text: Show.whole(kpa), size: 20, color: Readout.low(kpa) ? .dDanger : .dText)
                  .frame(maxWidth: .infinity, maxHeight: .infinity)
                  .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(TyresArt.tone(kpa).opacity(0.16)))
              }
            }
          }
        }
      } else {
        TyreRow(live: live)
      }
    }
    .environment(\.layoutDirection, .leftToRight)
    .opacity(item?.current == true ? 1 : 0.7)
    .watches(panel, [item?.id].compactMap { $0 }, for: "home")
  }
}

private struct ClimateWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    let panel = session.status
    let item: PanelItem? = panel.item(art: "climate")
    WidgetCard(title: "Climate", symbol: "fan.fill", tint: .dCool, page: .status) {
      if let item, size != .small {
        ClimateArt(item: item)
      } else {
        let on: Bool = (item?.live["power"] ?? 0) != 0
        VStack(alignment: .leading, spacing: 4) {
          HStack {
            RollingText(text: Show.number(item?.live["inside"], "°"), size: 30)
            Spacer(minLength: 0)
            Fan(level: on ? max(0, item?.live["fan"] ?? 0) : 0, tint: !on ? .dMuted : item?.live["ac"] == 1 ? .dCool : .dAccent).frame(width: 40, height: 40)
          }
          Text(on ? "Set to " + Show.number(item?.live["set"], "°") : item?.live["power"] == nil ? "Climate —" : "Climate is off").font(.footnote.weight(.semibold)).foregroundStyle(Color.dText)
          Text("Outside " + Show.number(item?.live["outside"], "°")).font(.footnote).foregroundStyle(Color.dMuted)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
      }
    }
    .opacity(item?.current == true ? 1 : 0.7)
    .watches(panel, [item?.id].compactMap { $0 }, for: "home")
  }
}

private struct DrivingWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    let panel = session.status
    let gear: PanelItem? = panel.item(art: "gear"), speed: PanelItem? = panel.item(art: "speed"), power: PanelItem? = panel.item(art: "power")
    let now = Int(gear?.live["gear"] ?? 0)
    let driving: Bool = now >= 2
    WidgetCard(title: driving ? "On the move" : "Standing", symbol: "steeringwheel", tint: .dBlue, page: .status) {
      if size == .small {
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .firstTextBaseline, spacing: 4) {
            RollingText(text: Show.whole(speed?.live["speed"]), size: 38)
            Text("km/h").font(.footnote).foregroundStyle(Color.dMuted)
          }
          GearArt(gear: now).frame(height: 34)
        }
      } else {
        HStack(spacing: 14) {
          if let speed { SpeedArt(item: speed) }
          if let power { PowerArt(item: power) }
          if speed == nil && power == nil { GearArt(gear: now).frame(height: 60) }
        }
      }
    }
    .opacity(gear?.current == true ? 1 : 0.7)
    .watches(panel, [gear, speed, power].compactMap { $0?.id }, for: "home")
  }
}

private struct AttentionWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    let panel = session.status
    let issues: [CarIssue] = CarCheck.issues(panel)
    let ids: [Int] = CarCheck.arts.compactMap { panel.item(art: $0)?.id }
    let calm: Bool = issues.isEmpty
    WidgetCard(title: "Needs attention", symbol: "exclamationmark.triangle.fill", tint: calm ? .dSuccess : .dWarning, glow: calm ? nil : .dWarning, page: .status) {
      if calm {
        VStack(alignment: .leading, spacing: 6) {
          Image(systemName: "checkmark.seal.fill").font(.title).foregroundStyle(Color.dSuccess)
          Text(panel.phase == .ready ? "Nothing right now" : "Not known yet").font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
        }
      } else if size == .small {
        VStack(alignment: .leading, spacing: 4) {
          RollingText(text: "\(issues.count)", size: 32, color: .dWarning)
          Text(issues[0].text).font(.footnote.weight(.medium)).foregroundStyle(Color.dText).lineLimit(3)
        }
      } else {
        VStack(alignment: .leading, spacing: 7) {
          ForEach(issues.prefix(3)) { issue in
            Label(issue.text, systemImage: issue.icon).font(.subheadline.weight(.medium)).foregroundStyle(Color.dText).lineLimit(1).minimumScaleFactor(0.75)
          }
          if issues.count > 3 { Text("and \(issues.count - 3) more").font(.caption).foregroundStyle(Color.dMuted) }
        }
      }
    }
    .watches(panel, ids, for: "home")
  }
}

private struct PlaceWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    if let place = session.place {
      ZStack(alignment: .bottom) {
        MapPicture(lat: place.lat, lon: place.lon)
        HStack(spacing: 8) {
          VStack(alignment: .leading, spacing: 1) {
            Text(place.parked ? "Parked here" : "Last seen here").font(.footnote.weight(.semibold)).foregroundStyle(Color.dText)
            AgeText(date: place.at).font(.caption2).foregroundStyle(Color.dMuted)
          }
          .lineLimit(1)
          Spacer(minLength: 0)
          Button("Walk there", systemImage: "figure.walk") { CarOnMap.walk(to: place, name: session.car?.name ?? "Car") }
          ShareLink(item: CarOnMap.link(place)) { Label("Share the place", systemImage: "square.and.arrow.up") }
        }
        .labelStyle(.iconOnly).buttonStyle(.borderless).font(.body.weight(.semibold))
        .padding(.horizontal, 14).padding(.vertical, 9)
        .glass(Capsule())
        .padding(9)
      }
      .cardSurface()
      .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
    } else {
      WidgetCard(title: "Where it is", symbol: "mappin.and.ellipse", tint: .dDanger) { WidgetNote(text: "The car has not told where it is yet.") }
    }
  }
}

private struct EnergyWidget: View {
  @Environment(Session.self) private var session

  var body: some View {
    let panel = session.status
    let item: PanelItem? = panel.item(art: "energy_flow")
    WidgetCard(title: item.map { Readout.describe($0).headline } ?? "Energy", symbol: "arrow.triangle.branch", tint: .dElectric, page: .status) {
      if let item { EnergyFlowArt(item: item) } else { WidgetNote(text: "Add the energy flow to the car's status center to see it here.") }
    }
    .opacity(item?.current == true ? 1 : 0.7)
    .watches(panel, [item?.id].compactMap { $0 }, for: "home")
  }
}

private struct ReadingWidget: View {
  let pick: HomeWidget.Pick?
  @Environment(Session.self) private var session
  @State private var detail: PanelItem?

  var body: some View {
    let panel = session.status
    if let item = pick?.item(in: panel) {
      StatusTile(item: item, panel: panel) { detail = item }
        .sheet(item: $detail) { StatusDetail(id: $0.id, panel: panel) }
    } else {
      WidgetCard(title: pick?.name ?? "Any reading", symbol: "gauge.with.dots.needle.50percent") {
        WidgetNote(text: pick == nil ? "Edit Home and tap this to choose a reading." : "The car's status center no longer has it.")
      }
    }
  }
}

// MARK: - Charging

private struct ChargeWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    let charge = session.charge
    let live: Bool = charge.charging
    WidgetCard(
      title: !charge.known ? "Charging" : charge.plugged ? (charge.stateName.isEmpty ? "Plugged in" : charge.stateName) : "Not plugged in", symbol: "ev.charger.fill",
      tint: live ? .dElectric : .dMuted, glow: live ? .dElectric : nil, page: .charging
    ) {
      VStack(alignment: .leading, spacing: 8) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          RollingText(text: Show.percent(charge.soc), size: size == .large ? 46 : 32)
          Spacer(minLength: 0)
          if live, let power = charge.power, size != .small { RollingText(text: Show.number(power) + " kW", size: 19, weight: .semibold, color: .dElectric) }
        }
        LimitBar(level: charge.soc, limit: charge.enabled ? charge.target : nil, charging: live, tint: charge.tint).frame(height: size == .large ? 40 : 22)
        if size == .large { FlowDots(active: live, tint: .dElectric, count: 7).padding(.vertical, 6) }
        TimelineView(.everyMinute) { context in words(charge, context.date) }
      }
    }
    .watches(charge)
  }

  @ViewBuilder private func words(_ charge: ChargeModel, _ now: Date) -> some View {
    let left: String = charge.left(now, short: size == .small)
    if size == .large, charge.charging, let eta = charge.eta, let main = eta.main(now) {
      VStack(alignment: .leading, spacing: 10) {
        time(main.toLimit ? "To \(charge.limit ?? charge.target ?? 0)%" : "To full", main.minutes, now, strong: true)
        if main.toLimit, let full = eta.left(eta.full, now) { time("To full, without the limit", full, now, strong: false) }
      }
    } else {
      Text(!left.isEmpty ? left : charge.enabled ? "Limit \(charge.target ?? 100)%" : charge.known ? "No limit" : "Tap for charging")
        .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(charge.charging ? Color.dText : .dMuted)
        .lineLimit(size == .small ? 2 : 1).minimumScaleFactor(0.7).contentTransition(.numericText())
    }
  }

  private func time(_ title: String, _ minutes: Int, _ now: Date, strong: Bool) -> some View {
    HStack(alignment: .firstTextBaseline) {
      Text(title).font(.subheadline).foregroundStyle(Color.dMuted)
      Spacer(minLength: 8)
      Text(ChargeEta.words(minutes)).font(strong ? .title3.weight(.bold) : .subheadline).foregroundStyle(strong ? Color.dText : .dMuted)
      Text(now.addingTimeInterval(Double(minutes) * 60).formatted(date: .omitted, time: .shortened)).font(.subheadline).foregroundStyle(Color.dMuted)
    }
    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
  }
}

/// The battery with the limit as a mark on it.
private struct LimitBar: View {
  let level: Double?
  let limit: Int?
  let charging: Bool
  let tint: Color

  var body: some View {
    BatteryBar(level: level.map { $0 / 100 }, charging: charging, tint: tint)
      .overlay {
        if let limit {
          GeometryReader { proxy in
            Capsule().fill(Color.dText).frame(width: 3, height: proxy.size.height + 6)
              .offset(x: 4 + (proxy.size.width - 18) * CGFloat(limit) / 100, y: -3)
          }
        }
      }
      .environment(\.layoutDirection, .leftToRight)
  }
}

private struct LimitWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session
  @State private var wish: Int?
  @State private var working = false

  var body: some View {
    let charge = session.charge
    let limit: Int = min(100, max(30, wish ?? charge.target ?? 80))
    WidgetCard(title: "Charge limit", symbol: "flag.checkered", tint: .dElectric) {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          RollingText(text: "\(limit)%", size: 30, color: charge.enabled ? .dText : .dMuted)
          Spacer(minLength: 0)
          Toggle("Charge limit", isOn: Binding(get: { charge.enabled }, set: { on in
            wish = nil
            send(on, limit)
          })).labelsHidden().tint(Color.dElectric)
        }
        HStack(spacing: 8) {
          step("minus", "Lower", limit - 5, off: limit <= 30)
          step("plus", "Higher", limit + 5, off: limit >= 100)
          if size != .small {
            Text(charge.enabled ? charge.left(short: true).isEmpty ? "The car stops there" : charge.left(short: true) : "The car charges to full")
              .font(.footnote).foregroundStyle(Color.dMuted).lineLimit(2)
          }
        }
      }
    }
    .disabled(working || !session.online || !charge.known)
    .shimmer(working)
    .watches(charge)
    .task(id: wish) {
      // The last of several taps counts.
      guard let wish else { return }
      try? await Task.sleep(for: .milliseconds(700))
      if !Task.isCancelled { send(charge.enabled, wish) }
    }
  }

  private func step(_ symbol: String, _ title: String, _ to: Int, off: Bool) -> some View {
    Button {
      Haptic.select()
      wish = min(100, max(30, to))
    } label: {
      Image(systemName: symbol).font(.subheadline.weight(.bold)).foregroundStyle(Color.dElectric).frame(width: 44, height: 40)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.dElectric.opacity(0.15)))
    }
    .buttonStyle(PressableStyle(haptic: false, scale: 0.92))
    .disabled(off)
    .accessibilityLabel(title)
  }

  private func send(_ on: Bool, _ limit: Int) {
    working = true
    Task { @MainActor in
      defer {
        working = false
        wish = nil
      }
      do {
        _ = try await session.request("charging.set", ["enabled": on, "limit": limit])
        Haptic.success()
      } catch {
        Haptic.error()
        session.toast(error.localizedDescription, .error)
      }
    }
  }
}

// MARK: - Controls and scenes

private struct ControlWidget: View {
  let pick: HomeWidget.Pick?
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    let panel = session.controls
    WidgetCard(title: "", symbol: "") {
      if let item = pick?.item(in: panel) {
        Group {
          if item.kind == .button && size == .small {
            QuickButton(item: item, panel: panel, owner: "home")
          } else {
            ControlTile(item: item, panel: panel, owner: "home")
          }
        }
        .frame(maxHeight: .infinity)
      } else {
        WidgetNote(text: pick == nil ? "Edit Home and tap this to choose a control." : "The car's control center no longer has “\(pick?.name ?? "")”.")
      }
    }
  }
}

/// The chosen controls, else the favourites: round buttons first, then the others.
private struct ControlsWidget: View {
  let picks: [HomeWidget.Pick]
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    let panel = session.controls
    let all: [PanelItem] = picks.isEmpty ? Favorites.shared.items(session) : picks.compactMap { $0.item(in: panel) }
    let buttons: [PanelItem] = all.filter { $0.kind == .button }, others: [PanelItem] = all.filter { $0.kind != .button }
    let rows: Int = size == .large ? (others.isEmpty ? 2 : 1 + (others.count < 3 ? 1 : 0)) : buttons.isEmpty ? 0 : 1
    let round: [PanelItem] = Array(buttons.prefix(rows * 4))
    let flat: [PanelItem] = Array(others.prefix(size == .large ? (round.count > 4 ? 2 : 4) : buttons.isEmpty ? 2 : 0))
    WidgetCard(title: size == .large ? "Quick controls" : "", symbol: "switch.2", page: nil) {
      if all.isEmpty {
        WidgetNote(text: panel.phase == .ready ? "Hold any control and add it to favourites, or edit Home and choose some here." : "Controls appear once the car was reached.")
      } else {
        VStack(spacing: 12) {
          ForEach(0..<((round.count + 3) / 4), id: \.self) { row in
            HStack(alignment: .top, spacing: 8) {
              ForEach(round[(row * 4)..<min(round.count, row * 4 + 4)]) { item in QuickButton(item: item, panel: panel, owner: "home") }
            }
          }
          ForEach(0..<((flat.count + 1) / 2), id: \.self) { row in
            HStack(spacing: 8) {
              ForEach(flat[(row * 2)..<min(flat.count, row * 2 + 2)]) { item in ControlTile(item: item, panel: panel, owner: "home") }
            }
          }
        }
        .frame(maxHeight: .infinity)
      }
    }
  }
}

private struct SceneWidget: View {
  let id: String
  @Environment(Session.self) private var session

  var body: some View {
    if let scene = session.scenes.scenes.first(where: { $0.id.uuidString == id }) {
      Button { runScene(scene, session) } label: {
        WidgetCard(title: "", symbol: "", glow: .item(scene.color)) {
          VStack(spacing: 10) {
            SceneButton(scene: scene, size: 62)
            Text(scene.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText).lineLimit(2).multilineTextAlignment(.center)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .buttonStyle(PressableStyle())
      .accessibilityLabel("Run " + scene.name)
    } else {
      WidgetCard(title: "Scene", symbol: "sparkles", page: .scenes) { WidgetNote(text: "Edit Home and tap this to choose a scene.") }
    }
  }
}

private struct ScenesWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router

  var body: some View {
    let scenes: [Scene] = session.scenes.scenes
    WidgetCard(title: "Scenes", symbol: "sparkles", page: scenes.isEmpty ? .scenes : nil) {
      if scenes.isEmpty {
        WidgetNote(text: "Set several controls with one tap. Tap to make the first scene.")
      } else if size == .large {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 8)], spacing: 12) { ForEach(scenes.prefix(8)) { button($0) } }
      } else {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 10) { ForEach(scenes) { button($0) } } }.frame(maxHeight: .infinity)
      }
    }
  }

  private func button(_ scene: Scene) -> some View {
    Button { runScene(scene, session) } label: {
      VStack(spacing: 6) {
        SceneButton(scene: scene, size: 54)
        Text(scene.name).font(.caption.weight(.medium)).foregroundStyle(Color.dText).lineLimit(1)
      }
      .frame(width: 78)
    }
    .buttonStyle(PressableStyle(scale: 0.92))
    .accessibilityLabel("Run " + scene.name)
  }
}

// MARK: - Trips

private struct LastTripWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    let trip: Row = session.homeData.overview.obj("trip")
    let live: Bool = trip.flag("live")
    let route: [Int] = session.homeData.outline(of: trip.int("start"))
    WidgetCard(title: live ? "Driving now" : "Last trip", symbol: live ? "location.fill" : "flag.checkered", tint: live ? .dSuccess : .dBlue, page: .trips) {
      if trip.isEmpty {
        WidgetNote(text: "Appears after a drive.")
      } else if size == .small {
        VStack(alignment: .leading, spacing: 4) {
          if route.isEmpty { Spacer(minLength: 0) } else { OutlineShape(points: route).stroke(Color.dBlue, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)).frame(height: 52) }
          RollingText(text: Words.number(trip.num("km")) + " km", size: 22)
          Text(trip.str("to").isEmpty ? Words.duration(trip.int("duration")) : "To " + trip.str("to")).font(.footnote).foregroundStyle(Color.dMuted).lineLimit(1)
        }
      } else {
        HStack(spacing: 14) {
          if !route.isEmpty { OutlineView(points: route, tint: .dBlue).frame(width: 92).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)) }
          VStack(alignment: .leading, spacing: 7) {
            Text(Trip.way(trip.str("from"), trip.str("to"))).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText).lineLimit(2)
            Text(Words.time(trip.int("start"))).font(.caption).foregroundStyle(Color.dMuted)
            FlowLayout(spacing: 5) {
              FactChip(text: Words.number(trip.num("km")) + " km", symbol: "road.lanes", tint: .dAccent)
              FactChip(text: Words.duration(trip.int("duration")), symbol: "clock", tint: .dPurple)
              if let a = trip.num("socStart"), let b = trip.num("socEnd"), a > b { FactChip(text: "−" + Show.whole(a - b) + "%", symbol: "battery.50percent", tint: .dElectric) }
            }
          }
          Spacer(minLength: 0)
        }
      }
    }
    .wants(session.homeData, .overview, .lastTrip)
  }
}

private struct TripsWidget: View {
  let kind: TripQuery.Kind
  let size: WidgetSize
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router

  private var title: String {
    switch kind {
    case .week: return "This week"
    case .month: return "This month"
    case .year: return "This year"
    case .all, .custom: return "All trips"
    }
  }

  var body: some View {
    let stats: TripStats? = session.homeData.stats[kind]
    Button {
      TripsModel.shared.use(session)
      TripsModel.shared.choose(TripQuery(kind), session)
      router.open(.trips)
    } label: {
      WidgetCard(title: title, symbol: "point.topleft.down.to.point.bottomright.curvepath.fill") {
        if let stats { content(stats) } else { WidgetNote(text: session.kind == .bluetooth ? "Comes with Wi-Fi." : "Appears once the car was reached over Wi-Fi.") }
      }
    }
    .buttonStyle(PressableStyle(scale: 0.98))
    .disabled(!router.shows(.trips))
    .accessibilityElement(children: .combine)
    .wants(session.homeData, .trips(kind))
  }

  @ViewBuilder private func content(_ stats: TripStats) -> some View {
    let sums = stats.totals
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        RollingText(text: Words.number(sums.km, 0), size: size == .large ? 42 : 30)
        Text("km").font(.footnote).foregroundStyle(Color.dMuted)
        Spacer(minLength: 0)
        if size != .small { Text(sums.drives == 1 ? "1 drive" : "\(sums.drives) drives").font(.footnote.weight(.medium)).foregroundStyle(Color.dMuted) }
      }
      if size == .small {
        Text(TripMetric.cost.words(sums.cost, stats.currency)).font(.footnote.weight(.semibold)).foregroundStyle(Color.dText)
        Text(TripMetric.power.words(sums.kwh, "")).font(.footnote).foregroundStyle(Color.dMuted)
      } else {
        HStack(spacing: 8) {
          ForEach([TripMetric.power, .fuel, .cost]) { metric in
            VStack(alignment: .leading, spacing: 1) {
              Text(metric.words(metric.value(sums), stats.currency)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Color.dText)
              Text(metric.title).font(.caption2).foregroundStyle(metric.tint)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        if size == .large {
          bars(stats).frame(maxHeight: .infinity)
          if let change = TripWords.change(stats.change(.distance)), let before = stats.before {
            Text((change == "the same" ? "As far as " : change + " than ") + TripWords.span(before.from, before.to, today: stats.today)).font(.caption).foregroundStyle(Color.dMuted).lineLimit(1)
          }
        }
      }
    }
  }

  private func bars(_ stats: TripStats) -> some View {
    let top: Double = max(stats.bars.km.max() ?? 0, 0.1)
    return GeometryReader { proxy in
      HStack(alignment: .bottom, spacing: 2) {
        ForEach(stats.bars.km.indices, id: \.self) { i in
          let km: Double = stats.bars.km[i]
          RoundedRectangle(cornerRadius: 3, style: .continuous).fill(km > 0 ? Color.dAccent : Color.dBorder.opacity(0.5))
            .frame(height: max(3, proxy.size.height * CGFloat(km / top)))
        }
      }
      .frame(maxHeight: .infinity, alignment: .bottom)
    }
    .accessibilityHidden(true)
  }
}

// MARK: - The rest of DiaaTool

private struct WeatherWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    let data = session.homeData
    let brief: Row = data.overview.obj("weather"), full: Row = data.weather
    // The newer of the two.
    let now: Row = brief.isEmpty ? full.obj("now") : brief
    let place: String = brief.str("place").isEmpty ? full.str("place") : brief.str("place")
    let warm: Bool = ["sun", "partly"].contains(now.str("family"))
    WidgetCard(title: place.isEmpty ? "Weather" : place, symbol: "location.fill", tint: .dBlue, glow: warm ? .dAmber : .dBlue, page: .weather) {
      if now.isEmpty {
        WidgetNote(text: "The car has no weather yet.")
      } else {
        VStack(alignment: .leading, spacing: 8) {
          HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 0) {
              RollingText(text: Show.whole(now.num("temperature")) + "°", size: size == .large ? 46 : 34)
              Text(now.str("text")).font(.footnote.weight(.medium)).foregroundStyle(Color.dText).lineLimit(size == .small ? 2 : 1)
            }
            Spacer(minLength: 0)
            WeatherMark(family: now.str("family"), size: size == .large ? 42 : 30)
          }
          if size != .small { hours(full) }
          if size == .large { days(full) }
        }
      }
    }
    .modifier(WantsData(data: data, parts: size == .small ? [.overview] : [.overview, .weather]))
  }

  private func hours(_ full: Row) -> some View {
    let zone = TimeZone(identifier: full.str("zone")) ?? .current
    var style = Date.FormatStyle.dateTime.hour()
    style.timeZone = zone
    let soon: [Row] = full.rows("hours").filter { Words.date($0.int("at")) > Date().addingTimeInterval(-1800) }
    return HStack(spacing: 0) {
      ForEach(Array(soon.prefix(6).enumerated()), id: \.offset) { _, hour in
        VStack(spacing: 3) {
          Text(Words.date(hour.int("at")).formatted(style)).font(.caption2).foregroundStyle(Color.dMuted)
          WeatherMark(family: hour.str("family"), size: 15).frame(height: 18)
          Text(Show.whole(hour.num("temperature")) + "°").font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Color.dText)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
      }
    }
  }

  private func days(_ full: Row) -> some View {
    let days: [Row] = Array(full.rows("days").prefix(4))
    return VStack(spacing: 5) {
      ForEach(Array(days.enumerated()), id: \.offset) { _, day in
        HStack {
          Text(TripDay(day.str("day")).map { $0.date.formatted(.dateTime.weekday(.wide)) } ?? "").foregroundStyle(Color.dText)
          Spacer()
          WeatherMark(family: day.str("family"), size: 14)
          Text(Show.whole(day.num("min")) + "° – " + Show.whole(day.num("max")) + "°").monospacedDigit().foregroundStyle(Color.dMuted).frame(width: 78, alignment: .trailing)
        }
        .font(.footnote)
      }
    }
  }
}

private struct DiagnosticsWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    let overview: Row = session.homeData.overview
    let faults: Row = overview.obj("faults"), service: Row = overview.obj("service")
    let active: Int = faults.int("active"), warnings: Int = overview.int("warnings")
    let known: Bool = !faults.isEmpty || !service.isEmpty
    let bad: Bool = active + warnings > 0
    let tint: Color = !known ? .dMuted : bad ? .dDanger : .dSuccess
    WidgetCard(title: "Diagnostics", symbol: "stethoscope", tint: .dDanger, glow: bad ? .dDanger : nil, page: .health) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 10) {
          Image(systemName: !known ? "circle.dashed" : bad ? "exclamationmark.triangle.fill" : "checkmark.seal.fill").font(.title2).foregroundStyle(tint)
          Text(!known ? "Not read yet" : active > 0 ? Health.count(active, "fault", "faults") : warnings > 0 ? Health.count(warnings, "warning", "warnings") : "No fault")
            .font(.title3.weight(.bold)).foregroundStyle(Color.dText).lineLimit(1).minimumScaleFactor(0.7)
        }
        if let text = next(service) { Text(text).font(.footnote.weight(.medium)).foregroundStyle(Color.dMuted).lineLimit(2) }
        if faults.int("at") > 0 { AgeText(date: Words.date(faults.int("at")), prefix: size == .small ? "" : "Read ").font(.caption).foregroundStyle(Color.dMuted) }
        if size != .small, faults.int("pending") + faults.int("stored") > 0 {
          Text("\(faults.int("pending")) not confirmed, \(faults.int("stored")) stored").font(.caption).foregroundStyle(Color.dMuted)
        }
      }
    }
    .wants(session.homeData, .overview)
  }

  private func next(_ service: Row) -> String? {
    if let km = service.num("km") { return km < 0 ? "Service overdue" : "Service in \(Words.number(km, 0)) km" }
    if let days = service.num("days") { return days < 0 ? "Service overdue" : "Service in \(Show.whole(days)) days" }
    return nil
  }
}

private struct AutomationsWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    let rules: Row = session.homeData.overview.obj("automations")
    let trouble: Int = rules.int("failing") + rules.int("broken")
    let stopped: Bool = !rules.isEmpty && !rules.flag("active")
    WidgetCard(title: stopped ? "Automations stopped" : "Automations", symbol: "wand.and.stars", tint: .dPurple, glow: stopped ? .dWarning : nil, page: .automations) {
      if rules.isEmpty {
        WidgetNote(text: "Appears once the car was reached.")
      } else if size == .small {
        VStack(alignment: .leading, spacing: 4) {
          RollingText(text: "\(rules.int("ranToday"))", size: 32)
          Text("ran today").font(.footnote).foregroundStyle(Color.dMuted)
          Text(trouble > 0 ? Health.count(trouble, "problem", "problems") : "\(rules.int("on")) are on").font(.footnote.weight(.semibold)).foregroundStyle(trouble > 0 ? Color.dDanger : .dText)
        }
      } else {
        HStack(alignment: .top, spacing: 14) {
          VStack(alignment: .leading, spacing: 2) {
            RollingText(text: "\(rules.int("ranToday"))", size: 30)
            Text("ran today").font(.caption2).foregroundStyle(Color.dMuted)
            Text("\(rules.int("on")) on").font(.caption.weight(.semibold)).foregroundStyle(Color.dText)
          }
          VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(rules.rows("rows").prefix(3).enumerated()), id: \.offset) { _, row in
              let good: Bool = row.str("problem").isEmpty
              Label { Text(row.str("name")).foregroundStyle(Color.dText) } icon: {
                Image(systemName: good ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(good ? Color.dSuccess : .dDanger)
              }
              .font(.footnote).lineLimit(1)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
    .wants(session.homeData, .overview)
  }
}

private struct ThemeWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router
  @State private var working = false

  var body: some View {
    let item: Row = session.homeData.theme.obj("item")
    if item.isEmpty {
      WidgetCard(title: "Theme", symbol: "photo.on.rectangle.angled", tint: .dPurple, page: .themes) { WidgetNote(text: session.kind == .bluetooth ? "Comes with Wi-Fi." : "Appears once the car was reached over Wi-Fi.") }
        .wants(session.homeData, .theme)
    } else {
      let theme = CarTheme(item)
      Button { router.open(.themes) } label: {
        Color.clear.overlay { ThemePicture(theme: theme).id(theme.id) }
          .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 1) {
              Text(theme.name).font(.headline)
              Text("On the car's screen").font(.caption)
            }
            .foregroundStyle(.white).shadow(color: .black.opacity(0.6), radius: 4).padding(14)
          }
          .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
      }
      .buttonStyle(PressableStyle(scale: 0.98))
      .overlay(alignment: .topTrailing) {
        if session.can("themes") {
          Button("Next theme", systemImage: "forward.fill") { next() }.labelStyle(.iconOnly).font(.subheadline.weight(.bold)).foregroundStyle(.white)
            .frame(width: 42, height: 42).glass(Circle()).padding(9).disabled(working).shimmer(working, radius: 21)
        }
      }
      .environment(\.colorScheme, .dark)
      .wants(session.homeData, .theme)
    }
  }

  private func next() {
    Haptic.tap()
    working = true
    Task { @MainActor in
      defer { working = false }
      do {
        let answer = try await session.request("themes.next")
        session.homeData.chose(theme: answer.str("selected"))
      } catch { session.toast(error.localizedDescription, .error) }
    }
  }
}

private struct LogsWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session

  var body: some View {
    let items: [LogItem] = session.homeData.log.map(LogItem.init)
    WidgetCard(title: "Activity", symbol: "list.bullet.rectangle.fill", tint: .dMuted, page: .logs) {
      if items.isEmpty {
        WidgetNote(text: session.kind == .bluetooth ? "Comes with Wi-Fi." : "Appears once the car was reached over Wi-Fi.")
      } else {
        VStack(alignment: .leading, spacing: 9) {
          ForEach(Array(items.prefix(size == .large ? 6 : 3).enumerated()), id: \.offset) { _, item in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
              Image(systemName: item.level.symbol).font(.caption).foregroundStyle(item.level.tint)
              Text(item.text).font(.footnote).foregroundStyle(Color.dText).lineLimit(size == .large ? 2 : 1)
              Spacer(minLength: 4)
              if let date = item.date { Text(date.formatted(date: .omitted, time: .shortened)).font(.caption2).monospacedDigit().foregroundStyle(Color.dMuted) }
            }
          }
        }
      }
    }
    .wants(session.homeData, .log)
  }
}

// MARK: - Things to do

/// A widget that does one thing: a large symbol, a word, and why it cannot when it cannot.
private struct ActionFace: View {
  let title: String
  let note: String
  let symbol: String
  let tint: Color
  let why: String
  let size: WidgetSize

  var body: some View {
    let layout = size == .small ? AnyLayout(VStackLayout(alignment: .leading, spacing: 9)) : AnyLayout(HStackLayout(spacing: 16))
    layout {
      Image(systemName: symbol).font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
        .frame(width: 58, height: 58)
        .background(Circle().fill((why.isEmpty ? tint : Color(rgb: 0x5D7480)).gradient))
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(size == .small ? .subheadline.weight(.bold) : .headline).foregroundStyle(Color.dText).lineLimit(2)
        Text(why.isEmpty ? note : why).font(.caption).foregroundStyle(why.isEmpty ? Color.dMuted : .dWarning).lineLimit(size == .small ? 3 : 4)
      }
      .minimumScaleFactor(0.8)
      .multilineTextAlignment(.leading)
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: size == .small ? .topLeading : .leading)
  }
}

private struct TalkWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router

  var body: some View {
    let why: String = hindrance("talk", session)
    Button { router.open(.talk) } label: {
      WidgetCard(title: "", symbol: "", glow: why.isEmpty ? .dWarning : nil) {
        ActionFace(title: "Speak outside", note: "Your voice on the car's outside speaker", symbol: "megaphone.fill", tint: Page.talk.vivid, why: why, size: size)
      }
    }
    .buttonStyle(PressableStyle(scale: 0.97))
    .disabled(!router.shows(.talk) || (session.online && !session.offers("talk")))
    .accessibilityElement(children: .combine)
  }
}

private struct SoundsWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let why: String = hindrance("sounds", session)
    // Large words need a row each.
    let most: Int = (size == .large ? 10 : 4) / (type >= .xxLarge ? 2 : 1)
    let sounds: [QuickSound] = QuickSounds.shared.shown(session)
    WidgetCard(title: "", symbol: "") {
      VStack(alignment: .leading, spacing: 9) {
        HStack {
          CardTitle(title: "Sounds outside", systemImage: "speaker.wave.3.fill", tint: .dWarning)
          Spacer(minLength: 0)
          if router.shows(.sounds) { Button("All") { router.open(.sounds) }.font(.footnote.weight(.semibold)) }
        }
        if !why.isEmpty {
          WidgetNote(text: why)
        } else if sounds.isEmpty {
          WidgetNote(text: "Tap All to choose sounds for here.")
        } else {
          QuickSoundsRow(sounds: Array(sounds.prefix(most)))
        }
      }
    }
    .task(id: session.can("sounds")) { await QuickSounds.shared.load(session) }
  }
}

private struct LiveWidget: View {
  let cameras: Bool
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router

  var body: some View {
    let why: String = hindrance(cameras ? "cameras" : "screen", session)
    let live = LiveModel.shared
    let still: UIImage? = cameras ? live.cameras.lazy.compactMap { live.stills[$0.id] }.first : nil
    Button {
      router.camera = cameras
      router.open(.live)
    } label: {
      if let still {
        Color.clear.overlay { Image(uiImage: still).resizable().scaledToFill() }
          .overlay(alignment: .bottomLeading) {
            Label("Cameras", systemImage: "video.fill").font(.footnote.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 7)
              .glass(Capsule()).environment(\.colorScheme, .dark).padding(9)
          }
          .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
      } else {
        WidgetCard(title: "", symbol: "", glow: why.isEmpty ? .dPurple : nil) {
          ActionFace(
            title: cameras ? "Cameras" : "Car screen", note: cameras ? "Around the car and inside" : "See and control it", symbol: cameras ? "video.fill" : "play.rectangle.fill",
            tint: Page.live.vivid, why: why, size: .small)
        }
      }
    }
    .buttonStyle(PressableStyle(scale: 0.97))
    .disabled(!router.shows(.live))
    .accessibilityElement(children: .combine)
  }
}

private struct SendWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router
  @State private var typing = false

  var body: some View {
    let sent: PlaceModel.Sent? = session.places.last
    WidgetCard(title: size == .small ? "Send" : "Send a place or text", symbol: "paperplane.fill", tint: .dDanger) {
      VStack(alignment: .leading, spacing: 10) {
        FlowLayout(spacing: 8) {
          PasteButton(payloadType: PastedText.self) { items in
            let text = items.first?.text ?? ""
            Task { @MainActor in CarText.send(text, session) }
          }
          .buttonBorderShape(.capsule).tint(Color.dAccent).labelStyle(.titleAndIcon)
          .accessibilityLabel("Paste and send to the car")
          if size == .small {
            Button("Place", systemImage: "magnifyingglass") { router.open(.destination) }.buttonStyle(PillButtonStyle())
          } else {
            Button("Type", systemImage: "keyboard") { typing = true }.buttonStyle(PillButtonStyle())
            if router.shows(.destination) { Button("Find", systemImage: "magnifyingglass") { router.open(.destination) }.buttonStyle(PillButtonStyle()) }
          }
        }
        if let sent, size != .small || !sent.state.over {
          SentPlace(sent: sent, compact: true)
        } else if size != .small {
          Text("A map link or coordinates open on the car at once; other text lands on its clipboard.").font(.caption).foregroundStyle(Color.dMuted).lineLimit(3)
        }
        if size == .large { recents }
      }
    }
    .tellsOfPlaces()
    .sheet(isPresented: $typing) { TypeToCar() }
  }

  @ViewBuilder private var recents: some View {
    let places: [Destination] = Array(DestinationModel.shared.recents.prefix(4))
    VStack(spacing: 0) {
      ForEach(places) { place in
        Button {
          Haptic.tap()
          session.places.send(lat: place.lat, lon: place.lon, name: place.name)
        } label: {
          HStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath").foregroundStyle(Color.dAccent).frame(width: 22)
            Text(place.name).foregroundStyle(Color.dText).lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "paperplane").foregroundStyle(Color.dMuted)
          }
          .font(.subheadline).padding(.vertical, 8).contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98))
      }
    }
  }
}

/// Text for the car: a location opens on its map, everything else goes to its clipboard.
@MainActor enum CarText {
  static func send(_ text: String, _ session: Session) {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    Haptic.tap()
    if MapLink.isPlace(text), !session.online || session.offers("location") {
      session.places.send(text: text)
    } else if let car = session.car?.id, text.utf8.count <= CompanionClient.maxText {
      session.companion.sendClipboard(text, car: car)
      session.toast(session.online ? "Sent to the car's clipboard" : "Goes out as soon as the car is connected", session.online ? .success : .info)
    } else {
      session.toast("Up to 8 KB of text can be sent", .warning)
    }
  }
}

private struct TypeToCar: View {
  @Environment(Session.self) private var session
  @Environment(\.dismiss) private var dismiss
  @State private var text = ""
  @FocusState private var typing: Bool

  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 14) {
        TextField("Text, a map link or coordinates", text: $text, axis: .vertical).lineLimit(3...10).focused($typing).fieldSurface()
        InfoNote(text: MapLink.isPlace(text) ? "This opens on the car's map." : "This lands on the car's clipboard.", symbol: MapLink.isPlace(text) ? "map" : "doc.on.clipboard")
        Spacer(minLength: 0)
      }
      .padding(18)
      .background(Color.dBackground.ignoresSafeArea())
      .navigationTitle("Send to the car")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Send") {
            CarText.send(text, session)
            dismiss()
          }
          .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
    .presentationDetents([.medium, .large])
    .environment(\.nested, false)
    .onAppear { typing = true }
  }
}

private struct FilesWidget: View {
  let size: WidgetSize
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router
  @State private var media: PhotosPickerItem?
  @State private var preparing = false

  var body: some View {
    let why: String = hindrance("files", session)
    let progress: Double? = session.companion.progress
    WidgetCard(title: "Photos and files", symbol: "arrow.up.circle.fill", tint: .dBlue) {
      if !why.isEmpty {
        WidgetNote(text: why)
      } else if let progress {
        HStack(spacing: 12) {
          RingGauge(value: progress, tint: .dAccent, lineWidth: 6) { Text("\(Int(progress * 100))").font(.footnote.weight(.bold)).monospacedDigit() }.frame(width: 62, height: 62)
          if size != .small { Text(session.companion.message).font(.footnote).foregroundStyle(Color.dText).lineLimit(2) }
        }
        .frame(maxHeight: .infinity)
      } else {
        FlowLayout(spacing: 8) {
          PhotosPicker(selection: $media, matching: .any(of: [.images, .videos])) { Label("Photo", systemImage: "photo.fill") }.buttonStyle(PillButtonStyle(prominent: true))
          Button("Files", systemImage: "folder.fill") { router.open(.share) }.buttonStyle(PillButtonStyle())
        }
        .disabled(preparing).shimmer(preparing)
      }
    }
    .onChange(of: media) { _, item in
      guard let item else { return }
      media = nil
      preparing = true
      Task { @MainActor in
        defer { preparing = false }
        do {
          if let picked = try await item.loadTransferable(type: PickedMedia.self) { session.companion.upload(picked.url, apk: false, downloads: false) }
        } catch { session.toast(error.localizedDescription, .error) }
      }
    }
  }
}

private struct PageWidget: View {
  let page: Page
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router

  var body: some View {
    Button { router.open(page) } label: {
      WidgetCard(title: "", symbol: "", glow: page.tint) {
        VStack(alignment: .leading, spacing: 10) {
          Image(systemName: page.symbol).font(.system(size: 21, weight: .semibold)).foregroundStyle(.white).frame(width: 50, height: 50)
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(page.vivid.gradient))
          Spacer(minLength: 0)
          Text(page.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText).lineLimit(2).multilineTextAlignment(.leading)
          if !router.shows(page) { Text("Needs Wi-Fi").font(.caption2).foregroundStyle(Color.dWarning) }
        }
      }
    }
    .buttonStyle(PressableStyle())
    .disabled(!router.shows(page))
    .accessibilityElement(children: .combine)
  }
}
