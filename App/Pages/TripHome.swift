import SwiftUI

/// A period at a glance: the road driven, five figures that each open their chart, what stood out, the ways
/// driven often and the latest trips.
struct TripHome: View {
  let model: TripsModel
  @Binding var open: Int?
  let all: () -> Void
  @Environment(Session.self) private var session
  @State private var metric = TripMetric.distance
  @State private var chosen: Int?

  var body: some View {
    if case .failed(let why) = model.state { RetryNote(message: why) { Task { await model.load(session, force: true) } } }
    if let stats = model.stats {
      content(stats)
        .opacity(model.shown == model.query ? 1 : 0.6)
        .onChange(of: model.shown) { _, _ in chosen = nil }
    } else if model.state == .loading || model.state == .idle {
      SkeletonGrid(count: 1, height: 210)
      SkeletonGrid(count: 4, height: 92)
      SkeletonGrid(count: 1, height: 230)
    }
  }

  @ViewBuilder private func content(_ stats: TripStats) -> some View {
    if stats.first == nil && model.live == nil {
      EmptyNote("No drives yet", systemImage: "road.lanes", message: "Drive, and each trip appears here by itself.")
    } else {
      DistanceCard(stats: stats, kind: model.query.kind)
      figures(stats)
      HealthColumns {
        TripChartCard(stats: stats, metric: metric, chosen: $chosen) { query in model.choose(query, session) }
        if let live = model.live { LiveTripCard(trip: live) { open = live.id } }
        if !stats.records.isEmpty { RecordsCard(stats: stats) { open = $0 } }
        latest
        if !stats.ways.isEmpty { WaysCard(stats: stats) { open = $0 } }
        if !model.range.isEmpty { RangeCard(range: model.range) }
      }
    }
  }

  private func figures(_ stats: TripStats) -> some View {
    Tiles(minimum: 104, spacing: 10) {
      ForEach(TripMetric.allCases) { one in
        Button {
          Haptic.select()
          withAnimation(.dSmooth) {
            metric = one
            chosen = nil
          }
        } label: {
          TripFigure(metric: one, stats: stats, on: metric == one)
        }
        .buttonStyle(PressableStyle(haptic: false))
      }
    }
  }

  @ViewBuilder private var latest: some View {
    let trips: [Trip] = Array(model.trips.filter { !$0.parked }.prefix(4))
    if !trips.isEmpty {
      Card {
        HStack {
          CardTitle(title: "Latest trips", systemImage: "clock.arrow.circlepath")
          Spacer()
          Button("All trips", action: all).font(.footnote.weight(.semibold))
        }
        VStack(spacing: 0) {
          ForEach(trips) { trip in
            if trip.id != trips.first?.id { Divider().overlay(Color.dBorder.opacity(0.4)) }
            Button { open = trip.id } label: { TripLine(trip: trip) }.buttonStyle(PressableStyle(scale: 0.98))
          }
        }
      }
    }
  }
}

// MARK: - Distance

/// The period's distance: electric kilometres green, the engine's amber, and a mark where the period before
/// got to.
private struct DistanceCard: View {
  let stats: TripStats
  let kind: TripQuery.Kind

  var body: some View {
    let sums: TripSums = stats.totals
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        RollingText(text: Words.number(sums.km, sums.km >= 100 ? 0 : 1), size: 52)
        Text("km").font(.title3.weight(.semibold)).foregroundStyle(Color.dMuted)
        Spacer(minLength: 8)
        if sums.live {
          HStack(spacing: 6) {
            StatusDot(color: .dSuccess, pulsing: true)
            Text("Driving").font(.caption.weight(.bold)).foregroundStyle(Color.dSuccess)
          }
        }
      }
      .accessibilityElement(children: .combine)
      DistanceBar(km: sums.km, electric: sums.evKm, before: stats.before?.sums.km, live: sums.live).frame(height: 28)
      FlowLayout(spacing: 6) {
        FactChip(text: sums.drives == 1 ? "1 drive" : "\(sums.drives) drives", symbol: "car.side.fill", tint: .dAccent)
        if let part = sums.electric { FactChip(text: "\(Int((part * 100).rounded()))% electric", symbol: "bolt.fill", tint: .dElectric) }
        if let speed = sums.speed { FactChip(text: Words.number(speed, 0) + " km/h on the move", symbol: "gauge.with.dots.needle.50percent", tint: .dBlue) }
        if sums.stood > 60_000 { FactChip(text: "Stood " + Words.duration(sums.stood), symbol: "parkingsign", tint: .dMuted) }
      }
      if let before = stats.before, let change = TripWords.change(stats.change(.distance)) {
        Label {
          Text((change == "the same" ? "The same distance as " : change + " than ") + TripWords.span(before.from, before.to, today: stats.today, kind: kind == .week ? .week : .custom))
        } icon: {
          PeriodMark().scaleEffect(0.6)
        }
          .font(.footnote).foregroundStyle(Color.dMuted)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(18)
    .cardSurface(tint: .dAccent)
  }
}

/// The kilometres as a progress bar, full at the longer of the two periods. It fills when it appears, follows
/// every change, and light runs along it once; during a drive the light comes back every few seconds.
private struct DistanceBar: View {
  let km: Double
  let electric: Double
  let before: Double?
  let live: Bool
  @State private var arrived = false
  @State private var light = false

  private static let height: CGFloat = 16

  var body: some View {
    let most: Double = max(km, before ?? 0, 0.1)
    GeometryReader { proxy in
      let length: CGFloat = max(1, proxy.size.width)
      let filled: CGFloat = arrived && km > 0.05 ? max(Self.height, length * CGFloat(km / most)) : 0
      let green: CGFloat = filled * CGFloat(min(1, max(0, electric / max(km, 0.1))))
      ZStack(alignment: .leading) {
        Capsule().fill(Color.dText.opacity(0.1)).frame(height: Self.height)
        ZStack(alignment: .leading) {
          Rectangle().fill(LinearGradient(colors: [Color.dEngine.opacity(0.75), Color.dEngine], startPoint: .leading, endPoint: .trailing))
          Rectangle().fill(LinearGradient(colors: [Color.dElectric.opacity(0.7), Color.dElectric], startPoint: .leading, endPoint: .trailing))
            .frame(width: green)
          LinearGradient(colors: [.white.opacity(0), .white.opacity(0.5), .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
            .frame(width: 90)
            .offset(x: light ? length : -90)
        }
        .frame(width: filled, height: Self.height, alignment: .leading)
        .clipShape(Capsule())
        if let before, before > 0.05 {
          PeriodMark().offset(x: min(length - PeriodMark.width, length * CGFloat(before / most)))
            .opacity(arrived ? 1 : 0)
        }
      }
      .frame(maxHeight: .infinity)
    }
    .environment(\.layoutDirection, .leftToRight)
    .animation(.dGentle, value: arrived)
    .animation(.dGentle, value: km)
    .animation(.dGentle, value: electric)
    .animation(.dGentle, value: before)
    .onAppear { arrived = true }
    .task(id: live) { await shine() }
    .accessibilityHidden(true)
  }

  private func shine() async {
    guard !UIAccessibility.isReduceMotionEnabled else { return }
    var wait: Double = 0.7
    repeat {
      var still = Transaction()
      still.disablesAnimations = true
      withTransaction(still) { light = false }
      do { try await Task.sleep(for: .seconds(wait)) } catch { return }
      withAnimation(.easeInOut(duration: 1.1)) { light = true }
      wait = 3
    } while live && !Task.isCancelled
  }
}

/// Where the period before ended; the same mark stands in front of the comparison under the bar.
private struct PeriodMark: View {
  static let width: CGFloat = 4

  var body: some View {
    Capsule().fill(Color.dText.opacity(0.7)).frame(width: Self.width, height: 26)
  }
}

// MARK: - Figures

private struct TripFigure: View {
  let metric: TripMetric
  let stats: TripStats
  let on: Bool

  private var second: String {
    let sums = stats.totals
    switch metric {
    case .distance: return sums.drives > 0 ? Words.number(sums.km / Double(sums.drives), 1) + " km a drive" : ""
    case .power: return sums.kwhPer100.map { Words.number($0, 1) + " /100 km" } ?? ""
    case .fuel: return sums.fuelPer100.map { Words.number($0, 1) + " /100 km" } ?? ""
    case .cost: return sums.uncosted > 0 ? "\(sums.uncosted) without a price" : sums.costPer100.map { Words.number($0, 2) + " /100 km" } ?? ""
    case .time: return sums.moving != 0 ? "without standing" : ""
    }
  }

  var body: some View {
    let value: Double? = metric.value(stats.totals)
    let change: Double? = stats.change(metric)
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 5) {
        Image(systemName: metric.symbol).foregroundStyle(metric.tint).accessibilityHidden(true)
        Text(metric.title).foregroundStyle(on ? Color.dText : .dMuted).lineLimit(1).minimumScaleFactor(0.75)
      }
      .font(.caption.weight(.semibold))
      HStack(alignment: .firstTextBaseline, spacing: 3) {
        RollingText(text: metric.number(value), size: 21)
        let unit = metric.unit(stats.currency)
        if value != nil && !unit.isEmpty { Text(unit).font(.caption2).foregroundStyle(Color.dMuted).lineLimit(1) }
      }
      Text(second.isEmpty ? " " : second).font(.caption2).foregroundStyle(Color.dMuted).lineLimit(1).minimumScaleFactor(0.7)
      HStack(spacing: 3) {
        if let change, abs(change) >= 0.005 {
          Image(systemName: change < 0 ? "arrow.down.right" : "arrow.up.right").imageScale(.small)
          Text(TripWords.change(change) ?? "")
        } else {
          Text(" ")
        }
      }
      .font(.caption2.weight(.semibold)).foregroundStyle(Color.dMuted).lineLimit(1).minimumScaleFactor(0.7)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(11)
    .cardSurface(radius: 17, tint: on ? metric.tint : nil)
    .overlay { RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(metric.tint, lineWidth: on ? 2 : 0) }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityHint("Shows its chart")
  }
}

// MARK: - The chart

/// The bars of one figure: a finger slides along them, and the chosen one opens its days.
private struct TripChartCard: View {
  let stats: TripStats
  let metric: TripMetric
  @Binding var chosen: Int?
  let open: (TripQuery) -> Void

  var body: some View {
    let query: TripQuery? = chosen.flatMap(stats.query(of:))
    Card {
      HStack(alignment: .center, spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          Text(reading).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Color.dText).contentTransition(.numericText())
          Text(caption).font(.caption).foregroundStyle(Color.dMuted)
        }
        Spacer(minLength: 0)
        if let query {
          Button("Open", systemImage: "arrow.down.right.and.arrow.up.left") { open(query) }.buttonStyle(PillButtonStyle()).transition(.dMorph)
        }
      }
      .frame(minHeight: 44)
      .animation(.dSnappy, value: chosen)
      TripBars(stats: stats, metric: metric, chosen: $chosen).frame(height: 176)
      if metric == .distance && stats.totals.km - stats.totals.evKm > 0.05 {
        HStack(spacing: 14) {
          key("Electric", .dElectric)
          key("With the engine", .dEngine)
        }
      }
    }
  }

  private var reading: String {
    if let chosen { return metric.words(metric.value(stats.bars.sums(chosen)), stats.currency) }
    return stats.average(metric).map { metric.words($0, stats.currency) } ?? metric.words(metric.value(stats.totals), stats.currency)
  }

  private var caption: String {
    if let chosen { return TripWords.bar(chosen, stats) }
    guard stats.average(metric) != nil else { return "In all" }
    switch stats.unit {
    case .hour: return "On average an hour with a drive"
    case .day: return "On average a day with a drive"
    case .week: return "On average a week"
    case .month: return "On average a month"
    case .year: return "On average a year"
    }
  }

  private func key(_ text: String, _ tint: Color) -> some View {
    HStack(spacing: 6) {
      Circle().fill(tint).frame(width: 8, height: 8)
      Text(text).font(.caption).foregroundStyle(Color.dMuted)
    }
    .accessibilityElement(children: .combine)
  }
}

private struct TripBars: View {
  let stats: TripStats
  let metric: TripMetric
  @Binding var chosen: Int?

  var body: some View {
    let values: [Double?] = stats.bars.values(metric)
    let top: Double = max(values.compactMap { $0 }.max() ?? 0, 0.001)
    let count: Int = max(1, values.count)
    let gap: CGFloat = count > 60 ? 1 : count > 24 ? 3 : 6
    let average: Double? = stats.average(metric)
    VStack(spacing: 6) {
      GeometryReader { proxy in
        let height: CGFloat = proxy.size.height
        ZStack(alignment: .bottomLeading) {
          HStack(alignment: .bottom, spacing: gap) {
            ForEach(values.indices, id: \.self) { i in
              bar(i, values[i], top, height).opacity(chosen == nil || chosen == i ? 1 : 0.35)
            }
          }
          if let average, average <= top {
            Dash().stroke(Color.dMuted.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
              .frame(height: 1).offset(y: -height * CGFloat(average / top))
          }
          Scrubber { part, _ in choose(min(count - 1, Int(part * CGFloat(count)))) }
        }
      }
      labels
    }
    .environment(\.layoutDirection, .leftToRight)
    .animation(.dSmooth, value: metric)
    .animation(.dSmooth, value: stats.bars)
    .animation(.dSnappy, value: chosen)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(metric.title + " chart")
    .accessibilityValue(chosen.map { TripWords.bar($0, stats) + ", " + metric.words(values[$0], stats.currency) } ?? "\(count) bars")
    .accessibilityAdjustableAction { way in choose(min(count - 1, max(0, (chosen ?? -1) + (way == .increment ? 1 : -1)))) }
  }

  private func choose(_ i: Int) {
    guard i != chosen, stats.bars.keys.indices.contains(i) else { return }
    chosen = i
    Haptic.select()
  }

  @ViewBuilder private func bar(_ i: Int, _ value: Double?, _ top: Double, _ height: CGFloat) -> some View {
    let tall: CGFloat = max(value ?? 0 > 0 ? 4 : 2, height * CGFloat(max(0, value ?? 0) / top))
    let share: CGFloat = metric == .distance && stats.bars.km[i] > 0 ? CGFloat(stats.bars.evKm[i] / stats.bars.km[i]) : 1
    let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
    let tint: Color = metric == .distance ? .dElectric : metric.tint
    Group {
      if (value ?? 0) > 0 {
        VStack(spacing: 0) {
          if share < 0.995 { Color.dEngine.frame(height: tall * (1 - share)) }
          LinearGradient(colors: [tint, tint.opacity(0.7)], startPoint: .top, endPoint: .bottom)
        }
      } else {
        Color.dBorder.opacity(0.6)
      }
    }
    .frame(maxWidth: 34).frame(height: tall)
    .clipShape(shape)
    .frame(maxWidth: .infinity)
  }

  private var labels: some View {
    HStack(spacing: 0) {
      ForEach(stats.bars.keys.indices, id: \.self) { i in
        Color.clear.frame(maxWidth: .infinity).frame(height: 14)
          .overlay { if let text = TripWords.label(i, stats) { Text(text).fixedSize() } }
      }
    }
    .font(.caption2).foregroundStyle(Color.dMuted)
    .accessibilityHidden(true)
  }

  private struct Dash: Shape {
    func path(in rect: CGRect) -> Path {
      var path = Path()
      path.move(to: CGPoint(x: rect.minX, y: rect.midY))
      path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
      return path
    }
  }
}

// MARK: - What stood out, and the ways driven often

private struct RecordsCard: View {
  let stats: TripStats
  let open: (Int) -> Void

  var body: some View {
    Card("Stood out", systemImage: "trophy.fill", tint: .dAmber) {
      VStack(spacing: 0) {
        ForEach(stats.records) { best in
          if best.id != stats.records.first?.id { Divider().overlay(Color.dBorder.opacity(0.4)) }
          Button { open(best.trip) } label: { HealthRow(symbol: look(best).1, tint: look(best).2, title: look(best).0, detail: detail(best), trailing: value(best), code: false) }
            .buttonStyle(PressableStyle(scale: 0.98))
        }
      }
    }
  }

  private func look(_ best: TripStats.Best) -> (String, String, Color) {
    switch best.id {
    case "longest": return ("Longest drive", "point.topleft.down.to.point.bottomright.curvepath.fill", .dAccent)
    case "thriftiest": return ("Thriftiest on electricity", "leaf.fill", .dElectric)
    case "cheapest": return ("Cheapest for its distance", "arrow.down.circle.fill", .dBlue)
    default: return ("Most expensive", "creditcard.fill", .dPurple)
    }
  }

  private func detail(_ best: TripStats.Best) -> String {
    let date = best.start.formatted(.dateTime.day().month(.abbreviated))
    return Trip.way(best.from, best.to) + " · " + date + (best.id == "longest" ? "" : best.km.map { " · " + Words.number($0) + " km" } ?? "")
  }

  private func value(_ best: TripStats.Best) -> String {
    switch best.id {
    case "longest": return Words.number(best.value) + " km"
    case "thriftiest": return Words.number(best.value) + " kWh/100"
    case "cheapest": return Words.money(best.value, stats.currency) + "/100 km"
    default: return Words.money(best.value, stats.currency)
    }
  }
}

private struct WaysCard: View {
  let stats: TripStats
  let open: (Int) -> Void

  var body: some View {
    let most: Int = stats.ways.map(\.trips).max() ?? 1
    Card("Driven often", systemImage: "repeat", tint: .dBlue) {
      VStack(spacing: 14) {
        ForEach(stats.ways.prefix(5)) { way in
          Button { open(way.last) } label: { row(way, most) }.buttonStyle(PressableStyle(scale: 0.98))
            .contextMenu {
              Button("Open the latest", systemImage: "clock") { open(way.last) }
              if let best = way.best, best != way.last { Button("Open the cheapest", systemImage: "leaf") { open(best) } }
            }
        }
      }
    }
  }

  private func row(_ way: TripStats.Way, _ most: Int) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(Trip.way(way.from, way.to)).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText).lineLimit(1)
        Spacer(minLength: 4)
        Text("\(way.trips)×").font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Color.dBlue)
      }
      GeometryReader { proxy in
        ZStack(alignment: .leading) {
          Capsule().fill(Color.dBorder.opacity(0.35))
          Capsule().fill(Color.dBlue).frame(width: max(6, proxy.size.width * CGFloat(way.trips) / CGFloat(max(1, most))))
        }
      }
      .frame(height: 6)
      Text(facts(way)).font(.caption).monospacedDigit().foregroundStyle(Color.dMuted).lineLimit(1).minimumScaleFactor(0.75)
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  private func facts(_ way: TripStats.Way) -> String {
    var out: [String] = ["about " + Words.number(way.km) + " km", Words.duration(way.moving)]
    if let used = way.kwhPer100 { out.append(Words.number(used) + " kWh/100") }
    if let cost = way.cost { out.append(Words.money(cost, stats.currency)) }
    return out.joined(separator: " · ")
  }
}

struct RangeCard: View {
  let range: Row

  private func km(_ key: String) -> Double? { range.num("trips:range-" + key) }

  var body: some View {
    if let total = km("total") ?? km("electric") {
      Card("Range from your own driving", systemImage: "location.north.line") {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          RollingText(text: Words.number(total, 0), size: 38)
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
            Label(Words.number(electric, 0) + " km electric", systemImage: "bolt.fill").foregroundStyle(Color.dElectric)
            Spacer()
            Label(Words.number(fuel, 0) + " km fuel", systemImage: "fuelpump.fill").foregroundStyle(Color.dEngine)
          }
          .font(.caption.weight(.medium))
        }
      }
    }
  }
}
