import SwiftUI

/// The car's own checks drawn on the car: control units, battery, tyres and head unit. Read only.
struct HealthPage: View {
  @Environment(Session.self) private var session
  @State private var module: HealthModule?

  var body: some View {
    let health = session.health
    let report = health.report
    ScrollView {
      LazyVStack(spacing: 14) {
        if let why = health.problem, report.isEmpty { RetryNote(message: why) { health.load() } }
        if let progress = health.progress { ScanCard(progress: progress).transition(.dArrive) }
        if let ended = health.ended, !ended.message.isEmpty, health.progress == nil {
          Banner(
            text: ended.message, symbol: ended.ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
            tint: ended.ok ? .dSuccess : .dWarning
          )
          .transition(.dArrive)
        }
        if report.flag("asleep") {
          Banner(text: "The car sleeps. Checks need it awake.", symbol: "moon.zzz.fill", tint: .dPurple)
        }
        if report.isEmpty && health.problem == nil {
          SkeletonGrid(count: 1, height: 380)
          SkeletonRows(count: 3)
        } else {
          CarMap(report: report) { module = $0 }
          ScanTiles(report: report)
          CodesSection(modules: HealthModule.all(report)) { module = $0 }
          if report.has("tyres") { TyresCard(tyres: report.obj("tyres")) }
          if report.has("battery") { CellsCard(battery: report.obj("battery")) }
          if report.has("headUnit") { HeadUnitCard(unit: report.obj("headUnit")) }
          ServiceCard(report: report)
        }
      }
      .pageColumn()
      .animation(.dSmooth, value: health.progress == nil)
      .animation(.dSmooth, value: health.ended?.message)
    }
    .refreshable { health.load() }
    .needsWiFi(session)
    .pageBackground()
    .navigationTitle("Car health")
    .sheet(item: $module) { ModuleSheet(module: $0) }
    .task(id: session.online) { if session.online { health.load() } }
    .onDisappear { health.leave() }
  }
}

struct HealthModule: Identifiable {
  struct Code: Identifiable {
    let id: Int
    let code: String
    let state: String
    let lamp: Bool
    let status: String
    let text: String
    let sure: String

    var tint: Color { state == "active" ? .dDanger : state == "pending" ? .dAmber : .dBlue }
    var symbol: String {
      state == "active" ? "exclamationmark.octagon.fill" : state == "pending" ? "clock.badge.exclamationmark.fill" : "archivebox.fill"
    }
  }

  let id: String
  let name: String
  let answered: Bool
  let why: String
  let codes: [Code]

  init(_ row: Row) {
    id = row.str("module").isEmpty ? row.str("name") : row.str("module")
    name = row.str("name").isEmpty ? row.str("module") : row.str("name")
    answered = row.flag("answered")
    why = row.str("why")
    codes = row.rows("codes").enumerated().map { i, code in
      Code(
        id: i, code: code.str("code"), state: code.str("state"), lamp: code.flag("lamp"),
        status: code.str("status"), text: code.str("text"), sure: code.str("sure"))
    }
  }

  static func all(_ report: Row) -> [HealthModule] {
    report.obj("scan").rows("modules").map(HealthModule.init)
  }

  var tint: Color {
    if codes.contains(where: { $0.state == "active" }) { return .dDanger }
    if codes.contains(where: { $0.state == "pending" }) { return .dAmber }
    if !codes.isEmpty { return .dBlue }
    return answered ? .dSuccess : .dMuted
  }

  /// Where it sits in the car, seen from above with the front on top; nil when its name does not tell.
  var place: CGPoint? {
    let name = name.lowercased()
    let found = Self.places.first { words, _ in words.contains { name.contains($0) } }?.1
    guard var at = found else { return nil }
    if name.contains("left") { at.x = min(at.x, 0.24) }
    if name.contains("right") { at.x = max(at.x, 0.76) }
    if name.contains("rear") && at.y < 0.6 { at.y = 0.8 }
    return at
  }

  private static let places: [([String], CGPoint)] = [
    (["radar", "acc ", "cruise"], CGPoint(x: 0.5, y: 0.04)),
    (["headl", "front light"], CGPoint(x: 0.24, y: 0.09)),
    (["engine", "ecm", "ems"], CGPoint(x: 0.5, y: 0.16)),
    (["inverter", "motor", "powertrain", "vcu", "drive unit"], CGPoint(x: 0.36, y: 0.2)),
    (["transmission", "gear", "tcu", "shift"], CGPoint(x: 0.64, y: 0.2)),
    (["abs", "esp", "esc", "brake", "ibooster", "ipb"], CGPoint(x: 0.7, y: 0.14)),
    (["steer", "eps"], CGPoint(x: 0.36, y: 0.33)),
    (["cluster", "instrument", "head-up", "hud"], CGPoint(x: 0.36, y: 0.4)),
    (["infotainment", "multimedia", "head unit", "media", "display"], CGPoint(x: 0.5, y: 0.4)),
    (["climate", "air con", "heat pump", "thermal"], CGPoint(x: 0.64, y: 0.36)),
    (["camera", "adas", "assist"], CGPoint(x: 0.5, y: 0.33)),
    (["airbag", "srs", "restraint", "acu"], CGPoint(x: 0.5, y: 0.48)),
    (["gateway", "body", "bcm", "domain"], CGPoint(x: 0.3, y: 0.47)),
    (["driver", "front left door"], CGPoint(x: 0.17, y: 0.5)), (["passenger"], CGPoint(x: 0.83, y: 0.5)),
    (["seat"], CGPoint(x: 0.34, y: 0.55)), (["roof", "sunroof"], CGPoint(x: 0.5, y: 0.56)),
    (["battery", "bms", "bmc", "cell"], CGPoint(x: 0.5, y: 0.65)),
    (["charg", "obc", "dc-dc", "dcdc"], CGPoint(x: 0.76, y: 0.8)),
    (["tyre", "tire", "tpms", "suspension"], CGPoint(x: 0.2, y: 0.76)),
    (["tail", "trunk", "liftgate", "tow"], CGPoint(x: 0.5, y: 0.94)),
    (["park", "ultrasonic", "pas"], CGPoint(x: 0.5, y: 0.98)), (["door"], CGPoint(x: 0.17, y: 0.6)),
    (["telematic", "t-box", "tbox", "antenna", "key"], CGPoint(x: 0.6, y: 0.84)),
  ]
}

// MARK: - The car

private struct CarMap: View {
  let report: Row
  let open: (HealthModule) -> Void

  /// Units in one place stand side by side.
  private struct Spot: Identifiable {
    let module: HealthModule
    let at: CGPoint
    var id: String { module.id }
  }

  private func spots(_ modules: [HealthModule]) -> [Spot] {
    var taken = [CGPoint]()
    var out = [Spot]()
    for module in modules {
      guard var at = module.place else { continue }
      var turn = 0
      let start = at
      while taken.contains(where: { hypot($0.x - at.x, ($0.y - at.y) * 1.8) < 0.1 }) && turn < 24 {
        turn += 1
        let angle = Double(turn) * 2.4
        let reach = 0.035 * Double(turn).squareRoot() * 1.6
        at = CGPoint(
          x: min(0.94, max(0.06, start.x + CGFloat(cos(angle) * reach * 1.8))),
          y: min(0.99, max(0.02, start.y + CGFloat(sin(angle) * reach))))
      }
      taken.append(at)
      out.append(Spot(module: module, at: at))
    }
    return out
  }

  var body: some View {
    let modules = HealthModule.all(report)
    let spots = spots(modules)
    let elsewhere = modules.filter { $0.place == nil }
    let codes = modules.reduce(0) { $0 + $1.codes.count }
    VStack(spacing: 16) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        RollingText(text: modules.isEmpty ? "–" : "\(codes)", size: 46)
        Text(codes == 1 ? "fault code" : "fault codes").font(.headline).foregroundStyle(Color.dMuted)
        Spacer()
        if report.obj("scan").int("at") > 0 {
          AgeText(date: Words.date(report.obj("scan").int("at"))).font(.caption).foregroundStyle(Color.dMuted)
        }
      }
      .accessibilityElement(children: .combine)
      CarView(pose: CarPose(), muted: true, showLock: false)
        .frame(height: 380)
        .overlay {
          GeometryReader { proxy in
            ForEach(spots) { spot in
              point(spot.module)
                .position(x: spot.at.x * proxy.size.width, y: spot.at.y * proxy.size.height)
            }
          }
        }
        .frame(maxWidth: .infinity)
        .environment(\.layoutDirection, .leftToRight)
      if !elsewhere.isEmpty {
        FlowLayout(spacing: 8) { ForEach(elsewhere) { module in point(module) } }
      }
      if !modules.isEmpty { legend }
    }
    .padding(18)
    .cardSurface(tint: codes > 0 ? .dDanger : modules.isEmpty ? nil : .dSuccess)
  }

  private func point(_ module: HealthModule) -> some View {
    let count = module.codes.count
    return Button {
      Haptic.tap()
      open(module)
    } label: {
      ZStack {
        Circle().fill(module.tint)
        Circle().stroke(Color.dSurface, lineWidth: 2)
        if count > 0 {
          Text("\(count)").font(.system(size: 11, weight: .bold)).monospacedDigit().foregroundStyle(Color.dSurface)
        } else if !module.answered {
          Image(systemName: "questionmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Color.dSurface)
        }
      }
      .frame(width: count > 0 ? 24 : 15, height: count > 0 ? 24 : 15)
      .background { if count > 0 { Circle().fill(module.tint.opacity(0.3)).frame(width: 36, height: 36) } }
      .frame(width: 34, height: 34)
      .contentShape(Circle())
    }
    .buttonStyle(PressableStyle(haptic: false, scale: 0.85))
    .accessibilityLabel(module.name)
    .accessibilityValue(count > 0 ? "\(count) codes" : module.answered ? "No codes" : "No answer")
  }

  private var legend: some View {
    HStack(spacing: 14) {
      mark(.dSuccess, "Fine")
      mark(.dDanger, "Active")
      mark(.dAmber, "Pending")
      mark(.dBlue, "Stored")
      mark(.dMuted, "Silent")
    }
    .font(.caption2).foregroundStyle(Color.dMuted).lineLimit(1).minimumScaleFactor(0.7)
  }

  private func mark(_ tint: Color, _ name: String) -> some View {
    HStack(spacing: 4) {
      Circle().fill(tint).frame(width: 8, height: 8)
      Text(name)
    }
  }
}

// MARK: - Checks

private struct ScanTiles: View {
  @Environment(Session.self) private var session
  let report: Row

  private let kinds: [(id: String, title: String, symbol: String, tint: Color, key: String)] = [
    ("all", "Check all", "stethoscope", .dAccent, ""),
    ("modules", "Control units", "cpu.fill", .dBlue, "scan"),
    ("battery", "Battery", "battery.75percent", .dElectric, "battery"),
    ("tyres", "Tyres", "circle.circle.fill", .dAmber, "tyres"),
    ("headUnit", "Head unit", "display", .dPurple, "headUnit"),
  ]

  var body: some View {
    let busy = session.health.progress != nil
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 10) {
      ForEach(kinds, id: \.id) { kind in
        let off = busy || !session.online || (report.flag("asleep") && kind.id != "headUnit")
        Button {
          Haptic.tap()
          session.health.scan(kind.id)
        } label: {
          tile(kind.title, kind.symbol, kind.tint, at: report.obj(kind.key).int("at"))
        }
        .buttonStyle(PressableStyle(haptic: false))
        .disabled(off).opacity(off ? 0.45 : 1)
      }
    }
  }

  private func tile(_ title: String, _ symbol: String, _ tint: Color, at: Int) -> some View {
    VStack(spacing: 7) {
      IconBadge(symbol: symbol, tint: tint, size: 42)
      Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Color.dText)
        .lineLimit(1).minimumScaleFactor(0.7)
      if at > 0 {
        AgeText(date: Words.date(at)).font(.caption2).foregroundStyle(Color.dMuted).lineLimit(1)
      } else {
        Text("Check").font(.caption2).foregroundStyle(Color.dMuted)
      }
    }
    .frame(maxWidth: .infinity).padding(.vertical, 12).padding(.horizontal, 6)
    .cardSurface(tint: tint)
    .accessibilityElement(children: .combine)
  }
}

private struct ScanCard: View {
  @Environment(Session.self) private var session
  let progress: HealthModel.Progress

  var body: some View {
    let part = progress.total > 0 ? Double(progress.done) / Double(progress.total) : 0
    HStack(spacing: 16) {
      RingGauge(value: part, tint: .dAccent, lineWidth: 8) {
        if progress.total > 0 {
          Text("\(progress.done)").font(.headline).monospacedDigit().contentTransition(.numericText())
        } else {
          Image(systemName: "stethoscope").foregroundStyle(Color.dAccent)
        }
      }
      .frame(width: 68, height: 68)
      VStack(alignment: .leading, spacing: 3) {
        Text(progress.total > 0 ? "\(progress.done) of \(progress.total)" : "Starting").font(.headline)
          .monospacedDigit().foregroundStyle(Color.dText).contentTransition(.numericText())
        Text(progress.what.isEmpty ? "Asking the car" : progress.what).font(.subheadline)
          .foregroundStyle(Color.dMuted).lineLimit(1).contentTransition(.opacity)
      }
      Spacer(minLength: 0)
      Button("Stop") { session.health.cancel() }.buttonStyle(PillButtonStyle(tint: .dDanger))
    }
    .padding(16)
    .cardSurface(tint: .dAccent)
    .shimmer(true)
    .animation(.dSmooth, value: progress)
    .accessibilityElement(children: .contain)
  }
}

// MARK: - Codes

private struct CodesSection: View {
  let modules: [HealthModule]
  let open: (HealthModule) -> Void

  var body: some View {
    let bad = modules.filter { !$0.codes.isEmpty }
    if bad.isEmpty && !modules.isEmpty {
      Banner(text: "No fault codes in any control unit", symbol: "checkmark.seal.fill", tint: .dSuccess)
    }
    ForEach(bad) { module in
      Button { open(module) } label: {
        VStack(alignment: .leading, spacing: 10) {
          HStack(spacing: 10) {
            IconBadge(symbol: "cpu.fill", tint: module.tint, size: 34)
            Text(module.name).font(.subheadline.weight(.bold)).foregroundStyle(Color.dText)
              .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Text(module.id).font(.caption.monospaced()).foregroundStyle(Color.dMuted)
          }
          ForEach(module.codes.prefix(3)) { code in CodeLine(code: code, whole: false) }
          if module.codes.count > 3 {
            Text("+\(module.codes.count - 3)").font(.caption.weight(.bold)).foregroundStyle(module.tint)
          }
        }
        .padding(14)
        .cardSurface(tint: module.tint)
      }
      .buttonStyle(PressableStyle(scale: 0.98))
    }
  }
}

private struct CodeLine: View {
  let code: HealthModule.Code
  let whole: Bool

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Text(code.code).font(.system(.subheadline, design: .monospaced).weight(.bold)).foregroundStyle(code.tint)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(code.tint.opacity(0.15)))
      VStack(alignment: .leading, spacing: 4) {
        Text(code.text.isEmpty ? "No description known" : code.text).font(.footnote)
          .foregroundStyle(code.text.isEmpty ? Color.dMuted : Color.dText).lineLimit(whole ? nil : 2)
          .multilineTextAlignment(.leading)
        FlowLayout(spacing: 6) {
          FactChip(text: Words.title(code.state), symbol: code.symbol, tint: code.tint)
          if code.lamp { FactChip(text: "Warning light", symbol: "light.beacon.max.fill", tint: .dAmber) }
          if whole && !code.status.isEmpty { FactChip(text: code.status, symbol: "info.circle.fill", tint: .dMuted) }
          if whole && !code.text.isEmpty && code.sure != "exact" && !code.sure.isEmpty {
            FactChip(
              text: code.sure == "variant" ? "Text of a similar car" : "Text of the same family",
              symbol: "questionmark.circle.fill", tint: .dMuted)
          }
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}

private struct ModuleSheet: View {
  let module: HealthModule

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 14) {
          IconBadge(symbol: "cpu.fill", tint: module.tint, size: 52)
          VStack(alignment: .leading, spacing: 2) {
            Text(module.name).font(.headline).foregroundStyle(Color.dText)
            Text(module.id).font(.caption.monospaced()).foregroundStyle(Color.dMuted)
          }
        }
        if module.codes.isEmpty {
          Banner(
            text: module.answered ? "No fault codes" : module.why.isEmpty ? "It did not answer" : module.why,
            symbol: module.answered ? "checkmark.seal.fill" : "moon.zzz.fill", tint: module.tint)
        }
        ForEach(module.codes) { code in
          CodeLine(code: code, whole: true).padding(14).cardSurface(tint: code.tint).textSelection(.enabled)
        }
        if !module.codes.isEmpty {
          Banner(text: "Codes are erased only on the car", symbol: "lock.fill", tint: .dMuted)
        }
      }
      .padding(18)
    }
    .background(Color.dBackground.ignoresSafeArea())
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
  }
}

// MARK: - Tyres, battery, head unit, service

private struct TyresCard: View {
  let tyres: Row

  private struct Wheel {
    let kpa: Double?
    let sensor: String
    let heard: Bool
  }

  private func wheel(_ place: String) -> Wheel? {
    let row = tyres.rows("sensors").first { Self.place(of: $0.str("wheel")) == place }
    return row.map { Wheel(kpa: $0.num("kpa"), sensor: $0.str("sensor"), heard: $0.flag("heard")) }
  }

  /// "fl", "Front left", "FL wheel"…
  static func place(of name: String) -> String {
    let name = name.lowercased()
    if CarPose.wheels.contains(name) { return name }
    let front = name.contains("front") || name.hasPrefix("f")
    let left = name.contains("left") || name.hasSuffix("l")
    return (front ? "f" : "r") + (left ? "l" : "r")
  }

  var body: some View {
    Card("Tyres", systemImage: "circle.circle.fill") {
      HStack(spacing: 10) {
        VStack(spacing: 70) {
          side("fl")
          side("rl")
        }
        CarView(pose: CarPose(), muted: true, showLock: false).frame(height: 210)
        VStack(spacing: 70) {
          side("fr")
          side("rr")
        }
      }
      .frame(maxWidth: .infinity)
      .environment(\.layoutDirection, .leftToRight)
    }
  }

  @ViewBuilder private func side(_ place: String) -> some View {
    let wheel = wheel(place)
    let kpa = wheel?.kpa
    let tint: Color = kpa.map { $0 < 200 ? .dDanger : $0 < 220 || $0 > 320 ? .dAmber : .dSuccess } ?? .dMuted
    VStack(spacing: 4) {
      RollingText(text: Words.number(kpa, 0), size: 24, color: tint)
      Text("kPa").font(.caption2).foregroundStyle(Color.dMuted)
      HStack(spacing: 4) {
        Image(systemName: wheel?.heard == true ? "antenna.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
          .foregroundStyle(wheel?.heard == true ? Color.dSuccess : Color.dMuted)
        Text(wheel?.sensor ?? "").font(.caption2.monospaced()).foregroundStyle(Color.dMuted)
          .lineLimit(1).minimumScaleFactor(0.6)
      }
      .font(.caption2)
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(place)
    .accessibilityValue("\(Words.number(kpa, 0)) kilopascals, sensor \(wheel?.heard == true ? "heard" : "silent")")
  }
}

/// The controller's own lines, then every battery module as a cell pack, coloured by its voltage
/// against the others.
private struct CellsCard: View {
  let battery: Row
  @State private var open: Int?

  private var modules: [[Row]] {
    (battery["modules"] as? [Any] ?? []).compactMap { entry in
      (entry as? [Any])?.compactMap { $0 as? Row } ?? (entry as? Row)?.rows("lines")
    }
  }

  private static func number(_ line: Row?) -> Double? {
    guard let line else { return nil }
    if let plain = line.num("value") { return plain }
    let text = line.str("value")
    guard let at = text.range(of: #"-?\d+(?:\.\d+)?"#, options: .regularExpression) else { return nil }
    return Double(text[at])
  }

  private func words(_ line: Row) -> String {
    line.str("value").isEmpty ? Words.number(line.num("value"), 3) : line.str("value")
  }

  var body: some View {
    let modules = modules
    let first = modules.map { Self.number($0.first) }
    let known = first.compactMap { $0 }
    let low = known.min() ?? 0
    let span = max(0.0001, (known.max() ?? 0) - low)
    Card("Drive battery", systemImage: "battery.75percent") {
      if !battery.flag("answered") {
        Banner(text: "The battery controller did not answer", symbol: "moon.zzz.fill", tint: .dMuted)
      }
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
        ForEach(Array(battery.rows("lines").enumerated()), id: \.offset) { _, line in fact(line) }
      }
      if !modules.isEmpty {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 62), spacing: 6)], spacing: 6) {
          ForEach(modules.indices, id: \.self) { i in
            pack(i, modules[i], first[i].map { ($0 - low) / span })
          }
        }
        if let open, modules.indices.contains(open) { details(open, modules[open]).transition(.dArrive) }
      }
    }
    .animation(.dSmooth, value: open)
  }

  private func fact(_ line: Row) -> some View {
    let tint: Color = line.flag("warn") ? .dDanger : .dElectric
    return VStack(alignment: .leading, spacing: 3) {
      Text(line.str("label")).font(.caption2).foregroundStyle(Color.dMuted).lineLimit(1)
        .minimumScaleFactor(0.8)
      HStack(spacing: 5) {
        if line.flag("warn") {
          Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Color.dDanger)
        }
        Text(words(line)).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Color.dText)
          .lineLimit(1).minimumScaleFactor(0.7)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(10)
    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(tint.opacity(0.12)))
    .accessibilityElement(children: .combine)
  }

  private func pack(_ i: Int, _ lines: [Row], _ part: Double?) -> some View {
    let warn = lines.contains { $0.flag("warn") }
    let on = open == i
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    let tint: Color = warn ? .dDanger : .dElectric
    return Button {
      Haptic.select()
      open = on ? nil : i
    } label: {
      VStack(spacing: 2) {
        Text("\(i + 1)").font(.caption2).foregroundStyle(Color.dMuted)
        Text(lines.first.map(words) ?? "–").font(.caption2.weight(.bold)).monospacedDigit()
          .foregroundStyle(Color.dText).lineLimit(1).minimumScaleFactor(0.6)
      }
      .frame(maxWidth: .infinity).padding(.vertical, 8).padding(.horizontal, 3)
      .background(shape.fill(tint.opacity(part == nil ? 0.08 : 0.14 + 0.4 * (part ?? 0))))
      .overlay { shape.strokeBorder(on ? Color.dText : tint.opacity(warn ? 1 : 0.35), lineWidth: on || warn ? 2 : 1) }
    }
    .buttonStyle(PressableStyle(haptic: false))
    .accessibilityLabel("Battery module \(i + 1)")
  }

  private func details(_ i: Int, _ lines: [Row]) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Module \(i + 1)").font(.subheadline.weight(.bold)).foregroundStyle(Color.dText)
      ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
        HStack {
          Text(line.str("label")).foregroundStyle(Color.dMuted)
          Spacer()
          Text(words(line)).fontWeight(.semibold).monospacedDigit()
            .foregroundStyle(line.flag("warn") ? Color.dDanger : Color.dText)
        }
        .font(.footnote)
      }
    }
    .padding(12)
    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.dSurfaceAlt))
  }
}

private struct HeadUnitCard: View {
  let unit: Row

  var body: some View {
    let checks = unit.rows("checks")
    let failing = unit.int("failing")
    Card("Head unit", systemImage: "display") {
      HStack(spacing: 14) {
        RingGauge(
          value: checks.isEmpty ? 0 : Double(checks.count - failing) / Double(checks.count),
          tint: failing > 0 ? .dAmber : .dSuccess, lineWidth: 7
        ) {
          Text("\(checks.count - failing)").font(.subheadline.weight(.bold)).monospacedDigit()
        }
        .frame(width: 58, height: 58)
        Text(failing == 0 ? "All \(checks.count) checks pass" : "\(failing) of \(checks.count) fail")
          .font(.headline).monospacedDigit().foregroundStyle(Color.dText)
      }
      .accessibilityElement(children: .combine)
      FlowLayout(spacing: 7) {
        ForEach(Array(checks.sorted { $0.flag("failing") && !$1.flag("failing") }.enumerated()), id: \.offset) { _, check in
          let bad = check.flag("failing")
          FactChip(
            text: check.str("name"), symbol: bad ? "xmark.octagon.fill" : "checkmark.circle.fill",
            tint: bad ? .dDanger : .dSuccess)
        }
      }
    }
  }
}

private struct ServiceCard: View {
  let report: Row

  private var warnings: [String] {
    let texts = report.texts("warnings")
    if !texts.isEmpty { return texts }
    return report.rows("warnings").map { $0.str("text").isEmpty ? $0.str("name") : $0.str("text") }
      .filter { !$0.isEmpty }
  }

  var body: some View {
    let service = report.obj("service")
    let warnings = warnings
    if !service.isEmpty || !warnings.isEmpty {
      Card("Service", systemImage: "wrench.and.screwdriver.fill") {
        HStack(spacing: 12) {
          if let days = service.whole("days") { due("\(days)", "days", "calendar", days < 14) }
          if let km = service.whole("km") { due(km.formatted(), "km", "road.lanes", km < 500) }
        }
        ForEach(warnings, id: \.self) { text in
          Banner(text: text, symbol: "exclamationmark.triangle.fill", tint: .dAmber)
        }
      }
    }
  }

  private func due(_ value: String, _ unit: String, _ symbol: String, _ soon: Bool) -> some View {
    let tint: Color = soon ? .dDanger : .dAccent
    return HStack(spacing: 12) {
      IconBadge(symbol: symbol, tint: tint)
      VStack(alignment: .leading, spacing: 0) {
        RollingText(text: value, size: 24)
        Text(unit).font(.caption2).foregroundStyle(Color.dMuted)
      }
      Spacer(minLength: 0)
    }
    .accessibilityElement(children: .combine)
  }
}
