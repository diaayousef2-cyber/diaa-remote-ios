import SwiftUI

/// How the link, the app in the car and the caches are, and the restarts.
struct MaintenancePage: View {
  @Environment(Session.self) private var session
  @State private var asking = false
  @State private var headUnit = false
  @State private var refusal = ""
  @State private var began: Date?
  @State private var dropped = false
  @State private var back: Int?  // seconds it took

  private var busy: Bool { asking || session.restarting != nil }

  var body: some View {
    ScrollView {
      VStack(spacing: 14) {
        if busy || back != nil { progress.transition(.dArrive) }
        if !refusal.isEmpty { refused.transition(.dArrive) }
        LinkCard()
        HealthTiles()
        restarts
        StorageCard()
      }
      .pageColumn(760)
      .animation(.dSmooth, value: busy)
      .animation(.dSmooth, value: refusal)
      .animation(.dSmooth, value: back)
    }
    .pageBackground()
    .navigationTitle("Maintenance")
    .onAppear {
      session.measuring = true
      session.charge.watch(true, for: "maintenance")
    }
    .onDisappear {
      session.measuring = false
      session.charge.watch(false, for: "maintenance")
    }
    .onChange(of: session.online) { _, on in if !on && busy { dropped = true } }
    .onChange(of: session.restarting) { was, now in
      // The session clears this when the car is back with a new identity, or when time is up.
      guard was != nil, now == nil, let began, session.online else { return }
      let seconds = Int(Date().timeIntervalSince(began))
      guard seconds < (headUnit ? 238 : 118) else { return }
      back = seconds
      Haptic.success()
    }
  }

  private var step: Int {
    if back != nil { return 4 }
    if asking { return 0 }
    return dropped ? (session.online ? 3 : 2) : 1
  }

  private var progress: some View {
    let tint: Color = back != nil ? .dSuccess : headUnit ? .dWarning : .dAccent
    return VStack(spacing: 16) {
      HStack(spacing: 12) {
        IconBadge(
          symbol: back != nil ? "checkmark.seal.fill" : "arrow.triangle.2.circlepath", tint: tint)
        VStack(alignment: .leading, spacing: 2) {
          Text(headUnit ? "Head unit" : "DiaaTool").font(.headline).foregroundStyle(Color.dText)
          Group {
            if let back {
              Text("Back after \(back) s, verified")
            } else if let began {
              Text(began, style: .timer)
            }
          }
          .font(.subheadline).monospacedDigit().foregroundStyle(Color.dMuted)
        }
        Spacer()
        if back != nil {
          Button("Dismiss", systemImage: "xmark") { back = nil }.labelStyle(.iconOnly)
            .foregroundStyle(Color.dMuted)
        }
      }
      StepTrack(steps: ["Asked", "Accepted", "Restarting", "Back"], at: step, tint: tint)
    }
    .padding(18)
    .cardSurface(tint: tint)
    .accessibilityElement(children: .contain)
  }

  private var refused: some View {
    HStack(spacing: 14) {
      Image(systemName: "hand.raised.fill").font(.title2).foregroundStyle(Color.dWarning)
        .accessibilityHidden(true)
      Text(refusal).font(.subheadline).foregroundStyle(Color.dText)
        .frame(maxWidth: .infinity, alignment: .leading)
      Button("Dismiss", systemImage: "xmark") { refusal = "" }.labelStyle(.iconOnly)
        .foregroundStyle(Color.dMuted)
    }
    .padding(16)
    .cardSurface(tint: .dWarning)
  }

  private var restarts: some View {
    Card("Restart", systemImage: "power") {
      HStack(spacing: 8) {
        FactChip(text: "In P", symbol: "parkingsign", tint: .dBlue)
        FactChip(text: "Car on", symbol: "power", tint: .dSuccess)
        FactChip(text: "Standing still", symbol: "hand.raised.fill", tint: .dWarning)
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Only in P, with the car on and standing still")
      Group {
        HoldButton(title: "DiaaTool, a few seconds", symbol: "arrow.clockwise", tint: .dAccent) {
          Task { await restart(false) }
        }
        HoldButton(title: "Head unit, a minute or two", symbol: "power", tint: .dWarning) {
          Task { await restart(true) }
        }
      }
      .disabled(busy || !session.can("restart"))
      .opacity(busy || !session.can("restart") ? 0.45 : 1)
    }
  }

  private func restart(_ whole: Bool) async {
    headUnit = whole
    began = Date()
    back = nil
    refusal = ""
    dropped = false
    asking = true
    defer { asking = false }
    do {
      try await session.restart(headUnit: whole)
    } catch {
      Haptic.error()
      refusal = error.localizedDescription
    }
  }
}

// MARK: - Health

/// The link drawn as this phone, the way between and the car.
private struct LinkCard: View {
  @Environment(Session.self) private var session

  private var tint: Color {
    guard session.online else { return .dMuted }
    guard let ms = session.roundTrip else { return .dAccent }
    return ms < 80 ? .dSuccess : ms < 250 ? .dAmber : .dDanger
  }

  var body: some View {
    VStack(spacing: 14) {
      HStack(spacing: 10) {
        IconBadge(symbol: "iphone", tint: .dAccent, size: 50)
        ZStack {
          FlowDots(active: session.online, tint: tint)
          Text(session.roundTrip.map { "\($0) ms" } ?? session.connection.words)
            .font(.footnote.weight(.bold)).monospacedDigit().foregroundStyle(Color.dText)
            .contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(Color.dSurface))
            .overlay(Capsule().stroke(tint, lineWidth: 1.5))
        }
        .frame(maxWidth: .infinity)
        IconBadge(symbol: "car.side.fill", tint: session.online ? .dBlue : .dMuted, size: 50)
      }
      HStack(spacing: 8) {
        FactChip(
          text: session.kind?.words ?? "Offline", symbol: session.connection.symbol,
          tint: session.connection.tint)
        Spacer(minLength: 0)
        FactChip(text: Words.bytes(session.bytesReceived), symbol: "arrow.down", tint: .dBlue)
        FactChip(text: Words.bytes(session.bytesSent), symbol: "arrow.up", tint: .dPurple)
      }
    }
    .padding(16)
    .cardSurface(tint: tint)
    .animation(.dSmooth, value: session.roundTrip)
    .animation(.dSmooth, value: session.online)
    .accessibilityElement(children: .combine)
  }
}

/// Only what the car has really said.
private struct HealthTiles: View {
  @Environment(Session.self) private var session

  var body: some View {
    let asleep = session.charge.asleep
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
      if session.online && session.charge.known {
        tile("Car", asleep ? "Asleep" : "Awake", asleep ? "moon.zzz.fill" : "sun.max.fill", asleep ? .dPurple : .dAmber)
      }
      if session.online && session.controls.live {
        let on = session.controls.automationsRunning
        tile("Automations", on ? "Running" : "Stopped", on ? "wand.and.stars" : "wand.and.stars.inverse", on ? .dSuccess : .dDanger)
      }
      if !session.carVersion.isEmpty {
        tile("DiaaTool", session.carVersion, "shippingbox.fill", .dAccent)
      }
    }
    .animation(.dSmooth, value: asleep)
  }

  private func tile(_ title: String, _ value: String, _ symbol: String, _ tint: Color) -> some View {
    HStack(spacing: 12) {
      IconBadge(symbol: symbol, tint: tint)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.caption).foregroundStyle(Color.dMuted)
        Text(value).font(.headline).foregroundStyle(Color.dText).lineLimit(1).minimumScaleFactor(0.7)
          .contentTransition(.opacity)
      }
      Spacer(minLength: 0)
    }
    .padding(14)
    .cardSurface(tint: tint)
    .accessibilityElement(children: .combine)
  }
}

private struct StorageCard: View {
  @Environment(Session.self) private var session
  @State private var used: Int?
  private let most = 40 * 1024 * 1024  // the ring is full here; just a scale

  var body: some View {
    HStack(spacing: 16) {
      RingGauge(value: Double(used ?? 0) / Double(most), tint: .dBlue, lineWidth: 7) {
        Image(systemName: "photo.stack.fill").font(.subheadline).foregroundStyle(Color.dBlue)
      }
      .frame(width: 58, height: 58)
      .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text("Previews on this phone").font(.caption).foregroundStyle(Color.dMuted)
        Text(used.map(Words.bytes) ?? "–").font(.headline).monospacedDigit().foregroundStyle(Color.dText)
          .contentTransition(.numericText())
      }
      Spacer(minLength: 0)
      Button("Clear", systemImage: "trash") {
        Thumbnails.clear()
        Task { await count() }
        Haptic.success()
      }
      .buttonStyle(PillButtonStyle()).disabled((used ?? 0) == 0)
    }
    .padding(16)
    .cardSurface()
    .task { await count() }
  }

  private func count() async {
    let size = await Thumbnails.size()
    withAnimation(.dSmooth) { used = size }
  }
}
