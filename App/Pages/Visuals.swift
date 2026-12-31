import SwiftUI

// Pictures the data pages share: badges, routes, small charts, the day track, hold to confirm.

/// An icon on its own colour.
struct IconBadge: View {
  let symbol: String
  let tint: Color
  var size: CGFloat = 44

  var body: some View {
    Image(systemName: symbol)
      .font(.system(size: size * 0.42, weight: .semibold))
      .foregroundStyle(tint)
      .contentTransition(.symbolEffect(.replace))
      .frame(width: size, height: size)
      .background(
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
          .fill(LinearGradient(
            colors: [tint.opacity(0.26), tint.opacity(0.12)], startPoint: .topLeading,
            endPoint: .bottomTrailing)))
      .accessibilityHidden(true)
  }
}

/// A fact as icon and value in one coloured capsule.
struct FactChip: View {
  let text: String
  let symbol: String
  var tint: Color = .dMuted

  var body: some View {
    HStack(spacing: 5) {
      Image(systemName: symbol).imageScale(.small).foregroundStyle(tint).accessibilityHidden(true)
      Text(text).monospacedDigit().foregroundStyle(Color.dText).lineLimit(1)
    }
    .font(.caption.weight(.medium))
    .padding(.horizontal, 9).padding(.vertical, 5)
    .background(Capsule().fill(tint.opacity(0.14)))
  }
}

/// Something that needs a look: one line, one colour, an icon.
struct Banner: View {
  let text: String
  let symbol: String
  let tint: Color

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(tint)
        .accessibilityHidden(true)
      Text(text).font(.subheadline.weight(.medium)).foregroundStyle(Color.dText)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(14)
    .cardSurface(tint: tint)
    .accessibilityElement(children: .combine)
  }
}

/// Small bars without axes: where the high days were.
struct TrendBars: View {
  let values: [Double]
  let tint: Color

  var body: some View {
    let top = max(values.max() ?? 0, 0.0001)
    HStack(alignment: .bottom, spacing: 2) {
      ForEach(values.indices, id: \.self) { i in
        let part = max(0, values[i]) / top
        Capsule().fill(tint.opacity(values[i] > 0 ? 0.35 + 0.65 * part : 0.15))
          .frame(maxWidth: 8)
          .frame(height: max(3, 24 * part))
      }
    }
    .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24, alignment: .bottomLeading)
    .animation(.dSmooth, value: values)
    .accessibilityHidden(true)
  }
}

/// A drive's outline as the car sends it: x and y from 0 to 100, y down.
struct OutlineShape: Shape {
  let points: [Int]

  static func fits(_ points: [Int]) -> Bool { points.count >= 4 && points.count.isMultiple(of: 2) }

  func path(in rect: CGRect) -> Path {
    var path = Path()
    guard Self.fits(points) else { return path }
    let side = min(rect.width, rect.height)
    let left = rect.midX - side / 2
    let top = rect.midY - side / 2
    let line = stride(from: 0, to: points.count, by: 2).map { i in
      CGPoint(
        x: left + side * CGFloat(points[i]) / 100, y: top + side * CGFloat(points[i + 1]) / 100)
    }
    path.addLines(line)
    return path
  }
}

/// The outline with its start and end, on a quiet map-like ground.
struct OutlineView: View {
  let points: [Int]
  let tint: Color

  var body: some View {
    let last = points.count - 2
    ZStack {
      LinearGradient(
        colors: [tint.opacity(0.22), tint.opacity(0.07)], startPoint: .topLeading,
        endPoint: .bottomTrailing)
      GeometryReader { proxy in
        let side = min(proxy.size.width, proxy.size.height)
        ZStack(alignment: .topLeading) {
          OutlineShape(points: points)
            .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
          dot(0, side, .dSuccess)
          dot(last, side, .dDanger)
        }
        .frame(width: side, height: side)
        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
      }
      .padding(13)
    }
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityHidden(true)
  }

  private func dot(_ i: Int, _ side: CGFloat, _ color: Color) -> some View {
    Circle().fill(color).overlay(Circle().stroke(Color.dSurface, lineWidth: 2))
      .frame(width: 11, height: 11)
      .position(x: side * CGFloat(points[i]) / 100, y: side * CGFloat(points[i + 1]) / 100)
  }
}

/// The kilometres as a progress bar, full at the longer of the two periods. It fills when it appears, follows
/// every change, and light runs along it once; during a drive the light comes back every few seconds.
struct DistanceBar: View {
  let km: Double
  let electric: Double
  var before: Double?
  var live = false
  @State private var arrived = false
  @State private var light = false

  static let height: CGFloat = 16

  var body: some View {
    let most: Double = max(km, before ?? 0, 0.1)
    GeometryReader { proxy in
      let length: CGFloat = max(1, proxy.size.width)
      let filled: CGFloat = arrived && km > 0.05 ? max(Self.height, length * CGFloat(km / most)) : 0
      let green: CGFloat = filled * CGFloat(min(1, max(0, electric / max(km, 0.1))))
      ZStack(alignment: .leading) {
        Capsule().fill(Color.dText.opacity(0.1)).frame(height: Self.height)
        ZStack(alignment: .leading) {
          Rectangle().fill(LinearGradient(colors: [Color.dEngine.opacity(0.75), Color.dEngine], startPoint: .leading, endPoint: .trailing))
          Rectangle().fill(LinearGradient(colors: [Color.dElectric.opacity(0.7), Color.dElectric], startPoint: .leading, endPoint: .trailing))
            .frame(width: green)
          LinearGradient(colors: [.white.opacity(0), .white.opacity(0.5), .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
            .frame(width: 90)
            .offset(x: light ? length : -90)
        }
        .frame(width: filled, height: Self.height, alignment: .leading)
        .clipShape(Capsule())
        if let before, before > 0.05 {
          PeriodMark().offset(x: min(length - PeriodMark.width, length * CGFloat(before / most)))
            .opacity(arrived ? 1 : 0)
        }
      }
      .frame(maxHeight: .infinity)
    }
    .environment(\.layoutDirection, .leftToRight)
    .animation(.dGentle, value: arrived)
    .animation(.dGentle, value: km)
    .animation(.dGentle, value: electric)
    .animation(.dGentle, value: before)
    .onAppear { arrived = true }
    .task(id: live) { await shine() }
    .accessibilityHidden(true)
  }

  private func shine() async {
    guard !UIAccessibility.isReduceMotionEnabled else { return }
    var wait: Double = 0.7
    repeat {
      var still = Transaction()
      still.disablesAnimations = true
      withTransaction(still) { light = false }
      do { try await Task.sleep(for: .seconds(wait)) } catch { return }
      withAnimation(.easeInOut(duration: 1.1)) { light = true }
      wait = 3
    } while live && !Task.isCancelled
  }
}

/// Where the period before ended; the same mark stands in front of the comparison under the bar.
struct PeriodMark: View {
  static let width: CGFloat = 4

  var body: some View {
    Capsule().fill(Color.dText.opacity(0.7)).frame(width: Self.width, height: 26)
  }
}

/// One day from midnight to midnight with a window on it, dragged at both ends in steps of 5 minutes.
struct DayTrack: View {
  @Binding var start: Int
  @Binding var end: Int
  var editable = true

  static func words(_ minute: Int) -> String {
    let date = Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(minute) * 60)
    return date.formatted(date: .omitted, time: .shortened)
  }

  var body: some View {
    VStack(spacing: 4) {
      GeometryReader { proxy in
        let width = proxy.size.width
        ZStack(alignment: .topLeading) {
          sky.frame(height: 36).offset(y: 6)
          window(width)
          TimelineView(.everyMinute) { context in now(context.date, width) }
          if editable {
            handle("Start", $start, width, "bolt.fill", .dElectric)
            handle("End", $end, width, "stop.fill", .dPurple)
          }
        }
        .coordinateSpace(name: "day")
      }
      .frame(height: 48)
      HStack {
        ForEach([0, 6, 12, 18, 24], id: \.self) { hour in
          Text("\(hour)")
          if hour < 24 { Spacer() }
        }
      }
      .font(.caption2).monospacedDigit().foregroundStyle(Color.dMuted).accessibilityHidden(true)
    }
    .environment(\.layoutDirection, .leftToRight)
  }

  private var sky: some View {
    RoundedRectangle(cornerRadius: 12, style: .continuous)
      .fill(LinearGradient(
        colors: [
          Color.dPurple.opacity(0.3), Color.dBlue.opacity(0.18), Color.dAmber.opacity(0.28),
          Color.dAmber.opacity(0.28), Color.dBlue.opacity(0.18), Color.dPurple.opacity(0.3),
        ], startPoint: .leading, endPoint: .trailing))
  }

  private func place(_ minute: Int, _ width: CGFloat) -> CGFloat { width * CGFloat(minute) / 1440 }

  /// Over midnight the window is two pieces.
  private func window(_ width: CGFloat) -> some View {
    let pieces: [(Int, Int)] = start < end ? [(start, end)] : [(start, 1440), (0, end)]
    return ForEach(pieces.indices, id: \.self) { i in
      let from = place(pieces[i].0, width)
      let size = max(0, place(pieces[i].1, width) - from)
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(LinearGradient(
          colors: [Color.dElectric.opacity(0.75), Color.dElectric.opacity(0.5)], startPoint: .top,
          endPoint: .bottom))
        .frame(width: size, height: 28)
        .offset(x: from, y: 10)
    }
  }

  private func now(_ date: Date, _ width: CGFloat) -> some View {
    let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
    let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    return Capsule().fill(Color.dText).frame(width: 2, height: 48)
      .offset(x: place(minute, width) - 1)
      .accessibilityHidden(true)
  }

  private func handle(
    _ name: String, _ minute: Binding<Int>, _ width: CGFloat, _ symbol: String, _ tint: Color
  ) -> some View {
    Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
      .frame(width: 26, height: 26)
      .background(Circle().fill(tint).shadow(color: .black.opacity(0.25), radius: 3, y: 1))
      .overlay(Circle().stroke(.white, lineWidth: 2))
      .frame(width: 44, height: 48)
      .contentShape(Rectangle())
      .highPriorityGesture(
        DragGesture(minimumDistance: 2, coordinateSpace: .named("day"))
          .onChanged { value in
            let raw = Double(value.location.x / max(1, width)) * 1440
            let next = min(1435, max(0, Int((raw / 5).rounded()) * 5))
            guard next != minute.wrappedValue else { return }
            if next % 60 == 0 { Haptic.select() }
            minute.wrappedValue = next
          })
      .offset(x: place(minute.wrappedValue, width) - 22)
      .accessibilityElement()
      .accessibilityLabel(name)
      .accessibilityValue(Self.words(minute.wrappedValue))
      .accessibilityAdjustableAction { way in
        let step = way == .increment ? 15 : -15
        minute.wrappedValue = (minute.wrappedValue + step + 1440) % 1440
      }
  }
}

/// A button that has to be held until its ring is full. With VoiceOver a double tap does.
struct HoldButton: View {
  let title: String
  let symbol: String
  let tint: Color
  let action: () -> Void
  @State private var held = false
  @State private var filled = false
  private let seconds = 1.2

  var body: some View {
    HStack(spacing: 14) {
      ZStack {
        Circle().stroke(tint.opacity(0.22), lineWidth: 5)
        Circle().trim(from: 0, to: filled ? 1 : 0)
          .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
          .rotationEffect(.degrees(-90))
        Image(systemName: symbol).font(.headline).foregroundStyle(tint)
      }
      .frame(width: 52, height: 52)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
        Text(held ? "Keep holding" : "Hold to confirm").font(.caption).foregroundStyle(Color.dMuted)
          .contentTransition(.opacity)
      }
      Spacer(minLength: 0)
    }
    .padding(12)
    .background(
      RoundedRectangle(cornerRadius: 18, style: .continuous).fill(tint.opacity(held ? 0.2 : 0.1)))
    .contentShape(Rectangle())
    .scaleEffect(held ? 0.98 : 1)
    .animation(.dSnappy, value: held)
    .onLongPressGesture(minimumDuration: seconds, maximumDistance: 40) {
      release()
      Haptic.success()
      action()
    } onPressingChanged: { pressing in
      if pressing { press() } else { release() }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(title)
    .accessibilityAddTraits(.isButton)
    .accessibilityAction { action() }
  }

  private func press() {
    held = true
    Haptic.tap()
    withAnimation(.linear(duration: seconds)) { filled = true }
  }

  private func release() {
    held = false
    withAnimation(.dSnappy) { filled = false }
  }
}

/// Steps of something under way, done ones filled.
struct StepTrack: View {
  let steps: [String]
  let at: Int  // the step now running; steps.count = all done
  let tint: Color

  var body: some View {
    HStack(alignment: .top, spacing: 0) {
      ForEach(steps.indices, id: \.self) { i in
        VStack(spacing: 6) {
          HStack(spacing: 0) {
            line(on: i <= at, shown: i > 0)
            mark(i)
            line(on: i < at, shown: i < steps.count - 1)
          }
          Text(steps[i]).font(.caption2.weight(i == at ? .bold : .medium))
            .foregroundStyle(i <= at ? Color.dText : Color.dMuted)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
      }
    }
    .animation(.dSmooth, value: at)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(at < steps.count ? steps[max(0, at)] : "Done")
  }

  private func line(on: Bool, shown: Bool) -> some View {
    Rectangle().fill(on ? tint : Color.dBorder.opacity(0.5)).frame(height: 3)
      .opacity(shown ? 1 : 0)
  }

  private func mark(_ i: Int) -> some View {
    ZStack {
      Circle().fill(i < at ? tint : Color.dSurfaceAlt)
      Circle().stroke(i <= at ? tint : Color.dBorder, lineWidth: 2)
      if i < at {
        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
          .foregroundStyle(Color.dSurface)
      } else if i == at {
        StatusDot(color: tint, pulsing: true, size: 9)
      }
    }
    .frame(width: 26, height: 26)
  }
}

/// A finger sliding sideways, or tapping, over a picture: where it is, from 0 to 1. Up and down the page still
/// scrolls.
struct Scrubber: UIViewRepresentable {
  /// The place, and whether the finger has left.
  let moved: (CGFloat, Bool) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> UIView {
    let view = UIView()
    view.backgroundColor = .clear
    view.isAccessibilityElement = false
    let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
    pan.maximumNumberOfTouches = 1
    pan.delegate = context.coordinator
    view.addGestureRecognizer(pan)
    view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:))))
    return view
  }

  func updateUIView(_ view: UIView, context: Context) { context.coordinator.parent = self }

  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    var parent: Scrubber
    init(_ parent: Scrubber) { self.parent = parent }

    private func tell(_ gesture: UIGestureRecognizer, _ over: Bool) {
      guard let view = gesture.view, view.bounds.width > 0 else { return }
      parent.moved(min(1, max(0, gesture.location(in: view).x / view.bounds.width)), over)
    }

    @objc func pan(_ gesture: UIPanGestureRecognizer) {
      switch gesture.state {
      case .began, .changed: tell(gesture, false)
      case .ended, .cancelled, .failed: tell(gesture, true)
      default: break
      }
    }
    @objc func tap(_ gesture: UITapGestureRecognizer) { tell(gesture, true) }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
      guard let pan = gesture as? UIPanGestureRecognizer else { return true }
      let speed = pan.velocity(in: pan.view)
      return abs(speed.x) > abs(speed.y)
    }
  }
}
