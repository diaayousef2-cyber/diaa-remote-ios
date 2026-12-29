import SwiftUI

/// The car's trips: a period as a road with its figures, all its trips, places and settings.
struct TripsPage: View {
  private enum Part: String, CaseIterable {
    case overview = "Overview"
    case trips = "All trips"
    case places = "Places"
    case settings = "Settings"
  }

  @Environment(Session.self) private var session
  @State private var part = Part.overview
  @State private var open: Int?
  @State private var picking = false
  private let model = TripsModel.shared

  var body: some View {
    ScrollView {
      LazyVStack(spacing: 14) {
        Picker("Section", selection: $part) {
          ForEach(Part.allCases, id: \.self) { part in Text(part.rawValue).tag(part) }
        }
        .pickerStyle(.segmented)
        switch part {
        case .overview:
          PeriodBar(model: model, picking: $picking)
          TripHome(model: model, open: $open) { withAnimation(.dSmooth) { part = .trips } }
        case .trips:
          PeriodBar(model: model, picking: $picking)
          TripList(model: model, open: $open)
        case .places: PlacesView(model: model)
        case .settings: TripSettingsView()
        }
      }
      .pageColumn(1000)
      .animation(.dSmooth, value: part)
    }
    .refreshable {
      switch part {
      case .overview, .trips: await model.load(session, force: true)
      case .places: await model.loadPlaces(session, force: true)
      case .settings: break
      }
    }
    .needsWiFi(session)
    .pageBackground()
    .navigationTitle("Trips")
    .navigationDestination(item: $open) { id in TripDetailPage(id: id, model: model) }
    .sheet(isPresented: $picking) { TripDatesSheet(model: model) }
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        if part == .trips && !model.trips.isEmpty { ExportLink(title: "Export the loaded trips", item: export) }
      }
    }
    .task(id: session.online) {
      await model.load(session)
      if model.range.isEmpty { await model.loadRange(session) }
    }
    #if DEBUG
      .task {
        if Demo.show.hasPrefix("list") { part = .trips }
        if Demo.show == "dates" {
          try? await Task.sleep(for: .seconds(1))
          picking = true
        }
        if Demo.show.hasPrefix("range") {
          let today = TripDay.of(Date())
          model.choose(TripQuery(from: today - 75, to: today - 12), session)
        }
        if Demo.show.hasPrefix("year") { model.choose(TripQuery(.year), session) }
        if Demo.show.hasPrefix("week") { model.choose(TripQuery(.week), session) }
      }
      .onChange(of: model.trips.count) { _, count in
        guard let id = Demo.after("trip"), count > 0, open == nil else { return }
        // "far" is the long one that burned fuel.
        open = Int(id) ?? model.trips.first { ($0.km ?? 0) > 100 }?.id ?? model.trips.first { !$0.parked }?.id
      }
    #endif
  }

  private var export: ExportText {
    let rows = model.trips.map { $0.row.filter { $0.key != "outline" } }
    return ExportText(name: "Trips " + Words.wire(Date(), "yyyy-MM-dd"), csv: true) { csv(rows) }
  }
}

/// Which days: a week, a month, a year, all of them, or any two dates.
private struct PeriodBar: View {
  let model: TripsModel
  @Binding var picking: Bool
  @Environment(Session.self) private var session

  var body: some View {
    let kinds: [TripQuery.Kind] = TripQuery.Kind.allCases
    VStack(spacing: 10) {
      ChipPicker(
        options: kinds.map { ($0, $0.title) },
        selection: Binding(
          get: { model.query.kind }, set: { kind in if kind == .custom { picking = true } else { model.choose(TripQuery(kind), session) } }))
      HStack(spacing: 8) {
        arrow("Earlier", "chevron.left", -1)
        Button { picking = true } label: {
          HStack(spacing: 8) {
            Text(caption).font(.headline).foregroundStyle(Color.dText).contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.7)
            Image(systemName: "calendar").font(.subheadline.weight(.semibold)).foregroundStyle(Color.dAccent)
          }
          .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityHint("Chooses other dates")
        arrow("Later", "chevron.right", 1)
      }
      .animation(.dSmooth, value: caption)
    }
    .shimmer(model.state == .loading && model.shown != model.query)
  }

  private func arrow(_ title: String, _ symbol: String, _ way: Int) -> some View {
    let next: TripQuery? = model.neighbour(way)
    return Button(title, systemImage: symbol) { if let next { model.choose(next, session) } }
      .labelStyle(.iconOnly).buttonStyle(PillButtonStyle()).disabled(next == nil)
  }

  private var caption: String {
    guard let stats = model.stats, model.shown == model.query else { return "Reading" }
    if model.query.kind == .all { return "Since " + (stats.first ?? stats.from).date.formatted(.dateTime.day().month(.abbreviated).year()) }
    return TripWords.span(stats.from, stats.to, today: stats.today, kind: model.query.kind)
  }
}

// MARK: - All trips

private struct TripList: View {
  let model: TripsModel
  @Binding var open: Int?
  @Environment(Session.self) private var session
  @State private var search = ""

  private struct Group: Identifiable {
    let id: String
    var trips: [Trip]
  }

  /// In the car's order, a day after the other.
  private var groups: [Group] {
    var out: [Group] = []
    for trip in model.trips {
      if !search.isEmpty, ![trip.from, trip.to].contains(where: { $0.localizedCaseInsensitiveContains(search) }) { continue }
      let day: String = trip.row.str("day")
      if out.last?.id == day { out[out.count - 1].trips.append(trip) } else { out.append(Group(id: day, trips: [trip])) }
    }
    return out
  }

  var body: some View {
    let groups = groups
    if case .failed(let why) = model.state { RetryNote(message: why) { Task { await model.load(session, force: true) } } }
    if let live = model.live { LiveTripCard(trip: live) { open = live.id }.transition(.dArrive) }
    if model.stats == nil {
      if model.state == .loading || model.state == .idle { SkeletonRows(count: 6, height: 96) }
    } else if model.trips.isEmpty {
      EmptyNote("No trips", systemImage: "road.lanes", message: "Nothing was recorded on these days.")
    } else {
      SearchField(prompt: "Search the loaded trips", text: $search)
      if groups.isEmpty { InfoNote(text: "None of the loaded trips has that place.", symbol: "magnifyingglass") }
      ForEach(groups) { group in
        TripDayHeader(
          day: TripDay(group.id), today: model.stats?.today ?? TripDay.of(Date()), sums: model.days[group.id], currency: model.currency)
        ForEach(group.trips) { trip in
          Button { open = trip.id } label: {
            if trip.parked { ParkedLine(trip: trip) } else { TripCard(trip: trip, usual: model.stats?.totals) }
          }
          .buttonStyle(PressableStyle(scale: 0.98))
          .disabled(trip.id <= 0)
        }
      }
      if model.canGoOn { MoreRows(state: model.moreState) { Task { await model.more(session) } }.id(model.trips.count) }
    }
  }
}

/// A day with everything driven on it, also when only some of its trips are loaded: the sums are the car's.
struct TripDayHeader: View {
  let day: TripDay?
  let today: TripDay
  let sums: TripSums?
  let currency: String

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(day.map { TripWords.day($0, today) } ?? "Another day").font(.headline).foregroundStyle(Color.dText)
        Spacer(minLength: 0)
        if let sums, sums.drives > 0 {
          Text(sums.drives == 1 ? "1 drive" : "\(sums.drives) drives").font(.caption.weight(.medium)).foregroundStyle(Color.dMuted)
        }
      }
      if let sums {
        FlowLayout(spacing: 6) {
          ForEach([TripMetric.distance, .fuel, .power, .cost]) { metric in
            FactChip(text: metric.value(sums) == nil ? "– " + metric.unit("") : metric.words(metric.value(sums), currency), symbol: metric.symbol, tint: metric.tint)
          }
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.top, 14).padding(.horizontal, 2)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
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
      SettingField(key: "count_hold", title: "Count the battery hold", kind: .toggle,
        note: "Electric driving then ends where the car holds its battery."),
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
        ("speed", "By speed"), ("use", "By consumption"), ("height", "By height"), ("engine", "By engine use"), ("plain", "Plain"),
      ])),
    ]),
  ]
}
