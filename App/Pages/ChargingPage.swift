import Charts
import SwiftUI
import UserNotifications

/// The battery, its limit and its schedule. Works the same over Bluetooth.
struct ChargingPage: View {
  @Environment(Session.self) private var session

  var body: some View {
    let charge = session.charge
    // Two minutes at least: a shorter curve says nothing.
    let curve: Bool = charge.history.count > 1 && charge.history[charge.history.count - 1].0.timeIntervalSince(charge.history[0].0) >= 120
    let plugged = charge.known && (charge.plugged || charge.plug == 5)
    ScrollView {
      VStack(spacing: 14) {
        AwayNote(known: charge.known, symbol: "bolt.batteryblock.fill", message: "The battery, its limit and its schedule appear here as soon as the car is reached.")
        if charge.known || session.online {
          ChargeBanner()
          ChargeHero()
          HealthColumns {
            if plugged && session.online { PlugCard().transition(.dArrive) }
            ScheduleCard().appearStagger(2)
            if curve { ChargeChart().transition(.dArrive) }
            ChargeEvents().appearStagger(3)
            NoticeCard().appearStagger(4)
          }
        }
      }
      .pageColumn(1120)
      .animation(.dSmooth, value: session.online)
      .animation(.dSmooth, value: curve)
      .animation(.dSmooth, value: plugged)
      .animation(.dSmooth, value: "\(charge.state ?? 0) \(charge.paused) \(charge.latched)")
    }
    .pageBackground()
    .navigationTitle("Charging")
    .watches(session.charge)
  }
}

/// The one thing worth knowing now, if there is one.
private struct ChargeBanner: View {
  @Environment(Session.self) private var session

  private var note: Banner? {
    let charge = session.charge
    guard charge.known else { return nil }
    if let state = charge.state, (5...8).contains(state) {
      return Banner(text: charge.stateName, symbol: "exclamationmark.triangle.fill", tint: .dDanger)
    }
    if charge.paused { return Banner(text: "Paused by you", symbol: "pause.circle.fill", tint: .dWarning) }
    if charge.latched, let limit = charge.limit {
      return Banner(text: "Held at \(limit)%", symbol: "hand.raised.fill", tint: .dBlue)
    }
    if charge.state == 9 {
      return Banner(text: "Waiting for the schedule", symbol: "calendar.badge.clock", tint: .dPurple)
    }
    return nil
  }

  var body: some View {
    if let note { note.transition(.dArrive) }
  }
}

// MARK: - Chart

private struct ChargeChart: View {
  @Environment(Session.self) private var session
  @State private var selected: Date?

  private struct Sample: Identifiable {
    let id: Int
    let date: Date
    let level: Double
  }

  private var samples: [Sample] {
    session.charge.history.enumerated().map { Sample(id: $0.offset, date: $0.element.0, level: $0.element.1) }
  }

  var body: some View {
    let samples = samples
    let low = max(0, (samples.map(\.level).min() ?? 0) - 4)
    let high = min(100, (samples.map(\.level).max() ?? 100) + 4)
    let began = samples.first?.date ?? Date(), ended = samples.last?.date ?? began
    let near = selected.flatMap { at in
      samples.min { abs($0.date.timeIntervalSince(at)) < abs($1.date.timeIntervalSince(at)) }
    }
    Card("Since the app opened", systemImage: "chart.xyaxis.line") {
      Chart {
        ForEach(samples) { sample in
          AreaMark(
            x: .value("Time", sample.date), yStart: .value("From", low),
            yEnd: .value("Battery", sample.level)
          )
          .foregroundStyle(
            LinearGradient(
              colors: [Color.dElectric.opacity(0.35), Color.dElectric.opacity(0.02)], startPoint: .top,
              endPoint: .bottom))
          LineMark(x: .value("Time", sample.date), y: .value("Battery", sample.level))
            .foregroundStyle(Color.dElectric).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
        .interpolationMethod(.monotone)
        if session.charge.enabled, let target = session.charge.target, Double(target) <= high {
          RuleMark(y: .value("Limit", Double(target)))
            .foregroundStyle(Color.dAccent).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        }
        if let near {
          RuleMark(x: .value("Time", near.date)).foregroundStyle(Color.dBorder)
            .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
              Text("\(Words.number(near.level))% · \(near.date.formatted(date: .omitted, time: .shortened))")
                .font(.caption.weight(.semibold)).monospacedDigit()
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule().fill(Color.dSurfaceAlt))
            }
          PointMark(x: .value("Time", near.date), y: .value("Battery", near.level))
            .foregroundStyle(Color.dElectric)
        }
      }
      .chartYScale(domain: low...max(high, low + 1))
      // A quarter of an hour at least: seconds would only look like a jump.
      .chartXScale(domain: began...max(ended, began.addingTimeInterval(900)))
      .chartXAxis {
        AxisMarks(values: .automatic(desiredCount: 4)) { _ in
          AxisGridLine().foregroundStyle(Color.dBorder.opacity(0.4))
          AxisValueLabel(format: .dateTime.hour().minute())
        }
      }
      .chartXSelection(value: $selected)
      .frame(height: 160)
      .accessibilityLabel("Battery level since the app opened")
    }
  }
}

// MARK: - Schedule

private struct ScheduleCard: View {
  @Environment(Session.self) private var session
  @State private var original = Row()
  @State private var plan = Row()
  @State private var state = LoadState.idle
  @State private var saving = false
  @State private var shakes = 0
  private static let moment = "yyyy-MM-dd HH:mm"

  private var changed: Row { plan.filter { !same($0.value, original[$0.key]) } }
  private var daily: Bool { plan.str("repeat") == "daily" }

  var body: some View {
    Card("Schedule", systemImage: "calendar.badge.clock") {
      if !session.online && original.isEmpty {
        InfoNote(text: "Shown once the car is reached.", symbol: "wifi.slash")
      } else if case .failed(let why) = state, session.online {
        RetryNote(message: why) { Task { await load() } }
      } else if original.isEmpty {
        SkeletonRows(count: 2, height: 54)
      } else {
        editor.disabled(!session.online)
      }
    }
    .task(id: session.online) { if session.online && original.isEmpty { await load() } }
    .animation(.dSmooth, value: plan.flag("enabled"))
    .animation(.dSmooth, value: daily)
    .animation(.dSmooth, value: plan.flag("onceEndOn"))
    .animation(.dSmooth, value: changed.isEmpty)
  }

  @ViewBuilder private var editor: some View {
    Toggle(isOn: Binding(get: { plan.flag("enabled") }, set: { enable($0) })) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Charge on schedule").font(.headline)
        Text(summary).font(.caption).foregroundStyle(Color.dMuted).contentTransition(.opacity)
      }
    }
    .tint(Color.dAccent)
    if plan.flag("enabled") {
      Picker("Repeat", selection: text("repeat")) {
        Text("Once").tag("once")
        Text("Every day").tag("daily")
      }
      .pickerStyle(.segmented)
      if daily {
        DayTrack(start: minutes("dailyStart"), end: minutes("dailyEnd"))
        HStack {
          Image(systemName: "bolt.fill").foregroundStyle(Color.dElectric)
          time("From", "dailyStart")
          Spacer()
          time("Until", "dailyEnd")
          Image(systemName: "stop.fill").foregroundStyle(Color.dPurple)
        }
        .labelsHidden()
      } else {
        if let window = onceWindow {
          DayTrack(start: .constant(window.0), end: .constant(window.1), editable: false)
            .allowsHitTesting(false)
        }
        moment("Start", "onceStart")
        Toggle("End at a set time", isOn: Binding(
          get: { plan.flag("onceEndOn") },
          set: { on in
            plan["onceEndOn"] = on
            if on && plan.str("onceEnd").isEmpty { plan["onceEnd"] = soon(hours: 7) }
          }))
          .tint(Color.dAccent)
        if plan.flag("onceEndOn") { moment("End", "onceEnd") }
      }
      InfoNote(text: "Times are those of the car's clock.")
    }
    Stepper(value: margin, in: marginRange) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Resume \(plan.int("margin"))% below the limit").monospacedDigit()
          .contentTransition(.numericText())
      }
    }
    if !changed.isEmpty {
      HStack {
        Button("Discard") { withAnimation(.dSmooth) { plan = original } }.buttonStyle(PillButtonStyle())
        Spacer()
        Button("Save", systemImage: "checkmark") { Task { await save() } }
          .buttonStyle(PillButtonStyle(prominent: true))
      }
      .shimmer(saving).shake(shakes).disabled(saving)
      .transition(.dArrive)
    }
  }

  private var marginRange: ClosedRange<Int> {
    let known = original.int("margin")
    return min(1, known)...max(20, known)
  }

  private var margin: Binding<Int> {
    Binding(
      get: { plan.int("margin") },
      set: { value in
        Haptic.select()
        withAnimation(.dSnappy) { plan["margin"] = value }
      })
  }

  private var summary: String {
    guard plan.flag("enabled") else { return "Off: charges as soon as it is plugged in" }
    if daily { return "Every day, \(plan.str("dailyStart")) to \(plan.str("dailyEnd"))" }
    let start = plan.str("onceStart")
    let end = plan.flag("onceEndOn") ? " to " + plan.str("onceEnd") : ""
    return start.isEmpty ? "Choose a start" : "Once, " + start + end
  }

  /// "HH:mm" as minutes of the day.
  private func minutes(_ key: String) -> Binding<Int> {
    Binding(
      get: { Self.minute(plan.str(key)) ?? 0 },
      set: { value in
        let posix = Locale(identifier: "en_US_POSIX")
        plan[key] = String(format: "%02d:%02d", locale: posix, value / 60, value % 60)
      })
  }

  private static func minute(_ clock: String) -> Int? {
    let parts = clock.suffix(5).split(separator: ":").compactMap { Int($0) }
    return parts.count == 2 ? parts[0] * 60 + parts[1] : nil
  }

  /// A one-time window drawn on a day, when it is shorter than one.
  private var onceWindow: (Int, Int)? {
    guard plan.flag("onceEndOn"), let from = Words.date(plan.str("onceStart"), Self.moment),
      let to = Words.date(plan.str("onceEnd"), Self.moment), to > from,
      to.timeIntervalSince(from) < 86400, let a = Self.minute(plan.str("onceStart")),
      let b = Self.minute(plan.str("onceEnd"))
    else { return nil }
    return (a, b)
  }

  private func text(_ key: String) -> Binding<String> {
    Binding(get: { plan.str(key) }, set: { plan[key] = $0 })
  }

  private func soon(hours: Int) -> String {
    let next = Calendar.current.nextDate(
      after: Date(), matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? Date()
    return Words.wire(next.addingTimeInterval(Double(hours) * 3600), Self.moment)
  }

  private func enable(_ on: Bool) {
    plan["enabled"] = on
    if on && plan.str("onceStart").isEmpty { plan["onceStart"] = soon(hours: 0) }
  }

  private func time(_ title: String, _ key: String) -> some View {
    DatePicker(
      title,
      selection: Binding(
        get: { Words.date(plan.str(key), "HH:mm") ?? Date() },
        set: { plan[key] = Words.wire($0, "HH:mm") }),
      displayedComponents: .hourAndMinute)
  }

  private func moment(_ title: String, _ key: String) -> some View {
    DatePicker(
      title,
      selection: Binding(
        get: { Words.date(plan.str(key), Self.moment) ?? Date() },
        set: { plan[key] = Words.wire($0, Self.moment) }),
      displayedComponents: [.date, .hourAndMinute])
  }

  private func take(_ row: Row) {
    let fields = row.filter { !["type", "re"].contains($0.key) }
    withAnimation(.dSmooth) {
      original = original.merging(fields) { _, new in new }
      plan = original
    }
  }

  private func load() async {
    if original.isEmpty, let known = PageCache.get("schedule", session) { take(known) }
    state = .loading
    do {
      let answer = try await session.request("charging.schedule.get")
      PageCache.put("schedule", answer, session)
      if changed.isEmpty { take(answer) }
      state = .ready
    } catch {
      state = .failed(error.localizedDescription)
    }
  }

  private func save() async {
    saving = true
    defer { saving = false }
    let body = changed
    do {
      let answer = try await session.request("charging.schedule.set", ["settings": body])
      take(body.merging(answer) { _, new in new })
      PageCache.put("schedule", original, session)
      Haptic.success()
      session.toast("Schedule saved", .success)
    } catch {
      shakes += 1
      Haptic.error()
      session.toast(error.localizedDescription, .error)
    }
  }
}

// MARK: - Notices and events

private struct NoticeCard: View {
  @Environment(Session.self) private var session
  @AppStorage(Pref.alerts) private var alerts = false

  var body: some View {
    Card {
      NoticeToggle()
      if alerts {
        InfoNote(text: "iOS gives no app a lasting connection in the background: notices come while the app is open or just left.")
          .transition(.opacity)
      }
    }
    .animation(.dSmooth, value: alerts)
  }
}

/// Says when charging ends. Asks for the permission only when it is switched on.
struct NoticeToggle: View {
  @Environment(Session.self) private var session
  @AppStorage(Pref.alerts) private var alerts = false

  var body: some View {
    Toggle(isOn: Binding(get: { alerts }, set: { turn($0) })) {
      SettingLabel(title: "When charging ends", note: "While the app is connected to the car", symbol: "bell.badge")
    }
    .tint(Color.dAccent)
  }

  private func turn(_ on: Bool) {
    guard on else {
      alerts = false
      session.preferencesChanged()
      return
    }
    Task { @MainActor in
      let center = UNUserNotificationCenter.current()
      let allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
      alerts = true
      session.preferencesChanged()
      if !allowed {
        session.toast("Shown inside the app only: notifications are off in Settings", .warning)
      }
    }
  }
}

private struct ChargeEvents: View {
  @Environment(Session.self) private var session
  @State private var rows = [Row]()
  @State private var state = LoadState.idle

  var body: some View {
    Card("What happened", systemImage: "clock.arrow.circlepath") {
      if !session.online && rows.isEmpty {
        InfoNote(text: "Shown once the car is reached.", symbol: "wifi.slash")
      } else if case .failed(let why) = state, session.online {
        RetryNote(message: why) { Task { await load() } }
      } else if rows.isEmpty && state != .ready {
        SkeletonRows(count: 3, height: 50)
      } else if rows.isEmpty {
        InfoNote(text: "Nothing since DiaaTool started.", symbol: "tray")
      } else {
        VStack(alignment: .leading, spacing: 0) {
          let all = rows
          ForEach(all.indices, id: \.self) { i in event(all[i], last: i == all.count - 1) }
        }
      }
    }
    .task(id: "\(session.online) \(session.charge.state ?? 0) \(session.charge.latched)") {
      if session.online { await load() }
    }
  }

  /// What kind of event it was, from its own words.
  private func look(_ row: Row) -> (String, Color) {
    let text = row.str("text").lowercased()
    func says(_ words: String...) -> Bool { words.contains { text.contains($0) } }
    if !row.flag("ok") { return ("exclamationmark.triangle.fill", .dDanger) }
    if says("held", "hold", "limit reached", "stopped at") { return ("hand.raised.fill", .dBlue) }
    if says("pause") { return ("pause.fill", .dWarning) }
    if says("schedule", "window") { return ("calendar.badge.clock", .dPurple) }
    if says("unplug", "disconnect") { return ("powerplug", .dMuted) }
    if says("full", "finish", "ended", "complete") { return ("battery.100percent", .dSuccess) }
    if says("start", "resum", "charging") { return ("bolt.fill", .dElectric) }
    if says("plug", "connect") { return ("powerplug.fill", .dBlue) }
    return ("circle.fill", .dAccent)
  }

  private func event(_ row: Row, last: Bool) -> some View {
    let look = look(row)
    return HStack(alignment: .top, spacing: 14) {
      VStack(spacing: 0) {
        IconBadge(symbol: look.0, tint: look.1, size: 34)
        if !last { Rectangle().fill(look.1.opacity(0.3)).frame(width: 2) }
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(row.str("text")).font(.subheadline.weight(.medium)).foregroundStyle(Color.dText)
        AgeText(date: Words.date(row.int("time"))).font(.caption).foregroundStyle(Color.dMuted)
      }
      .padding(.top, 2).padding(.bottom, last ? 0 : 18)
      Spacer(minLength: 0)
    }
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityElement(children: .combine)
  }

  private func load() async {
    if rows.isEmpty {
      rows = PageCache.get("events", session)?.rows("rows") ?? []
      state = .loading
    }
    do {
      let answer = try await session.request("charging.history")
      let latest = Array(answer.rows("rows").prefix(40))
      PageCache.put("events", ["rows": latest], session)
      withAnimation(.dSmooth) { rows = latest }
      state = .ready
    } catch is CancellationError {
    } catch {
      if rows.isEmpty { state = .failed(error.localizedDescription) }
    }
  }
}
