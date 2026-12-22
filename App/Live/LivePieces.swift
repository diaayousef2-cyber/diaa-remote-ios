import SwiftUI
import UIKit

/// What lies over the picture while there is none: opening, waiting, paused, failed.
struct StreamCover: View {
  let video: VideoSession
  let picture: Picture
  var still: UIImage?
  var retry: () -> Void

  private enum Face: Equatable {
    case none
    case busy(String)
    case paused(String)
    case failed(String)
  }

  private var face: Face {
    switch video.phase {
    case .idle: return picture.showing ? .none : .busy("Connecting to the picture")
    case .opening: return .busy("Opening")
    case .waiting: return .busy("Waiting for the first picture")
    case .playing: return picture.showing ? .none : .busy("Waiting for the first picture")
    case .paused(let why): return .paused(why.isEmpty ? "The link is too slow right now" : why)
    case .failed(let why): return .failed(why.isEmpty ? "No picture from the car" : why)
    }
  }

  var body: some View {
    let face = face
    ZStack {
      if case .busy(let text) = face {
        backdrop
        BusyMark(text: text).transition(.opacity)
      }
      if case .paused(let why) = face {
        Color.black.opacity(0.45)
        note("Paused", "tortoise", why + ". It goes on by itself.").transition(.dArrive)
      }
      if case .failed(let why) = face {
        backdrop
        VStack(spacing: 14) {
          note("No picture", "video.slash", why)
          Button("Try again", systemImage: "arrow.clockwise", action: retry)
            .buttonStyle(PillButtonStyle(prominent: true))
        }
        .transition(.dArrive)
      }
    }
    .foregroundStyle(.white)
    .animation(.dSmooth, value: face)
    .allowsHitTesting(isFailed(face))
  }

  private func isFailed(_ face: Face) -> Bool {
    if case .failed = face { return true }
    return false
  }

  @ViewBuilder private var backdrop: some View {
    if let still, !picture.showing {
      Image(uiImage: still).resizable().scaledToFill().blur(radius: 18).overlay(.black.opacity(0.35))
        .frame(maxWidth: .infinity, maxHeight: .infinity).clipped().accessibilityHidden(true)
    } else if !picture.showing {
      Color.black
    } else {
      Color.black.opacity(0.35)
    }
  }

  private func note(_ title: String, _ icon: String, _ text: String) -> some View {
    VStack(spacing: 6) {
      Image(systemName: icon).font(.title2)
      Text(title).font(.headline)
      Text(text).font(.footnote).foregroundStyle(.white.opacity(0.75))
        .multilineTextAlignment(.center)
    }
    .padding(16)
    .accessibilityElement(children: .combine)
  }
}

/// A radar-like pulse instead of a spinner.
private struct BusyMark: View {
  let text: String
  @Environment(\.accessibilityReduceMotion) private var reduce

  var body: some View {
    VStack(spacing: 14) {
      ZStack {
        ForEach(0..<2, id: \.self) { ring in
          Circle().stroke(Color.dAccent, lineWidth: 1.5)
            .phaseAnimator([false, true]) { circle, wide in
              circle.scaleEffect(wide && !reduce ? 1.9 : 0.8).opacity(wide ? 0 : 0.8)
            } animation: { wide in
              wide ? .easeOut(duration: 1.6).delay(Double(ring) * 0.5) : .linear(duration: 0.01)
            }
        }
        Image(systemName: "dot.radiowaves.left.and.right").font(.headline)
      }
      .frame(width: 44, height: 44)
      Text(text).font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.8))
    }
    .padding(18)
    .accessibilityElement(children: .combine)
  }
}

/// Round button of the floating controls.
struct DockIcon: View {
  let symbol: String
  var on = false
  var tint: Color = .white
  var body: some View {
    Image(systemName: symbol)
      .font(.system(size: 17, weight: .semibold))
      .foregroundStyle(on ? Color.dOnAccent : tint)
      .contentTransition(.symbolEffect(.replace))
      .frame(width: 42, height: 42)
      .background { if on { Circle().fill(Color.dAccent) } }
      .contentShape(Circle())
  }
}

struct DockButton: View {
  let title: String
  let symbol: String
  var on = false
  var tint: Color = .white
  let action: () -> Void
  var body: some View {
    Button(action: action) { DockIcon(symbol: symbol, on: on, tint: tint) }
      .buttonStyle(PressableStyle())
      .accessibilityLabel(title)
      .accessibilityAddTraits(on ? .isSelected : [])
  }
}

/// Delay, speed and size of the stream; the link is measured only while this is visible.
struct StatsPill: View {
  @Environment(Session.self) private var session

  var body: some View {
    HStack(spacing: 10) {
      if let delay = session.roundTrip {
        part("\(delay) ms", tint: delay < 120 ? .dSuccess : delay < 400 ? .dWarning : .dDanger)
      }
      part("\(Int(session.video.fps.rounded())) fps")
      part(rate)
      if session.video.width > 0 {
        part("\(session.video.width)×\(session.video.height)")
      }
      if !session.video.codec.isEmpty { part(session.video.codec) }
    }
    .font(.caption.weight(.medium)).monospacedDigit()
    .padding(.horizontal, 14).padding(.vertical, 8)
    .glass(Capsule())
    .environment(\.colorScheme, .dark)
    .contentTransition(.numericText())
    .animation(.dSnappy, value: session.video.kbps)
    .onAppear { session.measuring = true }
    .onDisappear { session.measuring = false }
    .allowsHitTesting(false)
    .accessibilityElement(children: .combine)
  }

  private func part(_ text: String, tint: Color = .white) -> some View {
    Text(text).foregroundStyle(tint).fixedSize()
  }

  private var rate: String {
    let kbps = session.video.kbps
    return kbps < 1000 ? "\(kbps) kb/s" : String(format: "%.1f Mb/s", Double(kbps) / 1000)
  }
}

struct RecordingBadge: View {
  let since: Date
  var body: some View {
    HStack(spacing: 6) {
      StatusDot(color: .dRed, pulsing: true)
      Text(since, style: .timer).monospacedDigit()
    }
    .font(.caption.weight(.semibold)).foregroundStyle(.white)
    .padding(.horizontal, 12).padding(.vertical, 7)
    .glass(Capsule())
    .environment(\.colorScheme, .dark)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("Recording")
  }
}

struct QualityMenu: View {
  @Binding var size: Int
  static let sizes = [0, 720, 960, 1280, 1920]

  static func title(_ size: Int) -> String {
    switch size {
    case 0: return "Automatic"
    case 720: return "720 · saves data"
    case 1920: return "1920 · sharpest"
    default: return "\(size)"
    }
  }

  var body: some View {
    Menu {
      Picker("Quality", selection: $size) {
        ForEach(Self.sizes, id: \.self) { value in Text(Self.title(value)).tag(value) }
      }
    } label: {
      Label("Quality", systemImage: "sparkles.tv")
    }
  }
}

extension View {
  /// The picture grows out of its card on iOS 18, slides before.
  @ViewBuilder func growSource(_ id: String, in space: Namespace.ID) -> some View {
    if #available(iOS 18.0, *) {
      matchedTransitionSource(id: id, in: space) { source in
        source.clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
      }
    } else {
      self
    }
  }

  @ViewBuilder func grows(from id: String, in space: Namespace.ID) -> some View {
    if #available(iOS 18.0, *) {
      navigationTransition(.zoom(sourceID: id, in: space))
    } else {
      self
    }
  }

  /// The phone's screen stays on while a picture plays, if the owner wants that.
  func staysAwake() -> some View { modifier(StayAwake()) }
}

private struct StayAwake: ViewModifier {
  @AppStorage(Pref.keepAwake) private var keep = false
  // Full screen and the page behind it overlap for a moment.
  private static var shown = 0

  func body(content: Content) -> some View {
    content
      .onAppear { count(1) }
      .onDisappear { count(-1) }
  }

  private func count(_ change: Int) {
    Self.shown = max(0, Self.shown + change)
    UIApplication.shared.isIdleTimerDisabled = keep && Self.shown > 0
  }
}

@MainActor enum Turn {
  private static var scene: UIWindowScene? {
    UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
  }
  static var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

  static func landscape(_ on: Bool) {
    guard isPhone, let scene else { return }
    let wanted: UIInterfaceOrientationMask = on ? .landscapeRight : .portrait
    scene.requestGeometryUpdate(.iOS(interfaceOrientations: wanted)) { _ in }
  }
}
