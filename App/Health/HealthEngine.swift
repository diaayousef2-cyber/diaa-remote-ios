import SwiftUI

/// Where the energy goes now, and the engine: its gauges, live when followed, the front motor and the high-voltage system, the emissions
/// check, and how near each self-test came to its limit.
struct EnginePage: View {
  @Environment(Session.self) private var session

  var body: some View {
    HealthFrame(section: .engine) {
      HealthColumns {
        FlowCard()
        GaugesCard()
        MotorCard()
        EmissionsCard()
        MarginsCard()
        MoreCard()
      }
    }
    #if DEBUG
      .task {
        guard Demo.show.contains("+follow") else { return }
        try? await Task.sleep(for: .seconds(1))
        session.health.follow(true)
      }
    #endif
  }
}

// MARK: - Gauges

private struct GaugesCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let health = session.health
    let engine = health.engine
    Card {
      HealthHead(title: "Engine now", symbol: HealthSection.engine.symbol, tint: .dEngine) {
        if health.job.following {
          LiveMark()
        } else {
          ReadAge(date: engine.engineAt)
        }
      }
      if engine.state == .none {
        StateNote(state: .none, unread: "", none: "The engine computer gives none of these.")
      } else {
        Tiles(minimum: 84, spacing: 10) {
          ForEach(engine.gauges) { gauge in EngineDial(gauge: gauge, value: engine.values[gauge.id]) }
        }
      }
      buttons(health)
      Text(health.job.following ? "Live for up to 3 minutes." : "Reading takes about 10 seconds; following shows them live for up to 3 minutes.")
        .font(.caption).foregroundStyle(Color.dMuted)
        .fixedSize(horizontal: false, vertical: true)
    }
    .animation(.dSmooth, value: health.job.following)
  }

  @ViewBuilder private func buttons(_ health: HealthModel) -> some View {
    if health.whole {
      FlowLayout(spacing: 10) {
        if health.following {
          Button("Stop following", systemImage: "stop.fill") { health.follow(false) }.buttonStyle(PillButtonStyle(tint: .dDanger))
        } else {
          Button("Follow live", systemImage: "waveform.path.ecg") { health.follow(true) }.buttonStyle(PillButtonStyle(prominent: true))
            .disabled(!health.mayFollow)
          ReadButton(title: "Read once", what: .engine)
        }
      }
    }
  }
}

/// A dial of three quarters of a circle; its amber end is where the car would warn.
private struct EngineDial: View {
  let gauge: HealthEngine.Gauge
  let value: Double?
  private static let sweep = 0.75

  var body: some View {
    let amber: Bool = gauge.isAmber(value)
    VStack(spacing: 0) {
      ZStack {
        arc(0, 1).stroke(Color.dEngine.opacity(0.15), style: StrokeStyle(lineWidth: 8, lineCap: .round))
        if let from = gauge.amber {
          arc(gauge.part(from), 1).stroke(Color.dWarning.opacity(0.4), style: StrokeStyle(lineWidth: 8, lineCap: .round))
        }
        arc(0, value == nil ? 0 : max(0.012, gauge.part(value)))
          .stroke(amber ? Color.dWarning : Color.dEngine, style: StrokeStyle(lineWidth: 8, lineCap: .round))
          .opacity(value == nil ? 0 : 1)
        VStack(spacing: 0) {
          RollingText(text: Health.number(value, gauge.decimals), size: 21, color: amber ? .dWarning : value == nil ? .dMuted : .dText)
          Text(gauge.unit).font(.caption2).foregroundStyle(Color.dMuted)
        }
        .padding(.horizontal, 13)
      }
      .aspectRatio(1, contentMode: .fit)
      .frame(maxWidth: 124)
      .padding(4)
      Text(gauge.label).font(.caption.weight(.medium)).foregroundStyle(Color.dMuted).multilineTextAlignment(.center)
        .lineLimit(2).minimumScaleFactor(0.8).padding(.top, -10)
    }
    .frame(maxWidth: .infinity)
    .animation(.dGentle, value: value)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(gauge.label)
    .accessibilityValue(value == nil ? "Not given" : Health.number(value, gauge.decimals) + " " + gauge.unit + (amber ? ", high" : ""))
  }

  private func arc(_ from: Double, _ to: Double) -> some Shape {
    Circle().trim(from: from * Self.sweep, to: to * Self.sweep).rotation(.degrees(135))
  }
}

// MARK: - Emissions

private struct EmissionsCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let engine = session.health.engine
    if engine.light != nil || engine.readiness != nil {
      Card("Emissions check", systemImage: "leaf.fill", tint: .dSuccess) {
        if let light = engine.light {
          HStack(spacing: 12) {
            Image(systemName: "engine.combustion.fill").font(.title2).foregroundStyle(light.on ? Color.dDanger : Color.dSuccess)
              .frame(width: 44, height: 44).background(Circle().fill((light.on ? Color.dDanger : Color.dSuccess).opacity(0.15)))
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
              Text(light.on ? "The engine light is on" : "The engine light is off").font(.headline).foregroundStyle(Color.dText)
              if !light.text.isEmpty { Text(light.text).font(.caption).foregroundStyle(Color.dMuted) }
            }
            Spacer(minLength: 0)
          }
          .accessibilityElement(children: .combine)
        }
        if let readiness = engine.readiness { ready(readiness) }
      }
    }
  }

  @ViewBuilder private func ready(_ readiness: HealthEngine.Readiness) -> some View {
    let all: Bool = readiness.done == readiness.total
    Text(all
      ? "All \(readiness.total) self-tests are complete: ready for an inspection."
      : "\(readiness.done) of \(readiness.total) self-tests are complete. The rest finish by themselves on normal drives.")
      .font(.subheadline).foregroundStyle(Color.dText)
    FlowLayout(spacing: 6) {
      ForEach(readiness.tests) { test in
        HealthTag(
          text: Health.capital(test.name) + (test.done ? "" : ", not yet"), symbol: test.done ? "checkmark" : "hourglass",
          tint: test.done ? .dSuccess : .dMuted)
      }
    }
  }
}

// MARK: - Self-tests

private struct MarginsCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    if let results = session.health.engine.results, results.total > 0 {
      let first: [HealthEngine.Margin] = results.tests.filter { $0.state == .outside || $0.state == .near }
      let rest: [HealthEngine.Margin] = results.tests.filter { $0.state == .inside || $0.state == .notRun }
      Card("Self-test results", systemImage: "ruler.fill", tint: .dEngine) {
        HStack(spacing: 12) {
          Image(systemName: results.outside > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").font(.title2)
            .foregroundStyle(results.outside > 0 ? Color.dWarning : Color.dSuccess).accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 2) {
            Text(results.outside > 0 ? Health.count(results.outside, "result is", "results are") + " outside the limits" : "Every result is inside its limits")
              .font(.headline).foregroundStyle(Color.dText)
            Text(detail(results)).font(.caption).foregroundStyle(Color.dMuted)
          }
        }
        .accessibilityElement(children: .combine)
        Text("The mark is the result, the shaded band is what is allowed.").font(.caption).foregroundStyle(Color.dMuted)
        ForEach(first) { MarginRow(margin: $0) }
        if !rest.isEmpty {
          HealthFold(first.isEmpty ? "Show \(rest.count) results" : "Show the other \(rest.count)") {
            VStack(spacing: 14) { ForEach(rest) { MarginRow(margin: $0) } }
          }
        }
      }
    }
  }

  private func detail(_ results: HealthEngine.Results) -> String {
    var parts: [String] = []
    if results.near > 0 { parts.append("\(results.near) close to a limit, which can be normal") }
    parts.append("\(results.total - results.notRun) results")
    if results.notRun > 0 { parts.append("\(results.notRun) not run yet") }
    return parts.joined(separator: " · ")
  }
}

private struct MarginRow: View {
  let margin: HealthEngine.Margin

  private var tint: Color {
    switch margin.state {
    case .outside: return .dDanger
    case .near: return .dWarning
    case .inside: return .dSuccess
    case .notRun: return .dMuted
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(Health.capital(margin.name)).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
        Spacer(minLength: 8)
        Text(margin.state == .notRun ? "Not run yet" : margin.value ?? "—").font(.subheadline.weight(.bold)).monospacedDigit()
          .foregroundStyle(margin.state == .inside ? Color.dText : tint)
      }
      if let mark = margin.mark { bar(mark) }
      Text(words).font(.caption).foregroundStyle(Color.dMuted)
    }
    .accessibilityElement(children: .combine)
  }

  private var words: String {
    let test: String = margin.test.isEmpty ? "" : "Test \(margin.test) · "
    switch margin.state {
    case .notRun: return test + "waiting for the right drive"
    case .outside: return test + "allowed " + (margin.limits ?? "—") + " · outside"
    case .near: return test + "allowed " + (margin.limits ?? "—") + " · close to the limit"
    case .inside: return test + (margin.low == nil && margin.high == nil ? margin.limits ?? "" : "allowed " + (margin.limits ?? "—"))
    }
  }

  private func bar(_ mark: Double) -> some View {
    GeometryReader { proxy in
      let width: CGFloat = proxy.size.width
      let low: CGFloat = width * CGFloat(margin.low ?? 0)
      let high: CGFloat = max(low + 2, width * CGFloat(margin.high ?? 1))
      Capsule().fill(Color.dBorder.opacity(0.35))
      RoundedRectangle(cornerRadius: 4).fill(Color.dSuccess.opacity(0.4)).frame(width: high - low).offset(x: low)
      Capsule().fill(tint).overlay(Capsule().strokeBorder(Color.dSurface, lineWidth: 1))
        .frame(width: 7, height: 20).offset(x: min(width - 7, max(0, width * CGFloat(mark) - 3.5)), y: -5)
    }
    .frame(height: 10).padding(.vertical, 5)
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityHidden(true)
  }
}

// MARK: - The front motor and the high-voltage system

/// Live by itself while the page is open. The insulation's unit is inferred, so nothing here is amber or red.
private struct MotorCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let motor: HealthEngine.Motor = session.health.engine.motor
    Card {
      HealthHead(title: "Front motor and high voltage", symbol: "bolt.circle.fill", tint: .dElectric) {
        if motor.state == .ok { MotorAge() }
      }
      if motor.state == .ok {
        Tiles(minimum: 90, spacing: 12) {
          HealthFigure(label: "Front motor", value: Health.number(motor.motor), unit: "°C")
          HealthFigure(label: "Its inverter", value: Health.number(motor.inverter), unit: "°C")
          HealthFigure(label: motor.boost ? "Motor supply, boosted" : "Motor supply", value: Health.number(motor.bus), unit: "V")
          HealthFigure(label: "Battery", value: Health.number(motor.pack), unit: "V")
        }
        if let insulation = motor.insulation { InsulationRow(insulation: insulation) }
        if let note = motor.note {
          Text(note).font(.caption).foregroundStyle(Color.dMuted).fixedSize(horizontal: false, vertical: true)
        }
        if !motor.raw.isEmpty { HealthFold("Raw values") { HealthLines(lines: motor.raw) } }
      } else {
        StateNote(
          state: motor.state, unread: session.health.job.asleep ? "The car is asleep." : "Waiting for the car's own values.",
          none: "The car gives no motor values now.")
      }
    }
  }
}

/// "Live" while readings keep coming, else the age of the last one.
struct MotorAge: View {
  @Environment(Session.self) private var session
  @State private var beating = false

  var body: some View {
    let health = session.health
    let live: Bool = beating && session.online && !health.job.asleep && health.current.contains(.engine)
    Group {
      if live { LiveMark() } else { ReadAge(date: health.engine.motorAt, words: "From the car") }
    }
    .animation(.dSmooth, value: live)
    .task(id: health.engine.motorHeard) {
      guard let heard = health.engine.motorHeard else { return beating = false }
      let left: Double = HealthEngine.live - Date().timeIntervalSince(heard)
      beating = left > 0
      guard left > 0 else { return }
      try? await Task.sleep(for: .seconds(left))
      if !Task.isCancelled { beating = false }
    }
  }
}

private struct LiveMark: View {
  var body: some View {
    HStack(spacing: 6) {
      StatusDot(color: .dSuccess, pulsing: true)
      Text("Live").font(.caption.weight(.bold)).foregroundStyle(Color.dSuccess)
    }
  }
}

private struct InsulationRow: View {
  let insulation: HealthEngine.Insulation

  var body: some View {
    let good: Bool = insulation.level == .good
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: good ? "checkmark.shield.fill" : "shield.fill").font(.title3.weight(.semibold))
        .foregroundStyle(good ? Color.dSuccess : Color.dMuted).frame(width: 30)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 3) {
        Text(insulation.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
        if !insulation.detail.isEmpty { Text(insulation.detail).font(.footnote).foregroundStyle(Color.dText) }
        if !insulation.note.isEmpty { Text(insulation.note).font(.caption).foregroundStyle(Color.dMuted) }
      }
      .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(12)
    .cardSurface(radius: 16)
    .accessibilityElement(children: .combine)
  }
}

private struct MoreCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let lines: [HealthLine] = session.health.engine.more
    let loud: [HealthLine] = lines.filter(\.warn)
    let calm: [HealthLine] = lines.filter { !$0.warn }
    let raw: [HealthLine] = session.health.engine.raw
    if !lines.isEmpty || !raw.isEmpty {
      Card("More from the engine computer", systemImage: "text.alignleft", tint: .dEngine) {
        if !loud.isEmpty { HealthLines(lines: loud) }
        if !calm.isEmpty { HealthFold(loud.isEmpty ? "Show \(calm.count) values" : "Show \(calm.count) more") { HealthLines(lines: calm) } }
        if !raw.isEmpty { HealthFold("Raw values") { HealthLines(lines: raw) } }
      }
    }
  }
}
