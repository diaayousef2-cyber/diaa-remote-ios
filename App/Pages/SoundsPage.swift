import SwiftUI

/// What the car plays outside: a sound for each moment, a library to hear, and the voice while driving.
struct SoundsPage: View {
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router
  @State private var groups: [SoundGroup] = []
  @State private var assigned: [String: String] = [:]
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
        if session.off.contains("sounds") { SwitchedOff(title: "Sounds are off", name: "sounds", symbol: "speaker.slash.fill") }
        if !session.off.contains("sounds") { SoundDesk(name: name(session.sounds.playing), title: answer, note: groups.isEmpty ? "" : "Play one outside, or hear it first in the cabin.") }
        if session.offers("talk") {
          Button { router.open(.talk) } label: {
            HealthRow(symbol: "megaphone.fill", tint: .dWarning, title: "Speak through the car", detail: "Your own voice on the same speaker")
              .padding(.horizontal, 14).cardSurface()
          }
          .buttonStyle(PressableStyle(scale: 0.98))
        }
        if case .failed(let why) = state { RetryNote(message: why) { Task { await load() } } }
        if groups.isEmpty {
          if state != .ready && !session.off.contains("sounds") { SkeletonGrid(count: 6, height: 104) }
        } else {
          moments
          ForEach(groups) { group in library(group) }
          FeatureRows(section: "sounds", title: "Volume, quiet hours, voice and key alarm")
        }
      }
      .pageColumn(760)
    }
    .refreshable { await load() }
    .needsWiFi(session)
    .pageBackground()
    .navigationTitle("Sounds outside")
    .asks($question)
    .task(id: session.can("sounds")) { await load() }
    .onChange(of: session.sounds.problem) { _, why in
      guard !why.isEmpty else { return }
      Haptic.error()
      session.toast(why, .error)
      session.sounds.forgive()
    }
  }

  private func name(_ sound: String) -> String {
    sound.isEmpty ? "" : groups.flatMap(\.sounds).first { $0.id == sound }?.name ?? "A sound"
  }

  // MARK: moments

  /// How many moments have a sound, once the car said it for all of them.
  private var answer: String {
    let told = Self.events.compactMap { assigned[$0.id] }
    guard told.count == Self.events.count else { return "The car's outside speaker" }
    let on = told.filter { !["none", ""].contains($0) }.count
    return on == 0 ? "The car makes no sound outside" : on == told.count ? "A sound for every moment" : "A sound for \(on) of \(told.count) moments"
  }

  private var moments: some View {
    VStack(alignment: .leading, spacing: 10) {
      CardTitle(title: "When", systemImage: "bell.and.waves.left.and.right.fill")
      Tiles {
        ForEach(Self.events, id: \.id) { event in
          Menu {
            Picker(event.name, selection: Binding(get: { assigned[event.id] ?? "" }, set: { assign(event.id, $0) })) {
              Text("No sound").tag("none")
              if event.id == "reverse" { Text("The driving sound").tag("drive") }
              ForEach(groups.first { $0.id == event.kind }?.sounds ?? []) { Text($0.name).tag($0.id) }
            }
          } label: {
            MomentTile(name: event.name, symbol: event.symbol, tint: event.tint, sound: chosen(event.id), on: !["none", ""].contains(assigned[event.id] ?? ""))
              .shimmer(working == event.id)
          }
          .buttonStyle(PressableStyle())
        }
      }
    }
  }

  private func chosen(_ event: String) -> String {
    switch assigned[event] ?? "" {
    case "": return "—"
    case "none": return "No sound"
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
        SoundRow(sound: sound, tint: look?.tint ?? .dPurple, used: assigned.values.contains(sound.id)) { ask(sound) }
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
    ) { session.sounds.play(sound.id, inside: false) }
  }

  private func assign(_ event: String, _ sound: String) {
    guard assigned[event] != sound else { return }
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

/// The car with its sound, outside or in the cabin, the volume, and the way to stop it.
private struct SoundDesk: View {
  let name: String
  let title: String
  let note: String
  @Environment(Session.self) private var session
  @State private var volume = 55.0

  var body: some View {
    let model = session.sounds
    let on: Bool = !model.playing.isEmpty
    let tint: Color = !on ? .dWarning : model.inside ? .dBlue : .dDanger
    VStack(spacing: 14) {
      HStack(spacing: 14) {
        ZStack {
          SoundRings(active: on, tint: tint)
          Image(systemName: "car.fill").font(.system(size: 26, weight: .semibold)).foregroundStyle(tint)
        }
        .frame(width: 84, height: 84)
        .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 4) {
          Text(!on ? title : model.inside ? "Playing inside" : "Playing outside").font(.title3.weight(.bold)).foregroundStyle(Color.dText)
          let line = on ? name : note
          if !line.isEmpty { Text(line).font(.subheadline).foregroundStyle(Color.dMuted).contentTransition(.opacity) }
        }
        .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        if on {
          Button("Stop", systemImage: "stop.fill") {
            Haptic.tap()
            model.stop()
          }
          .buttonStyle(PillButtonStyle(prominent: true, tint: .dDanger)).transition(.dMorph)
        }
      }
      if model.volume != nil {
        HStack(spacing: 12) {
          Image(systemName: "speaker.fill").foregroundStyle(Color.dMuted)
          Slider(value: $volume, in: 0...100) { Text("Volume") } onEditingChanged: { moving in if !moving { model.set(volume: Int(volume)) } }.tint(tint)
          Text("\(Int(volume))%").font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Color.dMuted).frame(width: 42, alignment: .trailing)
        }
        .font(.footnote)
        .transition(.dArrive)
      }
    }
    .padding(14)
    .cardSurface(tint: tint)
    .animation(.dSmooth, value: on)
    .animation(.dSmooth, value: model.volume == nil)
    .onChange(of: model.volume, initial: true) { _, now in if let now { volume = Double(now) } }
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
  let sound: String
  let on: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        IconBadge(symbol: symbol, tint: on ? tint : .dMuted, size: 38)
        Spacer(minLength: 0)
        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Color.dMuted)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
        Text(sound).font(.caption).foregroundStyle(Color.dMuted).lineLimit(1)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(12)
    .cardSurface(tint: on ? tint : nil)
    .accessibilityElement(children: .combine)
  }
}

private struct SoundRow: View {
  let sound: Sound
  let tint: Color
  let used: Bool
  let outside: () -> Void
  @Environment(Session.self) private var session

  var body: some View {
    let model = session.sounds
    let playing: Bool = model.playing == sound.id
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Text(sound.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
          if used { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(Color.dSuccess).accessibilityLabel("In use") }
          if sound.loop { Image(systemName: "repeat").font(.caption).foregroundStyle(Color.dMuted).accessibilityLabel("Repeats") }
        }
        if !sound.about.isEmpty { Text(sound.about).font(.caption).foregroundStyle(Color.dMuted).lineLimit(2) }
      }
      Spacer(minLength: 0)
      key("Inside", "carseat.left.fill", .dBlue, on: playing && model.inside) { model.play(sound.id, inside: true) }
      key("Outside", "megaphone.fill", tint, on: playing && !model.inside, outside)
    }
    .padding(.horizontal, 13).padding(.vertical, 9)
    .cardSurface(tint: playing ? (model.inside ? .dBlue : .dDanger) : nil)
    .disabled(!session.can("sounds"))
  }

  private func key(_ title: String, _ symbol: String, _ color: Color, on: Bool, _ play: @escaping () -> Void) -> some View {
    Button {
      Haptic.tap()
      if on { session.sounds.stop() } else { play() }
    } label: {
      VStack(spacing: 3) {
        Image(systemName: on ? "stop.fill" : symbol).font(.system(size: 15, weight: .bold)).contentTransition(.symbolEffect(.replace))
          .foregroundStyle(on ? .white : color)
          .frame(width: 40, height: 40)
          .background(Circle().fill(on ? Color.dDanger : color.opacity(0.16)))
        Text(title).font(.caption2.weight(.medium)).foregroundStyle(Color.dMuted)
      }
      .frame(width: 54)
    }
    .buttonStyle(PressableStyle(haptic: false, scale: 0.9))
    .accessibilityLabel((on ? "Stop " : "Play \(title.lowercased()): ") + sound.name)
  }
}
