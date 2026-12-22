import SwiftUI

/// The car's own weather: now, the next hours, the days, the air. Works over Bluetooth too.
struct WeatherPage: View {
  @Environment(Session.self) private var session
  @State private var report = Row()
  @State private var state = LoadState.idle
  @State private var asked = false

  private var zone: TimeZone { TimeZone(identifier: report.str("zone")) ?? .current }

  var body: some View {
    ScrollView {
      LazyVStack(spacing: 14) {
        if case .failed(let why) = state { RetryNote(message: why) { Task { await load() } } }
        if !report.str("error").isEmpty {
          Banner(text: report.str("error"), symbol: "exclamationmark.icloud.fill", tint: .dWarning)
        }
        if report.has("now") {
          content
        } else if state == .ready {
          PictureNote(
            text: report.flag("enabled") ? "No forecast yet" : "The weather is switched off in the car",
            symbol: "cloud.sun.fill")
          if report.flag("enabled") { refresh.buttonStyle(PillButtonStyle(prominent: true)) }
        } else if state != .failed(problem) {
          SkeletonGrid(count: 1, height: 240)
          SkeletonGrid(count: 4, height: 110)
        }
        if session.can("features") && !report.isEmpty {
          CardTitle(title: "Settings", systemImage: "slider.horizontal.3")
            .frame(maxWidth: .infinity, alignment: .leading)
          FeatureRows(section: "weather")
        }
      }
      .pageColumn(860)
      .animation(.dSmooth, value: report.int("updatedAt"))
    }
    .refreshable { await load() }
    .pageBackground()
    .navigationTitle("Weather")
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        if report.has("now") { refresh }
      }
    }
    .task(id: session.online) {
      if report.isEmpty, let known = PageCache.get("weather", session) { report = known }
      if session.online { await load() }
    }
    .task(id: report.flag("busy")) {
      // Nothing tells the end of an update: look again now and then, only while this page is open.
      while !Task.isCancelled && report.flag("busy") {
        try? await Task.sleep(for: .seconds(session.kind == .bluetooth ? 8 : 3))
        if !Task.isCancelled && session.online { await load() }
      }
    }
  }

  private var problem: String {
    if case .failed(let why) = state { return why }
    return ""
  }

  private var refresh: some View {
    Button("Update now", systemImage: "arrow.clockwise") { Task { await update() } }
      .disabled(!session.online || report.flag("busy") || asked)
  }

  private func load() async {
    if report.isEmpty { state = .loading }
    do {
      let answer = try await session.request("weather.get")
      PageCache.put("weather", answer, session)
      withAnimation(.dSmooth) {
        report = answer
        state = .ready
      }
    } catch {
      state = Task.isCancelled ? .idle : .failed(error.localizedDescription)
    }
  }

  private func update() async {
    asked = true
    defer { asked = false }
    do {
      _ = try await session.request("weather.refresh")
      Haptic.success()
      await load()
    } catch {
      Haptic.error()
      session.toast(error.localizedDescription, .warning)
    }
  }

  // MARK: Parts

  @ViewBuilder private var content: some View {
    let now = report.obj("now")
    let days = report.rows("days")
    WeatherHero(report: report, night: isNight(now.int("at"), days))
    ForEach(Array(report.rows("alerts").enumerated()), id: \.offset) { _, alert in
      AlertCard(alert: alert, zone: zone)
    }
    HoursCard(hours: report.rows("hours"), zone: zone) { isNight($0, days) }
    DaysCard(days: days)
    if let today = days.first { SunCard(day: today, zone: zone) }
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
      WindTile(now: now)
      if let humidity = now.num("humidity") { gauge("Humidity", humidity, 100, "%", "humidity.fill", .dBlue) }
      if let uv = now.num("uv") { gauge("UV", uv, 11, "", "sun.max.fill", uvTint(uv)) }
      if let rain = now.num("rainChance") { gauge("Rain", rain, 100, "%", "umbrella.fill", .dSky) }
      if let cloud = now.num("cloud") { gauge("Clouds", cloud, 100, "%", "cloud.fill", .dMuted) }
      if let seen = now.num("visibility") {
        gauge("Visibility", seen / 1000, 20, "km", "eye.fill", seen < 2000 ? .dWarning : .dAccent)
      }
      if let pressure = now.num("pressure") {
        gauge("Pressure", pressure, 1050, "hPa", "barometer", .dPurple, from: 970)
      }
    }
    if report.has("air") { AirCard(air: report.obj("air")) }
    footer
  }

  private var footer: some View {
    VStack(spacing: 4) {
      if report.int("updatedAt") > 0 {
        AgeText(date: Words.date(report.int("updatedAt")), prefix: "Updated ")
      }
      Text([report.str("source"), report.str("attribution")].filter { !$0.isEmpty }.joined(separator: " · "))
        .multilineTextAlignment(.center)
    }
    .font(.caption2).foregroundStyle(Color.dMuted).padding(.top, 4)
  }

  private func isNight(_ at: Int, _ days: [Row]) -> Bool {
    let date = Words.date(at)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    for day in days {
      guard let rise = SunTime.date(day["sunrise"], day: day.str("day"), zone: zone),
        let set = SunTime.date(day["sunset"], day: day.str("day"), zone: zone),
        calendar.isDate(rise, inSameDayAs: date)
      else { continue }
      return date < rise || date > set
    }
    let hour = calendar.component(.hour, from: date)
    return hour < 6 || hour >= 19
  }

  private func uvTint(_ uv: Double) -> Color {
    uv < 3 ? .dSuccess : uv < 6 ? .dAmber : uv < 8 ? .dEngine : .dDanger
  }

  private func gauge(
    _ title: String, _ value: Double, _ top: Double, _ unit: String, _ symbol: String, _ tint: Color,
    from low: Double = 0
  ) -> some View {
    HStack(spacing: 14) {
      RingGauge(value: (value - low) / (top - low), tint: tint, lineWidth: 7) {
        Image(systemName: symbol).font(.subheadline).foregroundStyle(tint)
      }
      .frame(width: 56, height: 56)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.caption).foregroundStyle(Color.dMuted)
        HStack(alignment: .firstTextBaseline, spacing: 3) {
          RollingText(text: Words.number(value, unit == "km" ? 1 : 0), size: 21)
          Text(unit).font(.caption2).foregroundStyle(Color.dMuted)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(14)
    .cardSurface(tint: tint)
    .accessibilityElement(children: .combine)
  }
}

/// Sunrise and sunset come as a time stamp or as the clock of the place.
enum SunTime {
  static func date(_ value: Any?, day: String, zone: TimeZone) -> Date? {
    let row: Row = ["v": value ?? NSNull()]
    if let ms = row.whole("v"), ms > 1_000_000_000 { return Words.date(ms) }
    let clock = String(row.str("v").suffix(5))
    let parts = clock.split(separator: ":").compactMap { Int($0) }
    let date = day.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 2, date.count == 3 else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return calendar.date(
      from: DateComponents(year: date[0], month: date[1], day: date[2], hour: parts[0], minute: parts[1]))
  }

  static func clock(_ date: Date, _ zone: TimeZone) -> String {
    var style = Date.FormatStyle(date: .omitted, time: .shortened)
    style.timeZone = zone
    return date.formatted(style)
  }

  static func hour(_ date: Date, _ zone: TimeZone) -> String {
    var style = Date.FormatStyle().hour()
    style.timeZone = zone
    return date.formatted(style)
  }
}

private func degrees(_ value: Double?) -> String { Words.number(value, 0) + "°" }

// MARK: - Now

private struct WeatherHero: View {
  let report: Row
  let night: Bool

  var body: some View {
    let now = report.obj("now")
    let today = report.rows("days").first ?? [:]
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Image(systemName: "location.fill").font(.caption)
        Text(report.str("place")).font(.headline).lineLimit(1)
        Spacer(minLength: 0)
      }
      Spacer(minLength: 0)
      Text(degrees(now.num("temperature")))
        .font(.system(size: 84, weight: .thin, design: .rounded)).monospacedDigit()
        .contentTransition(.numericText())
      Text(now.str("text")).font(.title3.weight(.semibold))
      HStack(spacing: 14) {
        if today.has("max") {
          Label(degrees(today.num("max")), systemImage: "arrow.up")
          Label(degrees(today.num("min")), systemImage: "arrow.down")
        }
        if now.has("feelsLike") {
          Label("Feels like " + degrees(now.num("feelsLike")), systemImage: "thermometer.medium")
        }
      }
      .font(.subheadline.weight(.medium)).monospacedDigit()
      if report.flag("busy") {
        Label(
          report.str("step").isEmpty ? "Updating" : report.str("step"),
          systemImage: "arrow.triangle.2.circlepath"
        )
        .font(.caption.weight(.semibold)).padding(.top, 4)
      }
    }
    .foregroundStyle(.white)
    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
    .padding(20)
    .frame(maxWidth: .infinity, minHeight: 250, alignment: .leading)
    .background { SkyScene(sky: Sky(now), night: night) }
    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    .accessibilityElement(children: .combine)
  }
}

private struct AlertCard: View {
  let alert: Row
  let zone: TimeZone
  @State private var open = false

  private var symbol: String {
    switch alert.str("kind") {
    case "storm": return "cloud.bolt.rain.fill"
    case "freezing": return "thermometer.snowflake"
    case "snow": return "snowflake"
    case "rain": return "cloud.heavyrain.fill"
    case "fog": return "cloud.fog.fill"
    case "wind": return "wind"
    case "heat": return "thermometer.sun.fill"
    case "air": return "aqi.medium"
    default: return "exclamationmark.triangle.fill"
    }
  }

  var body: some View {
    let tint: Color = alert.int("severity") >= 2 ? .dDanger : .dAmber
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 12) {
        IconBadge(symbol: symbol, tint: tint)
        VStack(alignment: .leading, spacing: 2) {
          Text(alert.str("title")).font(.subheadline.weight(.bold)).foregroundStyle(Color.dText)
          if alert.int("at") > 0 {
            Text(SunTime.clock(Words.date(alert.int("at")), zone)).font(.caption).monospacedDigit()
              .foregroundStyle(Color.dMuted)
          }
        }
        Spacer(minLength: 0)
        Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(Color.dMuted)
          .rotationEffect(.degrees(open ? 180 : 0))
      }
      if open {
        Text(alert.str("detail")).font(.footnote).foregroundStyle(Color.dText).transition(.opacity)
      }
    }
    .padding(14)
    .cardSurface(tint: tint)
    .onTapGesture { withAnimation(.dSmooth) { open.toggle() } }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
  }
}

// MARK: - Hours

private struct HoursCard: View {
  let hours: [Row]
  let zone: TimeZone
  let night: (Int) -> Bool
  private let step: CGFloat = 54
  private let tall: CGFloat = 62

  var body: some View {
    let heat = hours.map { $0.num("temperature") ?? 0 }
    let low = heat.min() ?? 0
    let span = max(1, (heat.max() ?? 1) - low)
    if hours.count > 1 {
      Card("Next hours", systemImage: "clock.fill") {
        ScrollView(.horizontal, showsIndicators: false) {
          ZStack(alignment: .topLeading) {
            curve(heat, low, span).offset(y: 66)
            HStack(alignment: .top, spacing: 0) {
              ForEach(hours.indices, id: \.self) { i in column(hours[i], (heat[i] - low) / span, i) }
            }
          }
        }
        .environment(\.layoutDirection, .leftToRight)
      }
    }
  }

  private func y(_ part: Double) -> CGFloat { tall - 8 - (tall - 16) * part }

  private func curve(_ heat: [Double], _ low: Double, _ span: Double) -> some View {
    Path { path in
      for i in heat.indices {
        let point = CGPoint(x: step * (CGFloat(i) + 0.5), y: y((heat[i] - low) / span))
        guard i > 0 else {
          path.move(to: point)
          continue
        }
        let before = path.currentPoint ?? point
        let middle = (before.x + point.x) / 2
        path.addCurve(
          to: point, control1: CGPoint(x: middle, y: before.y), control2: CGPoint(x: middle, y: point.y))
      }
    }
    .stroke(
      LinearGradient(colors: [.dEngine, .dAmber, .dSky], startPoint: .top, endPoint: .bottom),
      style: StrokeStyle(lineWidth: 3, lineCap: .round))
    .frame(width: step * CGFloat(heat.count), height: tall)
    .accessibilityHidden(true)
  }

  private func column(_ hour: Row, _ part: Double, _ i: Int) -> some View {
    let dark = night(hour.int("at"))
    let sky = Sky(hour)
    let rain = hour.num("rainChance") ?? 0
    return VStack(spacing: 0) {
      Text(i == 0 ? "Now" : SunTime.hour(Words.date(hour.int("at")), zone))
        .font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(Color.dMuted)
        .frame(height: 16)
      Image(systemName: sky.symbol(night: dark)).font(.headline).foregroundStyle(sky.tint(night: dark))
        .frame(height: 28)
      Text(degrees(hour.num("temperature"))).font(.footnote.weight(.bold)).monospacedDigit()
        .foregroundStyle(Color.dText).frame(height: 22)
      Circle().fill(Color.dSurface).overlay(Circle().stroke(Color.dAmber, lineWidth: 2))
        .frame(width: 8, height: 8).offset(y: y(part) - tall / 2)
        .frame(height: tall)
      ZStack(alignment: .bottom) {
        RoundedRectangle(cornerRadius: 5).fill(Color.dSurfaceAlt)
        RoundedRectangle(cornerRadius: 5).fill(Color.dBlue).frame(height: max(0, 30 * rain / 100))
      }
      .frame(width: 18, height: 30)
      Text(rain >= 5 ? "\(Int(rain))%" : " ").font(.caption2).monospacedDigit()
        .foregroundStyle(Color.dBlue).frame(height: 18)
    }
    .frame(width: step)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(SunTime.hour(Words.date(hour.int("at")), zone))
    .accessibilityValue("\(degrees(hour.num("temperature"))), \(hour.str("text")), rain \(Int(rain)) percent")
  }
}

// MARK: - Days

private struct DaysCard: View {
  let days: [Row]

  var body: some View {
    let low = days.compactMap { $0.num("min") }.min() ?? 0
    let high = max(low + 1, days.compactMap { $0.num("max") }.max() ?? 1)
    if !days.isEmpty {
      Card("Days", systemImage: "calendar") {
        ForEach(days.indices, id: \.self) { i in row(days[i], i, low, high) }
      }
    }
  }

  private func name(_ day: Row, _ i: Int) -> String {
    if i == 0 { return "Today" }
    guard let date = Words.date(day.str("day"), "yyyy-MM-dd") else { return day.str("day") }
    return date.formatted(.dateTime.weekday(.abbreviated))
  }

  private func row(_ day: Row, _ i: Int, _ low: Double, _ high: Double) -> some View {
    let sky = Sky(day)
    let from = ((day.num("min") ?? low) - low) / (high - low)
    let to = ((day.num("max") ?? high) - low) / (high - low)
    let rain = day.num("rainChance") ?? 0
    return HStack(spacing: 10) {
      Text(name(day, i)).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
        .frame(width: 58, alignment: .leading)
      VStack(spacing: 0) {
        Image(systemName: sky.symbol(night: false)).foregroundStyle(sky.tint(night: false))
        if rain >= 10 {
          Text("\(Int(rain))%").font(.caption2.weight(.semibold)).foregroundStyle(Color.dBlue)
        }
      }
      .frame(width: 38)
      Text(degrees(day.num("min"))).foregroundStyle(Color.dMuted).frame(width: 36, alignment: .trailing)
      GeometryReader { proxy in
        let width = proxy.size.width
        ZStack(alignment: .leading) {
          Capsule().fill(Color.dSurfaceAlt)
          LinearGradient(colors: [.dSky, .dSuccess, .dAmber, .dEngine], startPoint: .leading, endPoint: .trailing)
            .mask(alignment: .leading) {
              Capsule().frame(width: max(8, width * (to - from))).offset(x: width * from)
            }
        }
      }
      .frame(height: 7)
      .environment(\.layoutDirection, .leftToRight)
      Text(degrees(day.num("max"))).fontWeight(.semibold).foregroundStyle(Color.dText)
        .frame(width: 36, alignment: .leading)
    }
    .font(.subheadline).monospacedDigit()
    .frame(minHeight: 36)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(name(day, i))
    .accessibilityValue(
      "\(day.str("text")), \(degrees(day.num("min"))) to \(degrees(day.num("max"))), rain \(Int(rain)) percent")
  }
}

// MARK: - Sun, wind and air

private struct SunCard: View {
  let day: Row
  let zone: TimeZone

  var body: some View {
    if let rise = SunTime.date(day["sunrise"], day: day.str("day"), zone: zone),
      let set = SunTime.date(day["sunset"], day: day.str("day"), zone: zone), set > rise
    {
      TimelineView(.everyMinute) { context in
        let part = context.date.timeIntervalSince(rise) / set.timeIntervalSince(rise)
        VStack(spacing: 6) {
          arc(part).frame(height: 92)
          HStack {
            Label(SunTime.clock(rise, zone), systemImage: "sunrise.fill")
            Spacer()
            Label(SunTime.clock(set, zone), systemImage: "sunset.fill")
          }
          .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Color.dAmber)
        }
      }
      .padding(16)
      .cardSurface(tint: .dAmber)
      .environment(\.layoutDirection, .leftToRight)
      .accessibilityElement(children: .combine)
    }
  }

  private func arc(_ part: Double) -> some View {
    GeometryReader { proxy in
      let size = proxy.size
      let up = part > 0 && part < 1
      let t = min(1, max(0, part))
      ZStack {
        curve(size).stroke(Color.dBorder, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [2, 6]))
        curve(size).trim(from: 0, to: t).stroke(Color.dAmber, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
        Image(systemName: up ? "sun.max.fill" : "moon.fill").font(.title2)
          .foregroundStyle(up ? Color.dAmber : Color.dPurple)
          .background(Circle().fill(Color.dSurface).frame(width: 34, height: 34))
          .position(point(t, size))
      }
    }
    .accessibilityHidden(true)
  }

  private func point(_ t: Double, _ size: CGSize) -> CGPoint {
    CGPoint(x: 20 + (size.width - 40) * t, y: size.height - 12 - (size.height - 34) * sin(t * .pi))
  }

  private func curve(_ size: CGSize) -> Path {
    Path { path in path.addLines((0...40).map { point(Double($0) / 40, size) }) }
  }
}

private struct WindTile: View {
  let now: Row

  var body: some View {
    let speed = (now.num("wind") ?? 0) * 3.6
    HStack(spacing: 14) {
      ZStack {
        Circle().stroke(Color.dAccent.opacity(0.25), lineWidth: 2)
        ForEach(0..<8, id: \.self) { i in
          Capsule().fill(Color.dMuted.opacity(i.isMultiple(of: 2) ? 0.9 : 0.4)).frame(width: 2, height: 5)
            .offset(y: -23).rotationEffect(.degrees(Double(i) * 45))
        }
        // Points where the wind goes: opposite to where it comes from.
        Image(systemName: "location.north.fill").font(.title3).foregroundStyle(Color.dAccent)
          .rotationEffect(.degrees((now.num("windFrom") ?? 0) + 180))
      }
      .frame(width: 56, height: 56)
      .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text("Wind").font(.caption).foregroundStyle(Color.dMuted)
        HStack(alignment: .firstTextBaseline, spacing: 3) {
          RollingText(text: Words.number(speed, 0), size: 21)
          Text("km/h").font(.caption2).foregroundStyle(Color.dMuted)
        }
        if let gust = now.num("gust") {
          Text("Gusts \(Words.number(gust * 3.6, 0))").font(.caption2).monospacedDigit()
            .foregroundStyle(Color.dMuted)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(14)
    .cardSurface(tint: .dAccent)
    .accessibilityElement(children: .combine)
  }
}

private struct AirCard: View {
  let air: Row
  private static let steps: [(Double, String, Color)] = [
    (50, "Good", .dSuccess), (100, "Moderate", .dAmber), (150, "Poor for sensitive people", .dEngine),
    (200, "Unhealthy", .dDanger), (300, "Very unhealthy", .dPurple), (500, "Hazardous", .dRed),
  ]

  var body: some View {
    let index = air.num("us")
    let step = Self.steps.first { (index ?? 0) <= $0.0 } ?? Self.steps[Self.steps.count - 1]
    Card("Air", systemImage: "aqi.medium") {
      if let index {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
          RollingText(text: Words.number(index, 0), size: 34)
          Text(step.1).font(.subheadline.weight(.semibold)).foregroundStyle(step.2)
        }
        GeometryReader { proxy in
          ZStack(alignment: .leading) {
            LinearGradient(
              colors: Self.steps.map(\.2), startPoint: .leading, endPoint: .trailing)
              .clipShape(Capsule())
            Circle().fill(.white).overlay(Circle().stroke(step.2, lineWidth: 4)).frame(width: 18, height: 18)
              .offset(x: (proxy.size.width - 18) * min(1, index / 300))
          }
        }
        .frame(height: 18)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
      }
      FlowLayout(spacing: 8) {
        if air.has("pm25") { FactChip(text: "PM2.5 " + Words.number(air.num("pm25"), 0), symbol: "aqi.low", tint: .dBlue) }
        if air.has("pm10") { FactChip(text: "PM10 " + Words.number(air.num("pm10"), 0), symbol: "aqi.high", tint: .dPurple) }
        if air.has("european") { FactChip(text: "European index " + Words.number(air.num("european"), 0), symbol: "globe.europe.africa.fill", tint: .dAccent) }
      }
    }
  }
}
