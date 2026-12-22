import SwiftUI

/// What the loaded drives have in common, worked out once per change.
struct TripFacts {
  struct Day: Identifiable {
    let id: Date
    let trips: [Trip]
    var drives: [Trip] { trips.filter { !$0.parked } }
    func sum(_ part: (Trip) -> Double?) -> Double { drives.compactMap(part).reduce(0, +) }
  }

  let days: [Day]  // newest first
  let drives: Int  // loaded, not necessarily all of the period
  let average: Double?  // kWh/100 km
  let speed: Double?  // km/h over whole drives
  let costPerKm: Double?
  let cost: Double?
  let currency: String
  let electricShare: Double?  // of the distance, on drives that burned nothing

  init(_ trips: [Trip]) {
    let groups = Dictionary(grouping: trips) { Calendar.current.startOfDay(for: $0.start) }
    days = groups.map { Day(id: $0.key, trips: $0.value) }.sorted { $0.id > $1.id }
    self.drives = trips.filter { !$0.parked }.count
    let drives = trips.filter { !$0.parked && ($0.km ?? 0) >= 0.5 }
    let powered = drives.filter { $0.kwh != nil }
    average = Self.ratio(powered.compactMap(\.kwh), powered.compactMap(\.km)).map { $0 * 100 }
    let timed = drives.filter { $0.duration > 0 }
    speed = Self.ratio(timed.compactMap(\.km), timed.map { Double($0.duration) / 3_600_000 })
    let paid = drives.filter { $0.cost != nil }
    costPerKm = Self.ratio(paid.compactMap(\.cost), paid.compactMap(\.km))
    cost = paid.isEmpty ? nil : trips.compactMap(\.cost).reduce(0, +)
    currency = paid.first?.currency ?? ""
    let known = drives.filter { $0.fuel != nil }
    electricShare = Self.ratio(
      known.filter { $0.fuel == 0 }.compactMap(\.km), known.compactMap(\.km))
  }

  private static func ratio(_ a: [Double], _ b: [Double]) -> Double? {
    let below = b.reduce(0, +)
    return below > 0 ? a.reduce(0, +) / below : nil
  }

  /// What the averages and the small bars are made of.
  var covers: String { drives == 1 ? "last drive" : "last \(drives) drives" }

  /// The latest days in order of time, for the small bars of the tiles.
  func trend(_ part: (Trip) -> Double?) -> [Double] { days.prefix(14).reversed().map { $0.sum(part) } }

  /// Against the usual consumption: how much more or less, and its colour.
  func compare(_ trip: Trip) -> (part: Double, tint: Color)? {
    guard let average, average > 0, let used = trip.consumption else { return nil }
    let part = used / average - 1
    if part <= -0.08 { return (part, .dSuccess) }
    if part <= 0.15 { return (part, .dBlue) }
    return (part, part <= 0.4 ? .dAmber : .dDanger)
  }
}

// MARK: - Period

struct PeriodHero: View {
  let totals: Row
  let facts: TripFacts
  let partial: Bool

  var body: some View {
    let km = totals.num("km") ?? 0
    let fuel = totals.num("fuel") ?? 0
    // Distance, energy and fuel are the car's totals; the rest is worked out from the loaded drives.
    let covers = partial ? facts.covers : ""
    let bars = partial ? "bars: " + facts.covers : ""
    VStack(spacing: 12) {
      HStack(spacing: 18) {
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            RollingText(text: Words.number(km, 0), size: 48)
            Text("km").font(.title3.weight(.semibold)).foregroundStyle(Color.dMuted)
          }
          .accessibilityElement(children: .combine)
          FlowLayout(spacing: 6) {
            FactChip(text: "\(totals.int("drives")) drives", symbol: "car.side.fill", tint: .dAccent)
            FactChip(text: Words.duration(totals.int("duration")), symbol: "clock.fill", tint: .dPurple)
          }
        }
        Spacer(minLength: 0)
        if let share = facts.electricShare { ring(share) }
      }
      .padding(18)
      .cardSurface(tint: .dAccent)
      Tiles(minimum: 140, spacing: 12) {
        TrendTile(
          title: "Energy", value: Words.number(totals.num("kwh")), unit: "kWh", symbol: "bolt.fill",
          tint: .dElectric, trend: facts.trend(\.kwh), note: bars)
        if fuel > 0 {
          TrendTile(
            title: "Fuel", value: Words.number(fuel), unit: "L", symbol: "fuelpump.fill", tint: .dEngine,
            trend: facts.trend(\.fuel), note: bars)
        }
        if let cost = facts.cost {
          TrendTile(
            title: "Cost", value: Words.number(cost, 2),
            unit: facts.currency, symbol: "creditcard.fill", tint: .dPurple, trend: facts.trend(\.cost),
            note: covers)
        }
        if let average = facts.average {
          TrendTile(
            title: "Average", value: Words.number(average), unit: "kWh/100", symbol: "leaf.fill",
            tint: .dBlue, trend: facts.days.prefix(14).reversed().map { day in
              let km = day.sum(\.km)
              return km >= 0.5 ? day.sum(\.kwh) / km * 100 : 0
            }, note: covers)
        }
      }
    }
  }

  private func ring(_ share: Double) -> some View {
    VStack(spacing: 5) {
      ZStack {
        Circle().stroke(Color.dEngine, lineWidth: 11)
        Circle().trim(from: 0, to: share).stroke(Color.dElectric, lineWidth: 11)
          .rotationEffect(.degrees(-90))
        VStack(spacing: 0) {
          Image(systemName: "bolt.fill").font(.caption).foregroundStyle(Color.dElectric)
          Text("\(Int((share * 100).rounded()))%").font(.subheadline.weight(.bold)).monospacedDigit()
            .contentTransition(.numericText())
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
      }
      .frame(width: 78, height: 78).padding(6)
      Text("without fuel").font(.caption2).foregroundStyle(Color.dMuted)
      if partial { Text(facts.covers).font(.caption2).foregroundStyle(Color.dMuted) }
    }
    .animation(.dGentle, value: share)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Distance without fuel" + (partial ? ", " + facts.covers : ""))
    .accessibilityValue("\(Int((share * 100).rounded())) percent")
  }
}

/// Every day of the period as a square, stronger with more kilometres. A tap shows that day alone.
struct DriveCalendar: View {
  let facts: TripFacts
  let period: TripPeriod
  let anchor: Date
  let partial: Bool
  @Binding var day: Date?

  private var calendar: Calendar { Calendar.current }

  private var span: [Date] {
    let today = calendar.startOfDay(for: Date())
    if let unit = period.component, period != .year,
      let range = calendar.dateInterval(of: unit, for: anchor)
    {
      let count = calendar.dateComponents([.day], from: range.start, to: range.end).day ?? 0
      return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: range.start) }
    }
    // Longer periods: the weeks around the loaded drives, at most half a year.
    let newest = min(today, facts.days.first?.id ?? today)
    let oldest = facts.days.last?.id ?? newest
    let count = min(181, (calendar.dateComponents([.day], from: oldest, to: newest).day ?? 0) + 1)
    return (0..<count).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: newest) }
  }

  var body: some View {
    let days = span
    let km = Dictionary(uniqueKeysWithValues: facts.days.map { ($0.id, $0.sum(\.km)) })
    let top = max(km.values.max() ?? 0, 1)
    Card {
      if period == .week || period == .month {
        month(days, km, top)
      } else {
        weeks(days, km, top)
      }
    }
  }

  private var symbols: [String] {
    let all = calendar.veryShortWeekdaySymbols
    let first = calendar.firstWeekday - 1
    return Array(all[first...] + all[..<first])
  }

  private func lead(_ first: Date) -> Int {
    (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
  }

  private func month(_ days: [Date], _ km: [Date: Double], _ top: Double) -> some View {
    let empty = days.first.map(lead) ?? 0
    return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
      ForEach(symbols.indices, id: \.self) { i in
        Text(symbols[i]).font(.caption2.weight(.semibold)).foregroundStyle(Color.dMuted)
          .accessibilityHidden(true)
      }
      ForEach(0..<empty, id: \.self) { i in Color.clear.frame(height: 34).id("lead\(i)") }
      ForEach(days, id: \.self) { date in cell(date, km[date], top, height: 34, words: true) }
    }
  }

  private func weeks(_ days: [Date], _ km: [Date: Double], _ top: Double) -> some View {
    let empty = days.first.map(lead) ?? 0
    return ScrollView(.horizontal, showsIndicators: false) {
      LazyHGrid(rows: Array(repeating: GridItem(.fixed(20), spacing: 4), count: 7), spacing: 4) {
        ForEach(0..<empty, id: \.self) { i in Color.clear.frame(width: 20).id("lead\(i)") }
        ForEach(days, id: \.self) { date in
          cell(date, km[date], top, height: 20, words: false).frame(width: 20)
        }
      }
      .frame(height: 164)
    }
    .defaultScrollAnchor(.trailing)
  }

  private func cell(_ date: Date, _ km: Double?, _ top: Double, height: CGFloat, words: Bool)
    -> some View
  {
    let on = day == date
    let known = !partial || date > (facts.days.last?.id ?? .distantFuture)
    let part = (km ?? 0) / top
    let shape = RoundedRectangle(cornerRadius: height * 0.28, style: .continuous)
    return Button {
      Haptic.select()
      withAnimation(.dSmooth) { day = on ? nil : date }
    } label: {
      ZStack {
        shape.fill(part > 0 ? Color.dAccent.opacity(0.2 + 0.7 * part) : Color.dSurfaceAlt)
          .opacity(known ? 1 : 0.35)
        if words {
          Text(date.formatted(.dateTime.day())).font(.caption2.weight(part > 0 ? .bold : .regular))
            .monospacedDigit()
            .foregroundStyle(part > 0.55 ? Color.dOnAccent : part > 0 ? Color.dText : Color.dMuted)
        }
        if on { shape.strokeBorder(Color.dText, lineWidth: 2) }
      }
      .frame(height: height)
    }
    .buttonStyle(PressableStyle(haptic: false))
    .disabled((km ?? 0) <= 0)
    .accessibilityLabel(date.formatted(date: .abbreviated, time: .omitted))
    .accessibilityValue(Words.number(km ?? 0) + " km")
  }
}

// MARK: - Cards of the list

struct DayHeader: View {
  let day: TripFacts.Day
  /// More of this day is still to come: no sums yet.
  let unfinished: Bool

  var body: some View {
    let km = unfinished ? 0 : day.sum(\.km)
    HStack(spacing: 8) {
      Text(day.id.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
        .font(.subheadline.weight(.bold)).foregroundStyle(Color.dText)
      Spacer(minLength: 0)
      if km > 0 {
        FactChip(text: Words.number(km) + " km", symbol: "road.lanes", tint: .dAccent)
        FactChip(text: Words.number(day.sum(\.kwh)) + " kWh", symbol: "bolt.fill", tint: .dElectric)
      }
    }
    .padding(.top, 10).padding(.horizontal, 2)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
  }
}

/// A drive: its way drawn, where from and where to, and what it took.
struct TripCard: View {
  let trip: Trip
  let facts: TripFacts
  let detail: TripDetail?

  var body: some View {
    let against = facts.compare(trip)
    let tint = against?.tint ?? .dAccent
    HStack(spacing: 0) {
      picture(tint).frame(width: 104)
      VStack(alignment: .leading, spacing: 9) {
        HStack {
          Text(trip.start.formatted(date: .omitted, time: .shortened) + "  ·  " + Words.duration(trip.duration))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
          Spacer(minLength: 4)
          if let against, abs(against.part) >= 0.05 { difference(against.part, against.tint) }
        }
        .font(.caption.weight(.medium)).foregroundStyle(Color.dMuted)
        ends
        FlowLayout(spacing: 5) {
          FactChip(text: Words.number(trip.km) + " km", symbol: "road.lanes", tint: .dAccent)
          if let fuel = trip.fuel, fuel > 0 {
            FactChip(text: Words.number(fuel) + " L", symbol: "fuelpump.fill", tint: .dEngine)
          }
          if trip.cost != nil {
            FactChip(
              text: Words.money(trip.cost, trip.currency), symbol: "creditcard.fill", tint: .dPurple)
          }
        }
        if let a = trip.socStart, let b = trip.socEnd { MiniBattery(from: a, to: b) }
      }
      .padding(14)
    }
    .fixedSize(horizontal: false, vertical: true)
    .cardSurface()
    .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private func picture(_ tint: Color) -> some View {
    if OutlineShape.fits(trip.outline) {
      OutlineView(points: trip.outline, tint: tint)
    } else {
      ZStack {
        LinearGradient(
          colors: [tint.opacity(0.22), tint.opacity(0.07)], startPoint: .topLeading,
          endPoint: .bottomTrailing)
        if let route = detail?.route {
          RouteShape(segments: route.segments)
            .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            .padding(14)
        } else {
          Image(systemName: "car.side.fill").font(.title).foregroundStyle(tint)
        }
      }
      .accessibilityHidden(true)
    }
  }

  private func difference(_ part: Double, _ tint: Color) -> some View {
    HStack(spacing: 3) {
      Image(systemName: part < 0 ? "arrow.down.right" : "arrow.up.right").imageScale(.small)
      Text("\(Int((abs(part) * 100).rounded()))%")
    }
    .foregroundStyle(tint).fontWeight(.bold)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      "\(Int((abs(part) * 100).rounded())) percent \(part < 0 ? "less" : "more") energy than your \(facts.covers)")
  }

  private var ends: some View {
    VStack(alignment: .leading, spacing: 5) {
      end(trip.from.isEmpty ? "Start" : trip.from, .dSuccess, known: !trip.from.isEmpty)
      end(trip.to.isEmpty ? "Finish" : trip.to, .dDanger, known: !trip.to.isEmpty)
    }
  }

  private func end(_ name: String, _ tint: Color, known: Bool) -> some View {
    HStack(spacing: 8) {
      Image(systemName: "mappin.circle.fill").foregroundStyle(tint).accessibilityHidden(true)
      Text(name).foregroundStyle(known ? Color.dText : Color.dMuted).lineLimit(1)
    }
    .font(.subheadline.weight(known ? .semibold : .regular))
  }
}

/// The battery before and after, as one bar.
struct MiniBattery: View {
  let from: Double
  let to: Double

  var body: some View {
    let low = min(from, to) / 100
    let high = max(from, to) / 100
    HStack(spacing: 8) {
      GeometryReader { proxy in
        ZStack(alignment: .leading) {
          Capsule().fill(Color.dSurfaceAlt)
          Capsule().fill((to > from ? Color.dSuccess : Color.dAmber).opacity(0.6))
            .frame(width: proxy.size.width * high)
          Capsule().fill(Color.dElectric).frame(width: proxy.size.width * low)
        }
      }
      .frame(height: 7)
      .environment(\.layoutDirection, .leftToRight)
      Text("\(Words.number(from, 0)) → \(Words.number(to, 0))%").font(.caption2.weight(.semibold))
        .monospacedDigit().foregroundStyle(Color.dMuted).fixedSize()
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Battery from \(Words.number(from, 0)) to \(Words.number(to, 0)) percent")
  }
}

/// Time spent parked: a thin line between the drives.
struct ParkedLine: View {
  let trip: Trip

  var body: some View {
    HStack(spacing: 10) {
      Rectangle().fill(Color.dBorder).frame(width: 18, height: 1)
      Image(systemName: "parkingsign.circle.fill").foregroundStyle(Color.dBlue)
      Text(Words.duration(trip.duration)).monospacedDigit().foregroundStyle(Color.dText)
      if !trip.from.isEmpty { Text(trip.from).lineLimit(1) }
      if let kwh = trip.kwh, kwh >= 0.05 {
        Label(Words.number(kwh) + " kWh", systemImage: "bolt.fill").labelStyle(.titleAndIcon)
          .foregroundStyle(Color.dAmber).monospacedDigit()
      }
      Rectangle().fill(Color.dBorder).frame(maxWidth: .infinity).frame(height: 1)
    }
    .font(.caption.weight(.medium)).foregroundStyle(Color.dMuted)
    .padding(.vertical, 6)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("Parked " + Words.duration(trip.duration))
  }
}

// MARK: - A drive against the usual ones

struct CompareCard: View {
  let trip: Trip
  let facts: TripFacts

  var body: some View {
    let perKm: Double? = {
      guard let km = trip.km, km >= 0.5, let cost = trip.cost else { return nil }
      return cost / km
    }()
    let speed: Double? = {
      guard let km = trip.km, trip.duration > 60000 else { return nil }
      return km / (Double(trip.duration) / 3_600_000)
    }()
    if facts.days.reduce(0, { $0 + $1.drives.count }) > 2, trip.consumption != nil || perKm != nil {
      Card("Against your " + facts.covers, systemImage: "scalemass.fill") {
        if let used = trip.consumption, let usual = facts.average {
          bar("Energy", "leaf.fill", used, usual, "kWh/100 km", 1, facts.compare(trip)?.tint ?? .dBlue)
        }
        if let speed, let usual = facts.speed {
          bar("Speed", "gauge.with.dots.needle.50percent", speed, usual, "km/h", 0, .dPurple)
        }
        if let perKm, let usual = facts.costPerKm {
          bar("Cost", "creditcard.fill", perKm, usual, trip.currency + "/km", 2, .dAccent)
        }
      }
    }
  }

  private func bar(
    _ title: String, _ symbol: String, _ value: Double, _ usual: Double, _ unit: String, _ digits: Int,
    _ tint: Color
  ) -> some View {
    let top = max(value, usual) * 1.15
    return VStack(spacing: 6) {
      HStack {
        Label(title, systemImage: symbol).foregroundStyle(tint)
        Spacer()
        Text(Words.number(value, digits) + " " + unit).monospacedDigit().foregroundStyle(Color.dText)
      }
      .font(.footnote.weight(.semibold))
      GeometryReader { proxy in
        ZStack(alignment: .leading) {
          Capsule().fill(Color.dSurfaceAlt)
          Capsule().fill(tint).frame(width: top > 0 ? proxy.size.width * value / top : 0)
          Capsule().fill(Color.dText).frame(width: 3, height: 20)
            .offset(x: top > 0 ? proxy.size.width * usual / top - 1.5 : 0)
        }
        .frame(maxHeight: .infinity)
      }
      .frame(height: 12).padding(.vertical, 4)
      .environment(\.layoutDirection, .leftToRight)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(title)
    .accessibilityValue(
      "\(Words.number(value, digits)) \(unit), on average \(Words.number(usual, digits))")
  }
}
