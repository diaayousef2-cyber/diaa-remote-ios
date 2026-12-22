import SwiftUI

/// Speaking through the car's speakers and hearing its cabin. Both end when the page is left.
struct TalkPage: View {
  @Environment(Session.self) private var session
  @State private var name = UUID().uuidString

  var body: some View {
    @Bindable var voice = session.voice
    let talks = session.can("talk")
    let listens = session.can("listen")
    ScrollView {
      VStack(spacing: 14) {
        if talks { TalkDesk(voice: voice).transition(.dArrive) }
        if listens { ListenCard(voice: voice).transition(.dArrive) }
        if !talks && !listens {
          EmptyNote(
            "Switched off in the car", systemImage: "mic.slash.fill",
            message: "Turn on Talk or Listen in DiaaTool's Remote tab. This page opens by itself then.")
        }
        if session.can("sounds") { QuickSoundsCard() }
      }
      .pageColumn(620)
      .animation(.dSmooth, value: talks)
      .animation(.dSmooth, value: listens)
    }
    .scrollDisabled(voice.talk != .idle && !voice.handsFree)
    .needsWiFi(session)
    .pageBackground()
    .navigationTitle("Talk")
    .onAppear { voice.page = name }
    .onDisappear {
      // Another car's page comes before the last one goes, and what was begun there goes on.
      guard voice.page == name else { return }
      voice.stop()
      voice.forgive()
    }
    #if DEBUG
      .task {
        guard let show = Demo.after("talk") else { return }
        for _ in 0..<50 where !session.can("talk") { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(1))
        voice.press(handsFree: true)
        if show == "live" { voice.listen(true) }
        if show == "problem" { voice.stop(because: VoiceWords.ended("not_parked", talking: true)) }
      }
    #endif
  }
}

// MARK: - Talking

private struct TalkDesk: View {
  @Bindable var voice: VoiceModel

  var body: some View {
    let idle = voice.talk == .idle
    VStack(spacing: 18) {
      TalkButton(voice: voice)
      // As high in every state: nothing moves under the finger.
      VStack(spacing: 8) {
        if voice.talk.isLive { LiveSign(voice: voice).transition(.dArrive) }
        Text(hint).font(.subheadline).foregroundStyle(Color.dMuted).multilineTextAlignment(.center)
          .contentTransition(.opacity)
      }
      .frame(minHeight: 64)
      Picker("Where", selection: $voice.target) {
        Label("Outside", systemImage: "megaphone.fill").tag(VoiceModel.Target.outside)
        Label("Inside", systemImage: "carseat.left.fill").tag(VoiceModel.Target.inside)
      }
      .pickerStyle(.segmented)
      .disabled(!idle)
      VolumeRow(
        name: "Volume in the car", value: Binding(get: { Double(voice.volume) }, set: { voice.volume = Int($0) }), range: 0...100,
        tint: .dAccent)
      if !voice.talkProblem.isEmpty {
        ProblemNote(text: voice.talkProblem) { voice.forgive() }.transition(.dArrive)
      }
    }
    .padding(18)
    .cardSurface(tint: voice.talk.isLive ? .dDanger : nil)
    .animation(.dSmooth, value: voice.talk)
    .animation(.dSmooth, value: voice.handsFree)
    .animation(.dSmooth, value: voice.talkProblem)
    .onChange(of: voice.talk) { was, now in
      if now.isLive { Haptic.success() } else if was.isLive { Haptic.edge() }
    }
    .onChange(of: voice.talkProblem) { _, text in if !text.isEmpty { Haptic.error() } }
  }

  private var hint: String {
    switch voice.talk {
    case .idle: return voice.target == .outside ? "Hold and speak. Everybody near the car hears you." : "Hold and speak to the people in the car."
    case .opening: return "Opening the speaker. Speak when the button turns red."
    case .live: return voice.handsFree ? "Tap the button to end." : "Let go to end. Slide up to the lock to keep talking."
    }
  }
}

/// Says that a voice is leaving this phone, and for how long already.
private struct LiveSign: View {
  let voice: VoiceModel

  var body: some View {
    HStack(spacing: 8) {
      switch voice.talk {
      case .live(let since):
        StatusDot(color: .white, pulsing: true, size: 8)
        Text(voice.target == .outside ? "LIVE OUTSIDE" : "LIVE INSIDE")
        Text(since, style: .timer).monospacedDigit().fixedSize()
      case .opening, .idle: EmptyView()
      }
    }
    .font(.footnote.weight(.bold))
    .foregroundStyle(.white)
    .padding(.horizontal, 14).frame(minHeight: 32)
    .background(Capsule().fill(Color(rgb: 0xC9302C)))
    .accessibilityElement(children: .combine)
  }
}

/// Held to talk; slid up it stays on by itself. The rings are the voice as it is sent.
private struct TalkButton: View {
  let voice: VoiceModel
  @GestureState private var held = false
  @State private var lift: CGFloat = 0
  private let size: CGFloat = 148
  private let reach: CGFloat = 86

  private var tint: Color {
    switch voice.talk {
    case .idle: return .dAccent
    case .opening: return .dWarning
    case .live: return Color(rgb: 0xD63A3F)
    }
  }

  var body: some View {
    let busy = voice.talk != .idle
    VStack(spacing: 14) {
      lock.opacity(voice.handsFree ? 0 : 1)
      ZStack {
        ring(1.62, 0.12)
        ring(1.34, 0.2)
        Circle().fill(tint.gradient).frame(width: size, height: size)
          .shadow(color: tint.opacity(0.45), radius: busy ? 22 : 8, y: 4)
        if voice.talk == .opening { OpeningRing().frame(width: size + 16, height: size + 16).transition(.opacity) }
        Image(systemName: voice.handsFree && busy ? "stop.fill" : "mic.fill")
          .font(.system(size: 50, weight: .semibold))
          .foregroundStyle(voice.talk == .idle || voice.talk == .opening ? Color.dOnAccent : .white)
          .contentTransition(.symbolEffect(.replace))
      }
      .frame(width: size, height: size)
      .scaleEffect(held ? 0.95 : 1)
      .offset(y: -min(26, lift * 0.3))
      .contentShape(Circle())
      .gesture(hold)
      .padding(.vertical, 26)
    }
    .frame(maxWidth: .infinity)
    .animation(.dSnappy, value: held)
    .animation(.dSmooth, value: voice.level)
    .onChange(of: held) { _, now in
      // Also when the system takes the finger away: then no end of the gesture is told.
      if now {
        if voice.talk == .idle {
          Haptic.tap()
          voice.press()
        }
      } else {
        withAnimation(.dBouncy) { lift = 0 }
        voice.release()
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(busy ? "Stop talking" : "Talk without holding")
    .accessibilityValue(busy ? (voice.talk.isLive ? "Live" : "Opening") : "")
    .accessibilityAddTraits(.isButton)
    .accessibilityAction { if busy { voice.finish() } else { voice.press(handsFree: true) } }
  }

  private var hold: some Gesture {
    DragGesture(minimumDistance: 0)
      .updating($held) { _, state, _ in state = true }
      .onChanged { value in
        guard !voice.handsFree, voice.talk != .idle else { return }
        lift = min(reach, max(0, -value.translation.height))
        if lift >= reach {
          Haptic.success()
          withAnimation(.dBouncy) { lift = 0 }
          voice.lock()
        }
      }
      .onEnded { value in
        // A tap ends a talk that goes on by itself; the lift that locked it does not.
        let still = abs(value.translation.height) < 20 && abs(value.translation.width) < 20
        if voice.handsFree && still { voice.finish() }
      }
  }

  private func ring(_ most: CGFloat, _ strength: Double) -> some View {
    let grown: CGFloat = voice.talk.isLive ? 1 + (most - 1) * CGFloat(voice.level) : 1
    return Circle().fill(tint.opacity(strength)).frame(width: size, height: size).scaleEffect(grown)
  }

  private var lock: some View {
    Button {
      Haptic.tap()
      if voice.talk == .idle { voice.press(handsFree: true) } else { voice.lock() }
    } label: {
      Label(held ? "Slide up" : "Hands-free", systemImage: lift > reach * 0.6 ? "lock.fill" : "lock.open.fill")
        .font(.footnote.weight(.semibold))
        .foregroundStyle(lift > 0 ? Color.dDanger : .dAccent)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Capsule().fill((lift > 0 ? Color.dDanger : .dAccent).opacity(0.14 + 0.2 * Double(lift / reach))))
        .contentTransition(.symbolEffect(.replace))
    }
    .buttonStyle(PressableStyle(haptic: false))
    .scaleEffect(1 + 0.15 * lift / reach)
    .disabled(voice.handsFree)
    .accessibilityHidden(true)
  }
}

private struct OpeningRing: View {
  var body: some View {
    Ambient(active: true) { time in
      Circle().trim(from: 0, to: 0.28)
        .stroke(Color.dWarning, style: StrokeStyle(lineWidth: 5, lineCap: .round))
        .rotationEffect(.degrees(time.truncatingRemainder(dividingBy: 1.1) / 1.1 * 360))
    }
    .accessibilityHidden(true)
  }
}

private struct VolumeRow: View {
  let name: String
  @Binding var value: Double
  let range: ClosedRange<Double>
  let tint: Color

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: "speaker.fill").foregroundStyle(Color.dMuted)
      Slider(value: $value, in: range).tint(tint)
        .accessibilityLabel(name)
      Image(systemName: "speaker.wave.3.fill").foregroundStyle(Color.dMuted)
    }
    .font(.footnote)
  }
}

private struct ProblemNote: View {
  let text: String
  let close: () -> Void
  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.dWarning).accessibilityHidden(true)
      Text(text).font(.subheadline).foregroundStyle(Color.dText).frame(maxWidth: .infinity, alignment: .leading)
      Button("Dismiss", systemImage: "xmark", action: close).labelStyle(.iconOnly).foregroundStyle(Color.dMuted)
    }
    .padding(14)
    .cardSurface(radius: 16, tint: .dWarning)
  }
}

// MARK: - Listening

private struct ListenCard: View {
  @Bindable var voice: VoiceModel

  var body: some View {
    let live = voice.listen.isLive
    VStack(spacing: 14) {
      Toggle(isOn: Binding(
        get: { voice.listen != .idle },
        set: { on in
          Haptic.tap()
          voice.listen(on)
        })) {
        HStack(spacing: 12) {
          IconBadge(symbol: live ? "ear.fill" : "ear", tint: .dBlue)
          VStack(alignment: .leading, spacing: 2) {
            Text("Listen to the cabin").font(.headline).foregroundStyle(Color.dText)
            Group {
              switch voice.listen {
              case .live(let since): Text("Live for \(Text(since, style: .timer))")
              case .opening: Text("Opening the microphone")
              case .idle: Text("The car's screen shows that you listen")
              }
            }
            .font(.caption).monospacedDigit().foregroundStyle(live ? Color.dBlue : .dMuted)
          }
        }
      }
      .tint(Color.dBlue)
      if live {
        LevelBars(level: voice.heard, tint: .dBlue).frame(height: 34).transition(.dArrive)
        VolumeRow(name: "Volume of the cabin", value: $voice.listenVolume, range: 0...1, tint: .dBlue).transition(.dArrive)
      }
      if !voice.listenProblem.isEmpty {
        ProblemNote(text: voice.listenProblem) { voice.forgive() }.transition(.dArrive)
      }
    }
    .padding(16)
    .cardSurface(tint: live ? .dBlue : nil)
    .animation(.dSmooth, value: voice.listen)
    .animation(.dSmooth, value: voice.listenProblem)
  }
}

/// The last moments of a level, newest on the trailing side. Moves only when the level is told anew.
private struct LevelBars: View {
  let level: Double
  let tint: Color
  @State private var last = [Double](repeating: 0, count: 36)

  var body: some View {
    GeometryReader { proxy in
      HStack(alignment: .center, spacing: 3) {
        ForEach(last.indices, id: \.self) { i in
          Capsule().fill(tint.opacity(0.35 + 0.65 * last[i]))
            .frame(height: max(4, proxy.size.height * last[i]))
        }
      }
      .frame(maxHeight: .infinity)
    }
    .animation(.dSnappy, value: last)
    .onChange(of: level) { _, now in last = Array(last.dropFirst()) + [now] }
    .accessibilityHidden(true)
  }
}

// MARK: - Sounds at hand

struct QuickSound: Codable, Identifiable, Equatable {
  let id: String
  let name: String
  let kind: String

  init(_ sound: Sound, kind: String) {
    id = sound.id
    name = sound.name
    self.kind = kind
  }

  @MainActor var look: (symbol: String, tint: Color) {
    SoundsPage.events.first { $0.kind == kind }.map { ($0.symbol, $0.tint) } ?? ("megaphone.fill", .dPurple)
  }
}

/// The outside sounds somebody keeps at hand, per car.
@MainActor @Observable final class QuickSounds {
  static let shared = QuickSounds()
  private var all: [String: [QuickSound]]

  private init() {
    all = UserDefaults.standard.data(forKey: Pref.sounds)
      .flatMap { try? JSONDecoder().decode([String: [QuickSound]].self, from: $0) } ?? [:]
  }

  /// Nil until something was chosen or taken away.
  func kept(_ session: Session) -> [QuickSound]? { all[session.car?.id ?? ""] }

  /// Without a choice yet: what draws attention, from the car's list if it was ever read.
  func shown(_ session: Session) -> [QuickSound] {
    if let kept = kept(session) { return kept }
    let groups = PageCache.get("sounds", session)?.rows("groups").map(SoundGroup.init) ?? []
    let some = groups.filter { ["attention", "lock", "unlock"].contains($0.id) }.sorted { $0.id == "attention" && $1.id != "attention" }
    return Array(some.flatMap { group in group.sounds.map { QuickSound($0, kind: group.id) } }.prefix(4))
  }

  func keeps(_ id: String, _ session: Session) -> Bool { shown(session).contains { $0.id == id } }

  func toggle(_ sound: QuickSound, _ session: Session) {
    var list = shown(session)
    if let at = list.firstIndex(where: { $0.id == sound.id }) { list.remove(at: at) } else { list.append(sound) }
    all[session.car?.id ?? ""] = list
    UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: Pref.sounds)
  }
}

/// Everybody outside hears them, so a tap arms the button and a second one plays.
private struct QuickSoundsRow: View {
  let sounds: [QuickSound]
  @Environment(Session.self) private var session
  @State private var armed = ""
  @State private var playing = ""

  var body: some View {
    Tiles(minimum: 132) {
      ForEach(sounds) { sound in
        let ready = armed == sound.id
        let on = playing == sound.id
        let tint: Color = ready || on ? .dDanger : sound.look.tint
        Button { tap(sound) } label: {
          HStack(spacing: 10) {
            Image(systemName: on ? "speaker.wave.3.fill" : ready ? "play.fill" : sound.look.symbol)
              .font(.subheadline.weight(.bold)).foregroundStyle(tint)
              .contentTransition(.symbolEffect(.replace)).frame(width: 22)
            Text(on ? "Playing" : ready ? "Tap again" : sound.name).font(.footnote.weight(.semibold)).foregroundStyle(Color.dText)
              .contentTransition(.opacity).lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 12).frame(minHeight: 46).frame(maxHeight: .infinity)
          .cardSurface(radius: 15, tint: tint)
        }
        .buttonStyle(PressableStyle(haptic: false))
        .animation(.dSnappy, value: ready)
        .accessibilityLabel("Play outside: " + sound.name)
        .accessibilityValue(ready ? "Tap again to play" : on ? "Playing" : "")
      }
    }
    .task(id: armed) {
      guard !armed.isEmpty else { return }
      try? await Task.sleep(for: .seconds(3))
      if !Task.isCancelled { armed = "" }
    }
  }

  private func tap(_ sound: QuickSound) {
    guard armed == sound.id else {
      Haptic.warning()
      armed = sound.id
      return
    }
    Haptic.tap()
    armed = ""
    playing = sound.id
    Task { @MainActor in
      do {
        _ = try await session.request("sounds.play", ["sound": sound.id])
        try? await Task.sleep(for: .seconds(2.5))
      } catch {
        Haptic.error()
        session.toast(error.localizedDescription, .error)
      }
      if playing == sound.id { playing = "" }
    }
  }
}

private struct QuickSoundsCard: View {
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router
  @State private var listed = false

  var body: some View {
    // Read again once the car's list came.
    let sounds = listed ? QuickSounds.shared.shown(session) : QuickSounds.shared.kept(session) ?? []
    Card {
      HStack {
        CardTitle(title: "Quick sounds outside", systemImage: "speaker.wave.3.fill")
        Spacer()
        Button("All") { router.open(.sounds) }.font(.footnote.weight(.semibold))
      }
      if sounds.isEmpty {
        InfoNote(text: "Hold a sound in Outside speaker to keep it here.", symbol: "star")
      } else {
        QuickSoundsRow(sounds: sounds)
      }
    }
    .task {
      if QuickSounds.shared.kept(session) == nil, PageCache.get("sounds", session) == nil,
        let answer = try? await session.request("sounds.list")
      {
        PageCache.put("sounds", answer, session)
      }
      withAnimation(.dSmooth) { listed = true }
    }
  }
}

/// On Home: the way to Talk, and the sounds somebody chose to keep at hand. Asks the car for nothing.
struct TalkCard: View {
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router

  var body: some View {
    let talks = Page.talk.permitted(session)
    let sounds = session.can("sounds") ? QuickSounds.shared.kept(session) ?? [] : []
    if talks || !sounds.isEmpty {
      Card {
        if talks {
          Button { router.open(.talk) } label: {
            HStack(spacing: 12) {
              Image(systemName: "mic.fill").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 46, height: 46).background(Circle().fill(Page.talk.vivid.gradient))
              VStack(alignment: .leading, spacing: 2) {
                Text("Talk").font(.headline).foregroundStyle(Color.dText)
                Text(Page.talk.note(files: true)).font(.caption).foregroundStyle(Color.dMuted)
              }
              Spacer(minLength: 0)
              Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Color.dMuted)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(PressableStyle(scale: 0.98))
          .accessibilityElement(children: .combine)
        } else {
          CardTitle(title: "Quick sounds outside", systemImage: "speaker.wave.3.fill")
        }
        if !sounds.isEmpty { QuickSoundsRow(sounds: sounds) }
      }
      .transition(.dArrive)
    }
  }
}
