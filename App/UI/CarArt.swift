import SwiftUI

// The car from above, front up, drawn in units of 100 × 220. Everything that can open swings, lifts or
// slides between readings; one Canvas, no layers, no images.

/// Any number of values that glide together.
struct Vec: VectorArithmetic {
  var v: [Double]
  init(_ v: [Double] = []) { self.v = v }
  static var zero: Vec { Vec() }

  private static func join(_ a: Vec, _ b: Vec, _ op: (Double, Double) -> Double) -> Vec {
    let count = max(a.v.count, b.v.count)
    var out = [Double](repeating: 0, count: count)
    for i in 0..<count {
      let x: Double = i < a.v.count ? a.v[i] : 0
      let y: Double = i < b.v.count ? b.v[i] : 0
      out[i] = op(x, y)
    }
    return Vec(out)
  }
  static func + (a: Vec, b: Vec) -> Vec { join(a, b, +) }
  static func - (a: Vec, b: Vec) -> Vec { join(a, b, -) }
  mutating func scale(by k: Double) { for i in v.indices { v[i] *= k } }
  var magnitudeSquared: Double { v.reduce(0) { $0 + $1 * $1 } }
  subscript(_ i: Int) -> Double { i < v.count ? v[i] : 0 }
}

struct CarPose: Equatable {
  // fl fr rl rr
  var doors: [Double] = [0, 0, 0, 0]
  var windows: [Double] = [0, 0, 0, 0]
  var hood: Double = 0
  var trunk: Double = 0
  var roof: Double = 0
  var shade: Double = 0
  var low: Double = 0
  var high: Double = 0
  var fog: Double = 0
  var side: Double = 0
  /// 0 unknown, 1 unlocked, 2 locked
  var lock: Int = 0
  /// 0 off, 2 left, 4 right, 6 both
  var turn: Int = 0

  static let wheels = ["fl", "fr", "rl", "rr"]

  init() {}

  init(car: PanelItem?, lights: PanelItem? = nil) {
    if let live = car?.live {
      for (i, place) in Self.wheels.enumerated() {
        doors[i] = (live["door_" + place] ?? 0) > 0 ? 1 : 0
        windows[i] = min(1, max(0, (live["win_" + place] ?? 0) / 100))
      }
      hood = (live["hood"] ?? 0) > 0 ? 1 : 0
      let gate = Int(live["trunk"] ?? 2)
      trunk = gate == 1 ? 1 : gate == 3 ? 0.55 : 0
      roof = (live["roof"] ?? 0) > 0 ? 1 : 0
      shade = min(1, max(0, (live["sunshade"] ?? 0) / 100))
      lock = Int(live["lock"] ?? 0)
    }
    if let live = lights?.live { setLights(live) }
  }

  mutating func setLights(_ live: [String: Double]) {
    low = live["low"] == 1 ? 1 : 0
    high = live["high"] == 1 ? 1 : 0
    fog = live["fog"] == 1 ? 1 : 0
    side = live["side"] == 1 || low == 1 || high == 1 ? 1 : 0
    turn = Int(live["turn"] ?? 0)
  }

  var signalling: Bool { turn == 2 || turn == 4 || turn == 6 || turn == 7 }

  var vec: Vec {
    Vec(doors + windows + [hood, trunk, roof, shade, low, high, fog, side])
  }
}

/// The animated car. `beams` leaves room ahead of the bumper for the light.
struct CarView: View {
  let pose: CarPose
  var muted: Bool = false
  var showLock: Bool = true
  var beams: Bool = false

  var body: some View {
    Ambient(active: pose.signalling, fps: 12) { time in
      CarCanvas(
        vec: pose.vec, turn: pose.turn, lit: Self.blink(time, active: pose.signalling), muted: muted,
        beams: beams
      )
    }
    .animation(.dSmooth, value: pose)
    .aspectRatio(beams ? 130.0 / 268.0 : 130.0 / 232.0, contentMode: .fit)
    .overlay {
      if showLock && pose.lock > 0 {
        GeometryReader { proxy in
          CarLock(locked: pose.lock == 2, size: proxy.size.width * 0.12)
            .position(x: proxy.size.width / 2, y: proxy.size.height * (beams ? 0.62 : 0.56))
        }
      }
    }
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityHidden(true)
  }

  static func blink(_ time: Double, active: Bool) -> Bool {
    active && time.truncatingRemainder(dividingBy: 0.72) < 0.4
  }
}

struct CarLock: View {
  let locked: Bool
  let size: CGFloat
  var body: some View {
    Image(systemName: locked ? "lock.fill" : "lock.open.fill")
      .font(.system(size: size, weight: .bold))
      .contentTransition(.symbolEffect(.replace))
      .foregroundStyle(locked ? Color.dSuccess : Color.dAmber)
      .frame(width: size * 2.1, height: size * 2.1)
      .background(Circle().fill(Color.black.opacity(0.55)))
      .animation(.dBouncy, value: locked)
  }
}

private struct CarCanvas: View, Animatable {
  var vec: Vec
  let turn: Int
  let lit: Bool
  let muted: Bool
  let beams: Bool
  @Environment(\.colorScheme) private var scheme

  var animatableData: Vec {
    get { vec }
    set { vec = newValue }
  }

  var body: some View {
    let dark: Bool = scheme == .dark
    Canvas { context, size in
      let ahead: CGFloat = beams ? 42 : 6
      let k: CGFloat = min(size.width / 130, size.height / (ahead + 226))
      var c = context
      c.translateBy(x: size.width / 2 - 50 * k, y: ahead * k)
      c.scaleBy(x: k, y: k)
      CarPainter.draw(&c, vec: vec, turn: lit ? turn : 0, muted: muted, dark: dark)
    }
  }
}

enum CarPainter {
  // MARK: shapes (units)

  static let body: Path = {
    var p = Path()
    p.move(to: CGPoint(x: 50, y: 2))
    p.addCurve(to: CGPoint(x: 84, y: 9), control1: CGPoint(x: 66, y: 2), control2: CGPoint(x: 78, y: 4))
    p.addCurve(to: CGPoint(x: 94, y: 34), control1: CGPoint(x: 90, y: 14), control2: CGPoint(x: 93.5, y: 24))
    p.addCurve(to: CGPoint(x: 94, y: 110), control1: CGPoint(x: 95, y: 58), control2: CGPoint(x: 92.5, y: 84))
    p.addCurve(to: CGPoint(x: 95, y: 172), control1: CGPoint(x: 95, y: 130), control2: CGPoint(x: 96.5, y: 152))
    p.addCurve(to: CGPoint(x: 85, y: 212), control1: CGPoint(x: 94.5, y: 192), control2: CGPoint(x: 93, y: 207))
    p.addCurve(to: CGPoint(x: 50, y: 218), control1: CGPoint(x: 77, y: 217), control2: CGPoint(x: 64, y: 218))
    p.addCurve(to: CGPoint(x: 15, y: 212), control1: CGPoint(x: 36, y: 218), control2: CGPoint(x: 23, y: 217))
    p.addCurve(to: CGPoint(x: 5, y: 172), control1: CGPoint(x: 7, y: 207), control2: CGPoint(x: 5.5, y: 192))
    p.addCurve(to: CGPoint(x: 6, y: 110), control1: CGPoint(x: 3.5, y: 152), control2: CGPoint(x: 5, y: 130))
    p.addCurve(to: CGPoint(x: 6, y: 34), control1: CGPoint(x: 7.5, y: 84), control2: CGPoint(x: 5, y: 58))
    p.addCurve(to: CGPoint(x: 16, y: 9), control1: CGPoint(x: 6.5, y: 24), control2: CGPoint(x: 10, y: 14))
    p.addCurve(to: CGPoint(x: 50, y: 2), control1: CGPoint(x: 22, y: 4), control2: CGPoint(x: 34, y: 2))
    p.closeSubpath()
    return p
  }()

  private static func quad(_ points: [CGPoint], top: CGFloat, bottom: CGFloat) -> Path {
    // points: top-left, top-right, bottom-right, bottom-left; edges bow by top/bottom
    var p = Path()
    p.move(to: points[0])
    p.addQuadCurve(to: points[1], control: CGPoint(x: 50, y: points[0].y + top))
    p.addLine(to: points[2])
    p.addQuadCurve(to: points[3], control: CGPoint(x: 50, y: points[2].y + bottom))
    p.closeSubpath()
    return p
  }

  static let hood = quad(
    [CGPoint(x: 21, y: 19), CGPoint(x: 79, y: 19), CGPoint(x: 84, y: 68), CGPoint(x: 16, y: 68)],
    top: -13, bottom: -13)
  static let windscreen = quad(
    [CGPoint(x: 17, y: 70), CGPoint(x: 83, y: 70), CGPoint(x: 75, y: 95), CGPoint(x: 25, y: 95)],
    top: -14, bottom: -8)
  static let tailgate = quad(
    [CGPoint(x: 25, y: 160), CGPoint(x: 75, y: 160), CGPoint(x: 84, y: 206), CGPoint(x: 16, y: 206)],
    top: 7, bottom: 10)
  static let rearGlass = quad(
    [CGPoint(x: 26.5, y: 162), CGPoint(x: 73.5, y: 162), CGPoint(x: 79, y: 186), CGPoint(x: 21, y: 186)],
    top: 7, bottom: 9)
  static let roof = Path(
    roundedRect: CGRect(x: 26, y: 94, width: 48, height: 66), cornerRadius: 7, style: .continuous)
  static let roofGlass = Path(
    roundedRect: CGRect(x: 30, y: 98, width: 40, height: 56), cornerRadius: 5, style: .continuous)

  static let sideGlass: [Path] = {
    var front = Path()
    front.move(to: CGPoint(x: 85, y: 76))
    front.addLine(to: CGPoint(x: 77.5, y: 98))
    front.addLine(to: CGPoint(x: 77.5, y: 124))
    front.addLine(to: CGPoint(x: 87.5, y: 124))
    front.addQuadCurve(to: CGPoint(x: 85, y: 76), control: CGPoint(x: 88.5, y: 94))
    front.closeSubpath()
    var rear = Path()
    rear.move(to: CGPoint(x: 77.5, y: 127))
    rear.addLine(to: CGPoint(x: 77.5, y: 158))
    rear.addLine(to: CGPoint(x: 84.5, y: 180))
    rear.addQuadCurve(to: CGPoint(x: 87.5, y: 127), control: CGPoint(x: 88.5, y: 152))
    rear.closeSubpath()
    let mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 100, ty: 0)
    return [front.applying(mirror), front, rear.applying(mirror), rear]
  }()

  static let lamps: [Path] = {
    var p = Path()
    p.move(to: CGPoint(x: 88, y: 20))
    p.addCurve(to: CGPoint(x: 72, y: 6.5), control1: CGPoint(x: 85, y: 12), control2: CGPoint(x: 80, y: 8))
    p.addLine(to: CGPoint(x: 70, y: 10))
    p.addCurve(to: CGPoint(x: 84, y: 22), control1: CGPoint(x: 78, y: 11.5), control2: CGPoint(x: 82, y: 15))
    p.closeSubpath()
    return [p.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 100, ty: 0)), p]
  }()

  static let tailBar: Path = {
    var p = Path()
    p.move(to: CGPoint(x: 13, y: 206))
    p.addQuadCurve(to: CGPoint(x: 87, y: 206), control: CGPoint(x: 50, y: 220))
    return p
  }()

  static let creases: Path = {
    var p = Path()
    p.move(to: CGPoint(x: 34, y: 16))
    p.addQuadCurve(to: CGPoint(x: 29, y: 60), control: CGPoint(x: 28, y: 38))
    p.move(to: CGPoint(x: 66, y: 16))
    p.addQuadCurve(to: CGPoint(x: 71, y: 60), control: CGPoint(x: 72, y: 38))
    return p
  }()

  static let mirrors: Path = {
    var p = Path()
    p.addRoundedRect(in: CGRect(x: 93, y: 75, width: 9, height: 5.5), cornerSize: CGSize(width: 2.6, height: 2.6))
    p.addRoundedRect(in: CGRect(x: -2, y: 75, width: 9, height: 5.5), cornerSize: CGSize(width: 2.6, height: 2.6))
    return p
  }()

  static let wheels: Path = {
    var p = Path()
    for y in [CGFloat(30), CGFloat(156)] {
      p.addRoundedRect(in: CGRect(x: 2, y: y, width: 9, height: 27), cornerSize: CGSize(width: 3, height: 3))
      p.addRoundedRect(in: CGRect(x: 89, y: y, width: 9, height: 27), cornerSize: CGSize(width: 3, height: 3))
    }
    return p
  }()

  // MARK: drawing

  private static func flip(_ on: Bool) -> CGAffineTransform {
    on ? CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 100, ty: 0) : .identity
  }

  static func draw(_ c: inout GraphicsContext, vec: Vec, turn: Int, muted: Bool, dark: Bool) {
    let paintTop: Color = dark ? Color(rgb: 0x5B6A74) : Color(rgb: 0xFFFFFF)
    let paintSide: Color = dark ? Color(rgb: 0x35424B) : Color(rgb: 0xCBD7DD)
    let edge: Color = dark ? Color(rgb: 0x8496A1) : Color(rgb: 0x8DA0AA)
    let glass: Color = dark ? Color(rgb: 0x0D1419) : Color(rgb: 0x33424C)
    let amber: Color = .dAmber
    if muted { c.opacity = 0.75 }

    shadow(c)
    beams(c, low: vec[12], high: vec[13], fog: vec[14])
    c.fill(wheels, with: .color(Color(rgb: 0x11171B)))
    c.fill(mirrors, with: .color(paintSide))
    c.stroke(mirrors, with: .color(edge.opacity(0.6)), lineWidth: 0.6)

    let side = Gradient(stops: [
      .init(color: paintSide, location: 0), .init(color: paintTop, location: 0.24),
      .init(color: paintTop, location: 0.76), .init(color: paintSide, location: 1),
    ])
    let across: GraphicsContext.Shading = .linearGradient(
      side, startPoint: CGPoint(x: 4, y: 0), endPoint: CGPoint(x: 96, y: 0))
    c.fill(body, with: across)
    c.stroke(body, with: .color(edge), lineWidth: 1)

    // Cabin glass
    c.fill(windscreen, with: .color(glass))
    c.stroke(windscreen, with: .color(Color.dSky.opacity(0.25)), lineWidth: 0.7)
    c.fill(roof, with: .color(glass.opacity(dark ? 0.75 : 0.9)))
    sunroof(c, open: vec[10], shade: vec[11])
    for i in 0..<4 { window(c, i, open: vec[4 + i], glass: glass) }

    hoodPart(c, open: vec[8], paint: across, edge: edge)
    gatePart(c, open: vec[9], paint: across, edge: edge, glass: glass)
    lights(c, vec: vec, turn: turn)
    for i in 0..<4 { door(c, i, open: vec[i], paint: paintSide, edge: edge, amber: amber) }
  }

  private static func shadow(_ c: GraphicsContext) {
    let fade = Gradient(colors: [Color.black.opacity(0.42), Color.black.opacity(0)])
    var s = c
    s.translateBy(x: 50, y: 113)
    s.scaleBy(x: 0.6, y: 1)
    s.fill(
      Path(ellipseIn: CGRect(x: -119, y: -119, width: 238, height: 238)),
      with: .radialGradient(fade, center: .zero, startRadius: 62, endRadius: 119))
  }

  private static func beams(_ c: GraphicsContext, low: Double, high: Double, fog: Double) {
    let strength: Double = max(low * 0.75, high)
    if strength > 0.01 {
      let reach: CGFloat = 30 + 12 * high
      let color: Color = high > 0.5 ? Color(rgb: 0xDDF0FF) : Color(rgb: 0xFFF0C0)
      for right in [false, true] {
        cone(c, x: right ? 80 : 20, lean: right ? 6 : -6, reach: reach, spread: 20, color.opacity(0.85 * strength))
      }
    }
    if fog > 0.01 {
      for right in [false, true] {
        cone(c, x: right ? 86 : 14, lean: right ? 10 : -10, reach: 20, spread: 18, Color.dAmber.opacity(0.6 * fog))
      }
    }
  }

  private static func cone(
    _ c: GraphicsContext, x: CGFloat, lean: CGFloat, reach: CGFloat, spread: CGFloat, _ color: Color
  ) {
    var p = Path()
    p.move(to: CGPoint(x: x - 5, y: 11))
    p.addLine(to: CGPoint(x: x + lean - spread, y: 8 - reach))
    p.addQuadCurve(
      to: CGPoint(x: x + lean + spread, y: 8 - reach), control: CGPoint(x: x + lean, y: 2 - reach))
    p.addLine(to: CGPoint(x: x + 5, y: 11))
    p.closeSubpath()
    c.fill(
      p,
      with: .linearGradient(
        Gradient(colors: [color, color.opacity(0)]), startPoint: CGPoint(x: x, y: 11),
        endPoint: CGPoint(x: x, y: 6 - reach)))
  }

  private static func sunroof(_ c: GraphicsContext, open: Double, shade: Double) {
    c.stroke(roofGlass, with: .color(Color.dSky.opacity(0.35)), lineWidth: 0.7)
    // The shade covers what is not open; an open roof shows the sky.
    let covered: CGFloat = 56 * (1 - shade)
    var clipped = c
    clipped.clip(to: roofGlass)
    if covered > 0.5 {
      clipped.fill(
        Path(CGRect(x: 30, y: 98, width: 40, height: covered)),
        with: .color(Color(rgb: 0x8FA1AB).opacity(0.16)))
    }
    if open > 0.01 {
      let height: CGFloat = 56 * open
      clipped.fill(
        Path(CGRect(x: 30, y: 98, width: 40, height: height)), with: .color(Color.dSky.opacity(0.75)))
    }
  }

  private static func window(_ c: GraphicsContext, _ i: Int, open: Double, glass: Color) {
    let shape = sideGlass[i]
    c.fill(shape, with: .color(glass))
    let box = shape.boundingRect
    var inside = c
    inside.clip(to: shape)
    // The pane slides away towards the rear as it opens.
    let shut: CGFloat = box.height * (1 - open)
    let pane = CGRect(x: box.minX, y: box.maxY - shut, width: box.width, height: shut)
    let moved: Bool = open > 0.02
    inside.fill(Path(pane), with: .color(Color.dSky.opacity(moved ? 0.95 : 0.42)))
    if moved { c.stroke(shape, with: .color(Color.dSky), lineWidth: 1) }
  }

  private static func hoodPart(
    _ c: GraphicsContext, open: Double, paint: GraphicsContext.Shading, edge: Color
  ) {
    var top = c
    if open > 0.01 {
      c.fill(hood, with: .color(Color(rgb: 0x10171B)))
      c.fill(hood, with: .color(Color.dAmber.opacity(0.4 * open)))
      top.translateBy(x: 50, y: 64)
      top.scaleBy(x: 1 + 0.05 * open, y: 1 - 0.55 * open)
      top.translateBy(x: -50, y: -64)
      top.fill(hood, with: paint)
      top.stroke(hood, with: .color(Color.dAmber.opacity(open)), lineWidth: 1.6)
    }
    top.stroke(hood, with: .color(edge.opacity(0.55)), lineWidth: 0.7)
    top.stroke(creases, with: .color(edge.opacity(0.4)), lineWidth: 0.7)
  }

  private static func gatePart(
    _ c: GraphicsContext, open: Double, paint: GraphicsContext.Shading, edge: Color, glass: Color
  ) {
    var top = c
    if open > 0.01 {
      c.fill(tailgate, with: .color(Color(rgb: 0x10171B)))
      c.fill(tailgate, with: .color(Color.dAmber.opacity(0.4 * open)))
      top.translateBy(x: 50, y: 160)
      top.scaleBy(x: 1 + 0.05 * open, y: 1 - 0.6 * open)
      top.translateBy(x: -50, y: -160)
      top.fill(tailgate, with: paint)
    }
    top.fill(rearGlass, with: .color(glass))
    top.stroke(rearGlass, with: .color(Color.dSky.opacity(0.25)), lineWidth: 0.7)
    let line: Color = open > 0.01 ? Color.dAmber.opacity(0.4 + 0.6 * open) : edge.opacity(0.55)
    top.stroke(tailgate, with: .color(line), lineWidth: open > 0.01 ? 1.6 : 0.7)
  }

  private static func lights(_ c: GraphicsContext, vec: Vec, turn: Int) {
    let on: Double = max(vec[12], vec[13])
    let front: Color = Color(rgb: 0xFFF6DC).opacity(0.35 + 0.65 * max(on, vec[15] * 0.6))
    for lamp in lamps { c.fill(lamp, with: .color(front)) }
    let red: Color = Color(rgb: 0xE5262C).opacity(0.45 + 0.55 * vec[15])
    c.stroke(tailBar, with: .color(red), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
    guard turn > 0 else { return }
    let amber: Color = Color(rgb: 0xFFAA1E)
    for right in [false, true] {
      let on: Bool = turn == 6 || turn == 7 || turn == (right ? 4 : 2)
      guard on else { continue }
      let x: CGFloat = right ? 88 : 12
      for y in [CGFloat(15), CGFloat(205)] {
        let glow = CGRect(x: x - 11, y: y - 11, width: 22, height: 22)
        c.fill(
          Path(ellipseIn: glow),
          with: .radialGradient(
            Gradient(colors: [amber, amber.opacity(0)]), center: CGPoint(x: x, y: y), startRadius: 1,
            endRadius: 11))
      }
    }
  }

  private static func door(
    _ c: GraphicsContext, _ i: Int, open: Double, paint: Color, edge: Color, amber: Color
  ) {
    let rear: Bool = i >= 2
    var d = c
    if i % 2 == 0 { d.concatenate(flip(true)) }
    let hinge = CGPoint(x: 93.2, y: rear ? 126 : 82)
    let length: CGFloat = rear ? 40 : 43
    // Seams
    var seam = Path()
    seam.move(to: CGPoint(x: 88, y: hinge.y))
    seam.addLine(to: CGPoint(x: 94, y: hinge.y))
    if rear {
      seam.move(to: CGPoint(x: 87, y: hinge.y + length))
      seam.addLine(to: CGPoint(x: 94.5, y: hinge.y + length))
    }
    d.stroke(seam, with: .color(edge.opacity(0.7)), lineWidth: 0.7)
    guard open > 0.005 else {
      let handle = CGRect(x: 91.4, y: hinge.y + length - 11, width: 1.6, height: 7)
      d.fill(Path(roundedRect: handle, cornerRadius: 0.8), with: .color(edge.opacity(0.75)))
      return
    }
    // The opening, then the door swung out around its front edge.
    let gap = CGRect(x: 88.5, y: hinge.y, width: 5.5, height: length)
    d.fill(Path(roundedRect: gap, cornerRadius: 2), with: .color(amber.opacity(0.75 * open)))
    d.translateBy(x: hinge.x, y: hinge.y)
    d.rotate(by: .degrees(-56 * open))
    let panel = Path(roundedRect: CGRect(x: -2.4, y: 0, width: 5, height: length), cornerRadius: 2)
    d.fill(panel, with: .color(paint))
    d.stroke(panel, with: .color(amber), lineWidth: 1.5)
  }
}
