import SwiftUI

extension ChargeModel {
  var tint: Color {
    if let state, (5...8).contains(state) { return .dDanger }
    if charging { return .dElectric }
    if let soc, soc < 15 { return .dDanger }
    if let soc, soc < 30 { return .dAmber }
    return .dAccent
  }
}

/// The battery with its state, the limit on it, and when it will be ready.
struct ChargeHero: View {
  @Environment(Session.self) private var session
  @State private var limit = 80
  @State private var dragging = false
  @State private var working = false
  @State private var question: Question?

  private var changed: Bool {
    guard let target = session.charge.target else { return false }
    return limit != min(100, max(30, target))
  }

  var body: some View {
    let charge = session.charge
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .center) {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
          RollingText(text: charge.soc.map { Words.number($0, 0) } ?? "—", size: 60)
          Text("%").font(.title2.weight(.semibold)).foregroundStyle(Color.dMuted)
        }
        .accessibilityElement(children: .combine)
        Spacer()
        VStack(alignment: .trailing, spacing: 8) {
          badge(charge)
          if charge.asleep { FactChip(text: "Car asleep", symbol: "moon.zzz.fill", tint: .dPurple) }
        }
      }
      LivingBattery(
        level: charge.soc.map { $0 / 100 }, charging: charge.charging && session.online, tint: charge.tint,
        limit: $limit, on: charge.enabled, dragging: $dragging
      )
      .disabled(working || !session.online || !charge.known)
      // Power and time left are of the moment: without the car they are not shown.
      if charge.charging && session.online { ReadyLine(charge: charge).transition(.dArrive) }
      actions(charge)
    }
    .padding(18)
    .cardSurface(tint: charge.tint)
    .shimmer(!charge.known || working)
    .animation(.dSmooth, value: charge.charging)
    .animation(.dSmooth, value: changed)
    .onAppear { follow() }
    .onChange(of: charge.target) { _, _ in if !dragging && !working { follow() } }
    .asks($question)
  }

  private func badge(_ charge: ChargeModel) -> some View {
    HStack(spacing: 6) {
      Image(systemName: symbol(charge)).contentTransition(.symbolEffect(.replace))
      Text(charge.stateName.isEmpty ? "Reading" : charge.stateName).contentTransition(.opacity)
    }
    .font(.footnote.weight(.semibold)).foregroundStyle(charge.tint)
    .padding(.horizontal, 12).padding(.vertical, 7)
    .background(Capsule().fill(charge.tint.opacity(0.15)))
    .animation(.dSnappy, value: charge.stateName)
  }

  private func symbol(_ charge: ChargeModel) -> String {
    if charge.charging { return "bolt.fill" }
    if charge.paused { return "pause.fill" }
    return charge.plugged || charge.plug == 5 ? "powerplug.fill" : "battery.75percent"
  }

  private func actions(_ charge: ChargeModel) -> some View {
    FlowLayout(spacing: 8) {
      if changed {
        Button("Stop at \(limit)%", systemImage: "checkmark") {
          send(["enabled": true, "limit": limit], "The car stops at \(limit)%")
        }
        .buttonStyle(PillButtonStyle(prominent: true))
        Button("Undo", systemImage: "arrow.uturn.backward") { follow() }
          .buttonStyle(PillButtonStyle())
      } else {
        Button(
          charge.enabled ? "Limit on" : "Limit off",
          systemImage: charge.enabled ? "flag.checkered" : "flag.slash"
        ) {
          let on = !charge.enabled
          send(["enabled": on, "limit": limit], on ? "The car stops at \(limit)%" : "The limit is off")
        }
        .buttonStyle(PillButtonStyle(prominent: charge.enabled))
        if charge.plugged || charge.paused {
          Button(
            charge.paused ? "Resume" : "Pause", systemImage: charge.paused ? "play.fill" : "pause.fill"
          ) { pause(charge) }
          .buttonStyle(PillButtonStyle(tint: charge.paused ? .dSuccess : .dWarning))
        }
      }
    }
    .disabled(working || !session.online || !charge.known)
  }

  private func pause(_ charge: ChargeModel) {
    if charge.paused {
      send(["paused": false], "Charging goes on")
    } else {
      question = Question(
        title: "Pause charging?", message: "The car stops charging until you resume it.",
        button: "Pause"
      ) { send(["paused": true], "Charging paused") }
    }
  }

  private func follow() {
    guard let target = session.charge.target else { return }
    withAnimation(.dSmooth) { limit = min(100, max(30, target)) }
  }

  private func send(_ body: Row, _ words: String) {
    working = true
    Task { @MainActor in
      defer { working = false }
      do {
        _ = try await session.request("charging.set", body)
        Haptic.success()
        session.toast(words, .success)
      } catch {
        Haptic.error()
        session.toast(error.localizedDescription, .error)
        follow()
      }
    }
  }
}

/// The battery on its side: liquid up to the level, moving while it charges, and the limit as a flag
/// that is dragged along it.
private struct LivingBattery: View {
  let level: Double?
  let charging: Bool
  let tint: Color
  @Binding var limit: Int
  let on: Bool
  @Binding var dragging: Bool
  @Environment(\.isEnabled) private var enabled
  private let height: CGFloat = 104
  private let inset: CGFloat = 5

  var body: some View {
    GeometryReader { proxy in
      let width = max(1, proxy.size.width - 9)
      let inner = width - inset * 2
      let x = inset + inner * CGFloat(limit) / 100
      ZStack(alignment: .topLeading) {
        HStack(spacing: 3) {
          tank.frame(width: width, height: height)
          Capsule().fill(Color.dText.opacity(0.35)).frame(width: 6, height: 36)
        }
        flag.frame(width: 56)
          .highPriorityGesture(drag(inner))
          .offset(x: min(proxy.size.width - 56, x - 28))
      }
      .coordinateSpace(name: "battery")
    }
    .frame(height: height + 38)
    .environment(\.layoutDirection, .leftToRight)
  }

  private var tank: some View {
    let outer = RoundedRectangle(cornerRadius: 26, style: .continuous)
    let inside = RoundedRectangle(cornerRadius: 21, style: .continuous)
    return ZStack(alignment: .leading) {
      outer.fill(Color.dSurfaceAlt)
      Ambient(active: charging, fps: 24) { time in
        SideWave(level: level ?? 0, phase: time * 3, amplitude: charging ? 4 : 0)
          .fill(LinearGradient(
            colors: [tint.opacity(0.65), tint], startPoint: .leading, endPoint: .trailing))
      }
      .animation(.dGentle, value: level)
      .clipShape(inside).padding(inset)
      if charging, let level, level > 0.12 {
        GeometryReader { proxy in
          FlowDots(active: true, tint: .white, count: 6)
            .frame(width: max(1, proxy.size.width * level - 28))
            .offset(x: 14, y: height / 2 - 4)
        }
      }
      ticks.padding(.horizontal, inset)
      outer.strokeBorder(Color.dText.opacity(0.35), lineWidth: 2)
    }
    .accessibilityHidden(true)
  }

  private var ticks: some View {
    HStack(spacing: 0) {
      ForEach(1..<4, id: \.self) { _ in
        Spacer()
        Rectangle().fill(Color.dText.opacity(0.14)).frame(width: 1, height: 26)
      }
      Spacer()
    }
  }

  private var flag: some View {
    let color: Color = on ? .dText : .dMuted
    return VStack(spacing: 0) {
      Capsule().fill(color).frame(width: 3, height: height + 6)
      HStack(spacing: 4) {
        Image(systemName: "arrow.left.and.right").font(.system(size: 9, weight: .bold))
        Text("\(limit)").font(.footnote.weight(.bold)).monospacedDigit()
      }
      .foregroundStyle(Color.dBackground)
      .frame(width: 54, height: 30)
      .background(Capsule().fill(color))
      .scaleEffect(dragging ? 1.15 : 1)
    }
    .contentShape(Rectangle())
    .opacity(on || dragging ? 1 : 0.55)
    .animation(.dSnappy, value: dragging)
    .accessibilityElement()
    .accessibilityLabel("Charge limit")
    .accessibilityValue("\(limit) percent, \(on ? "on" : "off")")
    .accessibilityAdjustableAction { way in
      guard enabled else { return }
      limit = min(100, max(30, limit + (way == .increment ? 5 : -5)))
    }
  }

  private func drag(_ inner: CGFloat) -> some Gesture {
    DragGesture(minimumDistance: 2, coordinateSpace: .named("battery"))
      .onChanged { value in
        guard enabled else { return }
        if !dragging { dragging = true }
        let part = Double((value.location.x - inset) / max(1, inner)) * 100
        let next = min(100, max(30, Int(part.rounded())))
        guard next != limit else { return }
        if next % 5 == 0 { Haptic.select() }
        limit = next
      }
      .onEnded { _ in dragging = false }
  }
}

/// Fills from the left; its front is a standing wave.
private struct SideWave: Shape {
  var level: Double
  let phase: Double
  let amplitude: CGFloat
  var animatableData: Double {
    get { level }
    set { level = newValue }
  }

  func path(in rect: CGRect) -> Path {
    var path = Path()
    let part = min(1, max(0, level))
    guard part > 0.001 else { return path }
    let front = rect.minX + rect.width * part
    let height: CGFloat = part > 0.98 ? 0 : min(amplitude, rect.width * part / 3)
    path.move(to: CGPoint(x: rect.minX, y: rect.minY))
    let steps = 20
    for i in 0...steps {
      let f = Double(i) / Double(steps)
      let wave = CGFloat(sin(phase + f * .pi * 3)) * height
      path.addLine(to: CGPoint(x: front + wave, y: rect.minY + rect.height * f))
    }
    path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
    path.closeSubpath()
    return path
  }
}

/// The time left, to the limit when there is one: large, with now, the limit and full on one line of time.
private struct ReadyLine: View {
  let charge: ChargeModel

  var body: some View {
    TimelineView(.everyMinute) { context in content(context.date) }
      .animation(.dSmooth, value: charge.eta)
  }

  @ViewBuilder private func content(_ now: Date) -> some View {
    if let eta = charge.eta, let main = eta.main(now) {
      let full: Int? = main.toLimit ? eta.left(eta.full, now) : nil
      let share: Double = full.map { $0 > 0 ? min(1, Double(main.minutes) / Double($0)) : 1 } ?? 1
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          RollingText(text: main.minutes == 0 ? "Any moment" : ChargeEta.words(main.minutes), size: 30)
          Text(main.toLimit ? "to \(charge.limit ?? charge.target ?? 0)%" : "to full").font(.headline).foregroundStyle(Color.dMuted)
          Spacer(minLength: 0)
          Text(clock(main.minutes, now)).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Color.dText)
            .contentTransition(.numericText())
        }
        GeometryReader { proxy in line(proxy.size.width, share: share, limited: main.toLimit) }
          .frame(height: 26)
          .environment(\.layoutDirection, .leftToRight)
        if let full, full > 0 {
          HStack {
            Text("Without the limit, full in \(ChargeEta.words(full))")
            Spacer(minLength: 8)
            Text(clock(full, now)).monospacedDigit()
          }
          .font(.caption).foregroundStyle(Color.dMuted)
        }
        if eta.rests { InfoNote(text: "The schedule pauses charging on the way; the time includes it.", symbol: "calendar.badge.clock") }
      }
      .accessibilityElement(children: .combine)
    } else {
      HStack(spacing: 10) {
        ProgressView().controlSize(.small)
        Text("Working out the time left").font(.subheadline).foregroundStyle(Color.dMuted)
      }
    }
  }

  private func line(_ width: CGFloat, share: Double, limited: Bool) -> some View {
    let reach: CGFloat = width * share
    return ZStack(alignment: .leading) {
      Capsule().fill(Color.dSurfaceAlt).frame(height: 6)
      Capsule().fill(Color.dElectric).frame(width: max(6, reach), height: 6)
      Circle().fill(Color.dElectric).frame(width: 14, height: 14)
      stop(limited ? "flag.checkered" : "battery.100percent", .dAccent).offset(x: min(width - 26, max(10, reach - 13)))
      if limited && share < 0.88 { stop("battery.100percent", .dMuted).offset(x: width - 26) }
    }
    .frame(maxHeight: .infinity)
  }

  private func stop(_ symbol: String, _ tint: Color) -> some View {
    Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(tint)
      .frame(width: 26, height: 26)
      .background(Circle().fill(Color.dSurface)).overlay(Circle().stroke(tint, lineWidth: 2))
  }

  private func clock(_ minutes: Int, _ now: Date) -> String {
    now.addingTimeInterval(Double(minutes) * 60).formatted(date: .omitted, time: .shortened)
  }
}

// MARK: - Plug and power

struct PlugCard: View {
  @Environment(Session.self) private var session

  private var name: String {
    switch session.charge.plug {
    case 3: return "DC fast charging"
    case 4: return "AC and DC"
    case 5: return "Powering a device"
    default: return "AC charging"
    }
  }

  private var tint: Color {
    switch session.charge.plug {
    case 3, 4: return .dAmber
    case 5: return .dPurple
    default: return .dBlue
    }
  }

  var body: some View {
    let charge = session.charge
    let direct = charge.plug == 3 || charge.plug == 4
    HStack(spacing: 18) {
      VStack(spacing: 10) {
        PlugArt(direct: direct, tint: tint, live: charge.charging).frame(width: 92, height: 92)
        Text(name).font(.footnote.weight(.semibold)).foregroundStyle(Color.dText)
      }
      .frame(maxWidth: .infinity)
      if charge.charging, let power = charge.power {
        gauge(power, top: max(direct ? 120 : 11, power)).transition(.dArrive)
      }
    }
    .padding(16)
    .cardSurface(tint: tint)
    .animation(.dSmooth, value: charge.charging)
  }

  private func gauge(_ power: Double, top: Double) -> some View {
    Meter(fraction: min(1, max(0, power / top)), text: Words.number(power), unit: "kW", tint: tint)
      .frame(maxWidth: .infinity).frame(height: 124)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Power")
      .accessibilityValue(Words.number(power) + " kilowatts")
  }
}

/// The face of the connector: seven pins for AC, two big ones for DC.
private struct PlugArt: View {
  let direct: Bool
  let tint: Color
  let live: Bool

  var body: some View {
    ZStack {
      Circle().fill(tint.opacity(0.16))
      Circle().stroke(tint, lineWidth: 4).padding(4)
      Canvas { context, size in
        let half = size.width / 2
        for pin in direct ? Self.dc : Self.ac {
          let r = half * pin.2
          let center = CGPoint(x: half + half * pin.0, y: half + half * pin.1)
          let box = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
          context.fill(Path(ellipseIn: box), with: .color(tint))
          let hole = box.insetBy(dx: r * 0.45, dy: r * 0.45)
          context.fill(Path(ellipseIn: hole), with: .color(Color.dSurface))
        }
      }
    }
    .overlay(alignment: .bottomTrailing) {
      if live {
        Image(systemName: "bolt.fill").font(.footnote.weight(.bold)).foregroundStyle(.white)
          .frame(width: 28, height: 28).background(Circle().fill(tint))
          .overlay(Circle().stroke(Color.dSurface, lineWidth: 2))
      }
    }
    .accessibilityHidden(true)
  }

  // x, y and radius as parts of the half width
  private static let ac: [(CGFloat, CGFloat, CGFloat)] = [
    (-0.26, -0.44, 0.1), (0.26, -0.44, 0.1), (-0.46, 0.02, 0.16), (0, 0.02, 0.16),
    (0.46, 0.02, 0.16), (-0.24, 0.42, 0.16), (0.24, 0.42, 0.16),
  ]
  private static let dc: [(CGFloat, CGFloat, CGFloat)] = [
    (-0.38, -0.12, 0.24), (0.38, -0.12, 0.24), (0, -0.5, 0.1), (-0.2, 0.32, 0.1), (0.2, 0.32, 0.1),
    (0, 0.52, 0.13), (-0.5, 0.42, 0.08), (0.5, 0.42, 0.08),
  ]
}
