import Charts
import MapKit
import SwiftUI

struct TripsPage: View {
  private enum Part: String, CaseIterable {
    case drives = "Drives"
    case places = "Places"
    case settings = "Settings"
  }

  @Environment(Session.self) private var session
  @State private var part = Part.drives
  @State private var open: Int?
  private let model = TripsModel.shared

  var body: some View {
    ScrollView {
      LazyVStack(spacing: 14) {
        Picker("Section", selection: $part) {
          ForEach(Part.allCases, id: \.self) { part in Text(part.rawValue).tag(part) }
        }
        .pickerStyle(.segmented)
        switch part {
        case .drives: DrivesView(model: model, open: $open)
        case .places: PlacesView(model: model)
        case .settings: TripSettingsView()
        }
      }
      .pageColumn()
      .animation(.dSmooth, value: part)
    }
    .refreshable {
      switch part {
      case .drives: await model.load(session, force: true)
      case .places: await model.loadPlaces(session, force: true)
      case .settings: break
      }
    }
    .needsWiFi(session)
    .pageBackground()
    .navigationTitle("Trips")
    .navigationDestination(item: $open) { id in TripDetailPage(id: id, model: model) }
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        if part == .drives && !model.trips.isEmpty {
          ExportLink(title: "Export", item: export)
        }
      }
    }
    .onAppear { model.use(session) }
  }

  private var export: ExportText {
    let rows = model.trips.map(\.row)
    return ExportText(name: "Trips " + Words.wire(Date(), "yyyy-MM-dd"), csv: true) { csv(rows) }
  }
}

// MARK: - Drives

private struct DrivesView: View {
  @Environment(Session.self) private var session
  @Bindable var model: TripsModel
  @Binding var open: Int?
  @State private var search = ""

  private struct Day: Identifiable {
    let id: Date
    let trips: [Trip]
  }

  private var days: [Day] {
    let found = search.isEmpty
      ? model.trips
      : model.trips.filter { trip in
        [trip.from, trip.to, trip.row.str("note")].contains { $0.localizedCaseInsensitiveContains(search) }
      }
    let groups = Dictionary(grouping: found) { Calendar.current.startOfDay(for: $0.start) }
    return groups.map { Day(id: $0.key, trips: $0.value) }.sorted { $0.id > $1.id }
  }

  var body: some View {
    PeriodBar(model: model)
      .task(id: "\(model.period.rawValue) \(model.anchor.timeIntervalSince1970) \(session.online)") {
        await model.load(session)
        if model.range.isEmpty { await model.loadRange(session) }
      }
    if case .failed(let why) = model.state {
      RetryNote(message: why) { Task { await model.load(session, force: true) } }
    }
    if let live = model.live {
      LiveTripCard(trip: live).transition(.dArrive)
    }
    if model.trips.isEmpty {
      if model.state == .ready {
        EmptyNote("No drives", systemImage: "road.lanes", message: "Nothing was recorded in this period.")
      } else if model.state == .loading || model.state == .idle {
        SkeletonGrid(count: 4, height: 84)
        SkeletonRows(count: 5)
      }
    } else {
      if !model.totals.isEmpty { TotalsView(totals: model.totals) }
      if !model.range.isEmpty { RangeCard(range: model.range) }
      TripCharts(trips: model.trips, partial: model.canGoOn) { open = $0 }
      SearchField(prompt: "Search the loaded drives", text: $search)
      ForEach(days) { day in
        dayHeader(day.id, day.trips)
        ForEach(day.trips) { trip in
          Button { open = trip.id } label: { TripRow(trip: trip, detail: model.details[trip.id]) }
            .buttonStyle(PressableStyle(scale: 0.98))
            .disabled(trip.id <= 0)
        }
      }
      if model.canGoOn {
        MoreRows(state: model.moreState) { Task { await model.more(session) } }.id(model.trips.count)
      }
    }
  }

  private func dayHeader(_ day: Date, _ trips: [Trip]) -> some View {
    let km = trips.compactMap { $0.parked ? nil : $0.km }.reduce(0, +)
    return HStack {
      Text(day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
      Spacer()
      if km > 0 { Text(Words.number(km) + " km").monospacedDigit() }
    }
    .font(.subheadline.weight(.semibold)).foregroundStyle(Color.dMuted)
    .padding(.top, 8).padding(.horizontal, 4)
    .accessibilityAddTraits(.isHeader)
  }
}

private struct PeriodBar: View {
  @Bindable var model: TripsModel

  var body: some View {
    VStack(spacing: 10) {
      ChipPicker(options: TripPeriod.allCases.map { ($0, $0.title) }, selection: $model.period)
      if model.period != .all {
        HStack {
          Button("Earlier", systemImage: "chevron.left") { move(-1) }
          Spacer()
          DatePicker("Date", selection: $model.anchor, in: ...Date(), displayedComponents: .date)
            .labelsHidden()
          Text(caption).font(.subheadline.weight(.medium)).foregroundStyle(Color.dMuted)
            .contentTransition(.numericText())
          Spacer()
          Button("Later", systemImage: "chevron.right") { move(1) }.disabled(isNow)
        }
        .labelStyle(.iconOnly).buttonStyle(PillButtonStyle())
        .transition(.dArrive)
      }
    }
    .animation(.dSmooth, value: model.period)
  }

  private var isNow: Bool {
    guard let unit = model.period.component else { return true }
    return Calendar.current.isDate(model.anchor, equalTo: Date(), toGranularity: unit)
  }

  private var caption: String {
    switch model.period {
    case .week: return "Week " + model.anchor.formatted(.dateTime.week())
    case .month: return model.anchor.formatted(.dateTime.month(.wide).year())
    case .year: return model.anchor.formatted(.dateTime.year())
    case .all: return ""
    }
  }

  private func move(_ step: Int) {
    guard let unit = model.period.component,
      let next = Calendar.current.date(byAdding: unit, value: step, to: model.anchor)
    else { return }
    withAnimation(.dSmooth) { model.anchor = min(next, Date()) }
  }
}

private struct TotalsView: View {
  let totals: Row

  var body: some View {
    let km = totals.num("km") ?? 0
    let kwh = totals.num("kwh")
    let fuel = totals.num("fuel") ?? 0
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
      MetricTile("Distance", value: Words.number(km, 0), unit: "km", systemImage: "road.lanes")
      MetricTile("Drives", value: String(totals.int("drives")), systemImage: "car.side", tint: .dBlue)
      MetricTile(
        "On the road", value: Words.duration(totals.int("duration")), systemImage: "clock", tint: .dPurple)
      MetricTile("Energy", value: Words.number(kwh), unit: "kWh", systemImage: "bolt", tint: .dSuccess)
      if let kwh, km >= 1 {
        MetricTile(
          "Average", value: Words.number(kwh / km * 100), unit: "kWh/100 km", systemImage: "leaf",
          tint: .dSuccess)
      }
      if fuel > 0 {
        MetricTile("Fuel", value: Words.number(fuel), unit: "L", systemImage: "fuelpump", tint: .dWarning)
      }
    }
  }
}

private struct LiveTripCard: View {
  let trip: Trip
  var body: some View {
    HStack(spacing: 14) {
      StatusDot(color: .dSuccess, pulsing: true, size: 10)
      VStack(alignment: .leading, spacing: 3) {
        Text("On the road now").font(.headline)
        Text("Since " + trip.start.formatted(date: .omitted, time: .shortened)).font(.caption)
          .foregroundStyle(Color.dMuted)
      }
      Spacer()
      Text(Words.number(trip.km) + " km").font(.title3.weight(.semibold)).monospacedDigit()
        .contentTransition(.numericText())
    }
    .foregroundStyle(Color.dText)
    .padding(16).cardSurface(tint: .dSuccess)
    .accessibilityElement(children: .combine)
  }
}

struct RangeCard: View {
  let range: Row

  private func km(_ key: String) -> Double? { range.num("trips:range-" + key) }

  var body: some View {
    if let total = km("total") ?? km("electric") {
      Card("Range from your own driving", systemImage: "location.north.line") {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(Words.number(total, 0)).font(.system(size: 40, weight: .bold, design: .rounded))
            .monospacedDigit()
          Text("km").foregroundStyle(Color.dMuted)
          if let margin = km("margin") {
            Text("± " + Words.number(margin, 0)).font(.subheadline).foregroundStyle(Color.dMuted)
          }
        }
        if let electric = km("electric"), let fuel = km("fuel"), electric + fuel > 0 {
          GeometryReader { proxy in
            HStack(spacing: 3) {
              Capsule().fill(Color.dElectric)
                .frame(width: max(6, (proxy.size.width - 3) * electric / (electric + fuel)))
              Capsule().fill(Color.dEngine)
            }
          }
          .frame(height: 10)
          .accessibilityHidden(true)
          HStack {
            Label(Words.number(electric, 0) + " km electric", systemImage: "bolt.fill")
              .foregroundStyle(Color.dElectric)
            Spacer()
            Label(Words.number(fuel, 0) + " km fuel", systemImage: "fuelpump.fill")
              .foregroundStyle(Color.dEngine)
          }
          .font(.caption.weight(.medium))
        }
      }
      .transition(.dArrive)
    }
  }
}

// MARK: - Charts

private struct TripCharts: View {
  private enum Measure: String, CaseIterable {
    case distance, consumption, cost
    var title: String {
      switch self {
      case .distance: return "Distance"
      case .consumption: return "Consumption"
      case .cost: return "Cost"
      }
    }
  }

  private struct Bar: Identifiable {
    let id: Int          // place in the chart, oldest first
    let trip: Trip
    let value: Double
  }

  let trips: [Trip]
  let partial: Bool
  let open: (Int) -> Void
  @State private var measure = Measure.distance
  @State private var selected: Int?
  @State private var kept: Int?

  private var bars: [Bar] {
    let drives = trips.filter { !$0.parked }.prefix(60).reversed()
    var out = [Bar]()
    for trip in drives {
      let value: Double?
      switch measure {
      case .distance: value = trip.km
      case .consumption: value = trip.consumption
      case .cost: value = trip.cost
      }
      if let value { out.append(Bar(id: out.count, trip: trip, value: value)) }
    }
    return out
  }

  private var tint: Color {
    switch measure {
    case .distance: return .dAccent
    case .consumption: return .dBlue
    case .cost: return .dPurple
    }
  }

  private func words(_ bar: Bar) -> String {
    switch measure {
    case .distance: return Words.number(bar.value) + " km"
    case .consumption: return Words.number(bar.value) + " kWh/100 km"
    case .cost: return Words.money(bar.value, bar.trip.currency)
    }
  }

  var body: some View {
    let bars = bars
    let chosen = kept.flatMap { i in bars.first { $0.id == i } }
    Card {
      Picker("Chart", selection: $measure) {
        ForEach(Measure.allCases, id: \.self) { item in Text(item.title).tag(item) }
      }
      .pickerStyle(.segmented)
      header(bars, chosen)
      if bars.isEmpty {
        InfoNote(text: "Not enough data for this chart yet.").frame(height: 150)
      } else {
        chart(bars, chosen)
      }
    }
    .animation(.dSmooth, value: measure)
    .onChange(of: measure) { _, _ in kept = nil }
    .onChange(of: selected) { _, now in
      guard let now, now != kept, bars.indices.contains(now) else { return }
      kept = now
      Haptic.select()
    }
  }

  private func header(_ bars: [Bar], _ chosen: Bar?) -> some View {
    HStack(alignment: .firstTextBaseline) {
      VStack(alignment: .leading, spacing: 2) {
        Text(chosen.map(words) ?? average(bars)).font(.title3.weight(.semibold)).monospacedDigit()
          .contentTransition(.numericText())
        Text(chosen.map { $0.trip.start.formatted(date: .abbreviated, time: .shortened) }
          ?? (partial ? "Average of the latest drives" : "Average per drive"))
          .font(.caption).foregroundStyle(Color.dMuted)
      }
      Spacer()
      if let chosen {
        Button("Open", systemImage: "chevron.right") { open(chosen.trip.id) }
          .buttonStyle(PillButtonStyle()).transition(.dMorph)
      }
    }
    .animation(.dSnappy, value: chosen?.id)
  }

  private func average(_ bars: [Bar]) -> String {
    guard let last = bars.last else { return "–" }
    let mean = bars.map(\.value).reduce(0, +) / Double(bars.count)
    return words(Bar(id: -1, trip: last.trip, value: mean))
  }

  private func chart(_ bars: [Bar], _ chosen: Bar?) -> some View {
    let width: CGFloat = max(3, min(26, 230 / CGFloat(max(bars.count, 8))))
    return Chart(bars) { bar in
      let faint = chosen != nil && chosen?.id != bar.id
      BarMark(x: .value("Drive", bar.id), y: .value(measure.title, bar.value), width: .fixed(width))
        .cornerRadius(4)
        .foregroundStyle(tint.opacity(faint ? 0.35 : 1))
        .accessibilityLabel(bar.trip.start.formatted())
        .accessibilityValue(words(bar))
    }
    .chartXAxis(.hidden)
    .chartXScale(domain: -1...max(bars.count, 8))
    .chartXSelection(value: $selected)
    .chartYAxis {
      AxisMarks(values: .automatic(desiredCount: 3)) { _ in
        AxisGridLine().foregroundStyle(Color.dBorder.opacity(0.4))
        AxisValueLabel().foregroundStyle(Color.dMuted)
      }
    }
    .frame(height: 170)
  }
}

// MARK: - Rows

private struct TripRow: View {
  let trip: Trip
  let detail: TripDetail?

  var body: some View {
    HStack(spacing: 14) {
      mark
      VStack(alignment: .leading, spacing: 5) {
        Text(trip.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
          .lineLimit(2).multilineTextAlignment(.leading)
        Text(when).font(.caption).foregroundStyle(Color.dMuted)
        facts
      }
      Spacer(minLength: 0)
      if trip.id > 0 {
        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Color.dBorder)
          .accessibilityHidden(true)
      }
    }
    .padding(14)
    .cardSurface()
    .accessibilityElement(children: .combine)
  }

  private var when: String {
    trip.start.formatted(date: .omitted, time: .shortened) + " · " + Words.duration(trip.duration)
  }

  @ViewBuilder private var mark: some View {
    let tint: Color = trip.parked ? .dMuted : .dAccent
    ZStack {
      RoundedRectangle(cornerRadius: 14, style: .continuous).fill(tint.opacity(0.12))
      if let route = detail?.route {
        RouteShape(segments: route.segments).stroke(
          tint, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
        )
        .padding(9)
      } else {
        Image(systemName: trip.parked ? "parkingsign" : "car.side.fill").foregroundStyle(tint)
      }
    }
    .frame(width: 54, height: 54)
    .accessibilityHidden(true)
  }

  private var facts: some View {
    FlowLayout(spacing: 10) {
      if !trip.parked { fact(Words.number(trip.km) + " km", "road.lanes") }
      if let kwh = trip.kwh { fact(Words.number(kwh) + " kWh", "bolt") }
      if let fuel = trip.fuel, fuel > 0 { fact(Words.number(fuel) + " L", "fuelpump") }
      if trip.cost != nil { fact(Words.money(trip.cost, trip.currency), "creditcard") }
      if let a = trip.socStart, let b = trip.socEnd {
        fact(Words.number(a, 0) + " → " + Words.number(b, 0) + "%", "battery.75percent")
      }
    }
  }

  private func fact(_ text: String, _ symbol: String) -> some View {
    HStack(spacing: 4) {
      Image(systemName: symbol).imageScale(.small).accessibilityHidden(true)
      Text(text).monospacedDigit()
    }
    .font(.caption).foregroundStyle(Color.dMuted)
  }
}


/// The outline of a drive, north up.
struct RouteShape: Shape {
  let segments: [[CLLocationCoordinate2D]]

  func path(in rect: CGRect) -> Path {
    var box = MKMapRect.null
    let lines = segments.map { $0.map(MKMapPoint.init) }
    for point in lines.joined() { box = box.union(MKMapRect(origin: point, size: MKMapSize())) }
    var path = Path()
    guard !box.isNull, box.width > 0 || box.height > 0 else { return path }
    let scale = min(rect.width / max(1, box.width), rect.height / max(1, box.height))
    let left = rect.midX - box.width * scale / 2
    let top = rect.midY - box.height * scale / 2
    for line in lines where line.count > 1 {
      path.addLines(line.map { CGPoint(x: left + ($0.x - box.minX) * scale, y: top + ($0.y - box.minY) * scale) })
    }
    return path
  }
}

// MARK: - Settings

private struct TripSettingsView: View {
  var body: some View {
    SettingsForm(get: "trips.settings.get", set: "trips.settings.set", sections: Self.sections)
  }

  private static let sections: [SettingSection] = [
    SettingSection(title: "Recording", symbol: "record.circle", fields: [
      SettingField(key: "enabled", title: "Record trips", kind: .toggle),
      SettingField(key: "keep_parked", title: "Keep parked time", kind: .toggle,
        note: "Energy used while parked gets entries of its own."),
      SettingField(key: "name_places", title: "Name the places", kind: .toggle),
      SettingField(key: "count_hold", title: "Count standing with the car on", kind: .toggle),
      SettingField(key: "join_minutes", title: "Join stops up to",
        kind: .number(0...240, step: 5, unit: " min"),
        note: "A shorter stop belongs to the same drive."),
    ]),
    SettingSection(title: "Costs", symbol: "creditcard", fields: [
      SettingField(key: "currency", title: "Currency", kind: .text),
      SettingField(key: "elec_price", title: "Electricity", kind: .optional(unit: "/ kWh", hint: "None")),
      SettingField(key: "fuel_price", title: "Fuel", kind: .optional(unit: "/ L", hint: "None")),
      SettingField(key: "loss_pct", title: "Charging loss", kind: .number(0...40, step: 1, unit: "%")),
    ]),
    SettingSection(title: "Range", symbol: "location.north.line", fields: [
      SettingField(key: "lowest_pct", title: "Battery left at the end",
        kind: .number(0...60, step: 1, unit: "%")),
      SettingField(key: "capacity_kwh", title: "Battery size", kind: .optional(unit: "kWh", hint: "Automatic")),
      SettingField(key: "tank_l", title: "Fuel tank", kind: .optional(unit: "L", hint: "Automatic")),
    ]),
    SettingSection(title: "Map in the car", symbol: "map", fields: [
      SettingField(key: "map_style", title: "Style", kind: .choice([
        ("auto", "Automatic"), ("light", "Light"), ("dark", "Dark"), ("satellite", "Satellite"),
        ("offline", "Offline"),
      ])),
      SettingField(key: "route_color", title: "Route colour", kind: .choice([
        ("speed", "By speed"), ("engine", "By engine use"), ("plain", "Plain"),
      ])),
    ]),
  ]
}
