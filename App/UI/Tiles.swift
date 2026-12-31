import SwiftUI
import UIKit

// The controls: tap, hold, drag and step, each view observing only its own item.

// MARK: - What is on screen

private struct WatchItems: ViewModifier {
  let panel: Panel
  let ids: [Int]
  let owner: String
  @State private var shown = false
  @State private var told: Set<Int> = []
  /// Of this view alone: when a tile moves to another row, the new one comes before the old one goes, and
  /// under a shared name that leave would silence the item.
  @State private var name = UUID().uuidString

  func body(content: Content) -> some View {
    content
      .onAppear {
        shown = true
        tell()
      }
      .onDisappear {
        shown = false
        tell()
      }
      .onChange(of: ids) { _, _ in tell() }
  }

  private func tell() {
    let now: Set<Int> = shown ? Set(ids) : []
    for id in now.subtracting(told) { panel.appear(id, for: owner + name) }
    for id in told.subtracting(now) { panel.disappear(id, for: owner + name) }
    told = now
  }
}

/// Each view under a name of its own, for the same reason.
private struct WatchCharge: ViewModifier {
  let charge: ChargeModel
  @State private var name = UUID().uuidString

  func body(content: Content) -> some View {
    content
      .onAppear { charge.watch(true, for: name) }
      .onDisappear { charge.watch(false, for: name) }
  }
}

private struct Measures: ViewModifier {
  let session: Session
  @State private var name = UUID().uuidString

  func body(content: Content) -> some View {
    content
      .onAppear { session.measure(true, for: name) }
      .onDisappear { session.measure(false, for: name) }
  }
}

extension View {
  /// The round trip and the traffic are measured only while such a view is on screen.
  func measures(_ session: Session) -> some View { modifier(Measures(session: session)) }

  /// The car tells about charging only while such a view is on screen.
  func watches(_ charge: ChargeModel) -> some View { modifier(WatchCharge(charge: charge)) }

  /// The car reads these items only while this view is on screen.
  func watches(_ panel: Panel, _ ids: [Int], for owner: String) -> some View {
    modifier(WatchItems(panel: panel, ids: ids, owner: owner))
  }
}

// MARK: - Favourites

/// Pinned controls, per car, in the order they were pinned.
@Observable
final class Favorites {
  static let shared = Favorites()
  private var all: [String: [Int]]

  private static let first = ["doors", "a/c", "all windows", "tailgate", "fan", "driver temp", "hazard"]

  private init() {
    let kept = UserDefaults.standard.dictionary(forKey: Pref.favorites) ?? [:]
    all = kept.compactMapValues { $0 as? [Int] }
  }

  /// The pinned items; until something was pinned, the ones most cars need.
  func items(_ session: Session) -> [PanelItem] {
    let panel = session.controls
    if let ids = all[session.car?.id ?? ""] { return ids.compactMap { panel.items[$0] } }
    var out: [PanelItem] = []
    let placed: [PanelItem] = panel.sections.flatMap(\.items)
    for name in Self.first {
      if let item = placed.first(where: { $0.name.lowercased() == name }) { out.append(item) }
    }
    return out
  }

  func contains(_ item: PanelItem, _ session: Session) -> Bool {
    items(session).contains { $0.id == item.id }
  }

  func toggle(_ item: PanelItem, _ session: Session) {
    var ids: [Int] = items(session).map(\.id)
    if let at = ids.firstIndex(of: item.id) { ids.remove(at: at) } else { ids.append(item.id) }
    save(ids, session)
  }

  func move(_ from: IndexSet, _ to: Int, _ session: Session) {
    var ids: [Int] = items(session).map(\.id)
    ids.move(fromOffsets: from, toOffset: to)
    save(ids, session)
  }

  private func save(_ ids: [Int], _ session: Session) {
    guard let car = session.car?.id else { return }
    all[car] = ids
    UserDefaults.standard.set(all, forKey: Pref.favorites)
  }
}

// MARK: - The tile

/// One control. `owner` names the place it is shown in.
struct ControlTile: View {
  let item: PanelItem
  let panel: Panel
  let owner: String
  @State private var shakes = 0
  @ScaledMetric(relativeTo: .subheadline) private var height: CGFloat = 78

  var body: some View {
    face
      .frame(height: min(132, max(78, height)))
      .frame(maxWidth: .infinity)
      .shimmer(item.busy)
      .shake(shakes)
      .opacity(item.current || !item.placed ? 1 : 0.62)
      .animation(.dSmooth, value: item.current)
      .contextMenu { ControlMenu(item: item) }
      .onChange(of: item.failure) { _, why in if why != nil { shakes += 1 } }
      .watches(panel, [item.id], for: owner)
  }

  @ViewBuilder private var face: some View {
    switch item.kind {
    case .button: ButtonTile(item: item, panel: panel)
    case .slider: SliderTile(item: item, panel: panel)
    case .stepper: StepperTile(item: item, panel: panel)
    case .gauge: GaugeTile(item: item, panel: panel)
    }
  }
}

struct ControlMenu: View {
  let item: PanelItem
  @Environment(Session.self) private var session

  var body: some View {
    if item.kind == .button && item.states.count > 1 {
      Section(item.name) {
        ForEach(Array(item.states.enumerated()), id: \.offset) { i, state in
          Button {
            session.select(item, state: i)
          } label: {
            if i == item.state && item.stated {
              Label(state.name, systemImage: "checkmark")
            } else {
              Text(state.name)
            }
          }
        }
      }
    }
    if item.kind == .slider || item.kind == .stepper {
      Section(item.name + "  " + item.text) {
        Button("Lowest: " + item.text(for: item.min), systemImage: "arrow.down.to.line") {
          session.slide(item, to: item.min, ended: true)
        }
        Button("Highest: " + item.text(for: item.max), systemImage: "arrow.up.to.line") {
          session.slide(item, to: item.max, ended: true)
        }
      }
    }
    let pinned: Bool = Favorites.shared.contains(item, session)
    Button(pinned ? "Remove from favourites" : "Add to favourites", systemImage: pinned ? "star.slash" : "star") {
      withAnimation(.dSmooth) { Favorites.shared.toggle(item, session) }
      Haptic.success()
    }
  }
}

private struct TileTitle: View {
  let item: PanelItem
  let detail: String
  let lit: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      if !item.hideName {
        Text(item.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
          // One word stays on one line, or it would be cut with a hyphen.
          .lineLimit(item.name.contains(" ") ? 2 : 1).minimumScaleFactor(0.7)
          .contentTransition(.opacity).animation(.dSmooth, value: item.name)
      }
      if !detail.isEmpty {
        Text(detail).font(.footnote.weight(.medium).monospacedDigit())
          .foregroundStyle(lit ? Color.dText.opacity(0.75) : Color.dMuted)
          .lineLimit(1).minimumScaleFactor(0.7)
          .contentTransition(.numericText())
          .animation(.dSmooth, value: detail)
      }
    }
    .multilineTextAlignment(.leading)
  }
}

private struct ButtonTile: View {
  let item: PanelItem
  let panel: Panel
  @Environment(Session.self) private var session

  var body: some View {
    let state: ItemState? = item.currentState
    let tint = Color.item(state?.color ?? item.color)
    let lit: Bool = state?.lit ?? false
    Button {
      session.press(item)
    } label: {
      HStack(spacing: 11) {
        GlyphBadge(panel: panel, key: state?.icon ?? item.icon, tint: tint, lit: lit)
        TileTitle(item: item, detail: item.placed && item.states.count > 1 ? state?.name ?? "—" : "", lit: lit)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 13)
      .frame(maxHeight: .infinity)
      .cardSurface(tint: lit ? tint : nil)
      .animation(.dSmooth, value: lit)
    }
    .buttonStyle(PressableStyle())
    .accessibilityLabel(item.name)
    .accessibilityValue(state?.name ?? "")
    .accessibilityHint("Changes to the next state")
  }
}

private struct StepperTile: View {
  let item: PanelItem
  let panel: Panel
  @Environment(Session.self) private var session

  var body: some View {
    let tint = Color.item(item.color)
    HStack(spacing: 4) {
      key("minus", -1, disabled: item.value == item.min)
      VStack(spacing: 2) {
        RollingText(text: item.text, size: 21)
        Text(item.name).font(.caption).foregroundStyle(Color.dMuted).lineLimit(1).minimumScaleFactor(0.7)
      }
      .frame(maxWidth: .infinity)
      key("plus", 1, disabled: item.value == item.max)
    }
    .padding(.horizontal, 9)
    .frame(maxHeight: .infinity)
    .cardSurface()
    .tint(tint)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(item.name)
    .accessibilityValue(item.text)
    .accessibilityAdjustableAction { way in
      session.step(item, by: way == .increment ? 1 : -1)
    }
  }

  private func key(_ symbol: String, _ by: Int, disabled: Bool) -> some View {
    Button {
      session.step(item, by: by)
    } label: {
      Image(systemName: symbol).font(.system(size: 16, weight: .bold))
        .foregroundStyle(Color.item(item.color))
        .frame(width: 40, height: 48)
        .background(
          RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.item(item.color).opacity(0.14)))
        .contentShape(Rectangle())
    }
    .buttonStyle(PressableStyle(scale: 0.9))
    .buttonRepeatBehavior(.enabled)
    .disabled(disabled)
    .opacity(disabled ? 0.35 : 1)
  }
}

private struct GaugeTile: View {
  let item: PanelItem
  let panel: Panel
  var body: some View {
    let tint = Color.item(item.named?.color ?? item.color)
    HStack(spacing: 11) {
      GlyphBadge(panel: panel, key: item.named?.icon ?? item.icon, tint: tint, lit: item.named?.lit ?? false)
      TileTitle(item: item, detail: item.text, lit: false)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 13)
    .frame(maxHeight: .infinity)
    .cardSurface()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(item.name)
    .accessibilityValue(item.text)
  }
}

// MARK: - Slider

/// The whole tile is the slider: drag anywhere on it. It gives a little at the ends.
private struct SliderTile: View {
  let item: PanelItem
  let panel: Panel
  @Environment(Session.self) private var session
  @Environment(\.nested) private var nested
  @State private var start: Double?
  @State private var raw: Double = 0
  @State private var tick: Int = 0

  private var dragging: Bool { start != nil }
  private var fraction: Double { dragging ? min(1, max(0, raw)) : item.fraction }
  /// How far past an end the finger is, softened.
  private var pull: Double {
    guard dragging else { return 0 }
    let past: Double = raw > 1 ? raw - 1 : raw < 0 ? raw : 0
    return past / (1 + abs(past) * 3)
  }

  var body: some View {
    let tint = Color.item(item.color)
    let shape = RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
    // The end the finger pulls away from stays where it is.
    let anchor: UnitPoint = (pull > 0) != item.inverted ? .leading : .trailing
    GeometryReader { proxy in
      let width: CGFloat = proxy.size.width
      ZStack(alignment: item.inverted ? .trailing : .leading) {
        nested ? Color.dSurfaceAlt : Color.dSurface
        LinearGradient(
          colors: [tint.opacity(0.24), tint.opacity(0.5)],
          startPoint: item.inverted ? .trailing : .leading,
          endPoint: item.inverted ? .leading : .trailing
        )
        .frame(width: max(0, width * fraction))
        // The handle would lie on the words: it is there while the finger needs it.
        .overlay(alignment: item.inverted ? .leading : .trailing) {
          Rectangle().fill(tint).frame(width: dragging ? 4 : 2).opacity(fraction > 0 ? 1 : 0)
        }
        labels(tint)
        HorizontalPan(
          began: begin, moved: { move(by: $0 / max(1, width)) }, ended: finish)
      }
      .clipShape(shape)
      .overlay { shape.strokeBorder(dragging ? tint.opacity(0.7) : Color.dBorder.opacity(0.45), lineWidth: dragging ? 1.5 : 0.5) }
    }
    .animation(dragging ? nil : .dSmooth, value: fraction)
    .scaleEffect(x: 1 + abs(pull) * 0.09, y: 1 - abs(pull) * 0.05, anchor: anchor)
    .scaleEffect(dragging ? 1.02 : 1)
    .overlay(alignment: .top) {
      if dragging {
        SliderBubble(text: item.text(for: item.snap(value(at: fraction))), tint: tint)
          .offset(y: -40)
          .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
      }
    }
    .environment(\.layoutDirection, .leftToRight)
    .zIndex(dragging ? 1 : 0)
    .animation(.dSnappy, value: dragging)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(item.name)
    .accessibilityValue(item.text)
    .accessibilityAdjustableAction { way in nudge(way == .increment ? 1 : -1) }
  }

  private func labels(_ tint: Color) -> some View {
    HStack(spacing: 11) {
      GlyphBadge(panel: panel, key: item.icon, tint: tint, lit: false)
      TileTitle(
        item: item, detail: dragging ? item.text(for: item.snap(value(at: fraction))) : item.text, lit: true)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 13)
    .allowsHitTesting(false)
  }

  private func value(at f: Double) -> Double { Double(item.min) + f * Double(item.max - item.min) }

  private func begin() {
    start = item.fraction
    raw = item.fraction
    tick = item.value ?? item.min
    Haptic.tap()
  }

  private func move(by part: CGFloat) {
    guard let start else { return }
    let before: Double = raw
    raw = start + Double(item.inverted ? -part : part)
    if (raw >= 1 && before < 1) || (raw <= 0 && before > 0) { Haptic.edge() }
    let next: Int = item.snap(value(at: fraction))
    guard next != tick else { return }
    // Many small steps would only buzz: at most twenty ticks from end to end.
    let coarse: Int = max(item.step, (item.max - item.min) / 20)
    if coarse > 0 && next / coarse != tick / coarse { Haptic.select() }
    tick = next
    session.slide(item, to: next, ended: false)
  }

  private func finish(cancelled: Bool) {
    guard start != nil else { return }
    let last: Int = item.snap(value(at: fraction))
    session.slide(item, to: last, ended: true)
    withAnimation(.dBouncy) { start = nil }
  }

  private func nudge(_ way: Int) {
    let span: Int = max(item.step, (item.max - item.min) / 10)
    session.slide(item, to: item.snap(Double((item.value ?? item.min) + way * span)), ended: true)
  }
}

private struct SliderBubble: View {
  let text: String
  let tint: Color
  var body: some View {
    Text(text).font(.headline.monospacedDigit()).foregroundStyle(Color.dText)
      .contentTransition(.numericText())
      .padding(.horizontal, 14).padding(.vertical, 7)
      .glass(Capsule())
      .fixedSize()
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}

/// A pan that only begins sideways, so the page still scrolls when a finger lands on a slider.
private struct HorizontalPan: UIViewRepresentable {
  let began: () -> Void
  let moved: (CGFloat) -> Void
  let ended: (Bool) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> UIView {
    let view = UIView()
    view.backgroundColor = .clear
    view.isAccessibilityElement = false
    let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
    pan.maximumNumberOfTouches = 1
    pan.delegate = context.coordinator
    view.addGestureRecognizer(pan)
    return view
  }

  func updateUIView(_ view: UIView, context: Context) { context.coordinator.parent = self }

  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    var parent: HorizontalPan
    init(_ parent: HorizontalPan) { self.parent = parent }

    @objc func pan(_ gesture: UIPanGestureRecognizer) {
      switch gesture.state {
      case .began: parent.began()
      case .changed: parent.moved(gesture.translation(in: gesture.view).x)
      case .ended: parent.ended(false)
      case .cancelled, .failed: parent.ended(true)
      default: break
      }
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
      guard let pan = gesture as? UIPanGestureRecognizer else { return true }
      let speed = pan.velocity(in: pan.view)
      return abs(speed.x) > abs(speed.y)
    }
  }
}

// MARK: - Quick button

/// A favourite on Home: the round Control Center button with its name below.
struct QuickButton: View {
  let item: PanelItem
  let panel: Panel
  let owner: String
  @Environment(Session.self) private var session
  @State private var shakes = 0

  var body: some View {
    let state: ItemState? = item.currentState
    let tint = Color.item(state?.color ?? item.color)
    Button {
      session.press(item)
    } label: {
      VStack(spacing: 7) {
        GlyphBadge(panel: panel, key: state?.icon ?? item.icon, tint: tint, lit: state?.lit ?? false, size: 58)
          .shimmer(item.busy, radius: 29)
        VStack(spacing: 0) {
          Text(item.name).font(.caption.weight(.medium)).foregroundStyle(Color.dText)
          Text(item.states.count > 1 ? state?.name ?? "—" : " ").font(.caption2).foregroundStyle(Color.dMuted)
        }
        .lineLimit(1).minimumScaleFactor(0.75)
      }
      .frame(maxWidth: .infinity)
      .contentShape(Rectangle())
    }
    .buttonStyle(PressableStyle(scale: 0.92))
    .opacity(item.current ? 1 : 0.62)
    .animation(.dSmooth, value: item.current)
    .shake(shakes)
    .contextMenu { ControlMenu(item: item) }
    .onChange(of: item.failure) { _, why in if why != nil { shakes += 1 } }
    .watches(panel, [item.id], for: owner)
    .accessibilityLabel(item.name)
    .accessibilityValue(state?.name ?? "")
  }
}
