import SwiftUI

/// The seven pictures the car's weather codes come down to.
enum Sky: String {
  case sun, partly, cloud, rain, storm, snow, fog

  init(_ row: Row) { self = Sky(rawValue: row.str("family")) ?? .cloud }

  func symbol(night: Bool) -> String {
    switch self {
    case .sun: return night ? "moon.stars.fill" : "sun.max.fill"
    case .partly: return night ? "cloud.moon.fill" : "cloud.sun.fill"
    case .cloud: return "cloud.fill"
    case .rain: return "cloud.rain.fill"
    case .storm: return "cloud.bolt.rain.fill"
    case .snow: return "cloud.snow.fill"
    case .fog: return "cloud.fog.fill"
    }
  }

  func tint(night: Bool) -> Color {
    switch self {
    case .sun: return night ? .dPurple : .dAmber
    case .partly: return night ? .dPurple : .dAmber
    case .cloud, .fog: return .dMuted
    case .rain: return .dBlue
    case .storm: return .dPurple
    case .snow: return .dSky
    }
  }

  /// Dark enough at every place for white text.
  func colors(night: Bool) -> [Color] {
    if night { return [Color(rgb: 0x0B1533), Color(rgb: 0x2A2F5E)] }
    switch self {
    case .sun: return [Color(rgb: 0x1260A8), Color(rgb: 0x2F7DB8)]
    case .partly: return [Color(rgb: 0x215C94), Color(rgb: 0x4A7699)]
    case .cloud: return [Color(rgb: 0x3D5265), Color(rgb: 0x5F7281)]
    case .rain: return [Color(rgb: 0x22394F), Color(rgb: 0x44617A)]
    case .storm: return [Color(rgb: 0x1E1F38), Color(rgb: 0x47446B)]
    case .snow: return [Color(rgb: 0x3F6485), Color(rgb: 0x64809A)]
    case .fog: return [Color(rgb: 0x4A5760), Color(rgb: 0x67747C)]
    }
  }
}

/// The weather itself behind the numbers. Still with Reduce Motion, at rest when not on screen.
struct SkyScene: View {
  let sky: Sky
  let night: Bool

  var body: some View {
    ZStack {
      LinearGradient(colors: sky.colors(night: night), startPoint: .top, endPoint: .bottom)
      Ambient(active: true, fps: 24) { time in
        Canvas { context, size in draw(&context, size, time) }
      }
    }
    .animation(.dGentle, value: sky)
    .accessibilityHidden(true)
  }

  private func draw(_ context: inout GraphicsContext, _ size: CGSize, _ time: Double) {
    if night && (sky == .sun || sky == .partly) { stars(context, size, time) }
    if sky == .sun || sky == .partly { light(context, size, time) }
    if sky != .sun { clouds(context, size, time) }
    switch sky {
    case .rain: drops(context, size, time, count: 46, snow: false)
    case .storm:
      drops(context, size, time, count: 60, snow: false)
      let beat = time.truncatingRemainder(dividingBy: 5.3)
      if beat < 0.1 || (beat > 0.2 && beat < 0.27) {
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(0.16)))
      }
    case .snow: drops(context, size, time, count: 40, snow: true)
    case .sun, .partly, .cloud, .fog: break
    }
  }

  /// The same "random" number for the same drop every time.
  private func chance(_ i: Int, _ salt: Double) -> Double {
    let raw = sin(Double(i) * 127.1 + salt * 311.7) * 43758.5453
    return raw - raw.rounded(.down)
  }

  private func stars(_ context: GraphicsContext, _ size: CGSize, _ time: Double) {
    for i in 0..<36 {
      let r = 0.6 + chance(i, 3) * 1.1
      let at = CGPoint(x: chance(i, 1) * size.width, y: chance(i, 2) * size.height * 0.8)
      let glow = 0.35 + 0.35 * sin(time * (0.6 + chance(i, 4)) + Double(i))
      let box = CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2)
      context.fill(Path(ellipseIn: box), with: .color(.white.opacity(glow)))
    }
  }

  private func light(_ context: GraphicsContext, _ size: CGSize, _ time: Double) {
    let center = CGPoint(x: size.width * 0.82, y: size.height * 0.24)
    let color: Color = night ? .white : Color(rgb: 0xFFD36B)
    for ring in 0..<3 {
      let breath = 1 + 0.05 * sin(time * 0.8 + Double(ring))
      let r = (34 + CGFloat(ring) * 30) * breath * (night ? 0.7 : 1)
      let box = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
      context.fill(Path(ellipseIn: box), with: .color(color.opacity(ring == 0 ? 0.85 : 0.13)))
    }
  }

  private func clouds(_ context: GraphicsContext, _ size: CGSize, _ time: Double) {
    var soft = context
    soft.addFilter(.blur(radius: sky == .fog ? 16 : 9))
    let count = sky == .partly ? 2 : 4
    for i in 0..<count {
      let wide = size.width * (0.42 + 0.25 * chance(i, 5))
      let way = size.width + wide * 2
      let drift = (time * (4 + Double(i) * 2) + chance(i, 6) * way).truncatingRemainder(dividingBy: way)
      let x = drift - wide
      let y = size.height * (0.12 + 0.2 * Double(i))
      for part in 0..<3 {
        let shift = CGFloat(part) * wide * 0.28
        let tall = wide * (part == 1 ? 0.36 : 0.26)
        let box = CGRect(x: x + shift, y: y - tall / 2, width: wide * 0.46, height: tall)
        soft.fill(Path(ellipseIn: box), with: .color(.white.opacity(0.17)))
      }
    }
  }

  private func drops(
    _ context: GraphicsContext, _ size: CGSize, _ time: Double, count: Int, snow: Bool
  ) {
    var lines = Path()
    var flakes = Path()
    for i in 0..<count {
      let speed = snow ? 26 + chance(i, 7) * 22 : 300 + chance(i, 7) * 180
      let way = size.height + 30
      let y = (chance(i, 8) * way + time * speed).truncatingRemainder(dividingBy: way) - 15
      let sway = snow ? sin(time + Double(i)) * 9 : -y * 0.1
      let x = chance(i, 9) * (size.width + 40) + sway
      if snow {
        let r = 1.4 + chance(i, 10) * 1.6
        flakes.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
      } else {
        lines.move(to: CGPoint(x: x, y: y))
        lines.addLine(to: CGPoint(x: x - 1.6, y: y + 13))
      }
    }
    context.stroke(lines, with: .color(.white.opacity(0.4)), lineWidth: 1.2)
    context.fill(flakes, with: .color(.white.opacity(0.75)))
  }
}
