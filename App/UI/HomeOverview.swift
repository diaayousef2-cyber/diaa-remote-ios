import SwiftUI

/// What the rest of DiaaTool has to say, from the car's memory: weather, service and faults, the last drive,
/// and what automations did. Works over Bluetooth too.
struct OverviewCards: View {
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router
  @State private var overview = Row()
  @State private var route: [Int] = []

  var body: some View {
    Group {
      if overview.isEmpty {
        Color.clear.frame(height: 1).padding(.bottom, -15)
      } else {
        VStack(spacing: 14) {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 14) {
            if !overview.obj("weather").isEmpty {
              tile(.weather) { WeatherTile(weather: overview.obj("weather")) }
            }
            if !overview.obj("faults").isEmpty || !overview.obj("service").isEmpty {
              tile(.health) { HealthTile(overview: overview) }
            }
          }
          if !overview.obj("trip").isEmpty { tile(.trips) { TripTile(trip: overview.obj("trip"), route: route) } }
          if !overview.obj("automations").isEmpty {
            tile(.automations) { RulesTile(rules: overview.obj("automations")) }
          }
        }
        .transition(.dArrive)
      }
    }
    .task(id: session.connection) { await load() }
  }

  @ViewBuilder private func tile<Tile: View>(_ page: Page, @ViewBuilder _ content: () -> Tile) -> some View {
    if router.shows(page) {
      Button { router.open(page) } label: { content() }.buttonStyle(PressableStyle(scale: 0.98))
    } else {
      content()
    }
  }

  private func load() async {
    if overview.isEmpty, let known = PageCache.get("overview", session) { overview = known }
    guard session.online, session.can("overview") else { return }
    guard let answer = try? await session.request("overview.get") else { return }
    PageCache.put("overview", answer, session)
    withAnimation(.dSmooth) { overview = answer }
    await loadRoute(answer.obj("trip"))
  }

  /// The way of the last drive, once per drive and only over Wi-Fi.
  private func loadRoute(_ trip: Row) async {
    guard !trip.isEmpty, !trip.flag("live"), session.kind == .wifi, session.can("trips") else { return }
    let start: Int = trip.int("start")
    if let known = PageCache.get("overview.route", session), known.int("start") == start {
      route = known.ints("outline")
      return
    }
    guard let answer = try? await session.request("trips.get") else { return }
    let row: Row? = answer.rows("rows").first { $0.int("start") == start }
    let outline: [Int] = row?.ints("outline") ?? []
    PageCache.put("overview.route", ["start": start, "outline": outline], session)
    withAnimation(.dSmooth) { route = outline }
  }
}

/// The weather's picture: one symbol in its own colours.
struct WeatherMark: View {
  let family: String
  var size: CGFloat = 30
  var body: some View {
    Image(systemName: Self.symbol(family)).font(.system(size: size))
      .symbolRenderingMode(.multicolor)
      .accessibilityHidden(true)
  }
  static func symbol(_ family: String) -> String {
    switch family {
    case "sun": return "sun.max.fill"
    case "partly": return "cloud.sun.fill"
    case "rain": return "cloud.rain.fill"
    case "storm": return "cloud.bolt.rain.fill"
    case "snow": return "cloud.snow.fill"
    case "fog": return "cloud.fog.fill"
    default: return "cloud.fill"
    }
  }
}

private struct WeatherTile: View {
  let weather: Row
  var body: some View {
    let family: String = weather.str("family")
    let warm: Bool = family == "sun" || family == "partly"
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top) {
        RollingText(text: Show.whole(weather.num("temperature")) + "°", size: 32)
        Spacer(minLength: 0)
        WeatherMark(family: family)
      }
      VStack(alignment: .leading, spacing: 1) {
        Text(weather.str("text")).font(.subheadline.weight(.medium)).foregroundStyle(Color.dText)
        Text(weather.str("place")).font(.caption).foregroundStyle(Color.dMuted)
      }
      .lineLimit(1)
    }
    .frame(maxWidth: .infinity, minHeight: 86, alignment: .leading)
    .padding(14)
    .background {
      LinearGradient(
        colors: [(warm ? Color.dAmber : Color.dBlue).opacity(0.28), Color.dBlue.opacity(0.08)], startPoint: .topTrailing,
        endPoint: .bottomLeading)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
    }
    .cardSurface()
    .accessibilityElement(children: .combine)
  }
}

private struct HealthTile: View {
  let overview: Row
  var body: some View {
    let faults: Row = overview.obj("faults")
    let service: Row = overview.obj("service")
    let active: Int = faults.int("active")
    let warnings: Int = overview.int("warnings")
    let bad: Bool = active + warnings > 0
    let tint: Color = bad ? .dDanger : .dSuccess
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 0) {
          RollingText(text: "\(active)", size: 32, color: bad ? tint : .dText)
          Text(active == 1 ? "active fault" : "active faults").font(.caption).foregroundStyle(Color.dMuted)
        }
        Spacer(minLength: 0)
        Image(systemName: bad ? "exclamationmark.triangle.fill" : "checkmark.seal.fill").font(.title2).foregroundStyle(tint)
      }
      Text(note(service, warnings)).font(.caption.weight(.medium)).foregroundStyle(Color.dMuted).lineLimit(1)
        .minimumScaleFactor(0.8)
    }
    .frame(maxWidth: .infinity, minHeight: 86, alignment: .leading)
    .padding(14)
    .cardSurface(tint: bad ? tint : nil)
    .accessibilityElement(children: .combine)
  }

  private func note(_ service: Row, _ warnings: Int) -> String {
    if warnings > 0 { return warnings == 1 ? "1 warning light" : "\(warnings) warning lights" }
    if let km = service.num("km") { return km < 0 ? "Service overdue" : "Service in \(Show.whole(km)) km" }
    if let days = service.num("days") { return days < 0 ? "Service overdue" : "Service in \(Show.whole(days)) days" }
    return "Car health"
  }
}

private struct TripTile: View {
  let trip: Row
  let route: [Int]
  var body: some View {
    let live: Bool = trip.flag("live")
    HStack(spacing: 14) {
      if route.count >= 4 {
        OutlineView(points: route, tint: .dBlue).frame(width: 76, height: 76)
      } else {
        IconBadge(symbol: live ? "location.fill" : "point.topleft.down.to.point.bottomright.curvepath.fill", tint: .dBlue, size: 64)
      }
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 6) {
          if live { StatusDot(color: .dSuccess, pulsing: true) }
          Text(live ? "Driving now" : "Last drive").font(.footnote.weight(.semibold)).foregroundStyle(Color.dMuted)
        }
        Text(way).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText).lineLimit(1).minimumScaleFactor(0.8)
        HStack(spacing: 6) {
          if let km = trip.num("km") { FactChip(text: Show.number(km) + " km", symbol: "road.lanes", tint: .dBlue) }
          FactChip(text: Words.duration(trip.int("duration")), symbol: "clock", tint: .dPurple)
          if let a = trip.num("socStart"), let b = trip.num("socEnd"), a > b {
            FactChip(text: "−" + Show.whole(a - b) + "%", symbol: "battery.50percent", tint: .dSuccess)
          }
        }
      }
      Spacer(minLength: 0)
    }
    .padding(14)
    .cardSurface()
    .accessibilityElement(children: .combine)
  }

  private var way: String {
    let from: String = trip.str("from")
    let to: String = trip.str("to")
    if from.isEmpty && to.isEmpty { return Words.time(trip.int("start")) }
    return to.isEmpty ? from : from.isEmpty ? to : from + " → " + to
  }
}

private struct RulesTile: View {
  let rules: Row
  var body: some View {
    let trouble: Int = rules.int("failing") + rules.int("broken")
    Card {
      HStack {
        CardTitle(title: "Automations", systemImage: "wand.and.stars", tint: .dPurple)
        Spacer(minLength: 4)
        if !rules.flag("active") {
          ArtTag(text: "Stopped", tint: .dWarning)
        } else if trouble > 0 {
          ArtTag(text: trouble == 1 ? "1 problem" : "\(trouble) problems", tint: .dDanger)
        }
      }
      HStack(spacing: 0) {
        figure("\(rules.int("on"))", "on", .dText)
        figure("\(rules.int("ranToday"))", "ran today", .dSuccess)
        figure("\(rules.int("failedToday"))", "failed today", rules.int("failedToday") > 0 ? .dDanger : .dMuted)
      }
      ForEach(Array(rules.rows("rows").prefix(3).enumerated()), id: \.offset) { _, row in
        let problem: String = row.str("problem")
        HStack(spacing: 10) {
          Image(systemName: problem.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
            .foregroundStyle(problem.isEmpty ? Color.dSuccess : Color.dDanger)
          Text(row.str("name")).font(.subheadline).foregroundStyle(Color.dText).lineLimit(1)
          Spacer(minLength: 6)
          if row.int("at") > 0 {
            AgeText(date: Words.date(row.int("at"))).font(.caption).foregroundStyle(Color.dMuted)
          }
        }
      }
    }
    .accessibilityElement(children: .combine)
  }

  private func figure(_ value: String, _ name: String, _ tint: Color) -> some View {
    VStack(spacing: 1) {
      RollingText(text: value, size: 22, color: tint)
      Text(name).font(.caption2).foregroundStyle(Color.dMuted)
    }
    .frame(maxWidth: .infinity)
  }
}
