import SwiftUI

/// Restarts, asked for once and followed until the car has really come back.
struct MaintenancePage: View {
  @Environment(Session.self) private var session
  @State private var question: Question?
  @State private var asking = false
  @State private var refusal = ""
  @State private var began: Date?

  private var busy: Bool { asking || session.restarting != nil }

  var body: some View {
    ScrollView {
      VStack(spacing: 14) {
        if busy { progress.transition(.dArrive) }
        if !refusal.isEmpty { refused.transition(.dArrive) }
        option(
          "Restart DiaaTool", symbol: "arrow.clockwise.circle.fill", tint: .dAccent,
          text: "Only the app. Takes a few seconds; music and navigation go on.", headUnit: false,
          warning: "Automations pause for a few seconds and this connection drops shortly.")
        option(
          "Restart the head unit", symbol: "power.circle.fill", tint: .dWarning,
          text: "The whole infotainment system. Takes a minute or two.", headUnit: true,
          warning:
            "The car's screen, sound and cameras go dark until it is back. Do this only while parked.")
        Card {
          InfoNote(
            text: "Park first, with the car switched on and standing still. The car checks this itself and refuses otherwise.",
            symbol: "parkingsign.circle")
        }
      }
      .pageColumn(640)
      .animation(.dSmooth, value: busy)
      .animation(.dSmooth, value: refusal)
    }
    .pageBackground()
    .navigationTitle("Maintenance")
    .asks($question)
  }

  private func option(
    _ title: String, symbol: String, tint: Color, text: String, headUnit: Bool, warning: String
  ) -> some View {
    Card {
      HStack(alignment: .top, spacing: 14) {
        Image(systemName: symbol).font(.system(size: 34)).foregroundStyle(tint).accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 4) {
          Text(title).font(.headline).foregroundStyle(Color.dText)
          Text(text).font(.subheadline).foregroundStyle(Color.dMuted)
        }
      }
      Button("Restart", systemImage: "arrow.clockwise") {
        question = Question(title: title + "?", message: warning, button: "Restart") {
          Task { await restart(headUnit) }
        }
      }
      .buttonStyle(PillButtonStyle(tint: tint))
      .disabled(busy || !session.can("restart"))
    }
  }

  private var progress: some View {
    HStack(spacing: 16) {
      Image(systemName: "arrow.triangle.2.circlepath").font(.title2).foregroundStyle(Color.dAccent)
        .modifier(Turning())
      VStack(alignment: .leading, spacing: 4) {
        Text(session.restarting ?? "Asking the car").font(.headline).foregroundStyle(Color.dText)
          .contentTransition(.opacity)
        if let began {
          Text(began, style: .timer).monospacedDigit().font(.subheadline).foregroundStyle(Color.dMuted)
        }
        Text("The app connects again by itself and checks that the car really restarted.")
          .font(.caption).foregroundStyle(Color.dMuted)
      }
      Spacer(minLength: 0)
    }
    .padding(18)
    .cardSurface(tint: .dAccent)
    .shimmer(true)
    .animation(.dSmooth, value: session.restarting)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.updatesFrequently)
  }

  private var refused: some View {
    HStack(spacing: 14) {
      Image(systemName: "exclamationmark.triangle.fill").font(.title2).foregroundStyle(Color.dWarning)
        .accessibilityHidden(true)
      Text(refusal).font(.subheadline).foregroundStyle(Color.dText)
        .frame(maxWidth: .infinity, alignment: .leading)
      Button("Dismiss", systemImage: "xmark") { refusal = "" }.labelStyle(.iconOnly)
        .foregroundStyle(Color.dMuted)
    }
    .padding(16)
    .cardSurface(tint: .dWarning)
  }

  /// Returns when the car has agreed; the session says when it is really back (`restarting`).
  private func restart(_ headUnit: Bool) async {
    began = Date()
    refusal = ""
    asking = true
    defer { asking = false }
    do {
      try await session.restart(headUnit: headUnit)
      Haptic.success()
    } catch {
      Haptic.error()
      refusal = error.localizedDescription
    }
  }
}

private struct Turning: ViewModifier {
  @Environment(\.accessibilityReduceMotion) private var reduce
  @State private var on = false
  func body(content: Content) -> some View {
    content
      .rotationEffect(.degrees(on ? 360 : 0))
      .animation(reduce ? nil : .linear(duration: 1.6).repeatForever(autoreverses: false), value: on)
      .onAppear { on = !reduce }
  }
}
