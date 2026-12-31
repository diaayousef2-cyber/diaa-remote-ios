import Charts
import SwiftUI

/// BYD's own countdown to the next service, and what the driver's display warns of.
struct ServicePage: View {
  var body: some View {
    HealthFrame(section: .service) {
      HealthColumns {
        CountdownCard()
        WarningsCard()
      }
    }
  }
}

private struct CountdownCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let part = session.health.service
    let service: HealthService.Service = part.service
    let tint: Color = service.soon ? .dWarning : .dSuccess
    Card {
      HealthHead(title: "Next service", symbol: HealthSection.service.symbol, tint: tint) { ReadAge(date: part.statusAt) }
      if service.state == .ok {
        if service.soon { Banner(text: "Book a service soon", symbol: "calendar.badge.exclamationmark", tint: .dWarning) }
        if service.days != nil || service.km != nil {
          HStack(alignment: .top, spacing: 16) {
            if let days = service.days { due(days, "day", "days", "calendar", tint) }
            if let km = service.km { due(km, "km", "km", "road.lanes", tint) }
          }
          Text("Whichever comes first.").font(.caption).foregroundStyle(Color.dMuted)
            .opacity(service.days != nil && service.km != nil ? 1 : 0)
        } else {
          InfoNote(text: "The car gives no countdown: its reminder may be off.", symbol: "bell.slash.fill")
        }
        if service.hybridKm { InfoNote(text: "The distance counts hybrid driving only.", symbol: "engine.combustion.fill") }
        if let other = service.otherKm {
          HealthLineRow(label: service.hybridKm ? "All distance" : "Distance on the engine", value: other.formatted() + " km left, reminder not in use")
        }
      } else {
        StateNote(state: service.state, unread: "Not read yet. It comes by itself while the car is on.", none: "This car keeps no service countdown.")
      }
      ReadButton(title: "Read again", what: .headUnit)
    }
  }

  private func due(_ n: Int, _ one: String, _ many: String, _ symbol: String, _ tint: Color) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Image(systemName: symbol).font(.title3).foregroundStyle(tint).frame(height: 26).accessibilityHidden(true)
      RollingText(text: abs(n).formatted(), size: 38, color: n < 0 ? .dWarning : .dText)
      Text((n == 1 ? one : many) + (n < 0 ? " overdue" : " left")).font(.subheadline).foregroundStyle(Color.dMuted)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}

private struct WarningsCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let service: HealthService.Service = session.health.service.service
    Card("Driver's display", systemImage: "gauge.with.dots.needle.67percent", tint: .dWarning) {
      if service.state == .unread {
        InfoNote(text: "Not read yet.", symbol: "circle.dashed")
      } else if let warnings = service.warnings {
        Banner(
          text: warnings == 0 ? "No warnings" : Health.count(warnings, "warning is shown", "warnings are shown"),
          symbol: warnings == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", tint: warnings == 0 ? .dSuccess : .dWarning)
        if warnings > 0 { Text("The car tells only how many. The driver's display says which.").font(.caption).foregroundStyle(Color.dMuted) }
      } else {
        InfoNote(text: "The car does not say how many warnings it shows.", symbol: "nosign")
      }
      if !service.entries.isEmpty {
        HealthFold("Raw values") {
          ForEach(Array(service.entries.enumerated()), id: \.offset) { _, entry in
            Text(entry).font(.caption.monospaced()).foregroundStyle(Color.dMuted).textSelection(.enabled)
          }
        }
      }
    }
  }
}

// MARK: - Consumption

/// The curves behind BYD's own chart: values without times or distances.
struct ConsumptionPage: View {
  @Environment(Session.self) private var session
  @State private var chosen = "electric"

  var body: some View {
    let part = session.health.consumption
    HealthFrame(section: .consumption) {
      Card {
        HealthHead(title: "Consumption", symbol: HealthSection.consumption.symbol, tint: .dElectric) { ReadAge(date: part.statusAt) }
        ChipPicker(options: part.curves.map { (value: $0.id, title: $0.name) }, selection: $chosen)
        if let curve = part.curves.first(where: { $0.id == chosen }) ?? part.curves.first {
          CurveView(curve: curve).id(curve.id).transition(.opacity)
        }
        Text("The car stores only values, without times or distances. The units are those of BYD's app; they were not checked against the driver's display.")
          .font(.caption).foregroundStyle(Color.dMuted).fixedSize(horizontal: false, vertical: true)
        ReadButton(title: "Read again", what: .headUnit)
      }
      .animation(.dSmooth, value: chosen)
    }
  }
}

private struct CurveView: View {
  let curve: HealthConsumption.Curve
  @State private var picked: Int?

  private struct Point: Identifiable {
    let id: Int
    let value: Double
    /// Lines end at a gap and begin anew after it.
    let line: Int
  }

  private var points: [Point] {
    var out: [Point] = []
    var line = 0
    for (i, value) in curve.points.enumerated() {
      if let value { out.append(Point(id: i, value: value, line: line)) } else { line += 1 }
    }
    return out
  }

  private var tint: Color { curve.id == "fuel" ? .dEngine : .dElectric }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      switch curve.state {
      case .unread: InfoNote(text: "Not read yet. It comes by itself while the car is on.", symbol: "circle.dashed")
      case .none: InfoNote(text: "The car does not keep this curve.", symbol: "nosign")
      case .zero: InfoNote(text: "The car keeps \(curve.count) points here and every one is 0.", symbol: "0.circle")
      case .ok:
        chart(points)
        HStack {
          Text("Older")
          Spacer()
          Text("Newest")
        }
        .font(.caption2.weight(.medium)).foregroundStyle(Color.dMuted)
        Text(words).font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(Color.dText)
        Tiles(minimum: 128, spacing: 12) {
          HealthFigure(label: "Average, dashed", value: Health.number(curve.average, 1), unit: curve.unit)
          HealthFigure(label: "Highest", value: Health.number(curve.max, 1))
          HealthFigure(label: "Lowest", value: Health.number(curve.min, 1))
          HealthFigure(label: "Points", value: "\(curve.count)")
        }
      }
    }
    .environment(\.layoutDirection, .leftToRight)
  }

  private var words: String {
    guard let picked, curve.points.indices.contains(picked) else {
      return (curve.min ?? 0) < 0 ? "Touch the curve to read a point. Below zero the car put energy back." : "Touch the curve to read a point."
    }
    let place = "Point \(picked + 1) of \(curve.points.count): "
    return place + (curve.points[picked].map { Health.number($0, 1) + " " + curve.unit } ?? "no value")
  }

  private func chart(_ points: [Point]) -> some View {
    let low: Double = min(0, curve.min ?? points.map(\.value).min() ?? 0)
    let high: Double = max(low + 1, curve.max ?? points.map(\.value).max() ?? 1)
    return Chart {
      ForEach(points) { point in
        AreaMark(x: .value("Point", point.id), yStart: .value("Zero", 0), yEnd: .value("Value", point.value), series: .value("Line", point.line))
          .foregroundStyle(tint.opacity(0.14))
        LineMark(x: .value("Point", point.id), y: .value("Value", point.value), series: .value("Line", point.line))
          .foregroundStyle(tint).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
      }
      if low < 0 { RuleMark(y: .value("Zero", 0)).foregroundStyle(Color.dBorder).lineStyle(StrokeStyle(lineWidth: 1)) }
      if let average = curve.average {
        RuleMark(y: .value("Average", average)).foregroundStyle(Color.dMuted).lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
      }
      if let picked, let value = points.first(where: { $0.id == picked })?.value {
        RuleMark(x: .value("Point", picked)).foregroundStyle(Color.dText.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1))
        PointMark(x: .value("Point", picked), y: .value("Value", value)).foregroundStyle(tint).symbolSize(70)
      }
    }
    .chartXScale(domain: 0...max(1, curve.points.count - 1))
    .chartYScale(domain: low...(high * 1.05))
    .chartXAxis(.hidden)
    .chartXSelection(value: $picked)
    .frame(height: 230)
    .accessibilityLabel(curve.name + " consumption, average " + Health.number(curve.average, 1) + " " + curve.unit)
    .onChange(of: picked) { _, now in if now != nil { Haptic.select() } }
  }
}
