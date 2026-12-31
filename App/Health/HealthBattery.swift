import Charts
import SwiftUI

/// The high-voltage battery: the pack, every cell as it speaks, the probes, what its controller remembers,
/// and how it ages.
struct BatteryPage: View {
  var body: some View {
    HealthFrame(section: .battery) {
      HealthColumns {
        PackCard()
        CellsCard()
        ProbesCard()
        StrengthCard()
        ControllerCard()
        AgingCard()
      }
    }
  }
}

// MARK: - The pack

private struct PackCard: View {
  @Environment(Session.self) private var session
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let battery = session.health.battery
    let pack: HealthBattery.Pack = battery.pack
    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(alignment: .center, spacing: 18))
    Card {
      HealthHead(title: "The pack", symbol: HealthSection.battery.symbol, tint: .dElectric) {
        if battery.packAt != nil { ReadAge(date: battery.packAt, words: "From the car") }
      }
      if pack.state == .ok {
        if let power = pack.power, session.health.current.contains(.battery), !session.health.job.asleep { PowerLine(kilowatts: power) }
        layout {
          RingGauge(value: (pack.soc ?? 0) / 100, tint: .dElectric, lineWidth: 11) {
            VStack(spacing: 0) {
              RollingText(text: Health.number(pack.soc), size: 32)
              Text("% charged").font(.caption2).foregroundStyle(Color.dMuted).lineLimit(1).minimumScaleFactor(0.5)
            }
            .padding(.horizontal, 16)
          }
          .frame(width: 128, height: 128)
          .accessibilityElement(children: .combine)
          Tiles(minimum: 82, spacing: 12) {
            HealthFigure(label: "Pack voltage", value: Health.number(pack.volts), unit: "V", warn: pack.warn.contains("volts"), size: 21)
            HealthFigure(label: "Current", value: Health.number(pack.amps, 1), unit: "A", warn: pack.warn.contains("amps"), size: 21)
            HealthFigure(label: "Health", value: Health.number(pack.soh), unit: "%", warn: pack.warn.contains("soh"), size: 21)
            HealthFigure(label: "Cells", value: heat(pack), unit: "°C", warn: pack.warn.contains("hottest"), size: 21)
            HealthFigure(label: "12 V battery", value: Health.number(pack.aux, 1), unit: "V", warn: pack.warn.contains("aux"), size: 21)
          }
        }
      } else {
        StateNote(state: pack.state, unread: session.health.job.asleep ? "The car is asleep; its battery is not read now." : "Waiting for the car's own values.")
      }
    }
  }

  private func heat(_ pack: HealthBattery.Pack) -> String {
    guard let low = pack.coldest, let high = pack.hottest, low != high else { return Health.number(pack.hottest ?? pack.coldest) }
    return Health.number(low) + "—" + Health.number(high)
  }
}

/// What the battery does now, in words: gives, takes or rests.
private struct PowerLine: View {
  let kilowatts: Double

  private enum Way { case gives, takes, rests }
  private var way: Way { abs(kilowatts) < HealthBattery.Pack.rest ? .rests : kilowatts > 0 ? .gives : .takes }

  var body: some View {
    let amount: String = Health.number(abs(kilowatts), abs(kilowatts) < 10 ? 1 : 0) + " kW"
    HStack(spacing: 10) {
      Image(systemName: way == .gives ? "arrow.up.right" : way == .takes ? "arrow.down.left" : "pause.fill")
        .font(.subheadline.weight(.bold)).foregroundStyle(tint).frame(width: 30, height: 30)
        .background(Circle().fill(tint.opacity(0.16)))
        .contentTransition(.symbolEffect(.replace))
        .accessibilityHidden(true)
      Text(way == .gives ? "Giving " + amount : way == .takes ? "Taking " + amount : "At rest")
        .font(.headline).monospacedDigit().foregroundStyle(Color.dText).contentTransition(.numericText())
      if way != .rests {
        FlowDots(active: true, tint: tint, reversed: way == .takes, count: 3).frame(maxWidth: 90)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .animation(.dSmooth, value: way)
    .accessibilityElement(children: .combine)
  }

  private var tint: Color { way == .gives ? .dAmber : way == .takes ? .dElectric : .dMuted }
}

// MARK: - Every cell

private struct CellsCard: View {
  @Environment(Session.self) private var session
  @State private var bars = false
  @State private var picked: Int?

  var body: some View {
    let battery = session.health.battery
    Card {
      HealthHead(title: "Every cell", symbol: "square.grid.3x3.fill", tint: .dElectric) { voice(battery) }
      if let cells = battery.cells {
        ChipPicker(options: [(value: false, title: "Map"), (value: true, title: "Bars")], selection: $bars)
        CellChart(cells: cells, bars: bars, picked: $picked)
        if bars { barWords(cells) } else { CellLegend() }
        Text(words(cells)).font(.subheadline.weight(.medium)).foregroundStyle(cells.warn && picked == nil ? Color.dWarning : Color.dText)
          .fixedSize(horizontal: false, vertical: true)
          .contentTransition(.opacity)
        figures(cells)
      } else {
        waiting(battery.stream)
      }
      if battery.cells != nil, battery.stream.state == .failed { failed(battery.stream) }
      Text("The battery sends these by itself every few seconds. Cells are numbered as it counts them; where each one sits is not known.")
        .font(.caption).foregroundStyle(Color.dMuted).fixedSize(horizontal: false, vertical: true)
    }
    .animation(.dSmooth, value: battery.cells == nil)
    .animation(.dSmooth, value: bars)
    #if DEBUG
      .onAppear {
        guard Demo.show.contains("+bars") else { return }
        bars = true
        picked = 89
      }
    #endif
  }

  /// Whether what is shown is of now.
  @ViewBuilder private func voice(_ battery: HealthBattery) -> some View {
    let live: Bool = battery.stream.state == .live && session.health.current.contains(.battery)
    HStack(spacing: 6) {
      if live {
        StatusDot(color: .dSuccess, pulsing: true)
        Text("Live").font(.caption.weight(.bold)).foregroundStyle(Color.dSuccess)
      } else if battery.cells != nil {
        ReadAge(date: battery.cellsAt, words: "From")
      }
    }
  }

  @ViewBuilder private func waiting(_ stream: HealthBattery.Stream) -> some View {
    switch stream.state {
    case .failed: failed(stream)
    case .off: InfoNote(text: "The battery speaks only while the car is on.", symbol: "moon.zzz.fill")
    case .starting, .waiting, .live:
      HStack(spacing: 14) {
        RingGauge(value: stream.need > 0 ? Double(stream.have) / Double(stream.need) : 0, tint: .dElectric, lineWidth: 6) {
          if stream.need > 0 {
            Text("\(stream.have)").font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Color.dText).contentTransition(.numericText())
          } else {
            ProgressView()
          }
        }
        .frame(width: 54, height: 54)
        Text(stream.need > 0 ? "Collecting the first full set, \(stream.have) of \(stream.need) groups" : "Listening to the battery")
          .font(.subheadline).foregroundStyle(Color.dText)
      }
      .padding(.vertical, 8)
      .animation(.dSmooth, value: stream)
      .accessibilityElement(children: .combine)
    }
  }

  private func failed(_ stream: HealthBattery.Stream) -> some View {
    RetryNote(message: Health.capital(stream.why ?? "The battery could not be heard.")) { session.health.again() }
  }

  private func words(_ cells: HealthBattery.Cells) -> String {
    guard let picked, cells.mv.indices.contains(picked) else { return cells.oddWords ?? "No cell stands out. Tap one to compare it." }
    guard let mv = cells.mv[picked] else { return "Cell \(picked + 1) gave no value." }
    let off = Int((mv - cells.middle).rounded())
    let place: String = off == 0 ? "exactly the middle" : "\(abs(off)) mV \(off < 0 ? "below" : "above") the middle cell"
    return "Cell \(picked + 1): \(Self.volts(mv)) V, \(place)."
  }

  static func volts(_ mv: Double) -> String { Health.number(mv / 1000, 3) }

  private func who(_ numbers: [Int], _ count: Int) -> String {
    if numbers.isEmpty || count > numbers.count { return count > 0 ? "\(count) cells share it" : "" }
    return (numbers.count == 1 ? "cell " : "cells ") + numbers.map(String.init).joined(separator: ", ")
  }

  private func figures(_ cells: HealthBattery.Cells) -> some View {
    Tiles(minimum: 96, spacing: 12) {
      HealthFigure(label: "Difference" + (cells.even.isEmpty ? "" : ", " + cells.even), value: Health.number(cells.spread), unit: "mV", warn: cells.warn, size: 21)
      HealthFigure(label: "Lowest, " + who(cells.lowest, cells.lowestCount), value: Self.volts(cells.min), unit: "V", size: 21)
      HealthFigure(label: "Highest, " + who(cells.highest, cells.highestCount), value: Self.volts(cells.max), unit: "V", size: 21)
      HealthFigure(label: "Average", value: Self.volts(cells.average), unit: "V", size: 21)
      HealthFigure(
        label: cells.read == cells.mv.count ? "All \(cells.read) together" : "\(cells.read) of \(cells.mv.count) cells", value: Health.number(cells.sum / 1000, 1),
        unit: "V", size: 21)
    }
  }

  private func barWords(_ cells: HealthBattery.Cells) -> some View {
    HStack {
      Text("Cell 1")
      Spacer()
      Text("Line: the middle, \(Self.volts(cells.middle)) V")
      Spacer()
      Text("\(cells.mv.count)")
    }
    .font(.caption2).monospacedDigit().foregroundStyle(Color.dMuted).accessibilityHidden(true)
  }
}

/// How far a cell is from the middle one, as a colour: blue below, orange above, strong from 20 mV on.
private enum CellTint {
  static let full = 20.0
  /// A few mV are nothing: such cells share one calm colour.
  static let calm = 3.0
  static func color(_ off: Double) -> Color {
    if abs(off) < calm { return .dElectric.opacity(0.35) }
    let part: Double = min(1, abs(off) / full)
    return (off < 0 ? Color.dRegen : Color.dEngine).opacity(0.12 + 0.88 * part)
  }
}

private struct CellLegend: View {
  var body: some View {
    HStack(spacing: 8) {
      Text("−20 mV")
      HStack(spacing: 2) {
        ForEach(-5..<6, id: \.self) { i in
          RoundedRectangle(cornerRadius: 2).fill(CellTint.color(Double(i) * 4)).frame(height: 8)
        }
      }
      Text("+20 mV")
    }
    .font(.caption2).monospacedDigit().foregroundStyle(Color.dMuted)
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityHidden(true)
  }
}

/// All cells in one picture; a tap picks one. With VoiceOver they are stepped through.
private struct CellChart: View {
  let cells: HealthBattery.Cells
  let bars: Bool
  @Binding var picked: Int?

  var body: some View {
    GeometryReader { proxy in
      let grid = CellGrid(count: cells.mv.count, width: proxy.size.width)
      Canvas { context, size in
        if bars { drawBars(&context, size) } else { drawMap(&context, grid) }
      }
      .contentShape(Rectangle())
      .gesture(
        SpatialTapGesture().onEnded { tap in
          let at: Int? = bars ? Int(tap.location.x / max(1, proxy.size.width) * CGFloat(cells.mv.count)) : grid.cell(at: tap.location)
          Haptic.select()
          picked = at == picked ? nil : at.flatMap { cells.mv.indices.contains($0) ? $0 : nil }
        })
    }
    .modifier(CellHeight(count: cells.mv.count, bars: bars))
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityElement()
    .accessibilityLabel("\(cells.mv.count) battery cells")
    .accessibilityValue(spoken)
    .accessibilityAdjustableAction { way in
      let last: Int = cells.mv.count - 1
      let next: Int = way == .increment ? (picked ?? -1) + 1 : (picked ?? last + 1) - 1
      picked = min(last, max(0, next))
    }
  }

  private var spoken: String {
    guard let picked, cells.mv.indices.contains(picked) else { return "Difference \(Int(cells.spread)) millivolts, " + cells.even }
    return "Cell \(picked + 1), " + (cells.mv[picked].map { Health.number($0 / 1000, 3) + " volts" } ?? "no value")
  }

  private func drawMap(_ context: inout GraphicsContext, _ grid: CellGrid) {
    for i in cells.mv.indices {
      let shape = Path(roundedRect: grid.frame(i), cornerRadius: 5, style: .continuous)
      if let mv = cells.mv[i] {
        let off: Double = mv - cells.middle
        context.fill(shape, with: .color(CellTint.color(off)))
      } else {
        context.stroke(shape, with: .color(.dMuted.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
      }
      let strong: Bool = cells.odd.contains(i + 1)
      if i == picked || strong {
        context.stroke(shape, with: .color(i == picked ? .dText : .dWarning), lineWidth: 2.5)
      }
      let deep: Bool = cells.mv[i].map { abs($0 - cells.middle) > CellTint.full * 0.6 } ?? false
      let number = Text("\(i + 1)").font(.system(size: 9, weight: .semibold)).foregroundStyle(deep ? Color.white : Color.dText.opacity(0.75))
      context.draw(number, at: CGPoint(x: grid.frame(i).midX, y: grid.frame(i).midY))
    }
  }

  private func drawBars(_ context: inout GraphicsContext, _ size: CGSize) {
    let low: Double = min(cells.min, cells.middle - 6), high: Double = max(cells.max, cells.middle + 6)
    let span: Double = max(1, high - low)
    let each: CGFloat = size.width / CGFloat(max(1, cells.mv.count))
    func y(_ mv: Double) -> CGFloat { (size.height - 6) * CGFloat(1 - (mv - low) / span) * 0.9 }
    for i in cells.mv.indices {
      guard let mv = cells.mv[i] else { continue }
      let top: CGFloat = y(mv)
      let bar = CGRect(x: each * CGFloat(i) + each * 0.12, y: top, width: each * 0.76, height: size.height - top)
      let off: Double = mv - cells.middle
      let tint: Color = i == picked ? .dText : cells.odd.contains(i + 1) ? .dWarning : abs(off) < CellTint.calm ? Color.dElectric.opacity(0.55) : CellTint.color(off)
      context.fill(Path(roundedRect: bar, cornerRadius: min(2, each / 3)), with: .color(tint))
    }
    var line = Path()
    line.move(to: CGPoint(x: 0, y: y(cells.middle)))
    line.addLine(to: CGPoint(x: size.width, y: y(cells.middle)))
    context.stroke(line, with: .color(.dText.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
  }
}

/// Where each cell stands in rows that fill the width.
private struct CellGrid {
  let count: Int
  let columns: Int
  let side: CGFloat
  static let gap: CGFloat = 4
  static let height: CGFloat = 26

  init(count: Int, width: CGFloat) {
    self.count = count
    columns = max(1, Int((width + Self.gap) / (27 + Self.gap)))
    side = max(1, (width - Self.gap * CGFloat(columns - 1)) / CGFloat(columns))
  }
  var rows: Int { (count + columns - 1) / columns }
  var whole: CGFloat { max(0, CGFloat(rows) * (Self.height + Self.gap) - Self.gap) }
  func frame(_ i: Int) -> CGRect {
    CGRect(x: CGFloat(i % columns) * (side + Self.gap), y: CGFloat(i / columns) * (Self.height + Self.gap), width: side, height: Self.height)
  }
  func cell(at point: CGPoint) -> Int? {
    let i: Int = Int(point.y / (Self.height + Self.gap)) * columns + min(columns - 1, Int(point.x / (side + Self.gap)))
    return point.x >= 0 && point.y >= 0 && i < count ? i : nil
  }
}

/// As high as the rows need at the width there is.
private struct CellHeight: ViewModifier {
  let count: Int
  let bars: Bool
  func body(content: Content) -> some View {
    CellRoom(count: count, bars: bars) { content }
  }
}

private struct CellRoom: Layout {
  let count: Int
  let bars: Bool
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let asked: CGFloat = proposal.width ?? 320
    let width: CGFloat = asked.isFinite ? asked : 320
    return CGSize(width: width, height: bars ? 150 : CellGrid(count: count, width: width).whole)
  }
  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    for view in subviews { view.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
  }
}

// MARK: - Probes

private struct ProbesCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let battery = session.health.battery
    if let probes = battery.probes {
      let span: Double = max(10, probes.max - probes.min)
      Card {
        HealthHead(title: "Temperature probes", symbol: "thermometer.medium", tint: .dHeat) {
          Text(Health.number(probes.min) + " to " + Health.number(probes.max) + " °C").font(.caption.weight(.semibold)).monospacedDigit()
            .foregroundStyle(Color.dMuted)
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: 6)], spacing: 6) {
          ForEach(probes.celsius.indices, id: \.self) { i in
            probe(i, probes.celsius[i], probes.celsius[i].map { ($0 - probes.min) / span })
          }
        }
      }
    }
  }

  private func probe(_ i: Int, _ celsius: Double?, _ part: Double?) -> some View {
    VStack(spacing: 1) {
      Text(celsius.map { Health.number($0) + "°" } ?? "—").font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Color.dText)
        .contentTransition(.numericText())
      Text("\(i + 1)").font(.caption2).foregroundStyle(Color.dMuted)
    }
    .lineLimit(1).minimumScaleFactor(0.6)
    .frame(maxWidth: .infinity).padding(.vertical, 7)
    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.dHeat.opacity(part.map { 0.10 + 0.5 * $0 } ?? 0.04)))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Probe \(i + 1)")
    .accessibilityValue(celsius.map { Health.number($0) + " degrees" } ?? "No value")
  }
}

// MARK: - Strength

/// How little the pack's voltage gives way: its resistance, drive by drive. No colour of good or bad, since how
/// much is too much is not known.
private struct StrengthCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let strength: HealthBattery.Strength? = session.health.battery.strength
    Card {
      VStack(alignment: .leading, spacing: 4) {
        CardTitle(title: "Strength under load", systemImage: "dumbbell.fill", tint: .dBlue)
        Text("Resistance of the whole battery: the lower, the less its voltage gives way.").font(.caption).foregroundStyle(Color.dMuted)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let strength {
        Tiles(minimum: 96, spacing: 12) {
          HealthFigure(label: "Last drive" + (strength.at.map { ", " + $0.formatted(.dateTime.day().month(.abbreviated).hour().minute()) } ?? ""), value: Health.number(strength.milliohms), unit: "mΩ")
          HealthFigure(label: "Battery then", value: Health.number(strength.celsius), unit: "°C")
          if let usual = strength.usual { HealthFigure(label: "Usual when this warm", value: Health.number(usual), unit: "mΩ") }
        }
        if !strength.words.isEmpty {
          Text(strength.words).font(.subheadline.weight(.medium)).foregroundStyle(Color.dText).fixedSize(horizontal: false, vertical: true)
        }
        if !strength.drives.isEmpty { StrengthChart(drives: strength.drives) }
        if !strength.note.isEmpty {
          Text(strength.note).font(.caption).foregroundStyle(Color.dMuted).fixedSize(horizontal: false, vertical: true)
        }
      } else {
        InfoNote(
          text: "Nothing measured yet. It comes by itself with the next recorded drive that has some firm acceleration or braking (Trips, Record trips).",
          symbol: "circle.dashed")
      }
    }
    .animation(.dSmooth, value: strength)
  }
}

/// Every measured drive as a dot over the battery's warmth; older ones paler, the last one ringed.
private struct StrengthChart: View {
  let drives: [HealthBattery.Strength.Drive]

  var body: some View {
    let warmth = drives.map(\.celsius), ohms = drives.map(\.milliohms)
    let cold: Double = (warmth.min() ?? 0) - 2, warm: Double = (warmth.max() ?? 0) + 2
    let low: Double = (ohms.min() ?? 0) - 5, high: Double = (ohms.max() ?? 0) + 5
    VStack(alignment: .leading, spacing: 6) {
      Text("mΩ").font(.caption2).foregroundStyle(Color.dMuted).accessibilityHidden(true)
      Chart(Array(drives.enumerated()), id: \.element.id) { i, drive in
        let last: Bool = i == drives.count - 1
        PointMark(x: .value("Battery", drive.celsius), y: .value("Resistance", drive.milliohms))
          .symbolSize(last ? 90 : 55)
          .foregroundStyle(Color.dBlue.opacity(last ? 1 : 0.25 + 0.5 * Double(i + 1) / Double(drives.count)))
          .annotation(position: .overlay) {
            if last { Circle().strokeBorder(Color.dText, lineWidth: 2).frame(width: 18, height: 18) }
          }
      }
      .chartXScale(domain: cold...warm)
      .chartYScale(domain: low...high)
      .chartXAxis {
        AxisMarks(values: .automatic(desiredCount: 5)) { value in
          AxisGridLine().foregroundStyle(Color.dBorder.opacity(0.4))
          AxisValueLabel { if let celsius = value.as(Double.self) { Text(Health.number(celsius) + "°") } }
        }
      }
      .chartYAxis {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
          AxisGridLine().foregroundStyle(Color.dBorder.opacity(0.4))
          AxisValueLabel()
        }
      }
      .frame(height: 170)
      Text("Battery warmth in °C. The ringed dot is the last drive; older ones are paler.").font(.caption2).foregroundStyle(Color.dMuted)
        .fixedSize(horizontal: false, vertical: true)
    }
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Resistance of \(Health.count(drives.count, "drive", "drives")) over the battery's warmth")
    .accessibilityValue(drives.last.map { "Last: " + Health.number($0.milliohms) + " milliohms at " + Health.number($0.celsius) + " degrees" } ?? "")
  }
}

// MARK: - The controller

private struct ControllerCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let controller: HealthBattery.Controller = session.health.battery.controller
    Card {
      HealthHead(title: "What its controller remembers", symbol: "memorychip.fill", tint: .dElectric) {
        if controller.at != nil { ReadAge(date: controller.at) }
      }
      if controller.state == .ok {
        HealthLines(lines: controller.lines)
        if !controller.modules.isEmpty {
          HealthFold("The \(controller.modules.count) modules") { ModuleBars(modules: controller.modules) }
        }
      } else {
        StateNote(state: controller.state, unread: "Capacity, lifetime totals, power limits and each module.", none: "The controller did not give this.")
      }
      ReadButton(title: controller.state == .ok ? "Read again" : "Read the controller", what: .battery)
      Text("About 10 seconds.").font(.caption).foregroundStyle(Color.dMuted)
    }
  }
}

/// Each module from its lowest to its highest cell, on one scale.
private struct ModuleBars: View {
  let modules: [HealthBattery.Module]

  var body: some View {
    let low: Double = modules.compactMap(\.low).min() ?? 0
    let high: Double = modules.compactMap(\.high).max() ?? 1
    let span: Double = max(4, high - low)
    VStack(spacing: 12) {
      ForEach(modules) { module in
        VStack(alignment: .leading, spacing: 5) {
          HStack(alignment: .firstTextBaseline) {
            if module.line.warn { Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Color.dWarning) }
            Text(module.line.label).font(.footnote.weight(.semibold)).foregroundStyle(Color.dText)
            Spacer(minLength: 8)
            Text(module.line.value).font(.footnote).monospacedDigit().foregroundStyle(Color.dMuted).multilineTextAlignment(.trailing)
          }
          if let from = module.low, let to = module.high, to >= from {
            GeometryReader { proxy in
              let width: CGFloat = max(8, proxy.size.width * CGFloat((to - from) / span))
              Capsule().fill(Color.dSurface)
              Capsule().fill(module.line.warn ? Color.dWarning : Color.dElectric).frame(width: width)
                .offset(x: min(proxy.size.width - width, proxy.size.width * CGFloat((from - low) / span)))
            }
            .frame(height: 8)
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityHidden(true)
          }
        }
        .accessibilityElement(children: .combine)
      }
    }
  }
}

// MARK: - Over time

private struct AgingCard: View {
  @Environment(Session.self) private var session

  private struct Point: Identifiable {
    let id: String
    let date: Date
    let value: Double
  }

  var body: some View {
    let battery = session.health.battery
    let points: [Point] = battery.days.compactMap { day in
      guard let value = day.capacity, let date = Words.date(day.id, "yyyy-MM-dd") else { return nil }
      return Point(id: day.id, date: date, value: value)
    }
    Card("Over time", systemImage: "chart.line.uptrend.xyaxis", tint: .dElectric) {
      if points.count > 1 {
        Text("Capacity in Ah").font(.caption).foregroundStyle(Color.dMuted)
        chart(points)
        if let trend = battery.trend { Text(Health.capital(trend.value)).font(.footnote).foregroundStyle(Color.dMuted) }
      } else {
        InfoNote(
          text: battery.days.isEmpty
            ? "Nothing noted yet. Read the controller now and then: from the second day on, a trend appears here."
            : "One day noted so far. The trend starts with the second.", symbol: "calendar")
      }
    }
  }

  private func chart(_ points: [Point]) -> some View {
    let low: Double = points.map(\.value).min() ?? 0
    let high: Double = points.map(\.value).max() ?? 1
    let room: Double = max(1, (high - low) * 0.5)
    return Chart(points) { point in
      LineMark(x: .value("Day", point.date), y: .value("Ah", point.value))
        .interpolationMethod(.monotone).foregroundStyle(Color.dElectric).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
      PointMark(x: .value("Day", point.date), y: .value("Ah", point.value)).foregroundStyle(Color.dElectric).symbolSize(26)
    }
    .chartYScale(domain: (low - room)...(high + room))
    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
    .frame(height: 150)
    .accessibilityLabel("Capacity over time")
  }
}
