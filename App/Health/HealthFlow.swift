import SwiftUI

/// Where the energy goes now, as a picture that lives: battery, engine, wheels, climate and the 12 V side.
/// The words are the car's own; numbers are read one after another, so they are not made to add up.
struct FlowCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let health = session.health
    let flow: HealthEngine.Flow = health.engine.flow
    Card {
      HealthHead(title: "Energy now", symbol: "arrow.triangle.branch", tint: .dElectric) {
        if flow.state == .ok { MotorAge() }
      }
      if flow.state == .ok {
        VStack(alignment: .leading, spacing: 3) {
          Text(flow.title).font(.title3.weight(.bold)).foregroundStyle(Color.dText).contentTransition(.opacity)
          if !flow.detail.isEmpty { Text(flow.detail).font(.subheadline).foregroundStyle(Color.dMuted).contentTransition(.opacity) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        FlowPicture(flow: flow, moving: session.online && !health.job.asleep)
        facts(flow)
      } else {
        StateNote(
          state: flow.state, unread: health.job.asleep ? "The car is asleep." : "Waiting for the car's own values.",
          none: "The car says nothing of its energy now.")
      }
    }
    .animation(.dSmooth, value: flow.mode)
  }

  @ViewBuilder private func facts(_ flow: HealthEngine.Flow) -> some View {
    let engine = flow.engine
    if engine != nil || flow.slope != nil {
      FlowLayout(spacing: 6) {
        if let rpm = engine?.rpm { FactChip(text: Health.number(rpm) + " rpm", symbol: "engine.combustion.fill", tint: .dEngine) }
        if let litres = engine?.litres { FactChip(text: Health.number(litres, 1) + " L/h", symbol: "fuelpump.fill", tint: .dEngine) }
        if let slope = flow.slope {
          FactChip(
            text: abs(slope) < 0.5 ? "Level road" : Health.number(abs(slope), 1) + " % " + (slope > 0 ? "uphill" : "downhill"),
            symbol: abs(slope) < 0.5 ? "road.lanes" : slope > 0 ? "arrow.up.right" : "arrow.down.right", tint: .dBlue)
        }
      }
    }
  }
}

private struct FlowPicture: View {
  let flow: HealthEngine.Flow
  let moving: Bool

  private enum Part: CaseIterable { case battery, engine, wheels, climate, aux }

  /// Middles of the parts' circles, as shares of the picture.
  private static func place(_ part: Part) -> CGPoint {
    switch part {
    case .engine: return CGPoint(x: 0.17, y: 0.13)
    case .wheels: return CGPoint(x: 0.83, y: 0.13)
    case .battery: return CGPoint(x: 0.5, y: 0.46)
    case .climate: return CGPoint(x: 0.17, y: 0.73)
    case .aux: return CGPoint(x: 0.83, y: 0.73)
    }
  }

  /// The height of the words under a circle.
  private static let words: CGFloat = 40

  private struct Line: Identifiable {
    let id: Int
    let from: Part, to: Part
    let way: Int
    let power: Double
    let tint: Color
  }

  private var lines: [Line] {
    [
      Line(id: 0, from: .battery, to: .wheels, way: flow.way(.batteryMotor), power: abs(flow.motor ?? 0), tint: (flow.motor ?? 0) < 0 ? .dRegen : .dElectric),
      Line(id: 1, from: .engine, to: .battery, way: flow.way(.engineBattery), power: flow.made ?? abs(flow.battery ?? 0), tint: .dEngine),
      Line(id: 2, from: .engine, to: .wheels, way: flow.way(.engineWheels), power: 20, tint: .dEngine),
      Line(id: 3, from: .battery, to: .climate, way: flow.way(.batteryClimate), power: flow.climate ?? 0, tint: .dCool),
      Line(id: 4, from: .battery, to: .aux, way: flow.way(.batteryAux), power: flow.aux ?? 0, tint: .dPurple),
    ]
  }

  var body: some View {
    let lines = lines
    GeometryReader { proxy in
      let size = proxy.size
      ZStack {
        Ambient(active: moving && lines.contains { $0.way != 0 }) { time in
          Canvas { context, area in
            for line in lines { draw(line, context, area, time) }
          }
        }
        ForEach(Part.allCases, id: \.self) { part in
          let at = Self.place(part)
          node(part).position(x: size.width * at.x, y: size.height * at.y + Self.words / 2)
        }
      }
    }
    .frame(height: 258)
    .dynamicTypeSize(...DynamicTypeSize.xLarge)
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Energy")
    .accessibilityValue(spoken)
  }

  // MARK: lines

  private func draw(_ line: Line, _ context: GraphicsContext, _ size: CGSize, _ time: Double) {
    let a = Self.place(line.from), b = Self.place(line.to)
    let from = CGPoint(x: size.width * a.x, y: size.height * a.y), to = CGPoint(x: size.width * b.x, y: size.height * b.y)
    // Engine and wheels lie on one height: their line runs straight. The others bend, clear of all words.
    let bend: CGPoint = line.id == 2 ? CGPoint(x: (from.x + to.x) / 2, y: from.y) : line.id < 2 ? CGPoint(x: size.width / 2, y: size.height * Self.place(.engine).y) : CGPoint(x: to.x, y: from.y)
    var path = Path()
    path.move(to: from)
    path.addQuadCurve(to: to, control: bend)
    let on = line.way != 0
    context.stroke(path, with: .color(on ? line.tint.opacity(0.28) : Color.dBorder.opacity(0.35)), style: StrokeStyle(lineWidth: on ? 6 : 3, lineCap: .round))
    guard on else { return }
    // More power, more and quicker drops.
    let strength = min(1, line.power / 30), count = 3 + Int(strength * 4), speed = 0.32 + strength * 0.5
    for i in 0..<count {
      var part = (time * speed + Double(i) / Double(count)).truncatingRemainder(dividingBy: 1)
      if line.way < 0 { part = 1 - part }
      let t = CGFloat(part), u = 1 - t
      let x: CGFloat = u * u * from.x + 2 * u * t * bend.x + t * t * to.x
      let y: CGFloat = u * u * from.y + 2 * u * t * bend.y + t * t * to.y
      let r: CGFloat = 3.2 + 1.6 * CGFloat(strength)
      context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(line.tint.opacity(0.35 + 0.65 * sin(part * .pi))))
    }
  }

  // MARK: parts

  private func power(_ value: Double?) -> String { value.map { Health.number(abs($0), 1) } ?? "—" }

  @ViewBuilder private func node(_ part: Part) -> some View {
    switch part {
    case .battery:
      let value = flow.battery ?? 0
      let on = abs(value) > HealthEngine.Flow.some
      bubble(
        "bolt.batteryblock.fill", value: power(flow.battery), unit: "kW", word: !on ? "Battery" : value > 0 ? "Battery gives" : "Battery fills",
        tint: value < 0 && on ? .dRegen : .dElectric, on: on, size: 60)
    case .engine:
      let made: Double? = flow.mode == .generating ? flow.made : nil
      bubble(
        "engine.combustion.fill", value: made.map { "≈" + Health.number($0) } ?? (flow.engine == nil ? "Off" : "On"), unit: made == nil ? "" : "kW", word: "Engine",
        tint: .dEngine, on: flow.engine != nil, size: 52)
    case .wheels:
      let value = flow.motor ?? 0
      let on = abs(value) > HealthEngine.Flow.some
      bubble(
        "car.side.fill", value: power(flow.motor), unit: "kW", word: !on ? "Motor" : value > 0 ? "Motor drives" : "Motor gives back", tint: value < 0 && on ? .dRegen : .dElectric,
        on: on || flow.mode == .direct, size: 52)
    case .climate:
      bubble("fan.fill", value: power(flow.climate), unit: "kW", word: "Climate", tint: .dCool, on: flow.way(.batteryClimate) != 0, size: 44)
    case .aux:
      bubble("lightbulb.fill", value: power(flow.aux), unit: "kW", word: "Lights, screens", tint: .dPurple, on: flow.way(.batteryAux) != 0, size: 44)
    }
  }

  private func bubble(_ symbol: String, value: String, unit: String, word: String, tint: Color, on: Bool, size: CGFloat) -> some View {
    let ink: Color = on ? tint : .dMuted
    return VStack(spacing: 4) {
      Image(systemName: symbol).font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(ink)
        .frame(width: size, height: size)
        .background {
          ZStack {
            Circle().fill(Color.dSurface)
            Circle().fill(ink.opacity(0.16))
            Circle().strokeBorder(ink.opacity(on ? 0.9 : 0.35), lineWidth: 2)
          }
        }
      HStack(alignment: .firstTextBaseline, spacing: 2) {
        RollingText(text: value, size: 17)
        if !unit.isEmpty { Text(unit).font(.caption2).foregroundStyle(Color.dMuted) }
      }
      Text(word).font(.caption2).foregroundStyle(Color.dMuted)
    }
    .lineLimit(1).fixedSize()
    .frame(height: size + Self.words, alignment: .top)
    .animation(.dSmooth, value: on)
  }

  private var spoken: String {
    var out: [String] = []
    if let battery = flow.battery { out.append("Battery " + (battery < 0 ? "charged with " : "gives ") + power(battery) + " kilowatts") }
    if let motor = flow.motor { out.append("motor " + (motor < 0 ? "gives back " : "drives with ") + power(motor)) }
    if flow.engine != nil { out.append("engine on") }
    if let climate = flow.climate { out.append("climate " + power(climate)) }
    if let aux = flow.aux { out.append("lights and screens " + power(aux)) }
    return out.joined(separator: ", ")
  }
}
