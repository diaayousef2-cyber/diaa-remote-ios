import SwiftUI
import UIKit

// The DiaaTool palette, one spring family and the haptics every page shares.

extension Color {
  init(rgb: Int) {
    self.init(
      .sRGB, red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
      blue: Double(rgb & 255) / 255, opacity: 1)
  }

  static func adaptive(light: Int, dark: Int) -> Color {
    Color(
      uiColor: UIColor { traits in
        let rgb: Int = traits.userInterfaceStyle == .dark ? dark : light
        return UIColor(
          red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
          blue: CGFloat(rgb & 255) / 255, alpha: 1)
      })
  }

  static let dBackground = adaptive(light: 0xF4F7F8, dark: 0x0F1418)
  static let dSurface = adaptive(light: 0xFFFFFF, dark: 0x192026)
  static let dSurfaceAlt = adaptive(light: 0xE8EEF1, dark: 0x212A31)
  static let dBorder = adaptive(light: 0xC5D1D6, dark: 0x39464F)
  static let dText = adaptive(light: 0x172128, dark: 0xEEF3F6)
  static let dMuted = adaptive(light: 0x596971, dark: 0x9FAEB7)
  static let dAccent = adaptive(light: 0x087364, dark: 0x3FC8AA)
  static let dOnAccent = adaptive(light: 0xFFFFFF, dark: 0x06221C)
  static let dBlue = adaptive(light: 0x1B6AAD, dark: 0x4EA0E6)
  static let dWarning = adaptive(light: 0x955500, dark: 0xEFB34C)
  static let dDanger = adaptive(light: 0xB53332, dark: 0xEA7271)
  static let dPurple = adaptive(light: 0x6B46BF, dark: 0xB592F2)
  static let dSuccess = adaptive(light: 0x2C752F, dark: 0x5CC877)

  // What the pictures use (the car's own colours, deeper on a light background).
  static let dElectric = adaptive(light: 0x18A85C, dark: 0x2FD27A)
  static let dEngine = adaptive(light: 0xE06A0A, dark: 0xFF8A2B)
  static let dRegen = adaptive(light: 0x2A74DA, dark: 0x3E8EF7)
  static let dAmber = adaptive(light: 0xD98A05, dark: 0xF5A623)
  static let dRed = adaptive(light: 0xD63A3F, dark: 0xE5484D)
  static let dSky = adaptive(light: 0x3A9BD6, dark: 0x7FC8F8)
  static let dHeat = adaptive(light: 0xE9552A, dark: 0xFF7043)
  static let dCool = adaptive(light: 0x1E9BD0, dark: 0x4FC3F7)

  /// The colour of an item: its own (nudged to stay readable on the current background), else the accent.
  static func item(_ rgb: Int?) -> Color {
    guard let rgb else { return .dAccent }
    return tuned(rgb)
  }

  private static var tunedColors: [Int: Color] = [:]

  /// Catalog colours are picked for the car's dark panel; on white they are deepened until they read well.
  static func tuned(_ rgb: Int) -> Color {
    if let known = tunedColors[rgb] { return known }
    let r = Double((rgb >> 16) & 255) / 255
    let g = Double((rgb >> 8) & 255) / 255
    let b = Double(rgb & 255) / 255
    let luma: Double = 0.299 * r + 0.587 * g + 0.114 * b
    let down: Double = luma > 0.5 ? 0.5 / luma : 1
    let up: Double = luma < 0.32 ? 0.32 - luma : 0
    let light: Int = pack(r * down, g * down, b * down)
    let dark: Int = pack(r + up, g + up, b + up)
    let color = adaptive(light: light, dark: dark)
    tunedColors[rgb] = color
    return color
  }

  private static func pack(_ r: Double, _ g: Double, _ b: Double) -> Int {
    func byte(_ v: Double) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
    return byte(r) << 16 | byte(g) << 8 | byte(b)
  }
}

// MARK: - Motion

/// One spring family. With Reduce Motion every one of them becomes a short fade.
extension Animation {
  private static var reduced: Bool { UIAccessibility.isReduceMotionEnabled }
  private static var fade: Animation { .easeOut(duration: 0.18) }

  /// Buttons, toggles, selection: quick, no overshoot.
  static var dSnappy: Animation { reduced ? fade : .spring(response: 0.28, dampingFraction: 0.86) }
  /// Layout and values settling.
  static var dSmooth: Animation { reduced ? fade : .spring(response: 0.45, dampingFraction: 0.92) }
  /// Something arriving that deserves attention.
  static var dBouncy: Animation { reduced ? fade : .spring(response: 0.42, dampingFraction: 0.68) }
  /// Large, slow changes: a level filling, a scene changing.
  static var dGentle: Animation { reduced ? fade : .spring(response: 0.85, dampingFraction: 0.95) }

  /// The animation itself, or a short fade with Reduce Motion: `withAnimation(.dMotion(.default))`.
  static func dMotion(_ animation: Animation) -> Animation { reduced ? fade : animation }
}

private struct MotionModifier<V: Equatable>: ViewModifier {
  @Environment(\.accessibilityReduceMotion) private var reduce
  let animation: Animation
  let value: V
  func body(content: Content) -> some View {
    content.animation(reduce ? .easeOut(duration: 0.18) : animation, value: value)
  }
}

extension View {
  /// `.animation(_:value:)` that turns into a short fade with Reduce Motion.
  func dMotion<V: Equatable>(_ animation: Animation, value: V) -> some View {
    modifier(MotionModifier(animation: animation, value: value))
  }
}

extension AnyTransition {
  /// A symbol or label replaced by the next one.
  static var dMorph: AnyTransition { .scale(scale: 0.55).combined(with: .opacity) }
  /// A card or banner arriving in a list.
  static var dArrive: AnyTransition { .scale(scale: 0.94).combined(with: .opacity) }
}

// MARK: - Haptics

/// Feedback for the finger; silent when switched off in Settings. Main thread only.
enum Haptic {
  @MainActor private enum Engine {
    static let light = UIImpactFeedbackGenerator(style: .light)
    static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    static let notice = UINotificationFeedbackGenerator()
    static let selection = UISelectionFeedbackGenerator()
  }

  private static func play(_ body: @MainActor () -> Void) {
    guard UserDefaults.standard.object(forKey: Pref.haptics) as? Bool ?? true else { return }
    MainActor.assumeIsolated { body() }
  }

  static func tap() { play { Engine.light.impactOccurred() } }
  static func success() { play { Engine.notice.notificationOccurred(.success) } }
  static func warning() { play { Engine.notice.notificationOccurred(.warning) } }
  static func error() { play { Engine.notice.notificationOccurred(.error) } }
  static func select() { play { Engine.selection.selectionChanged() } }
  /// The end of a slider.
  static func edge() { play { Engine.rigid.impactOccurred(intensity: 0.8) } }
}
