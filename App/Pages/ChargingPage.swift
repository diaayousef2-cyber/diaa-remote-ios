import Charts
import SwiftUI
import UserNotifications

/// The battery, its limit and its schedule. Works the same over Bluetooth.
struct ChargingPage: View {
  @Environment(Session.self) private var session

  var body: some View {
    ScrollView {
      LazyVStack(spacing: 14) {
        ChargeHero()
        if session.charge.history.count > 1 { ChargeChart().transition(.dArrive) }
        LimitCard().appearStagger(1)
        ScheduleCard().appearStagger(2)
        NoticeCard().appearStagger(3)
        ChargeEvents().appearStagger(4)
      }
      .pageColumn(760)
      .animation(.dSmooth, value: session.charge.history.count > 1)
    }
    .pageBackground()
    .navigationTitle("Charging")
    .onAppear { session.charge.watch(true, for: "charging") }
    .onDisappear { session.charge.watch(false, for: "charging") }
  }
}

private extension ChargeModel {
  var tint: Color {
    if let state, (5...8).contains(state) { return .dDanger }
    if charging { return .dElectric }
    if let soc, soc < 15 { return .dDanger }
    if let soc, soc < 30 { return .dWarning }
    return .dAccent
  }

  var remaining: Int? {
    guard charging, let hours = fullHours, let minutes = fullMinutes, hours < 100 else { return nil }
    return hours * 60 + minutes
  }

  var plugText: String {
    switch plug {
    case 2: return "AC"
    case 3: return "DC"
    case 4: return "AC and DC"
    case 5: return "Powering a device"
    case 1: return "Not plugged in"
    default: return "–"
    }
  }
}

// MARK: - Hero

private struct ChargeHero: View {
  @Environment(Session.self) private var session

  var body: some View {
    let charge = session.charge
    VStack(alignment: .leading, spacing: 18) {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(charge.soc.map { Words.number($0, 0) } ?? "–")
          .font(.system(size: 64, weight: .bold, design: .rounded)).monospacedDigit()
          .contentTransition(.numericText(value: charge.soc ?? 0))
        Text("%").font(.title.weight(.semibold)).foregroundStyle(Color.dMuted)
        Spacer()
        badge(charge)
      }
      .foregroundStyle(Color.dText)
      .animation(.dSmooth, value: charge.soc)
      .accessibilityElement(children: .combine)
      battery(charge)
      if charge.known { facts(charge) }
    }
    .padding(20)
    .cardSurface(tint: charge.charging ? .dElectric : nil)
    .shimmer(!charge.known)
    .animation(.dSmooth, value: charge.charging)
    .animation(.dSmooth, value: charge.known)
  }

  private func badge(_ charge: ChargeModel) -> some View {
    HStack(spacing: 6) {
      if charge.charging {
        Image(systemName: "bolt.fill").symbolEffect(.pulse).transition(.dMorph)
      }
      Text(charge.stateName.isEmpty ? "Reading" : charge.stateName).contentTransition(.opacity)
    }
    .font(.footnote.weight(.semibold))
    .foregroundStyle(charge.tint)
    .padding(.horizontal, 12).padding(.vertical, 7)
    .background(Capsule().fill(charge.tint.opacity(0.15)))
    .animation(.dSnappy, value: charge.stateName)
  }

  private func battery(_ charge: ChargeModel) -> some View {
    let level = (charge.soc ?? 0) / 100
    return BatteryBar(level: charge.soc == nil ? nil : level, charging: charge.charging, tint: charge.tint)
      .frame(height: 74)
      .overlay {
        if charge.enabled, let target = charge.target {
          GeometryReader { proxy in
            let x = 4 + (proxy.size.width - 15) * CGFloat(target) / 100
            VStack(spacing: 2) {
              Capsule().fill(Color.dText).frame(width: 2.5)
              Text("\(target)").font(.caption2.weight(.bold)).foregroundStyle(Color.dText).fixedSize()
            }
            .frame(width: 26, height: 96)
            .position(x: x, y: 44)
          }
          .animation(.dSmooth, value: target)
          .transition(.opacity)
        }
      }
      .padding(.bottom, charge.enabled ? 18 : 0)
      .environment(\.layoutDirection, .leftToRight)
      .accessibilityHidden(true)
  }

  private func facts(_ charge: ChargeModel) -> some View {
    FlowLayout(spacing: 18) {
      fact("Cable", charge.plugText, "powerplug")
      if let power = charge.power, charge.charging {
        fact("Power", Words.number(power) + " kW", "bolt")
      }
      if let minutes = charge.remaining {
        fact("Full in", Words.duration(minutes * 60000), "clock")
        fact("Ready at", ready(minutes), "flag.checkered")
      }
      if charge.asleep { fact("Car", "Asleep", "moon.zzz") }
      if charge.latched { fact("Limit", "Holding", "hand.raised") }
    }
  }

  private func ready(_ minutes: Int) -> String {
    Date().addingTimeInterval(Double(minutes) * 60).formatted(date: .omitted, time: .shortened)
  }

  private func fact(_ title: String, _ value: String, _ symbol: String) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Label(title, systemImage: symbol).font(.caption).foregroundStyle(Color.dMuted)
      Text(value).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Color.dText)
        .contentTransition(.numericText())
        .animation(.dSmooth, value: value)
    }
    .accessibilityElement(children: .combine)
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
      .chartXSelection(value: $selected)
      .frame(height: 160)
      .accessibilityLabel("Battery level since the app opened")
    }
  }
}

// MARK: - Limit

private struct LimitCard: View {
  @Environment(Session.self) private var session
  @State private var limit = 80.0
  @State private var touched = false
  @State private var working = false
  @State private var done = false
  @State private var question: Question?

  var body: some View {
    let charge = session.charge
    Card("Charge limit", systemImage: "gauge.with.dots.needle.67percent") {
      Toggle(isOn: Binding(get: { charge.enabled }, set: { apply(enabled: $0) })) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Stop at \(Int(limit))%").font(.headline).monospacedDigit()
            .contentTransition(.numericText(value: limit))
          Text(charge.enabled ? "On" : "Off: the car charges until it is full").font(.caption)
            .foregroundStyle(Color.dMuted)
        }
      }
      .tint(Color.dAccent)
      Slider(value: $limit, in: 30...100, step: 1) {
        Text("Charge limit")
      } minimumValueLabel: {
        Text("30")
      } maximumValueLabel: {
        Text("100")
      }
      .font(.caption).foregroundStyle(Color.dMuted).tint(Color.dAccent)
      .onChange(of: limit) { was, now in
        if Int(now) != Int(was) && touched && Int(now) % 5 == 0 { Haptic.select() }
        touched = Int(now) != (charge.target ?? Int(now))
      }
      .accessibilityValue("\(Int(limit)) percent")
      HStack(spacing: 8) {
        if touched || done {
          Button {
            apply(enabled: true)
          } label: {
            Label(done ? "Set" : "Set to \(Int(limit))%", systemImage: done ? "checkmark" : "arrow.up")
              .contentTransition(.symbolEffect(.replace))
          }
          .buttonStyle(PillButtonStyle(prominent: true, tint: done ? .dSuccess : nil))
          .transition(.dMorph)
        }
        Spacer(minLength: 0)
        if charge.known && (charge.plugged || charge.paused) { pause(charge) }
      }
    }
    .shimmer(working)
    .disabled(working || !session.online || !charge.known)
    .animation(.dSnappy, value: limit)
    .animation(.dSmooth, value: touched)
    .animation(.dSmooth, value: done)
    .onAppear { follow() }
    .onChange(of: charge.target) { _, _ in if !working { follow() } }
    .asks($question)
  }

  private func pause(_ charge: ChargeModel) -> some View {
    Button(charge.paused ? "Resume" : "Pause", systemImage: charge.paused ? "play.fill" : "pause.fill") {
      if charge.paused {
        send(["paused": false], "Charging goes on")
      } else {
        question = Question(
          title: "Pause charging?", message: "The car stops charging until you resume it.",
          button: "Pause"
        ) { send(["paused": true], "Charging paused") }
      }
    }
    .buttonStyle(PillButtonStyle(tint: charge.paused ? .dSuccess : .dWarning))
  }

  private func follow() {
    guard let target = session.charge.target else { return }
    withAnimation(.dSmooth) { limit = Double(min(100, max(30, target))) }
    touched = false
  }

  private func apply(enabled: Bool) {
    let value = Int(limit)
    send(["enabled": enabled, "limit": value], enabled ? "The car stops at \(value)%" : "The limit is off")
  }

  private func send(_ body: Row, _ words: String) {
    working = true
    Task { @MainActor in
      defer { working = false }
      do {
        _ = try await session.request("charging.set", body)
        Haptic.success()
        session.toast(words, .success)
        touched = false
        done = body["limit"] != nil
        working = false
        try? await Task.sleep(for: .seconds(1.5))
        done = false
      } catch {
        Haptic.error()
        session.toast(error.localizedDescription, .error)
        follow()
      }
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
      if case .failed(let why) = state {
        RetryNote(message: why) { Task { await load() } }
      } else if original.isEmpty {
        SkeletonRows(count: 2, height: 54)
      } else {
        editor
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
        time("From", "dailyStart")
        time("Until", "dailyEnd")
      } else {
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
        Text("Keeps the battery from topping up all the time").font(.caption)
          .foregroundStyle(Color.dMuted)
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
      Label("Tell me when charging ends", systemImage: "bell.badge")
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
      if case .failed(let why) = state {
        RetryNote(message: why) { Task { await load() } }
      } else if rows.isEmpty && state != .ready {
        SkeletonRows(count: 3, height: 50)
      } else if rows.isEmpty {
        InfoNote(text: "Nothing since DiaaTool started.", symbol: "tray")
      } else {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(rows.indices, id: \.self) { i in event(rows[i], last: i == rows.count - 1) }
        }
      }
    }
    .task(id: "\(session.online) \(session.charge.state ?? 0) \(session.charge.latched)") {
      if session.online { await load() }
    }
  }

  private func event(_ row: Row, last: Bool) -> some View {
    let tint: Color = row.flag("ok") ? .dAccent : .dWarning
    return HStack(alignment: .top, spacing: 12) {
      VStack(spacing: 0) {
        Circle().fill(tint).frame(width: 9, height: 9).padding(.top, 5)
        if !last { Rectangle().fill(Color.dBorder.opacity(0.6)).frame(width: 1.5) }
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(row.str("text")).font(.subheadline).foregroundStyle(Color.dText)
        Text(Words.time(row.int("time"))).font(.caption).foregroundStyle(Color.dMuted)
      }
      .padding(.bottom, last ? 0 : 14)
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
