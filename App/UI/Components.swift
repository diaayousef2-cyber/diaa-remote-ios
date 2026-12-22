import SwiftUI
import UIKit

// The pieces every page is built from.

enum Metrics {
  static let radius: CGFloat = 20
  static let gap: CGFloat = 12
  static let margin: CGFloat = 16
}

// MARK: - Surfaces

struct Card<Content: View>: View {
  private let title: String?
  private let systemImage: String?
  private let tint: Color
  private let content: Content

  init(
    _ title: String? = nil, systemImage: String? = nil, tint: Color = .dAccent,
    @ViewBuilder content: () -> Content
  ) {
    self.tint = tint
    self.title = title
    self.systemImage = systemImage
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let title { CardTitle(title: title, systemImage: systemImage, tint: tint) }
      content.environment(\.nested, true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(16)
    .cardSurface()
  }
}

private struct NestedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
  /// Inside a card: what lies on it needs another shade to be seen.
  var nested: Bool {
    get { self[NestedKey.self] }
    set { self[NestedKey.self] = newValue }
  }
}

private struct CardSurface: ViewModifier {
  let radius: CGFloat
  let tint: Color?
  @Environment(\.nested) private var nested

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    content
      .background {
        ZStack {
          shape.fill(nested ? Color.dSurfaceAlt : Color.dSurface)
          if let tint { shape.fill(tint.opacity(0.14)) }
        }
      }
      .overlay { shape.strokeBorder(Color.dBorder.opacity(0.45), lineWidth: 0.5) }
      .contentShape(shape)
  }
}

struct CardTitle: View {
  let title: String
  var systemImage: String? = nil
  var tint: Color = .dAccent
  var body: some View {
    HStack(spacing: 7) {
      if let systemImage {
        Image(systemName: systemImage).foregroundStyle(tint).accessibilityHidden(true)
      }
      Text(title)
    }
    .font(.subheadline.weight(.semibold))
    .foregroundStyle(Color.dMuted)
    .accessibilityAddTraits(.isHeader)
  }
}

extension View {
  /// The rounded surface of a card, without padding. Inside another card it is a shade deeper.
  func cardSurface(radius: CGFloat = Metrics.radius, tint: Color? = nil) -> some View {
    modifier(CardSurface(radius: radius, tint: tint))
  }

  /// Half height or full on a phone; a whole form on an iPad, where half a sheet cuts it off.
  func sheetSizes() -> some View {
    presentationDetents(UIDevice.current.userInterfaceIdiom == .pad ? [.large] : [.medium, .large])
      .presentationDragIndicator(.visible)
      .environment(\.nested, false)
  }

  func pageBackground() -> some View {
    background { PageBackground() }
  }

  /// A system list in the app's own colours; its rows need `.listRowBackground(Color.dSurface)`.
  func listSurface() -> some View {
    scrollContentBackground(.hidden).pageBackground()
  }

  /// A bar below the title: on iOS 26 the page fades under it, before it has the system's material.
  @ViewBuilder func topBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
    if #available(iOS 26.0, *) {
      safeAreaBar(edge: .top, spacing: 0, content: bar)
    } else {
      safeAreaInset(edge: .top, spacing: 0) { bar().background(.bar) }
    }
  }

  /// Liquid Glass on iOS 26, material before.
  @ViewBuilder
  func glass<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
    if #available(iOS 26.0, *) {
      glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
    } else {
      background {
        ZStack {
          shape.fill(.regularMaterial)
          if let tint { shape.fill(tint.opacity(0.22)) }
        }
      }
      .overlay { shape.stroke(Color.dBorder.opacity(0.5), lineWidth: 0.5) }
    }
  }
}

/// The page colour with a quiet teal light from above.
struct PageBackground: View {
  var body: some View {
    ZStack(alignment: .top) {
      Color.dBackground
      LinearGradient(
        colors: [Color.dAccent.opacity(0.10), Color.dAccent.opacity(0)], startPoint: .top,
        endPoint: .bottom
      )
      .frame(height: 320)
    }
    .ignoresSafeArea()
  }
}

// MARK: - Buttons

struct PressableStyle: ButtonStyle {
  var haptic: Bool = true
  var scale: CGFloat = 0.96

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? scale : 1)
      .opacity(configuration.isPressed ? 0.82 : 1)
      .animation(.dSnappy, value: configuration.isPressed)
      .onChange(of: configuration.isPressed) { _, pressed in
        if pressed && haptic { Haptic.tap() }
      }
  }
}

struct PillButtonStyle: ButtonStyle {
  private let prominent: Bool
  private let tint: Color?

  init(prominent: Bool = false, tint: Color? = nil) {
    self.prominent = prominent
    self.tint = tint
  }

  func makeBody(configuration: Configuration) -> some View {
    PillLabel(
      label: configuration.label, pressed: configuration.isPressed, prominent: prominent, tint: tint)
  }
}

private struct PillLabel<Label: View>: View {
  let label: Label
  let pressed: Bool
  let prominent: Bool
  let tint: Color?
  @Environment(\.isEnabled) private var enabled

  private var ink: Color {
    if prominent { return tint == nil ? .dOnAccent : .white }
    return tint ?? .dAccent
  }

  var body: some View {
    let color: Color = tint ?? .dAccent
    label
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(ink)
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
      .frame(minHeight: 40)
      .background(Capsule().fill(prominent ? color : color.opacity(0.15)))
      .contentShape(Capsule())
      .scaleEffect(pressed ? 0.96 : 1)
      .opacity(enabled ? (pressed ? 0.85 : 1) : 0.4)
      .animation(.dSnappy, value: pressed)
      .animation(.dSnappy, value: enabled)
      .onChange(of: pressed) { _, now in if now { Haptic.tap() } }
  }
}

// MARK: - Notes and metrics

struct EmptyNote: View {
  private let title: String
  private let systemImage: String
  private let message: String
  private let actionTitle: String?
  private let action: (() -> Void)?

  init(
    _ title: String, systemImage: String, message: String, actionTitle: String? = nil,
    action: (() -> Void)? = nil
  ) {
    self.title = title
    self.systemImage = systemImage
    self.message = message
    self.actionTitle = actionTitle
    self.action = action
  }

  var body: some View {
    VStack(spacing: 14) {
      Image(systemName: systemImage)
        .font(.system(size: 34, weight: .medium))
        .foregroundStyle(Color.dAccent)
        .frame(width: 76, height: 76)
        .background(Circle().fill(Color.dAccent.opacity(0.13)))
        .accessibilityHidden(true)
      Text(title).font(.title3.weight(.semibold)).foregroundStyle(Color.dText)
      Text(message).font(.subheadline).foregroundStyle(Color.dMuted)
      if let actionTitle, let action {
        Button(actionTitle, action: action).buttonStyle(PillButtonStyle(prominent: true)).padding(
          .top, 4)
      }
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: 380)
    .padding(28)
    .frame(maxWidth: .infinity)
  }
}

struct MetricTile: View {
  private let title: String
  private let value: String
  private let unit: String
  private let systemImage: String
  private let tint: Color

  init(
    _ title: String, value: String, unit: String = "", systemImage: String, tint: Color = .dAccent
  ) {
    self.title = title
    self.value = value
    self.unit = unit
    self.systemImage = systemImage
    self.tint = tint
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Image(systemName: systemImage).foregroundStyle(tint).accessibilityHidden(true)
        Text(title).foregroundStyle(Color.dMuted).lineLimit(1).minimumScaleFactor(0.8)
      }
      .font(.footnote.weight(.medium))
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(value).font(.title2.weight(.semibold)).monospacedDigit()
          .contentTransition(.numericText())
        if !unit.isEmpty { Text(unit).font(.footnote).foregroundStyle(Color.dMuted) }
      }
      .foregroundStyle(Color.dText)
      .lineLimit(1)
      .minimumScaleFactor(0.6)
      .animation(.dSmooth, value: value)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(14)
    .cardSurface()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(title)
    .accessibilityValue(unit.isEmpty ? value : value + " " + unit)
  }
}

struct RingGauge<Middle: View>: View {
  private let value: Double
  private let tint: Color
  private let lineWidth: CGFloat
  private let center: Middle

  init(value: Double, tint: Color, lineWidth: CGFloat = 12, @ViewBuilder center: () -> Middle) {
    self.value = value.isFinite ? min(1, max(0, value)) : 0
    self.tint = tint
    self.lineWidth = lineWidth
    self.center = center()
  }

  var body: some View {
    ZStack {
      Circle().stroke(tint.opacity(0.16), lineWidth: lineWidth)
      Circle()
        .trim(from: 0, to: value)
        .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .opacity(value > 0 ? 1 : 0)
      center
    }
    .padding(lineWidth / 2)
    .animation(.dGentle, value: value)
    .animation(.dSmooth, value: tint)
  }
}

/// A connection or activity light; breathes while `pulsing`.
struct StatusDot: View {
  let color: Color
  var pulsing: Bool = false
  var size: CGFloat = 8
  @Environment(\.accessibilityReduceMotion) private var reduce

  var body: some View {
    Circle().fill(color).frame(width: size, height: size)
      .background {
        if pulsing && !reduce {
          Circle().fill(color)
            .phaseAnimator([false, true]) { dot, wide in
              dot.scaleEffect(wide ? 2.6 : 1).opacity(wide ? 0 : 0.5)
            } animation: { wide in
              wide ? .easeOut(duration: 1.1) : .linear(duration: 0.01)
            }
        }
      }
      .accessibilityHidden(true)
  }
}

// MARK: - Continuous motion

/// Runs its content at a low frame rate only while it is on screen, the app is active, `active` holds and
/// Reduce Motion is off. Otherwise it draws once and costs nothing.
struct Ambient<Content: View>: View {
  let active: Bool
  var fps: Double = 30
  @ViewBuilder let content: (Double) -> Content
  @Environment(\.accessibilityReduceMotion) private var reduce
  @Environment(\.scenePhase) private var scene
  @State private var shown = false

  private var interval: Double {
    #if DEBUG
      if Tour.still { return 0.5 }
    #endif
    return 1 / fps
  }

  var body: some View {
    let running: Bool = active && shown && !reduce && scene == .active
    TimelineView(.animation(minimumInterval: interval, paused: !running)) { context in
      content(context.date.timeIntervalSinceReferenceDate)
    }
    .onAppear { shown = true }
    .onDisappear { shown = false }
  }
}

/// A container's liquid, its surface moving while `moving`.
struct WaveFill: View {
  let level: Double
  let tint: Color
  var moving: Bool = true
  var amplitude: CGFloat = 3

  var body: some View {
    Ambient(active: moving && level > 0.01 && level < 0.99, fps: 24) { time in
      WaveShape(level: level, phase: time * 2.4, amplitude: amplitude)
        .fill(LinearGradient(colors: [tint.opacity(0.85), tint], startPoint: .top, endPoint: .bottom))
    }
    .animation(.dGentle, value: level)
  }
}

struct WaveShape: Shape {
  var level: Double
  var phase: Double
  var amplitude: CGFloat
  var animatableData: Double {
    get { level }
    set { level = newValue }
  }
  func path(in rect: CGRect) -> Path {
    var path = Path()
    guard level > 0.001 else { return path }
    let full: Double = min(1, max(0, level))
    let surface: CGFloat = rect.maxY - rect.height * full
    let height: CGFloat = full > 0.98 ? 0 : min(amplitude, rect.height * 0.04)
    path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
    let steps = 24
    for i in 0...steps {
      let part = Double(i) / Double(steps)
      let wave = CGFloat(sin(phase + part * .pi * 3))
      path.addLine(to: CGPoint(x: rect.minX + rect.width * part, y: surface + height * wave))
    }
    path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
    path.closeSubpath()
    return path
  }
}

/// Dots travelling along a line: energy on its way. Points to the trailing side; `reversed` back.
struct FlowDots: View {
  let active: Bool
  let tint: Color
  var reversed: Bool = false
  var count: Int = 5

  var body: some View {
    Ambient(active: active) { time in
      Canvas { context, size in
        let radius: CGFloat = min(size.height / 2, 3)
        for i in 0..<count {
          var part = (time * 0.7 + Double(i) / Double(count)).truncatingRemainder(dividingBy: 1)
          if reversed { part = 1 - part }
          let fade = active ? sin(part * .pi) : 0.35
          let center = CGPoint(x: radius + (size.width - radius * 2) * part, y: size.height / 2)
          context.fill(Self.dot(center, radius), with: .color(tint.opacity(fade)))
        }
      }
    }
    .frame(height: 8)
    .flipsForRightToLeftLayoutDirection(true)
    .accessibilityHidden(true)
  }

  private static func dot(_ at: CGPoint, _ r: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2))
  }
}

// MARK: - Modifiers

private struct StaggerModifier: ViewModifier {
  let index: Int
  @State private var shown = false
  @Environment(\.accessibilityReduceMotion) private var reduce
  func body(content: Content) -> some View {
    content
      .opacity(shown ? 1 : 0)
      .offset(y: shown || reduce ? 0 : 18)
      .scaleEffect(shown || reduce ? 1 : 0.97)
      .onAppear {
        guard !shown else { return }
        withAnimation(.dSmooth.delay(Double(min(index, 10)) * 0.04)) { shown = true }
      }
  }
}

private struct ShimmerBand: View {
  @State private var phase: CGFloat = -0.6
  var body: some View {
    GeometryReader { proxy in
      let width: CGFloat = proxy.size.width
      LinearGradient(
        colors: [.white.opacity(0), .white.opacity(0.32), .white.opacity(0)], startPoint: .leading,
        endPoint: .trailing
      )
      .frame(width: width * 0.6)
      .offset(x: phase * width)
      .onAppear {
        withAnimation(.linear(duration: 1.15).repeatForever(autoreverses: false)) { phase = 1.1 }
      }
    }
    .blendMode(.plusLighter)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

private struct ShimmerModifier: ViewModifier {
  let on: Bool
  let radius: CGFloat
  @Environment(\.accessibilityReduceMotion) private var reduce
  func body(content: Content) -> some View {
    content
      .overlay {
        if on && !reduce {
          ShimmerBand().clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .transition(.opacity)
        }
      }
      .opacity(on && reduce ? 0.6 : 1)
      .animation(.dSnappy, value: on)
  }
}

private struct ShakeModifier: ViewModifier {
  let trigger: Int
  @Environment(\.accessibilityReduceMotion) private var reduce
  func body(content: Content) -> some View {
    let reach: CGFloat = reduce ? 0 : 1
    return content.keyframeAnimator(initialValue: CGFloat(0), trigger: trigger) { view, x in
      view.offset(x: x * reach)
    } keyframes: { _ in
      KeyframeTrack {
        LinearKeyframe(CGFloat(8), duration: 0.06)
        LinearKeyframe(CGFloat(-7), duration: 0.09)
        LinearKeyframe(CGFloat(5), duration: 0.08)
        LinearKeyframe(CGFloat(-3), duration: 0.07)
        SpringKeyframe(CGFloat(0), duration: 0.2)
      }
    }
  }
}

private struct NeedsWiFi: ViewModifier {
  let session: Session
  @Environment(Router.self) private var router: Router?

  @State private var seen = false

  /// A page that was open stays through a short loss of the link, with its place and what was typed.
  private var ready: Bool {
    session.connection == .online(.wifi) || (seen && session.connection.busy)
  }

  func body(content: Content) -> some View {
    ZStack {
      if ready {
        content.transition(.opacity)
      } else {
        ScrollView {
          EmptyNote(
            session.online ? "Needs Wi-Fi" : "Not connected", systemImage: "wifi",
            message: session.online
              ? "This page moves too much data for Bluetooth. Join the car's hotspot, or the same Wi-Fi as the car, and it opens by itself."
              : "It opens by itself as soon as the car is reached over Wi-Fi.",
            actionTitle: "Connection", action: { router?.connection = true }
          )
          .padding(.top, 40)
        }
        .transition(.opacity)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .animation(.dSmooth, value: ready)
    .onChange(of: ready, initial: true) { _, now in seen = now }
  }
}

extension View {
  /// Slides in with its neighbours, `index` × 40 ms later.
  func appearStagger(_ index: Int) -> some View { modifier(StaggerModifier(index: index)) }
  /// Light passing over the view while something is being done.
  func shimmer(_ on: Bool, radius: CGFloat = Metrics.radius) -> some View {
    modifier(ShimmerModifier(on: on, radius: radius))
  }
  /// A short "no" each time `trigger` changes.
  func shake(_ trigger: Int) -> some View { modifier(ShakeModifier(trigger: trigger)) }
  /// Shows the page only over Wi-Fi, else says why and offers the connection sheet.
  func needsWiFi(_ session: Session) -> some View { modifier(NeedsWiFi(session: session)) }
}

/// One of several choices in a row: the same chip in jump bars, filters and pickers.
struct Chip: View {
  let title: String
  let on: Bool
  let action: () -> Void
  @Environment(\.nested) private var nested

  var body: some View {
    Button {
      Haptic.select()
      action()
    } label: {
      Text(title)
        .font(.footnote.weight(.semibold))
        .foregroundStyle(on ? Color.dOnAccent : Color.dText)
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(Capsule().fill(on ? Color.dAccent : nested ? Color.dSurfaceAlt : Color.dSurface))
        .overlay { Capsule().strokeBorder(Color.dBorder.opacity(on ? 0 : 0.5), lineWidth: 0.5) }
        .contentShape(Capsule())
    }
    .buttonStyle(PressableStyle(haptic: false))
    .animation(.dSnappy, value: on)
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

/// Tiles in columns without a hole at the end: a last row that is not full shares its width.
/// Everything in it is on screen at once, so it is for a handful of tiles; long lists stay lazy.
struct Tiles<Content: View>: View {
  var minimum: CGFloat = 156
  var spacing: CGFloat = 10
  @ViewBuilder let content: Content
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    FilledGrid(minimum: minimum * (type.isAccessibilitySize ? 1.8 : type >= .xxLarge ? 1.15 : 1), spacing: spacing) {
      content
    }
  }
}

private struct FilledGrid: Layout {
  let minimum: CGFloat
  let spacing: CGFloat

  /// How many tiles each row has: as even as possible, the longer rows first.
  private func rows(_ width: CGFloat, _ count: Int) -> [Int] {
    guard count > 0 else { return [] }
    let columns: Int = max(1, Int((width + spacing) / (minimum + spacing)))
    let lines: Int = (count + columns - 1) / columns
    // Two columns stay two columns: only the last tile may be alone.
    if columns <= 2 { return (0..<lines).map { min(columns, count - $0 * columns) } }
    return (0..<lines).map { count / lines + ($0 < count % lines ? 1 : 0) }
  }

  private func arrange(_ width: CGFloat, _ subviews: Subviews) -> [CGRect] {
    var frames: [CGRect] = []
    var y: CGFloat = 0
    for amount in rows(width, subviews.count) {
      let each: CGFloat = max(0, (width - spacing * CGFloat(amount - 1)) / CGFloat(amount))
      let row = subviews[frames.count..<(frames.count + amount)]
      let height: CGFloat = row.map { $0.sizeThatFits(ProposedViewSize(width: each, height: nil)).height }.max() ?? 0
      for i in 0..<amount {
        frames.append(CGRect(x: (each + spacing) * CGFloat(i), y: y, width: each, height: height))
      }
      y += height + spacing
    }
    return frames
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let asked: CGFloat = proposal.width ?? minimum * 2 + spacing
    let width: CGFloat = asked.isFinite ? asked : (minimum + spacing) * CGFloat(max(1, subviews.count))
    return CGSize(width: width, height: arrange(width, subviews).last?.maxY ?? 0)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    for (i, frame) in arrange(bounds.width, subviews).enumerated() {
      subviews[i].place(
        at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
    }
  }
}

/// Wraps its children like words (chips).
struct FlowLayout: Layout {
  var spacing: CGFloat = 8

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width: CGFloat = proposal.width ?? .infinity
    let rows = arrange(width, subviews)
    let height: CGFloat = rows.last.map { $0.y + $0.height } ?? 0
    let widest: CGFloat = rows.map(\.width).max() ?? 0
    return CGSize(width: width.isFinite ? width : widest, height: height)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    for row in arrange(bounds.width, subviews) {
      var x: CGFloat = bounds.minX
      for i in row.items {
        let size = subviews[i].sizeThatFits(.unspecified)
        let fitted = ProposedViewSize(width: min(size.width, bounds.width), height: size.height)
        let y: CGFloat = bounds.minY + row.y + (row.height - size.height) / 2
        subviews[i].place(at: CGPoint(x: x, y: y), proposal: fitted)
        x += size.width + spacing
      }
    }
  }

  private struct Line {
    var y: CGFloat
    var width: CGFloat = 0
    var height: CGFloat = 0
    var items: [Int] = []
  }

  private func arrange(_ width: CGFloat, _ subviews: Subviews) -> [Line] {
    var lines = [Line(y: 0)]
    for i in subviews.indices {
      let size = subviews[i].sizeThatFits(.unspecified)
      let last = lines[lines.count - 1]
      let next: CGFloat = last.items.isEmpty ? size.width : last.width + spacing + size.width
      if next > width && !last.items.isEmpty {
        lines.append(Line(y: last.y + last.height + spacing, width: size.width, height: size.height, items: [i]))
      } else {
        lines[lines.count - 1].width = next
        lines[lines.count - 1].height = max(last.height, size.height)
        lines[lines.count - 1].items.append(i)
      }
    }
    return lines
  }
}

/// "5 min ago", kept current while on screen (once a minute).
struct AgeText: View {
  let date: Date
  var prefix: String = ""
  var body: some View {
    TimelineView(.everyMinute) { context in
      Text(prefix + Self.age(date, now: context.date))
    }
  }

  private static let relative: RelativeDateTimeFormatter = {
    let f = RelativeDateTimeFormatter()
    f.unitsStyle = .short
    return f
  }()

  static func age(_ date: Date, now: Date = Date()) -> String {
    now.timeIntervalSince(date) < 60 ? "just now" : relative.localizedString(for: date, relativeTo: now)
  }
}
