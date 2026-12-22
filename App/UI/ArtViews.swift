import SwiftUI

// One native picture for every `art` the car knows. Readings glide with springs; what keeps moving (a fan,
// flowing energy, a charge) runs in `Ambient`, only while it is on screen and the value calls for it.

/// The picture of a status item. `large` is the detail sheet.
struct ArtView: View {
  let item: PanelItem
  var large: Bool = false

  static let known: Set<String> = [
    "energy_flow", "car", "tyres", "battery", "fuel", "speed", "gear", "climate", "lights", "parking",
    "belts", "power", "seats", "range", "air", "slope", "pedals", "level", "dial",
  ]
  /// Pictures that need the full width of a phone.
  static let wide: Set<String> = [
    "energy_flow", "car", "battery", "gear", "climate", "lights", "seats", "range", "tyres", "parking",
  ]

  static func height(_ art: String) -> CGFloat {
    switch art {
    case "car", "tyres", "parking": return 250
    case "energy_flow", "lights": return 172
    case "gear": return 76
    case "range": return 104
    case "battery", "climate", "seats": return 118
    default: return 132
    }
  }

  var body: some View {
    switch item.art {
    case "energy_flow": EnergyFlowArt(item: item)
    case "car": CarView(pose: CarPose(car: item))
    case "tyres": TyresArt(item: item)
    case "battery": BatteryArt(item: item)
    case "fuel": FuelArt(item: item, moving: large)
    case "speed": SpeedArt(item: item)
    case "gear": GearArt(gear: Int(item.live["gear"] ?? 0))
    case "climate": ClimateArt(item: item)
    case "lights": LightsArt(item: item)
    case "parking": ParkingArt(item: item)
    case "belts": BeltsArt(item: item)
    case "power": PowerArt(item: item)
    case "seats": SeatsArt(item: item)
    case "range": RangeArt(item: item)
    case "air": AirArt(item: item)
    case "slope": SlopeArt(item: item)
    case "pedals": PedalsArt(item: item)
    case "level": LevelArt(item: item, moving: large)
    default: DialArt(item: item)
    }
  }
}

extension PanelItem {
  /// A part's reading, else the item's own value in its unit.
  func part(_ key: String) -> Double? {
    if let v = live[key] { return v }
    guard let value else { return nil }
    return Double(value) / pow(10, Double(decimals))
  }
}

enum Show {
  /// To one decimal place, without ".0"; "–" when there is no reading.
  static func number(_ v: Double?) -> String {
    guard let v, v.isFinite else { return "–" }
    let tenths: Double = (v * 10).rounded() / 10
    return tenths == tenths.rounded() ? String(Int(tenths)) : String(format: "%.1f", tenths)
  }
  static func whole(_ v: Double?) -> String {
    guard let v, v.isFinite else { return "–" }
    return String(Int(v.rounded()))
  }
  static func percent(_ v: Double?) -> String { v == nil ? "–" : whole(v) + "%" }
  static func duration(hours: Int?, minutes: Int?) -> String? {
    guard let hours, let minutes, hours >= 0, hours < 255, minutes >= 0, minutes < 60 else { return nil }
    if hours == 0 && minutes == 0 { return nil }
    return hours > 0 ? "\(hours) h \(minutes) min" : "\(minutes) min"
  }
}

/// A number that rolls to its next value.
struct RollingText: View {
  let text: String
  var size: CGFloat = 28
  var weight: Font.Weight = .bold
  var color: Color = .dText
  /// Grows with the text size of the system, as far as the pictures around it have room.
  @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
  var body: some View {
    Text(text)
      .font(.system(size: size * min(1.3, max(0.9, scale)), weight: weight, design: .rounded))
      .monospacedDigit()
      .foregroundStyle(color)
      .contentTransition(.numericText())
      .lineLimit(1)
      .minimumScaleFactor(0.5)
      .animation(.dSmooth, value: text)
  }
}

// MARK: - Energy flow

private struct EnergyRoutes: Equatable {
  /// engine→wheels, engine→battery, engine→motor, battery↔motor, motor↔wheels, engine idling
  let ew: Int, eb: Int, em: Int, bm: Int, mw: Int, idle: Bool

  private static let table: [[Int]] = [
    [0, 0, 0, 0, 0, 0], [0, 0, 0, 1, 1, 0], [0, 0, 0, 1, 1, 0], [0, 0, 0, 1, 1, 0], [0, 0, 0, -1, -1, 0],
    [0, 0, 0, -1, -1, 0], [0, 0, 0, -1, -1, 0], [1, 0, 0, 1, 1, 0], [1, 0, 0, 1, 1, 0],
    [1, 0, 0, 1, 1, 0], [0, 0, 1, 0, 1, 0], [1, 1, 0, -1, -1, 0], [1, 1, 0, 0, 0, 0],
    [1, 0, 0, -1, -1, 0], [0, 1, 0, -1, -1, 0], [0, 1, 0, -1, -1, 0], [0, 1, 0, -1, -1, 0],
    [1, 0, 0, 0, 0, 0], [0, 1, 0, 0, 0, 0], [0, 0, 1, 1, 1, 0], [1, 1, 0, 0, 0, 0], [1, 1, 0, 1, 1, 0],
    [1, 1, 0, -1, -1, 0], [0, 0, 0, 0, 0, 1], [0, 0, 0, 1, 1, 1], [0, 0, 0, 1, 1, 1],
    [0, 0, 0, 1, 1, 1], [0, 0, 0, -1, -1, 1], [0, 0, 0, -1, -1, 1], [0, 0, 0, -1, -1, 1],
    [0, 0, 1, 1, 1, 0], [0, 1, 0, 1, 1, 0], [0, 1, 1, 0, 1, 0], [0, 1, 1, 1, 1, 0],
  ]

  init(state: Int) {
    let row = Self.table[Self.table.indices.contains(state) ? state : 0]
    ew = row[0]
    eb = row[1]
    em = row[2]
    bm = row[3]
    mw = row[4]
    idle = row[5] == 1
  }

  var flowing: Bool { ew != 0 || eb != 0 || em != 0 || bm != 0 || mw != 0 }
  var engine: Bool { ew != 0 || eb != 0 || em != 0 || idle }
  var drive: Color { mw < 0 ? .dRegen : .dElectric }
  var charge: Color { bm < 0 ? .dRegen : .dElectric }
}

struct EnergyFlowArt: View {
  let item: PanelItem

  var body: some View {
    let routes = EnergyRoutes(state: Int(item.part("state") ?? 0))
    GeometryReader { proxy in
      EnergyScene(routes: routes, size: proxy.size)
    }
    .environment(\.layoutDirection, .leftToRight)
  }
}

private struct EnergyScene: View {
  let routes: EnergyRoutes
  let size: CGSize

  private var node: CGFloat { min(size.height * 0.36, size.width * 0.19, 74) }
  private func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
    let inset: CGFloat = node / 2 + 2
    return CGPoint(
      x: inset + (size.width - inset * 2) * x, y: inset + (size.height - inset * 2) * y)
  }

  var body: some View {
    let engine = at(0.33, 0)
    let battery = at(0, 1)
    let motor = at(0.62, 1)
    let wheels = at(1, 0.38)
    ZStack {
      Ambient(active: routes.flowing) { time in
        Canvas { context, _ in
          let phase: Double = (time / 1.3).truncatingRemainder(dividingBy: 1)
          link(context, engine, wheels, routes.ew, .dEngine, phase)
          link(context, engine, battery, routes.eb, .dEngine, phase)
          link(context, engine, motor, routes.em, .dEngine, phase)
          link(context, battery, motor, routes.bm, routes.charge, phase)
          link(context, motor, wheels, routes.mw, routes.drive, phase)
        }
      }
      EnergyNode(symbol: "engine.combustion.fill", size: node, tint: routes.engine ? .dEngine : nil)
        .position(engine)
      EnergyNode(symbol: "minus.plus.batteryblock.fill", size: node, tint: batteryTint)
        .position(battery)
      EnergyNode(symbol: "bolt.fill", size: node, tint: motorTint).position(motor)
      EnergyNode(symbol: "car.side.fill", size: node, tint: wheelTint).position(wheels)
    }
    .animation(.dSmooth, value: routes)
  }

  private var batteryTint: Color? {
    if routes.bm != 0 { return routes.charge }
    return routes.eb != 0 ? .dEngine : nil
  }
  private var motorTint: Color? {
    if routes.mw != 0 { return routes.drive }
    if routes.em != 0 { return .dEngine }
    return routes.bm != 0 ? routes.charge : nil
  }
  private var wheelTint: Color? {
    if routes.mw != 0 { return routes.drive }
    return routes.ew != 0 ? .dEngine : nil
  }

  private func link(
    _ c: GraphicsContext, _ a: CGPoint, _ b: CGPoint, _ dir: Int, _ color: Color, _ phase: Double
  ) {
    let length: CGFloat = hypot(b.x - a.x, b.y - a.y)
    guard length > node * 1.2 else { return }
    let cut: CGFloat = (node / 2 + 5) / length
    func point(_ f: CGFloat) -> CGPoint {
      let g: CGFloat = cut + (1 - cut * 2) * f
      return CGPoint(x: a.x + (b.x - a.x) * g, y: a.y + (b.y - a.y) * g)
    }
    var line = Path()
    line.move(to: point(0))
    line.addLine(to: point(1))
    let width: CGFloat = max(3, node * 0.09)
    let style = StrokeStyle(lineWidth: width, lineCap: .round)
    c.stroke(line, with: .color(dir == 0 ? Color.dMuted.opacity(0.18) : color.opacity(0.3)), style: style)
    guard dir != 0 else { return }
    let dots: Int = max(2, min(6, Int(length / 26)))
    for i in 0..<dots {
      var f = (phase + Double(i) / Double(dots)).truncatingRemainder(dividingBy: 1)
      if dir < 0 { f = 1 - f }
      let p = point(f)
      let r: CGFloat = width * 0.85
      let glow = CGRect(x: p.x - r * 2.2, y: p.y - r * 2.2, width: r * 4.4, height: r * 4.4)
      let fade: Double = min(1, sin(f * .pi) * 2.5)
      c.fill(
        Path(ellipseIn: glow),
        with: .radialGradient(
          Gradient(colors: [color.opacity(0.5 * fade), color.opacity(0)]), center: p, startRadius: 0,
          endRadius: r * 2.2))
      c.fill(
        Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
        with: .color(color.opacity(fade)))
    }
  }
}

private struct EnergyNode: View {
  let symbol: String
  let size: CGFloat
  let tint: Color?
  var body: some View {
    Image(systemName: symbol)
      .font(.system(size: size * 0.4, weight: .semibold))
      .foregroundStyle(tint ?? Color.dMuted.opacity(0.7))
      .frame(width: size, height: size)
      .background(Circle().fill((tint ?? Color.dMuted).opacity(tint == nil ? 0.10 : 0.18)))
      .overlay(Circle().strokeBorder((tint ?? Color.dMuted).opacity(tint == nil ? 0.15 : 0.6), lineWidth: 1.5))
  }
}

// MARK: - Tyres

struct TyresArt: View {
  let item: PanelItem

  static func tone(_ kpa: Double?) -> Color {
    guard let kpa else { return .dMuted }
    if kpa < 200 || kpa > 300 { return .dRed }
    if kpa < 220 || kpa > 280 { return .dAmber }
    return .dSuccess
  }

  var body: some View {
    let live = item.live
    HStack(spacing: 6) {
      column(live, "fl", "rl", .trailing)
      CarView(pose: CarPose(), muted: true, showLock: false)
        .overlay { TyreMarks(live: live) }
      column(live, "fr", "rr", .leading)
    }
    .environment(\.layoutDirection, .leftToRight)
  }

  private func column(_ live: [String: Double], _ front: String, _ rear: String, _ edge: HorizontalAlignment)
    -> some View
  {
    VStack {
      Spacer(minLength: 0)
      label(live, front, edge)
      Spacer(minLength: 0)
      Spacer(minLength: 0)
      label(live, rear, edge)
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, alignment: Alignment(horizontal: edge, vertical: .center))
  }

  private func label(_ live: [String: Double], _ place: String, _ edge: HorizontalAlignment) -> some View {
    let kpa: Double? = live["p_" + place]
    let tone: Color = Self.tone(kpa)
    let fine: Bool = kpa == nil || tone == .dSuccess
    return VStack(alignment: edge, spacing: 1) {
      HStack(alignment: .firstTextBaseline, spacing: 3) {
        RollingText(text: Show.whole(kpa), size: 24, color: fine ? .dText : tone)
        Text("kPa").font(.caption2).foregroundStyle(Color.dMuted)
      }
      if let t = live["t_" + place] {
        Text(Show.whole(t) + " °C").font(.caption.monospacedDigit()).foregroundStyle(Color.dMuted)
      }
    }
  }
}

private struct TyreMarks: View {
  let live: [String: Double]
  var body: some View {
    GeometryReader { proxy in
      let k: CGFloat = proxy.size.height / 232
      ForEach(0..<4, id: \.self) { i in
        let tone: Color = TyresArt.tone(live["p_" + CarPose.wheels[i]])
        TyreMark(tone: tone, alarming: tone == .dRed)
          .frame(width: 11 * k, height: 31 * k)
          .position(
            x: proxy.size.width / 2 + (i % 2 == 0 ? -46 : 46) * k, y: (i < 2 ? 49.5 : 175.5) * k)
      }
    }
  }
}

private struct TyreMark: View {
  let tone: Color
  let alarming: Bool
  @Environment(\.accessibilityReduceMotion) private var reduce
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
    shape.fill(tone)
      .animation(.dSmooth, value: tone)
      .background {
        if alarming && !reduce {
          shape.fill(tone).phaseAnimator([false, true]) { view, wide in
            view.scaleEffect(wide ? 2.2 : 1).opacity(wide ? 0 : 0.6)
          } animation: { wide in
            wide ? .easeOut(duration: 1.0) : .linear(duration: 0.01)
          }
        }
      }
  }
}

// MARK: - Battery and fuel

struct BatteryArt: View {
  let item: PanelItem

  static func tone(_ level: Double?, charging: Bool) -> Color {
    guard let level else { return .dMuted }
    if charging { return .dElectric }
    return level < 15 ? .dRed : level < 30 ? .dAmber : .dSuccess
  }

  var body: some View {
    let live = item.live
    let level: Double? = live["level"] ?? item.part("level")
    let charging: Bool = live["charging"] == 1
    VStack(spacing: 10) {
      BatteryBar(level: level.map { $0 / 100 }, charging: charging, tint: Self.tone(level, charging: charging))
        .frame(maxHeight: 62)
      HStack(alignment: .firstTextBaseline) {
        RollingText(text: Show.percent(level), size: 26)
        if charging {
          Image(systemName: "bolt.fill").foregroundStyle(Color.dElectric).font(.subheadline)
            .transition(.dMorph)
        }
        Spacer(minLength: 8)
        Text(caption(live, charging: charging))
          .font(.subheadline.monospacedDigit()).foregroundStyle(Color.dMuted)
          .contentTransition(.numericText())
          .lineLimit(1).minimumScaleFactor(0.7)
      }
      .animation(.dSmooth, value: charging)
    }
  }

  private func caption(_ live: [String: Double], charging: Bool) -> String {
    if charging {
      let time = Show.duration(hours: live["hours"].map { Int($0) }, minutes: live["minutes"].map { Int($0) })
      return time.map { "Full in " + $0 } ?? "Charging"
    }
    return live["range"].map { Show.whole($0) + " km" } ?? ""
  }
}

struct BatteryBar: View {
  let level: Double?
  let charging: Bool
  let tint: Color

  var body: some View {
    HStack(spacing: 3) {
      GeometryReader { proxy in
        let radius: CGFloat = min(14, proxy.size.height * 0.28)
        let inner = RoundedRectangle(cornerRadius: max(3, radius - 4), style: .continuous)
        let width: CGFloat = max(0, proxy.size.width - 8)
        ZStack(alignment: .leading) {
          RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(Color.dText.opacity(0.4), lineWidth: 2)
          inner.fill(tint.opacity(0.12)).padding(4)
          inner.fill(LinearGradient(colors: [tint.opacity(0.75), tint], startPoint: .leading, endPoint: .trailing))
            .overlay { if charging { ChargeSweep().clipShape(inner) } }
            .frame(width: max(level == nil ? 0 : 6, width * min(1, max(0, level ?? 0))))
            .padding(.vertical, 4)
            .offset(x: 4)
        }
      }
      Capsule().fill(Color.dText.opacity(0.4)).frame(width: 4, height: 18)
    }
    .animation(.dGentle, value: level)
    .animation(.dSmooth, value: tint)
    .accessibilityHidden(true)
  }
}

private struct ChargeSweep: View {
  var body: some View {
    Ambient(active: true) { time in
      Canvas { context, size in
        let f: Double = (time / 1.8).truncatingRemainder(dividingBy: 1)
        let band: CGFloat = max(40, size.width * 0.35)
        let x: CGFloat = -band + (size.width + band) * f
        let rect = CGRect(x: x, y: 0, width: band, height: size.height)
        let light = Gradient(colors: [.white.opacity(0), .white.opacity(0.45), .white.opacity(0)])
        context.fill(
          Path(rect),
          with: .linearGradient(
            light, startPoint: CGPoint(x: rect.minX, y: 0), endPoint: CGPoint(x: rect.maxX, y: 0)))
      }
    }
  }
}

private struct Tank: View {
  let level: Double?
  let tint: Color
  let moving: Bool
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    ZStack {
      shape.fill(tint.opacity(0.12))
      WaveFill(level: level ?? 0, tint: tint, moving: moving).clipShape(shape)
      shape.strokeBorder(Color.dText.opacity(0.4), lineWidth: 2)
    }
  }
}

struct FuelArt: View {
  let item: PanelItem
  var moving: Bool = false
  var body: some View {
    let level: Double? = item.live["level"] ?? item.part("level")
    let tone: Color = level.map { $0 < 12 ? .dRed : $0 < 25 ? .dAmber : .dEngine } ?? .dMuted
    HStack(spacing: 14) {
      Tank(level: level.map { $0 / 100 }, tint: tone, moving: moving)
        .aspectRatio(0.62, contentMode: .fit)
        .overlay(alignment: .top) {
          Image(systemName: "fuelpump.fill").font(.footnote.weight(.bold))
            .foregroundStyle(Color.dText.opacity(0.55)).padding(.top, 10)
        }
      VStack(alignment: .leading, spacing: 2) {
        RollingText(text: Show.percent(level), size: 26)
        if let range = item.live["range"] {
          Text(Show.whole(range) + " km").font(.subheadline.monospacedDigit())
            .foregroundStyle(Color.dMuted).contentTransition(.numericText())
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

struct LevelArt: View {
  let item: PanelItem
  var moving: Bool = false
  var body: some View {
    let tint = Color.item(item.color)
    HStack(spacing: 14) {
      Tank(level: item.value == nil && item.live["value"] == nil ? nil : item.span("value"), tint: tint, moving: moving)
        .aspectRatio(0.55, contentMode: .fit)
      RollingText(text: item.text, size: 26).frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

extension PanelItem {
  /// Where a part's reading lies between min and max.
  func span(_ key: String) -> Double {
    guard let v = part(key) else { return 0 }
    let scale: Double = pow(10, Double(decimals))
    let low = Double(min) / scale
    let high: Double = max > min ? Double(max) / scale : low + 100
    return Swift.min(1, Swift.max(0, (v - low) / (high - low)))
  }
}

// MARK: - Meters

private struct MeterArc: Shape {
  var from: Double
  var to: Double
  var animatableData: AnimatablePair<Double, Double> {
    get { AnimatablePair(from, to) }
    set {
      from = newValue.first
      to = newValue.second
    }
  }
  func path(in rect: CGRect) -> Path {
    var p = Path()
    guard abs(to - from) > 0.0005 else { return p }
    let r: CGFloat = min(rect.width, rect.height) / 2
    p.addArc(
      center: CGPoint(x: rect.midX, y: rect.midY), radius: r, startAngle: .degrees(min(from, to)),
      endAngle: .degrees(max(from, to)), clockwise: false)
    return p
  }
}

private struct MeterTicks: Shape {
  let count: Int
  func path(in rect: CGRect) -> Path {
    var p = Path()
    guard count > 0 && count <= 40 else { return p }
    let r: CGFloat = min(rect.width, rect.height) / 2
    for i in 0...count {
      let a: Double = (135 + 270 * Double(i) / Double(count)) * .pi / 180
      let inner: CGFloat = r - (i % 2 == 0 ? 8 : 5)
      p.move(to: CGPoint(x: rect.midX + cos(a) * r, y: rect.midY + sin(a) * r))
      p.addLine(to: CGPoint(x: rect.midX + cos(a) * inner, y: rect.midY + sin(a) * inner))
    }
    return p
  }
}

/// A 270° meter with a needle.
struct Meter: View {
  let fraction: Double?
  let text: String
  let unit: String
  let tint: Color
  var ticks: Int = 9

  var body: some View {
    GeometryReader { proxy in
      let side: CGFloat = min(proxy.size.width, proxy.size.height * 1.14)
      let line: CGFloat = max(6, side * 0.065)
      let f: Double = fraction ?? 0
      ZStack {
        MeterArc(from: 135, to: 405).stroke(
          Color.dMuted.opacity(0.18), style: StrokeStyle(lineWidth: line, lineCap: .round))
        MeterArc(from: 135, to: 135 + 270 * f).stroke(
          AngularGradient(
            colors: [tint.opacity(0.55), tint], center: .center, startAngle: .degrees(135),
            endAngle: .degrees(135 + max(1, 270 * f))),
          style: StrokeStyle(lineWidth: line, lineCap: .round))
        MeterTicks(count: ticks).stroke(Color.dMuted.opacity(0.5), lineWidth: 1).padding(line * 1.1)
        needle(side: side, line: line, f: f).opacity(fraction == nil ? 0 : 1)
        VStack(spacing: -2) {
          RollingText(text: text, size: side * 0.2)
          Text(unit).font(.system(size: max(10, side * 0.075), weight: .medium)).foregroundStyle(Color.dMuted)
        }
        .frame(width: side * 0.56)
        .offset(y: side * 0.27)
      }
      .padding(line / 2)
      .frame(width: side, height: side)
      .position(x: proxy.size.width / 2, y: side / 2)
      .animation(.dSmooth, value: f)
    }
    .environment(\.layoutDirection, .leftToRight)
  }

  private func needle(side: CGFloat, line: CGFloat, f: Double) -> some View {
    ZStack {
      Capsule().fill(Color.dText).frame(width: side * 0.3, height: 3)
        .offset(x: side * 0.13)
        .rotationEffect(.degrees(135 + 270 * f))
      Circle().fill(Color.dText).frame(width: line, height: line)
    }
  }
}

struct SpeedArt: View {
  let item: PanelItem
  var body: some View {
    let v: Double? = item.live["speed"] ?? item.part("speed")
    let top: Double = item.max > 20 ? Double(item.max) : 180
    Meter(
      fraction: v.map { Swift.min(1, Swift.max(0, $0 / top)) }, text: Show.whole(v), unit: "km/h",
      tint: .item(item.color), ticks: Int(top / 20))
  }
}

struct DialArt: View {
  let item: PanelItem
  var body: some View {
    let v: Double? = item.part("value")
    Meter(
      fraction: v == nil ? nil : item.span("value"), text: Show.number(v), unit: item.unit,
      tint: .item(item.color), ticks: 10)
  }
}

struct PowerArt: View {
  let item: PanelItem

  static func kilowatts(_ item: PanelItem) -> Double? {
    if let power = item.live["power"] { return power }
    if let volt = item.live["volt"], let amp = item.live["amp"] { return volt * amp / 1000 }
    return nil
  }

  var body: some View {
    let kw: Double? = Self.kilowatts(item)
    let top: Double = item.max > 0 ? Double(item.max) : 150
    let f: Double = Swift.min(1, Swift.max(-1, (kw ?? 0) / top))
    // Small powers matter most: a square root opens up the start of the scale.
    let bend: Double = f < 0 ? -(-f).squareRoot() : f.squareRoot()
    let shown: String = kw.map { abs($0) < 10 ? Show.number($0) : Show.whole($0) } ?? "–"
    GeometryReader { proxy in
      let side: CGFloat = Swift.min(proxy.size.width, proxy.size.height * 1.62)
      let line: CGFloat = Swift.max(8, side * 0.075)
      ZStack {
        MeterArc(from: 180, to: 360).stroke(
          Color.dMuted.opacity(0.18), style: StrokeStyle(lineWidth: line, lineCap: .round))
        MeterArc(from: 270, to: 270 + 90 * bend).stroke(
          f < 0 ? Color.dRegen : Color.dElectric, style: StrokeStyle(lineWidth: line, lineCap: .round))
        Capsule().fill(Color.dText.opacity(0.6)).frame(width: 2, height: line * 1.5)
          .offset(y: -(side - line) / 2)
        VStack(spacing: 0) {
          RollingText(text: shown, size: side * 0.2)
          Text(kw.map { $0 < -0.05 } == true ? "kW into the battery" : "kW")
            .font(.system(size: Swift.max(10, side * 0.07))).foregroundStyle(Color.dMuted)
        }
        .offset(y: -side * 0.1)
      }
      .padding(line / 2)
      .frame(width: side, height: side)
      .position(x: proxy.size.width / 2, y: side / 2 + Swift.max(0, (proxy.size.height - side * 0.58) / 2))
      .animation(.dSmooth, value: bend)
    }
    .environment(\.layoutDirection, .leftToRight)
  }
}

// MARK: - Gear

struct GearArt: View {
  let gear: Int
  private static let letters = ["P", "R", "N", "D"]
  private static let tints: [Color] = [.dAccent, .dRed, .dAmber, .dSuccess]

  var body: some View {
    GeometryReader { proxy in
      let slot: CGFloat = min(proxy.size.width / 4, 92)
      let height: CGFloat = min(proxy.size.height, 64)
      let known: Bool = (1...4).contains(gear)
      let index: Int = known ? gear - 1 : 0
      ZStack(alignment: .leading) {
        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.dMuted.opacity(0.1))
        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Self.tints[index])
          .padding(4)
          .frame(width: slot)
          .offset(x: slot * CGFloat(index))
          .opacity(known ? 1 : 0)
        HStack(spacing: 0) {
          ForEach(0..<4, id: \.self) { i in
            Text(Self.letters[i])
              .font(.system(size: height * 0.46, weight: .bold, design: .rounded))
              .foregroundStyle(known && i == index ? Color.dBackground : Color.dMuted.opacity(0.75))
              .frame(width: slot)
          }
        }
      }
      .frame(width: slot * 4, height: height)
      .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
      .animation(.dBouncy, value: gear)
    }
    .environment(\.layoutDirection, .leftToRight)
  }
}

// MARK: - Climate

/// Keeps the fan's angle continuous while its speed changes.
private final class Spin {
  var angle: Double = 0
  var speed: Double = 0
  private var last: Double = 0
  func advance(_ time: Double, to target: Double) -> Double {
    let dt: Double = min(0.1, max(0, time - last))
    last = time
    speed += (target - speed) * (1 - exp(-dt / 0.6))
    angle = (angle + speed * dt).truncatingRemainder(dividingBy: 360)
    return angle
  }
}

struct FanBlades: Shape {
  func path(in rect: CGRect) -> Path {
    let r: CGFloat = min(rect.width, rect.height) / 2
    let c = CGPoint(x: rect.midX, y: rect.midY)
    var blade = Path()
    blade.move(to: .zero)
    blade.addCurve(
      to: CGPoint(x: 0, y: -r), control1: CGPoint(x: r * 0.25, y: -r * 0.2),
      control2: CGPoint(x: r * 0.55, y: -r * 0.95))
    blade.addCurve(
      to: .zero, control1: CGPoint(x: -r * 0.3, y: -r * 0.8), control2: CGPoint(x: -r * 0.25, y: -r * 0.35))
    blade.closeSubpath()
    var out = Path()
    for i in 0..<4 {
      let turn = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: CGFloat(i) * .pi / 2)
      out.addPath(blade, transform: turn)
    }
    return out
  }
}

struct Fan: View {
  let level: Double
  let tint: Color
  @State private var spin = Spin()
  var body: some View {
    ZStack {
      Circle().fill(tint.opacity(0.12))
      Ambient(active: level > 0) { time in
        FanBlades().fill(tint)
          .rotationEffect(.degrees(spin.advance(time, to: level > 0 ? 130 + level * 95 : 0)))
      }
      .padding(8)
      Circle().fill(Color.dSurface).frame(width: 10, height: 10)
    }
    .aspectRatio(1, contentMode: .fit)
    .animation(.dSmooth, value: tint)
    .accessibilityHidden(true)
  }
}

struct ClimateArt: View {
  let item: PanelItem
  var body: some View {
    let live = item.live
    let on: Bool = (live["power"] ?? 1) != 0
    let cooling: Bool = on && live["ac"] == 1
    let fan: Double = on ? max(0, live["fan"] ?? 0) : 0
    let tint: Color = !on ? .dMuted : cooling ? .dCool : .dAccent
    HStack(spacing: 18) {
      Fan(level: fan, tint: tint).frame(maxWidth: 92)
      VStack(alignment: .leading, spacing: 4) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          RollingText(text: Show.number(live["inside"]) + "°", size: 34)
          Text("inside").font(.subheadline).foregroundStyle(Color.dMuted)
        }
        Text(caption(live, on: on)).font(.subheadline.monospacedDigit()).foregroundStyle(Color.dMuted)
          .lineLimit(2).minimumScaleFactor(0.8)
        HStack(spacing: 6) {
          if cooling { ArtTag(text: "A/C", tint: .dCool).transition(.dMorph) }
          ArtTag(text: on ? (fan > 0 ? "Fan \(Int(fan))" : "Fan off") : "Off", tint: tint)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .animation(.dSmooth, value: cooling)
  }

  private func caption(_ live: [String: Double], on: Bool) -> String {
    var parts: [String] = []
    if let outside = live["outside"] { parts.append("Outside " + Show.number(outside) + "°") }
    if on, let set = live["set"] { parts.append("Set " + Show.number(set) + "°") }
    return parts.joined(separator: "  ·  ")
  }
}

struct ArtTag: View {
  let text: String
  let tint: Color
  var body: some View {
    Text(text).font(.caption.weight(.semibold)).foregroundStyle(tint)
      .padding(.horizontal, 8).padding(.vertical, 3)
      .background(Capsule().fill(tint.opacity(0.15)))
      .contentTransition(.opacity)
  }
}

// MARK: - Lights

struct LightsArt: View {
  let item: PanelItem

  private var pose: CarPose {
    var p = CarPose()
    p.setLights(item.live)
    return p
  }

  var body: some View {
    let live = item.live
    ZStack(alignment: .bottom) {
      GeometryReader { proxy in
        let width: CGFloat = min(proxy.size.width * 0.62, proxy.size.height * 1.25)
        CarView(pose: pose, showLock: false, beams: true)
          .frame(width: width, height: width * 268 / 130)
          .position(x: proxy.size.width / 2, y: width * 268 / 130 / 2)
      }
      .clipped()
      .mask(
        LinearGradient(
          stops: [
            .init(color: .black, location: 0), .init(color: .black, location: 0.7),
            .init(color: .clear, location: 1),
          ], startPoint: .top, endPoint: .bottom))
      HStack(spacing: 6) {
        ForEach(tags(live), id: \.0) { tag in
          ArtTag(text: tag.0, tint: tag.1).transition(.dMorph)
        }
      }
      .animation(.dSnappy, value: live)
    }
  }

  private func tags(_ live: [String: Double]) -> [(String, Color)] {
    var out: [(String, Color)] = []
    if live["high"] == 1 { out.append(("High beam", .dBlue)) } else if live["low"] == 1 { out.append(("Low beam", .dSuccess)) }
    if live["side"] == 1 && out.isEmpty { out.append(("Side lights", .dSuccess)) }
    if live["fog"] == 1 { out.append(("Fog", .dAmber)) }
    if live["rear_fog"] == 1 { out.append(("Rear fog", .dRed)) }
    if pose.signalling {
      out.append((pose.turn == 2 ? "Left" : pose.turn == 4 ? "Right" : "Hazard", .dAmber))
    }
    if out.isEmpty { out.append((live.isEmpty ? "–" : "All off", .dMuted)) }
    return out
  }
}

// MARK: - Parking sensors

struct ParkingArt: View {
  let item: PanelItem

  static let sensors = ["fl", "flm", "frm", "fr", "rl", "rr", "l", "r"]

  static func tone(_ cm: Double) -> Color { cm < 35 ? .dRed : cm < 70 ? .dAmber : .dSuccess }

  private var distances: [Double] {
    Self.sensors.map { key in
      guard let d = item.live[key], d > 0, d < 1023 else { return 200 }
      return min(200, d)
    }
  }

  var body: some View {
    let all = distances
    let nearest: Double = all.min() ?? 200
    CarView(pose: CarPose(), muted: true, showLock: false)
      .padding(.vertical, 26)
      .overlay {
        Ambient(active: nearest < 35) { time in
          SensorArcs(vec: Vec(all), pulse: nearest < 35 ? 0.65 + 0.35 * sin(time * 11) : 1)
        }
        .animation(.dSmooth, value: all)
      }
      .frame(maxWidth: .infinity)
      .overlay(alignment: .bottomTrailing) {
        if nearest < 150 {
          RollingText(text: Show.whole(nearest) + " cm", size: 22, color: Self.tone(nearest))
            .transition(.dMorph)
        } else {
          Text(item.live.isEmpty ? "–" : "Clear").font(.subheadline).foregroundStyle(Color.dMuted)
        }
      }
      .animation(.dSmooth, value: nearest < 150)
      .environment(\.layoutDirection, .leftToRight)
  }
}

private struct SensorArcs: View, Animatable {
  var vec: Vec
  let pulse: Double
  var animatableData: Vec {
    get { vec }
    set { vec = newValue }
  }

  /// Where each sensor looks, degrees (0 right, 90 rear), and its place on the car (−0.5…0.5).
  private static let spots: [(CGFloat, CGFloat, Double)] = [
    (-0.36, -0.46, 232), (-0.13, -0.5, 262), (0.13, -0.5, 278), (0.36, -0.46, 308),
    (-0.26, 0.5, 112), (0.26, 0.5, 68), (-0.5, 0, 180), (0.5, 0, 0),
  ]

  var body: some View {
    Canvas { context, size in
      let height: CGFloat = size.height - 52
      let width: CGFloat = height * 100 / 232
      for i in 0..<8 {
        let d: Double = vec[i]
        guard d < 150 else { continue }
        let spot = Self.spots[i]
        let tone: Color = ParkingArt.tone(d)
        let at = CGPoint(x: size.width / 2 + spot.0 * width, y: size.height / 2 + spot.1 * height * 0.94)
        let rings: Int = d < 35 ? 3 : d < 70 ? 2 : 1
        let near: Bool = d < 35
        let reach: CGFloat = 8 + CGFloat(d / 150) * 12
        for k in 0..<rings {
          var arc = Path()
          arc.addArc(
            center: at, radius: reach + CGFloat(k) * 6, startAngle: .degrees(spot.2 - 32),
            endAngle: .degrees(spot.2 + 32), clockwise: false)
          let strength: Double = (near ? pulse : 1) * (1 - Double(k) * 0.22)
          context.stroke(
            arc, with: .color(tone.opacity(strength)), style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
        }
      }
    }
  }
}

// MARK: - Belts

struct BeltsArt: View {
  let item: PanelItem
  var body: some View {
    let live = item.live
    VStack(spacing: 8) {
      HStack(spacing: 22) {
        BeltSeat(value: live["driver"])
        BeltSeat(value: live["passenger"])
      }
      HStack(spacing: 10) {
        BeltSeat(value: live["rl"])
        BeltSeat(value: live["rm"])
        BeltSeat(value: live["rr"])
      }
    }
    .environment(\.layoutDirection, .leftToRight)
    .frame(maxWidth: .infinity)
  }
}

private struct BeltSeat: View {
  let value: Double?
  var body: some View {
    let buckled: Bool = value == 1
    let tint: Color = value == nil ? .dMuted : buckled ? .dSuccess : .dRed
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    ZStack {
      shape.fill(tint.opacity(value == nil ? 0.07 : 0.18))
      shape.strokeBorder(tint.opacity(value == nil ? 0.25 : 0.9), lineWidth: 2)
      BeltLine(length: buckled ? 1 : value == nil ? 0 : 0.28)
        .stroke(tint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
        .padding(9)
    }
    .aspectRatio(1, contentMode: .fit)
    .frame(maxWidth: 54)
    .animation(.dBouncy, value: value)
  }
}

private struct BeltLine: Shape {
  var length: Double
  var animatableData: Double {
    get { length }
    set { length = newValue }
  }
  func path(in rect: CGRect) -> Path {
    var p = Path()
    guard length > 0.01 else { return p }
    p.move(to: CGPoint(x: rect.minX, y: rect.minY))
    p.addLine(to: CGPoint(x: rect.minX + rect.width * length, y: rect.minY + rect.height * length))
    return p
  }
}

// MARK: - Seats

struct SeatsArt: View {
  let item: PanelItem
  var body: some View {
    let live = item.live
    HStack(spacing: 8) {
      SeatView(
        name: "Driver", heat: Int(live["heat_d"] ?? 1) - 1, vent: Int(live["vent_d"] ?? 1) - 1)
      WheelHeat(on: live["wheel"] == 2)
      SeatView(
        name: "Passenger", heat: Int(live["heat_p"] ?? 1) - 1, vent: Int(live["vent_p"] ?? 1) - 1)
    }
  }
}

private struct SeatShape: Shape {
  func path(in rect: CGRect) -> Path {
    let s: CGFloat = min(rect.width, rect.height)
    let x: CGFloat = rect.midX - s * 0.14
    let y: CGFloat = rect.midY + s * 0.1
    var p = Path()
    p.move(to: CGPoint(x: x - s * 0.12, y: y - s * 0.5))
    p.addLine(to: CGPoint(x: x + s * 0.02, y: y - s * 0.46))
    p.move(to: CGPoint(x: x - s * 0.05, y: y - s * 0.38))
    p.addQuadCurve(to: CGPoint(x: x - s * 0.02, y: y + s * 0.28), control: CGPoint(x: x - s * 0.14, y: y))
    p.addLine(to: CGPoint(x: x + s * 0.42, y: y + s * 0.28))
    return p
  }
}

private struct SeatView: View {
  let name: String
  let heat: Int
  let vent: Int
  var body: some View {
    let level: Int = max(0, heat > 0 ? heat : vent)
    let tint: Color = heat > 0 ? .dHeat : vent > 0 ? .dCool : .dMuted
    VStack(spacing: 6) {
      ZStack {
        SeatShape().stroke(
          tint.opacity(level > 0 ? 1 : 0.55), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        if level > 0 { AirWaves(rising: heat > 0, level: level, tint: tint).transition(.opacity) }
      }
      HStack(spacing: 4) {
        Text(name).font(.caption).foregroundStyle(Color.dMuted)
        ForEach(0..<2, id: \.self) { i in
          Circle().fill(i < level ? tint : Color.dMuted.opacity(0.22)).frame(width: 6, height: 6)
        }
      }
    }
    .frame(maxWidth: .infinity)
    .animation(.dSmooth, value: heat * 10 + vent)
  }
}

private struct WheelHeat: View {
  let on: Bool
  var body: some View {
    VStack(spacing: 6) {
      ZStack {
        Image(systemName: "steeringwheel")
          .font(.system(size: 34, weight: .medium))
          .foregroundStyle(on ? Color.dHeat : Color.dMuted.opacity(0.55))
        if on { AirWaves(rising: true, level: 1, tint: .dHeat).frame(height: 60).offset(y: -22).transition(.opacity) }
      }
      .frame(maxHeight: .infinity)
      Text("Wheel").font(.caption).foregroundStyle(Color.dMuted)
    }
    .frame(maxWidth: .infinity)
    .animation(.dSmooth, value: on)
  }
}

/// Heat rising in waves, or cool air falling in dots.
private struct AirWaves: View {
  let rising: Bool
  let level: Int
  let tint: Color
  var body: some View {
    Ambient(active: true, fps: 24) { time in
      Canvas { context, size in
        let phase: Double = (time / 1.7).truncatingRemainder(dividingBy: 1)
        let count: Int = min(3, level + 1)
        let s: CGFloat = min(size.width, size.height)
        let left: CGFloat = size.width / 2 + s * 0.02
        for k in 0..<count {
          let x: CGFloat = left + CGFloat(k) * s * 0.14
          if rising {
            wave(context, x: x, size: s, midY: size.height / 2, phase: phase + Double(k) * 0.21)
          } else {
            drops(context, x: x, size: s, midY: size.height / 2, phase: phase + Double(k) * 0.17)
          }
        }
      }
    }
  }

  private func wave(_ c: GraphicsContext, x: CGFloat, size: CGFloat, midY: CGFloat, phase: Double) {
    let f: Double = phase.truncatingRemainder(dividingBy: 1)
    let base: CGFloat = midY + size * (0.24 - 0.2 * f)
    var p = Path()
    for i in 0...8 {
      let y: CGFloat = base - size * 0.3 * CGFloat(i) / 8
      let dx: CGFloat = CGFloat(sin(Double(i) * 0.95 + f * 6.28)) * size * 0.035
      let at = CGPoint(x: x + dx, y: y)
      if i == 0 { p.move(to: at) } else { p.addLine(to: at) }
    }
    c.stroke(
      p, with: .color(tint.opacity(sin(f * .pi))), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
  }

  private func drops(_ c: GraphicsContext, x: CGFloat, size: CGFloat, midY: CGFloat, phase: Double) {
    for i in 0..<3 {
      let f: Double = (phase + Double(i) / 3).truncatingRemainder(dividingBy: 1)
      let y: CGFloat = midY - size * 0.25 + size * 0.5 * f
      let r: CGFloat = size * 0.03 * (1 - 0.4 * f)
      c.fill(
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
        with: .color(tint.opacity(sin(f * .pi))))
    }
  }
}

// MARK: - Range

struct RangeArt: View {
  let item: PanelItem
  var body: some View {
    let live = item.live
    let ev: Double? = live["ev"]
    let fuel: Double? = live["fuel"]
    let total: Double? = live["total"] ?? (ev == nil && fuel == nil ? nil : (ev ?? 0) + (fuel ?? 0))
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        RollingText(text: Show.whole(total), size: 32)
        Text("km").font(.subheadline).foregroundStyle(Color.dMuted)
        Spacer(minLength: 4)
        if let margin = live["margin"], margin >= 1 {
          Text("± " + Show.whole(margin) + " km").font(.subheadline.monospacedDigit())
            .foregroundStyle(Color.dMuted)
        }
      }
      RangeBar(ev: ev ?? 0, fuel: fuel ?? 0).frame(height: 16)
      HStack {
        rangePart("bolt.fill", ev, .dElectric)
        Spacer()
        rangePart("fuelpump.fill", fuel, .dEngine)
      }
    }
  }

  private func rangePart(_ symbol: String, _ km: Double?, _ tint: Color) -> some View {
    HStack(spacing: 5) {
      Image(systemName: symbol)
      Text(Show.whole(km) + " km").monospacedDigit().contentTransition(.numericText())
    }
    .font(.footnote.weight(.semibold))
    .foregroundStyle(tint)
  }
}

struct RangeBar: View {
  let ev: Double
  let fuel: Double
  var body: some View {
    GeometryReader { proxy in
      let full: Double = max(ev + fuel, 900)
      let width: CGFloat = proxy.size.width
      ZStack(alignment: .leading) {
        Color.dMuted.opacity(0.16)
        HStack(spacing: 2) {
          Color.dElectric.frame(width: max(0, width * ev / full))
          Color.dEngine.frame(width: max(0, width * fuel / full - 2))
        }
      }
      .clipShape(Capsule())
    }
    .animation(.dGentle, value: ev + fuel * 10_000)
    .accessibilityHidden(true)
  }
}

// MARK: - Air quality

struct AirArt: View {
  let item: PanelItem
  var body: some View {
    HStack(spacing: 10) {
      AirBubble(name: "Inside", value: item.live["inside"])
      AirBubble(name: "Outside", value: item.live["outside"])
    }
  }
}

private struct AirBubble: View {
  let name: String
  let value: Double?
  var body: some View {
    let tint: Color = value.map { $0 < 35 ? .dSuccess : $0 < 75 ? .dAmber : .dRed } ?? .dMuted
    VStack(spacing: 6) {
      ZStack {
        Circle().fill(tint.opacity(0.13))
        Ambient(active: value != nil, fps: 15) { time in
          Particles(count: Int(max(2, min(18, (value ?? 0) / 6))), time: time, tint: tint)
        }
        .opacity(value == nil ? 0 : 1)
        Circle().strokeBorder(tint.opacity(0.6), lineWidth: 1.5)
        RollingText(text: Show.whole(value), size: 24).padding(.horizontal, 8)
      }
      .aspectRatio(1, contentMode: .fit)
      Text(name).font(.caption).foregroundStyle(Color.dMuted)
    }
    .frame(maxWidth: .infinity)
    .animation(.dSmooth, value: tint)
  }
}

private struct Particles: View {
  let count: Int
  let time: Double
  let tint: Color
  var body: some View {
    Canvas { context, size in
      let r: CGFloat = min(size.width, size.height) / 2
      for k in 0..<count {
        let seed: Double = Double(k) * 2.399
        let turn: Double = time * 0.5 * (k % 2 == 0 ? 1 : -1) + seed
        let far: CGFloat = r * CGFloat(0.3 + 0.55 * (sin(seed * 3.1) + 1) / 2)
        let x: CGFloat = size.width / 2 + CGFloat(cos(turn)) * far
        let y: CGFloat = size.height / 2 + CGFloat(sin(turn * 1.3)) * far * 0.85
        context.fill(
          Path(ellipseIn: CGRect(x: x - 2, y: y - 2, width: 4, height: 4)), with: .color(tint.opacity(0.6)))
      }
    }
  }
}

// MARK: - Slope and pedals

struct SlopeArt: View {
  let item: PanelItem
  var body: some View {
    let degrees: Double? = item.live["slope"] ?? item.part("slope")
    let tilt: Double = max(-30, min(30, degrees ?? 0))
    VStack(spacing: 4) {
      RollingText(text: Show.whole(degrees) + "°", size: 26)
      ZStack {
        Capsule().fill(Color.dMuted.opacity(0.35)).frame(height: 4)
        Image(systemName: "car.side.fill").font(.system(size: 38)).foregroundStyle(Color.item(item.color))
          .offset(y: -20)
      }
      .rotationEffect(.degrees(-tilt))
      .animation(.dSmooth, value: tilt)
      .frame(maxHeight: .infinity)
      .padding(.top, 14)
    }
    .environment(\.layoutDirection, .leftToRight)
  }
}

struct PedalsArt: View {
  let item: PanelItem
  var body: some View {
    HStack(spacing: 18) {
      PedalBar(name: "Accelerator", value: item.live["accelerator"], tint: .dSuccess)
      PedalBar(name: "Brake", value: item.live["brake"], tint: .dRed)
    }
    .frame(maxWidth: .infinity)
  }
}

private struct PedalBar: View {
  let name: String
  let value: Double?
  let tint: Color
  var body: some View {
    let level: Double = min(1, max(0, (value ?? 0) / 100))
    VStack(spacing: 4) {
      GeometryReader { proxy in
        ZStack(alignment: .bottom) {
          tint.opacity(0.14)
          LinearGradient(colors: [tint, tint.opacity(0.7)], startPoint: .top, endPoint: .bottom)
            .frame(height: proxy.size.height * level)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
      }
      .frame(maxWidth: 40)
      .animation(.dSnappy, value: level)
      RollingText(text: Show.percent(value), size: 15)
      Text(name).font(.caption2).foregroundStyle(Color.dMuted).lineLimit(1).minimumScaleFactor(0.7)
    }
    .frame(maxWidth: 86)
  }
}
