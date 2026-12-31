import SwiftUI

/// Saved seats and where the seat stands now. Only looked at and named here: nobody is moved from afar.
struct SeatsPage: View {
  @Environment(Session.self) private var session
  @State private var seats: [SavedSeat] = []
  @State private var axes: [SeatAxis] = []
  @State private var now: [String: Double] = [:]
  @State private var state = LoadState.idle
  @State private var chosen: String?
  @State private var renaming: SavedSeat?
  @State private var name = ""

  private var shown: SavedSeat? { seats.first { $0.id == chosen } ?? seats.first(where: \.matches) ?? seats.first }

  var body: some View {
    ScrollView {
      VStack(spacing: 14) {
        if case .failed(let why) = state { RetryNote(message: why) { Task { await load() } } }
        if axes.isEmpty && state != .ready {
          SkeletonGrid(count: 1, height: 280)
          SkeletonRows(count: 3)
        } else if seats.isEmpty {
          if !now.isEmpty {
            head
            picture(nil)
          }
          EmptyNote(
            "No saved seats", systemImage: "carseat.left.fill",
            message: "Save one in the car, in DiaaTool's Seats tab. It shows up here with its position.")
        } else {
          head
          HealthColumns {
            VStack(spacing: 14) {
              picture(shown)
              list
            }
            if let shown { compare(shown) }
          }
        }
      }
      .pageColumn(1120)
    }
    .refreshable { await load() }
    .needsWiFi(session)
    .pageBackground()
    .navigationTitle("Seats")
    .task(id: session.online) { await load() }
    .alert("Name of this seat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { seat in
      TextField("Name", text: $name)
      Button("Save") { rename(seat) }
      Button("Cancel", role: .cancel) {}
    }
  }

  /// Where the seat stands now, and that nothing here moves it.
  private var head: some View {
    let here = seats.first(where: \.matches)
    let title: String = here.map { "At “\($0.name)”" } ?? (now.isEmpty ? "Where it stands is not known" : seats.isEmpty ? "Where the seat stands" : "At none of the saved ones")
    let note: String = now.isEmpty && here == nil ? "The car tells it only while it is on." : "Seats move only from inside the car, never from here."
    return PageHead(title, note: note, symbol: "carseat.left.fill", tint: here == nil ? .dAccent : .dSuccess, lit: here != nil || !now.isEmpty)
  }

  private func picture(_ seat: SavedSeat?) -> some View {
    Card {
      HStack {
        CardTitle(title: seat?.name ?? "The seat now", systemImage: "carseat.left.fill")
        Spacer()
        if seat?.matches == true { ArtTag(text: "Now", tint: .dSuccess) }
      }
      SeatDrawing(seat: seat?.axes ?? now, ghost: seat == nil || seat?.matches == true ? nil : now, axes: axes)
        .frame(height: 230)
      if seat != nil && !now.isEmpty && seat?.matches == false {
        HStack(spacing: 16) {
          Label("Now", systemImage: "circle.dashed").foregroundStyle(Color.dMuted)
          Image(systemName: "arrow.right").foregroundStyle(Color.dMuted)
          Label("Saved", systemImage: "circle.fill").foregroundStyle(Color.dAccent)
        }
        .font(.caption.weight(.medium))
      }
    }
  }

  private var list: some View {
    Tiles {
      ForEach(seats) { seat in
        let on: Bool = shown?.id == seat.id
        Button {
          Haptic.select()
          withAnimation(.dGentle) { chosen = seat.id }
        } label: {
          VStack(alignment: .leading, spacing: 8) {
            SeatDrawing(seat: seat.axes, ghost: nil, axes: axes, plain: true).frame(height: 78)
            HStack(spacing: 6) {
              Text(seat.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText).lineLimit(1)
              Spacer(minLength: 0)
              if seat.matches { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.dSuccess).accessibilityLabel("Seat is here now") }
            }
            if let date = seat.saved {
              Text(date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(Color.dMuted)
            }
          }
          .padding(12)
          .cardSurface(tint: on ? .dAccent : nil)
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
        .contextMenu { Button("Rename", systemImage: "pencil") { begin(seat) } }
        .accessibilityAction(named: "Rename") { begin(seat) }
      }
    }
  }

  private func compare(_ seat: SavedSeat) -> some View {
    let apart = axes.contains { axis in seat.axes[axis.id].map { axis.apart($0, now[axis.id]) } ?? false }
    return Card("Position", systemImage: "slider.horizontal.below.square.filled.and.square") {
      ForEach(SeatAxis.parts, id: \.id) { part in
        let mine: [SeatAxis] = axes.filter { $0.part == part.id && seat.axes[$0.id] != nil }
        if !mine.isEmpty {
          Label(part.name, systemImage: part.symbol).font(.caption.weight(.semibold)).foregroundStyle(Color.dMuted)
            .padding(.top, 2)
          ForEach(mine) { axis in AxisBar(axis: axis, saved: seat.axes[axis.id] ?? axis.low, now: now[axis.id], wide: apart) }
        }
      }
      Button("Rename", systemImage: "pencil") { begin(seat) }.buttonStyle(PillButtonStyle())
    }
  }

  private func begin(_ seat: SavedSeat) {
    name = seat.name
    renaming = seat
  }

  private func rename(_ seat: SavedSeat) {
    let wanted = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
    guard !wanted.isEmpty, wanted != seat.name else { return }
    Task { @MainActor in
      do {
        let answer = try await session.request("seats.rename", ["seat": seat.wire, "name": wanted])
        withAnimation(.dSmooth) {
          if let i = seats.firstIndex(where: { $0.id == seat.id }) { seats[i].name = answer.str("name") }
        }
        Haptic.success()
      } catch {
        Haptic.error()
        session.toast(error.localizedDescription, .error)
      }
    }
  }

  private func load() async {
    guard session.online, session.can("seats") else { return }
    if axes.isEmpty { state = .loading }
    do {
      let answer = try await session.request("seats.list")
      withAnimation(.dSmooth) {
        axes = answer.rows("axes").map(SeatAxis.init)
        seats = answer.rows("seats").map(SavedSeat.init)
        now = SavedSeat.values(answer.obj("position"))
      }
      state = .ready
      #if DEBUG
        if Demo.show.hasPrefix("other") { chosen = seats.first { !$0.matches }?.id }
      #endif
    } catch {
      if !Task.isCancelled { state = .failed(error.localizedDescription) }
    }
  }
}

struct SeatAxis: Identifiable {
  let id: String
  let part: String
  let label: String
  let low: Double
  let high: Double

  static let parts: [(id: String, name: String, symbol: String)] = [
    ("seat", "Seat", "carseat.left.fill"), ("left_mirror", "Left mirror", "arrow.left.square.fill"),
    ("right_mirror", "Right mirror", "arrow.right.square.fill"),
  ]

  init(_ row: Row) {
    id = row.str("axis")
    part = row.str("part")
    label = row.str("label")
    low = row.num("min") ?? 0
    high = max((row.num("max") ?? 100), (row.num("min") ?? 0) + 0.001)
  }

  /// Far enough from the saved value to be seen beside it.
  func apart(_ saved: Double, _ now: Double?) -> Bool { now.map { abs(part($0) - part(saved)) > 0.02 } ?? false }

  func part(_ value: Double) -> Double { min(1, max(0, (value - low) / (high - low))) }
}

private struct SavedSeat: Identifiable {
  let id: String
  let wire: Any
  var name: String
  let saved: Date?
  let matches: Bool
  let axes: [String: Double]

  init(_ row: Row) {
    wire = row["seat"] ?? ""
    id = "\(wire)"
    name = row.str("name")
    let at = row.int("savedAt")
    saved = at > 0 ? Words.date(at) : nil
    matches = row.flag("matches")
    axes = Self.values(row)
  }

  static func values(_ row: Row) -> [String: Double] {
    var out: [String: Double] = [:]
    for axis in row.rows("axes") { if let v = axis.num("value") { out[axis.str("axis")] = v } }
    return out
  }
}

private struct AxisBar: View {
  let axis: SeatAxis
  let saved: Double
  let now: Double?
  /// Room for two numbers, in every row alike.
  let wide: Bool
  @Environment(\.dynamicTypeSize) private var type

  private var elsewhere: Bool { axis.apart(saved, now) }

  var body: some View {
    let large = type.isAccessibilitySize
    let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
    layout {
      Text(axis.label).font(.subheadline).foregroundStyle(Color.dText).frame(width: large ? nil : 118, alignment: .leading)
        .lineLimit(large ? 2 : 1).minimumScaleFactor(0.75)
      GeometryReader { proxy in
        let width: CGFloat = proxy.size.width - 12
        ZStack(alignment: .leading) {
          Capsule().fill(Color.dSurfaceAlt).frame(height: 6)
          if let now, elsewhere {
            Circle().strokeBorder(Color.dMuted, style: StrokeStyle(lineWidth: 2, dash: [3, 2])).frame(width: 14, height: 14)
              .offset(x: width * axis.part(now) - 1)
          }
          Circle().fill(Color.dAccent).frame(width: 12, height: 12).offset(x: width * axis.part(saved))
        }
        .frame(maxHeight: .infinity)
      }
      .frame(height: 18)
      HStack(spacing: 4) {
        if let now, elsewhere {
          Text(Words.number(now)).fontWeight(.regular).foregroundStyle(Color.dMuted)
          Image(systemName: "arrow.right").font(.caption2).foregroundStyle(Color.dMuted)
        }
        Text(Words.number(saved)).foregroundStyle(Color.dText)
      }
      .font(.footnote.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
      .frame(width: large ? nil : wide ? 78 : 38, alignment: .trailing)
    }
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(axis.label)
    .accessibilityValue("saved " + Words.number(saved) + (now.map { ", now " + Words.number($0) } ?? ""))
  }
}

// MARK: - Drawing

/// The driver's seat from the side, front to the left: it slides, rises, tilts and leans as saved.
private struct SeatDrawing: View {
  let seat: [String: Double]
  let ghost: [String: Double]?
  let axes: [SeatAxis]
  var plain = false

  private func pose(_ values: [String: Double]) -> Vec {
    Vec(["slide", "backrest", "height", "cushion", "leg_rest", "headrest_h", "headrest_v"].map { key in
      guard let axis = axes.first(where: { $0.id == key }), let v = values[key] else { return key == "slide" ? 0.5 : 0 }
      // A backrest near 90 stands upright, a small reading lies back.
      return key == "backrest" ? min(1, max(0, (90 - v) / 89)) : axis.part(v)
    })
  }

  var body: some View {
    ZStack {
      if !plain { SeatFloor() }
      if let ghost, !ghost.isEmpty { SeatFigure(vec: pose(ghost), ghost: true) }
      SeatFigure(vec: pose(seat), ghost: false).animation(.dGentle, value: pose(seat))
    }
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityHidden(true)
  }
}

/// The space both drawings share: room for a seat all the way back and lying down.
private func seatSpace(_ context: GraphicsContext, _ size: CGSize) -> GraphicsContext {
  let k: CGFloat = min(size.width / 240, size.height / 146)
  var c = context
  c.translateBy(x: size.width / 2 - 120 * k, y: size.height / 2 - 65 * k)
  c.scaleBy(x: k, y: k)
  return c
}

/// Floor, rail, pedals, wheel and the car around them, so that near and far mean something.
private struct SeatFloor: View {
  var body: some View {
    Canvas { context, size in
      let c = seatSpace(context, size)
      var shell = Path()
      shell.move(to: CGPoint(x: 8, y: 76))
      shell.addQuadCurve(to: CGPoint(x: 104, y: -2), control: CGPoint(x: 52, y: 6))
      shell.addQuadCurve(to: CGPoint(x: 234, y: 22), control: CGPoint(x: 186, y: -6))
      c.stroke(shell, with: .color(Color.dMuted.opacity(0.28)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
      var cabin = shell
      cabin.addLine(to: CGPoint(x: 234, y: 132))
      cabin.addLine(to: CGPoint(x: 26, y: 132))
      cabin.addLine(to: CGPoint(x: 6, y: 104))
      cabin.closeSubpath()
      c.fill(
        cabin,
        with: .linearGradient(
          Gradient(colors: [Color.dBlue.opacity(0.14), Color.dBlue.opacity(0.02)]), startPoint: .zero,
          endPoint: CGPoint(x: 0, y: 132)))
      var floor = Path()
      floor.move(to: CGPoint(x: 6, y: 104))
      floor.addLine(to: CGPoint(x: 26, y: 132))
      floor.addLine(to: CGPoint(x: 234, y: 132))
      c.stroke(floor, with: .color(Color.dMuted.opacity(0.4)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
      var column = Path()
      column.move(to: CGPoint(x: 14, y: 84))
      column.addLine(to: CGPoint(x: 44, y: 66))
      c.stroke(column, with: .color(Color.dMuted.opacity(0.4)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
      var wheel = Path()
      wheel.move(to: CGPoint(x: 36, y: 48))
      wheel.addLine(to: CGPoint(x: 54, y: 82))
      c.stroke(wheel, with: .color(Color.dMuted.opacity(0.65)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
      var rail = Path()
      rail.move(to: CGPoint(x: 72, y: 127))
      rail.addLine(to: CGPoint(x: 168, y: 127))
      c.stroke(rail, with: .color(Color.dMuted.opacity(0.35)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
    }
  }
}

private struct SeatFigure: View, Animatable {
  var vec: Vec
  let ghost: Bool
  var animatableData: Vec {
    get { vec }
    set { vec = newValue }
  }

  var body: some View {
    Canvas { context, size in draw(seatSpace(context, size)) }
  }

  private func draw(_ c: GraphicsContext) {
    // The hip: where cushion and backrest meet.
    let hip = CGPoint(x: 118 + 26 * vec[0], y: 112 - 12 * vec[2])
    let cushion = CushionShape.path(hip: hip, tilt: 4 + 10 * vec[3])
    let lean: Double = 12 + 58 * vec[1]
    let radians: Double = lean * .pi / 180
    let up = CGVector(dx: sin(radians), dy: -cos(radians))
    let ahead = CGVector(dx: -cos(radians), dy: -sin(radians))
    func along(_ d: Double, _ f: Double = 0) -> CGPoint {
      CGPoint(x: hip.x + up.dx * d + ahead.dx * f, y: hip.y + up.dy * d + ahead.dy * f)
    }
    var back = Path()
    back.move(to: along(4))
    back.addQuadCurve(to: along(62), control: along(30, 4))
    let restLow = along(70 + 6 * vec[6], 2 + 6 * vec[5])
    let restHigh = along(84 + 6 * vec[6], 3 + 7 * vec[5])
    var rest = Path()
    rest.move(to: restLow)
    rest.addLine(to: restHigh)
    var leg = Path()
    let knee = CushionShape.knee(hip: hip, tilt: 4 + 10 * vec[3])
    leg.move(to: knee)
    leg.addLine(to: CGPoint(x: knee.x - 6 - 12 * vec[4], y: knee.y + 18 - 12 * vec[4]))

    if ghost {
      let dash = StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: [5, 5])
      for path in [cushion, back, rest] { c.stroke(path, with: .color(Color.dMuted.opacity(0.8)), style: dash) }
      return
    }
    let main: Color = .dAccent
    if vec[4] > 0.02 { c.stroke(leg, with: .color(main.opacity(0.6)), style: StrokeStyle(lineWidth: 9, lineCap: .round)) }
    c.stroke(back, with: .color(main), style: StrokeStyle(lineWidth: 17, lineCap: .round))
    c.stroke(cushion, with: .color(main), style: StrokeStyle(lineWidth: 16, lineCap: .round))
    c.stroke(rest, with: .color(main.opacity(0.85)), style: StrokeStyle(lineWidth: 11, lineCap: .round))
    let light = StrokeStyle(lineWidth: 3, lineCap: .round)
    c.stroke(back, with: .color(.white.opacity(0.25)), style: light)
    c.stroke(cushion, with: .color(.white.opacity(0.25)), style: light)
    var foot = Path()
    foot.move(to: CGPoint(x: hip.x - 34, y: hip.y + 9))
    foot.addLine(to: CGPoint(x: hip.x - 30, y: 125))
    foot.move(to: CGPoint(x: hip.x - 4, y: hip.y + 9))
    foot.addLine(to: CGPoint(x: hip.x, y: 125))
    c.stroke(foot, with: .color(main.opacity(0.45)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
  }

  private enum CushionShape {
    static func knee(hip: CGPoint, tilt: Double) -> CGPoint {
      let a: Double = tilt * .pi / 180
      return CGPoint(x: hip.x - 50 * cos(a), y: hip.y - 50 * sin(a))
    }
    static func path(hip: CGPoint, tilt: Double) -> Path {
      var p = Path()
      p.move(to: hip)
      p.addLine(to: knee(hip: hip, tilt: tilt))
      return p
    }
  }
}
