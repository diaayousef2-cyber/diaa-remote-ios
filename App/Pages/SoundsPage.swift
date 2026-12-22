import SwiftUI

/// What the car plays outside: a sound for each moment, a library to hear, and the voice while driving.
struct SoundsPage: View {
  @Environment(Session.self) private var session
  @State private var groups: [SoundGroup] = []
  @State private var assigned: [String: String] = [:]
  @State private var playing = ""
  @State private var state = LoadState.idle
  @State private var working = ""
  @State private var question: Question?

  static let events: [(id: String, kind: String, name: String, symbol: String, tint: Color)] = [
    ("lock", "lock", "Locking", "lock.fill", .dSuccess),
    ("unlock", "unlock", "Unlocking", "lock.open.fill", .dBlue),
    ("start", "start", "Start", "power", .dAccent),
    ("stop", "stop", "Switch off", "poweroff", .dMuted),
    ("reverse", "reverse", "Reversing", "arrow.uturn.backward", .dWarning),
    ("key", "key_alarm", "Key left behind", "key.fill", .dDanger),
  ]

  var body: some View {
    ScrollView {
      LazyVStack(spacing: 14) {
        OutsideSign(playing: name(playing)) { stop() }
        if case .failed(let why) = state { RetryNote(message: why) { Task { await load() } } }
        if groups.isEmpty {
          if state != .ready { SkeletonGrid(count: 6, height: 104) }
        } else {
          moments
          ForEach(groups) { group in library(group) }
          CardTitle(title: "Volume, quiet hours, voice and key alarm", systemImage: "slider.horizontal.3")
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
          FeatureRows(section: "sounds")
        }
      }
      .pageColumn(760)
    }
    .refreshable { await load() }
    .needsWiFi(session)
    .pageBackground()
    .navigationTitle("Outside speaker")
    .asks($question)
    .task(id: session.online) { await load() }
  }

  private func name(_ sound: String) -> String {
    sound.isEmpty ? "" : groups.flatMap(\.sounds).first { $0.id == sound }?.name ?? "A sound"
  }

  // MARK: moments

  private var moments: some View {
    VStack(alignment: .leading, spacing: 10) {
      CardTitle(title: "When", systemImage: "bell.and.waves.left.and.right.fill")
      Tiles {
        ForEach(Self.events, id: \.id) { event in
          Menu {
            Picker(event.name, selection: Binding(get: { assigned[event.id] ?? "none" }, set: { assign(event.id, $0) })) {
              Text("No sound").tag("none")
              if event.id == "reverse" { Text("The driving sound").tag("drive") }
              ForEach(groups.first { $0.id == event.kind }?.sounds ?? []) { Text($0.name).tag($0.id) }
            }
          } label: {
            MomentTile(name: event.name, symbol: event.symbol, tint: event.tint, sound: chosen(event.id))
              .shimmer(working == event.id)
          }
          .buttonStyle(PressableStyle())
        }
      }
    }
  }

  private func chosen(_ event: String) -> String? {
    switch assigned[event] ?? "none" {
    case "none", "": return nil
    case "drive": return "Driving sound"
    case let id: return name(id)
    }
  }

  // MARK: library

  private func library(_ group: SoundGroup) -> some View {
    let look = Self.events.first { $0.kind == group.id }
    return VStack(alignment: .leading, spacing: 10) {
      CardTitle(title: group.name, systemImage: look?.symbol ?? "megaphone.fill", tint: look?.tint ?? .dPurple)
      ForEach(group.sounds) { sound in
        SoundRow(sound: sound, tint: look?.tint ?? .dPurple, playing: playing == sound.id, used: assigned.values.contains(sound.id)) {
          if playing == sound.id { stop() } else { ask(sound) }
        }
        .contextMenu {
          let kept = QuickSounds.shared.keeps(sound.id, session)
          Button(kept ? "Remove from quick sounds" : "Add to quick sounds", systemImage: kept ? "star.slash" : "star") {
            withAnimation(.dSmooth) { QuickSounds.shared.toggle(QuickSound(sound, kind: group.id), session) }
            Haptic.success()
          }
        }
      }
    }
    .padding(.top, 6)
  }

  private func ask(_ sound: Sound) {
    question = Question(
      title: "Play “\(sound.name)” outside?", message: "Everybody near the car hears it.", button: "Play"
    ) { play(sound) }
  }

  private func play(_ sound: Sound) {
    Task { @MainActor in
      do {
        withAnimation(.dSmooth) { playing = sound.id }
        _ = try await session.request("sounds.play", ["sound": sound.id])
        // The car does not say when it ends: its list does.
        try? await Task.sleep(for: .seconds(sound.loop ? 8 : 4))
        await load()
      } catch {
        withAnimation(.dSmooth) { playing = "" }
        Haptic.error()
        session.toast(error.localizedDescription, .error)
      }
    }
  }

  private func stop() {
    Haptic.tap()
    Task { @MainActor in
      do {
        _ = try await session.request("sounds.stop")
        withAnimation(.dSmooth) { playing = "" }
      } catch { session.toast(error.localizedDescription, .error) }
    }
  }

  private func assign(_ event: String, _ sound: String) {
    guard assigned[event] ?? "none" != sound else { return }
    working = event
    Task { @MainActor in
      defer { working = "" }
      do {
        let answer = try await session.request("sounds.assign", ["event": event, "sound": sound])
        withAnimation(.dSmooth) { assigned = Self.texts(answer.obj("assigned")) }
        Haptic.success()
      } catch {
        Haptic.error()
        session.toast(error.localizedDescription, .error)
      }
    }
  }

  private static func texts(_ row: Row) -> [String: String] { row.compactMapValues { $0 as? String } }

  private func load() async {
    if groups.isEmpty, let known = PageCache.get("sounds", session) { take(known) }
    guard session.online, session.can("sounds") else { return }
    if groups.isEmpty { state = .loading }
    do {
      let answer = try await session.request("sounds.list")
      PageCache.put("sounds", answer, session)
      take(answer)
      state = .ready
    } catch {
      if !Task.isCancelled { state = .failed(error.localizedDescription) }
    }
  }

  private func take(_ row: Row) {
    withAnimation(.dSmooth) {
      groups = row.rows("groups").map(SoundGroup.init)
      assigned = Self.texts(row.obj("assigned"))
      playing = row.str("playing")
    }
  }
}

struct Sound: Identifiable {
  let id: String
  let name: String
  let style: String
  let about: String
  let loop: Bool
  init(_ row: Row) {
    id = row.str("sound")
    name = row.str("name")
    style = row.str("style")
    about = row.str("about")
    loop = row.flag("loop")
  }
}

struct SoundGroup: Identifiable {
  let id: String
  let name: String
  let sounds: [Sound]
  init(_ row: Row) {
    id = row.str("kind")
    name = row.str("name")
    sounds = row.rows("sounds").map(Sound.init)
  }
}

/// The car with sound leaving it: this page is heard by others.
private struct OutsideSign: View {
  let playing: String
  let stop: () -> Void

  var body: some View {
    let on: Bool = !playing.isEmpty
    let tint: Color = on ? .dDanger : .dWarning
    HStack(spacing: 14) {
      ZStack {
        SoundRings(active: on, tint: tint)
        Image(systemName: "car.fill").font(.system(size: 26, weight: .semibold)).foregroundStyle(tint)
      }
      .frame(width: 84, height: 84)
      .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text(on ? "Playing outside" : "Heard outside the car").font(.headline).foregroundStyle(Color.dText)
        Text(on ? playing : "Everybody near the car hears these sounds.").font(.subheadline)
          .foregroundStyle(Color.dMuted).contentTransition(.opacity)
      }
      Spacer(minLength: 0)
      if on {
        Button("Stop", systemImage: "stop.fill", action: stop)
          .buttonStyle(PillButtonStyle(prominent: true, tint: .dDanger)).transition(.dMorph)
      }
    }
    .padding(14)
    .cardSurface(tint: tint)
    .animation(.dSmooth, value: on)
  }
}

private struct SoundRings: View {
  let active: Bool
  let tint: Color
  var body: some View {
    Ambient(active: active) { time in
      Canvas { context, size in
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        for i in 0..<3 {
          let f: Double = active ? (time / 1.4 + Double(i) / 3).truncatingRemainder(dividingBy: 1) : Double(i) / 3 + 0.2
          let r: CGFloat = 18 + 22 * f
          let ring = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
          context.stroke(ring, with: .color(tint.opacity((1 - f) * (active ? 0.9 : 0.35))), lineWidth: 2.5)
        }
      }
    }
  }
}

private struct MomentTile: View {
  let name: String
  let symbol: String
  let tint: Color
  let sound: String?
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        IconBadge(symbol: symbol, tint: sound == nil ? .dMuted : tint, size: 38)
        Spacer(minLength: 0)
        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Color.dMuted)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
        Text(sound ?? "No sound").font(.caption).foregroundStyle(Color.dMuted).lineLimit(1)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(12)
    .cardSurface(tint: sound == nil ? nil : tint)
    .accessibilityElement(children: .combine)
  }
}

private struct SoundRow: View {
  let sound: Sound
  let tint: Color
  let playing: Bool
  let used: Bool
  let act: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      Button(action: act) {
        Image(systemName: playing ? "stop.fill" : "play.fill").font(.system(size: 15, weight: .bold))
          .contentTransition(.symbolEffect(.replace))
          .foregroundStyle(playing ? .white : tint)
          .frame(width: 44, height: 44)
          .background(Circle().fill(playing ? Color.dDanger : tint.opacity(0.16)))
      }
      .buttonStyle(PressableStyle(scale: 0.9))
      .accessibilityLabel((playing ? "Stop " : "Play outside: ") + sound.name)
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Text(sound.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
          if used { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(Color.dSuccess).accessibilityLabel("In use") }
        }
        if !sound.about.isEmpty {
          Text(sound.about).font(.caption).foregroundStyle(Color.dMuted).lineLimit(2)
        }
      }
      Spacer(minLength: 0)
      if sound.loop { Image(systemName: "repeat").font(.caption).foregroundStyle(Color.dMuted).accessibilityLabel("Repeats") }
      if !sound.style.isEmpty { ArtTag(text: sound.style.capitalized, tint: tint) }
    }
    .padding(10)
    .cardSurface(tint: playing ? .dDanger : nil)
  }
}
