import Charts
import SwiftUI

struct StatusPage: View {
  @Environment(Session.self) private var session
  @State private var folded: Set<Int> = []
  @State private var width: CGFloat = 0
  @State private var detail: PanelItem?
  @State private var spotted = Spotted()
  @State private var current: Int?
  @Namespace private var zoom

  private var panel: Panel { session.status }

  var body: some View {
    let columns: Int = max(2, Int((width + 10) / 184))
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 12) {
          if panel.phase != .ready {
            PanelWaiting(loading: panel.phase == .loading || session.connection.busy)
          } else {
            PanelBanner(panel: panel)
            ForEach(panel.sections) { section in part(section, columns: columns) }
          }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .padding([.horizontal, .bottom], Metrics.margin)
        .animation(.dSmooth, value: panel.sections.map { $0.items.map(\.id) })
      }
      #if DEBUG
        .task { await Demo.scroll(proxy, panel) }
      #endif
      .topBar {
        if panel.sections.count > 1 {
          JumpBar(sections: panel.sections, current: current) { id in
            folded.remove(id)
            withAnimation(.dSmooth) { proxy.scrollTo(id, anchor: .top) }
          }
        }
      }
    }
    .pageBackground()
    .navigationTitle("Status")
    .navigationBarTitleDisplayMode(.inline)
    .sheet(item: $detail) { item in
      StatusDetail(id: item.id, panel: panel).zoomed(from: item.id, in: zoom)
    }
    #if DEBUG
      .task {
        guard let art = Demo.after("detail") else { return }
        try? await Task.sleep(for: .seconds(1))
        detail = panel.item(art: art) ?? panel.item(named: art)
      }
    #endif
  }

  private func note(_ section: Int, _ shown: Bool) {
    let first: Int? = spotted.note(section, shown, among: panel.sections)
    if first != current { current = first }
  }

  @ViewBuilder private func part(_ section: PanelSection, columns: Int) -> some View {
    let open: Bool = !folded.contains(section.id)
    SectionHeader(section: section, open: open) {
      withAnimation(.dSmooth) {
        if open { folded.insert(section.id) } else { folded.remove(section.id) }
      }
    }
    .id(section.id)
    if open && width > 0 {
      ForEach(StatusRow.pack(section, columns: columns)) { row in
        StatusRowView(row: row, columns: columns, width: width, panel: panel, zoom: zoom) { detail = $0 }
          .onAppear { note(section.id, true) }
          .onDisappear { note(section.id, false) }
      }
      .transition(.opacity)
    }
  }
}

extension View {
  /// Grows out of its tile on iOS 18 and later.
  @ViewBuilder func zoomed(from id: some Hashable, in space: Namespace.ID) -> some View {
    if #available(iOS 18.0, *) {
      navigationTransition(.zoom(sourceID: id, in: space))
    } else {
      self
    }
  }
  @ViewBuilder func zoomSource(_ id: some Hashable, in space: Namespace.ID) -> some View {
    if #available(iOS 18.0, *) {
      matchedTransitionSource(id: id, in: space)
    } else {
      self
    }
  }
}

/// Tiles side by side: wide pictures take two columns, the rest one; no holes.
struct StatusRow: Identifiable {
  let id: String
  let items: [PanelItem]

  static func span(_ item: PanelItem) -> Int { ArtView.wide.contains(item.art) ? 2 : 1 }

  static func pack(_ section: PanelSection, columns: Int) -> [StatusRow] {
    let pictures: [PanelItem] = section.items.filter { ArtView.known.contains($0.art) }
    let plain: [PanelItem] = section.items.filter { !ArtView.known.contains($0.art) }
    return rows(pictures, columns, "\(section.id).a") + rows(plain, columns, "\(section.id).b")
  }

  private static func rows(_ items: [PanelItem], _ columns: Int, _ name: String) -> [StatusRow] {
    var left: [PanelItem] = items
    var out: [StatusRow] = []
    while !left.isEmpty {
      var room: Int = columns
      var row: [PanelItem] = []
      while let at = left.firstIndex(where: { span($0) <= room }) {
        let item = left.remove(at: at)
        room -= span(item)
        row.append(item)
      }
      out.append(StatusRow(id: "\(name).\(out.count)", items: row))
    }
    return out
  }
}

private struct StatusRowView: View {
  let row: StatusRow
  let columns: Int
  let width: CGFloat
  let panel: Panel
  let zoom: Namespace.ID
  let open: (PanelItem) -> Void

  private static let gap: CGFloat = 10

  var body: some View {
    let used: Int = row.items.reduce(0) { $0 + StatusRow.span($1) }
    // The last row stretches when it holds only pictures; plain readings keep their width.
    let stretch: Bool = row.items.contains { !$0.art.isEmpty }
    let units: Int = stretch ? used : columns
    let unit: CGFloat = (width - Self.gap * CGFloat(units - 1)) / CGFloat(max(1, units))
    let height: CGFloat = row.items.map { StatusTile.height($0) }.max() ?? 80
    HStack(spacing: Self.gap) {
      ForEach(row.items) { item in
        let span: CGFloat = CGFloat(StatusRow.span(item))
        StatusTile(item: item, panel: panel) { open(item) }
          .frame(width: max(0, unit * span + Self.gap * (span - 1)), height: height)
          .zoomSource(item.id, in: zoom)
      }
      Spacer(minLength: 0)
    }
    // The pictures have one size: beyond this their words would not fit. The sheet of an item goes further.
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
  }
}

struct StatusTile: View {
  let item: PanelItem
  let panel: Panel
  let open: () -> Void

  static func height(_ item: PanelItem) -> CGFloat {
    guard ArtView.known.contains(item.art) else { return 82 }
    return ArtView.height(item.art) + 28 + (titled(item) ? 26 : 0)
  }

  /// Pictures that do not explain themselves keep their name.
  static func titled(_ item: PanelItem) -> Bool {
    !item.hideName || ["energy_flow", "belts", "slope", "power"].contains(item.art)
  }

  var body: some View {
    Button(action: open) {
      if ArtView.known.contains(item.art) { picture } else { PlainGauge(item: item, panel: panel) }
    }
    .buttonStyle(PressableStyle(haptic: false, scale: 0.975))
    .opacity(item.current ? 1 : 0.6)
    .animation(.dSmooth, value: item.current)
    .watches(panel, [item.id], for: "status")
    .accessibilityElement(children: .ignore)
    .accessibilityAddTraits(.isButton)
    .accessibilityLabel(item.name)
    .accessibilityValue(ArtView.known.contains(item.art) ? Readout.describe(item).headline : item.text)
    .accessibilityHint("Shows all readings")
  }

  private var picture: some View {
    VStack(alignment: .leading, spacing: 8) {
      if Self.titled(item) {
        HStack {
          Text(item.name).font(.footnote.weight(.semibold)).foregroundStyle(Color.dMuted)
          Spacer(minLength: 4)
          if item.art == "energy_flow" {
            Text(Readout.describe(item).headline).font(.footnote.weight(.semibold))
              .foregroundStyle(Color.dText).contentTransition(.opacity)
          }
        }
        .lineLimit(1)
        .frame(height: 18)
      }
      ArtView(item: item).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .padding(14)
    .cardSurface()
  }
}

private struct PlainGauge: View {
  let item: PanelItem
  let panel: Panel
  var body: some View {
    let named: ItemState? = item.named
    let tint = Color.item(named?.color ?? item.color)
    let ranged: Bool = item.names.isEmpty && item.max > item.min
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 7) {
        GlyphView(panel: panel, key: named?.icon ?? item.icon, tint: tint, size: 17)
        Text(item.name).font(.footnote.weight(.medium)).foregroundStyle(Color.dMuted)
          .lineLimit(1).minimumScaleFactor(0.75)
        Spacer(minLength: 0)
      }
      RollingText(text: item.text, size: 21, color: named?.lit == true ? tint : .dText)
      if ranged {
        GeometryReader { proxy in
          Capsule().fill(tint.opacity(0.15))
            .overlay(alignment: .leading) {
              Capsule().fill(tint).frame(width: proxy.size.width * item.fraction)
            }
        }
        .frame(height: 4)
        .animation(.dSmooth, value: item.fraction)
      }
    }
    .padding(.horizontal, 13)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .cardSurface()
  }
}

// MARK: - Detail

/// Readings gathered while the sheet is open; nothing is kept after.
@Observable
private final class Recorder {
  struct Sample: Identifiable {
    let id: Int
    let time: Date
    let value: Double
  }
  private(set) var series: [String: [Sample]] = [:]
  @ObservationIgnored private var next = 0

  func add(_ values: [String: Double]) {
    let now = Date()
    for (key, value) in values {
      var line: [Sample] = series[key] ?? []
      if line.last?.value == value { continue }
      next += 1
      line.append(Sample(id: next, time: now, value: value))
      if line.count > 600 { line.removeFirst(100) }
      series[key] = line
    }
  }
}

/// All readings of one item. It closes by itself when the item is removed on the car.
struct StatusDetail: View {
  let id: Int
  let panel: Panel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let item: PanelItem? = panel.items[id]
    Group {
      if let item { DetailSheet(item: item, panel: panel) }
    }
    .onChange(of: item == nil) { _, gone in if gone { dismiss() } }
  }
}

private struct DetailSheet: View {
  let item: PanelItem
  let panel: Panel
  @Environment(\.dismiss) private var dismiss
  @State private var recorder = Recorder()
  @State private var chosen: String?

  private static let own = "value"
  /// Pictures with the number itself in them.
  private static let selfSaid: Set<String> = ["speed", "battery", "fuel", "power", "gear", "range"]

  private var values: [String: Double] {
    guard item.live.isEmpty else { return item.live }
    guard item.names.isEmpty, let value = item.part(Self.own) else { return [:] }
    return [Self.own: value]
  }

  /// Parts worth a line: numbers, not on/off states.
  private var charted: [String] {
    let states: Set<String> = [
      "state", "gear", "lock", "trunk", "hood", "roof", "charging", "hours", "minutes", "low", "high",
      "side", "fog", "rear_fog", "turn", "driver", "passenger", "rl", "rm", "rr", "heat_d", "vent_d",
      "heat_p", "vent_p", "wheel", "ac",
    ]
    let sensors: Bool = item.art == "parking"
    return values.keys.filter { key in
      if key.hasPrefix("door_") { return false }
      if key == "power" && item.art == "climate" { return false }
      return sensors || !states.contains(key)
    }.sorted()
  }

  var body: some View {
    let words = Readout.describe(item)
    let pictured: Bool = ArtView.known.contains(item.art)
    NavigationStack {
      ScrollView {
        VStack(spacing: 14) {
          if pictured {
            ArtView(item: item, large: true)
              .frame(height: min(340, ArtView.height(item.art) * 1.35))
              .padding(18).cardSurface()
          }
          VStack(spacing: 4) {
            if !Self.selfSaid.contains(item.art) {
              Text(words.headline).font(.title2.weight(.bold)).foregroundStyle(words.tone.color)
                .contentTransition(.numericText()).multilineTextAlignment(.center)
            }
            if !item.current { Text("Last known").font(.footnote).foregroundStyle(Color.dMuted) }
          }
          .animation(.dSmooth, value: words.headline)
          let keys: [String] = charted
          if !keys.isEmpty {
            LiveChart(item: item, keys: keys, chosen: $chosen, recorder: recorder)
          }
          if !words.rows.isEmpty { readings(words.rows) }
        }
        .padding(Metrics.margin)
      }
      .pageBackground()
      .navigationTitle(item.name)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
    .sheetSizes()
    .watches(panel, [item.id], for: "detail")
    .onChange(of: values, initial: true) { _, now in recorder.add(now) }
  }

  private func readings(_ rows: [ReadoutRow]) -> some View {
    VStack(spacing: 0) {
      ForEach(rows.indices, id: \.self) { i in
        if i > 0 { Divider().padding(.leading, 14) }
        HStack {
          Text(rows[i].label).foregroundStyle(Color.dMuted)
          Spacer(minLength: 12)
          Text(rows[i].value).fontWeight(.semibold).monospacedDigit().foregroundStyle(rows[i].tone.color)
            .contentTransition(.numericText())
        }
        .font(.subheadline)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .accessibilityElement(children: .combine)
      }
    }
    .cardSurface()
    .animation(.dSmooth, value: rows.map(\.value))
  }
}

extension Tone {
  var color: Color {
    switch self {
    case .normal: return .dText
    case .good: return .dSuccess
    case .warn: return .dWarning
    case .alert: return .dDanger
    }
  }
}

private struct LiveChart: View {
  let item: PanelItem
  let keys: [String]
  @Binding var chosen: String?
  let recorder: Recorder

  private var key: String {
    if let chosen, keys.contains(chosen) { return chosen }
    return keys.contains(item.art) ? item.art : keys.first ?? ""
  }

  var body: some View {
    let tint = Color.item(item.color)
    Card {
      HStack {
        CardTitle(title: "Since you opened this", systemImage: "chart.xyaxis.line")
        Spacer(minLength: 8)
        if keys.count > 1 {
          Menu(Self.title(key)) {
            ForEach(keys, id: \.self) { one in Button(Self.title(one)) { chosen = one } }
          }
          .font(.footnote.weight(.semibold))
        }
      }
      // The line's end follows the clock, once a second, only while the sheet is open.
      TimelineView(.periodic(from: .now, by: 1)) { context in
        chart(recorder.series[key] ?? [], now: context.date, tint: tint)
      }
      .frame(height: 140)
    }
    .accessibilityHidden(true)
  }

  private func chart(_ samples: [Recorder.Sample], now: Date, tint: Color) -> some View {
    var line: [Recorder.Sample] = samples
    if let last = line.last { line.append(Recorder.Sample(id: -1, time: max(now, last.time), value: last.value)) }
    let lows: Double = line.map(\.value).min() ?? 0
    let highs: Double = line.map(\.value).max() ?? 1
    let pad: Double = max((highs - lows) * 0.2, 1)
    return Chart(line) { sample in
      AreaMark(
        x: .value("Time", sample.time), yStart: .value("Base", lows - pad),
        yEnd: .value("Value", sample.value)
      )
      .foregroundStyle(
        LinearGradient(colors: [tint.opacity(0.3), tint.opacity(0.02)], startPoint: .top, endPoint: .bottom))
      .interpolationMethod(.monotone)
      LineMark(x: .value("Time", sample.time), y: .value("Value", sample.value))
        .foregroundStyle(tint)
        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
        .interpolationMethod(.monotone)
    }
    .chartYScale(domain: (lows - pad)...(highs + pad))
    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
  }

  static func title(_ key: String) -> String {
    let known: [String: String] = [
      "value": "Value", "ev": "Electric", "fuel": "Fuel", "p_fl": "Pressure front left",
      "p_fr": "Pressure front right", "p_rl": "Pressure rear left", "p_rr": "Pressure rear right",
      "t_fl": "Temperature front left", "t_fr": "Temperature front right", "t_rl": "Temperature rear left",
      "t_rr": "Temperature rear right", "win_fl": "Window front left", "win_fr": "Window front right",
      "win_rl": "Window rear left", "win_rr": "Window rear right", "volt": "Voltage", "amp": "Current",
      "set": "Set temperature", "fl": "Front left", "flm": "Front left middle", "frm": "Front right middle",
      "fr": "Front right", "rl": "Rear left", "rr": "Rear right", "l": "Left", "r": "Right",
    ]
    return known[key] ?? key.capitalized
  }
}
