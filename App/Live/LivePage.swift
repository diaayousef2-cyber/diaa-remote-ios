import SwiftUI

/// The car's screen and its cameras. Nothing streams until it is on screen, one picture at a time.
struct LivePage: View {
  enum Part: String, CaseIterable {
    case screen = "Screen"
    case cameras = "Cameras"
  }

  @Environment(Session.self) private var session
  @Environment(Router.self) private var router
  @Environment(\.scenePhase) private var scene
  @State private var part = Part.screen
  @State private var full = false
  @State private var camera: CameraInfo?
  @State private var shown = false
  /// Of this page alone: another car's page comes before the last one goes.
  @State private var name = UUID().uuidString
  private let live = LiveModel.shared

  private var now: Part { part }
  /// Switched off by the owner: the part stays, and says where the switch is.
  private var closed: String {
    let name = part == .screen ? "screen" : "cameras"
    return session.off.contains(name) ? OwnerSwitch.line(name) : ""
  }

  var body: some View {
    let now = now
    ScrollView {
      VStack(spacing: 16) {
        Picker("What to watch", selection: $part) {
          ForEach(Part.allCases, id: \.self) { part in Text(part.rawValue).tag(part) }
        }
        .pickerStyle(.segmented)
        if !closed.isEmpty {
          EmptyNote(now == .screen ? "The screen is not shared" : "The cameras are not shared", systemImage: "eye.slash", message: closed).transition(.opacity)
        } else if now == .screen {
          ScreenPreview(live: live) { full = true }.transition(.opacity)
        } else {
          CameraGrid(live: live) { camera = $0 }.transition(.opacity)
        }
      }
      .pageColumn(960)
      .animation(.dSmooth, value: now)
      .animation(.dSmooth, value: closed)
    }
    .refreshable { if now == .cameras { await live.loadCameras(force: true) } else { live.retry() } }
    .needsWiFi(session)
    .pageBackground()
    .navigationTitle("Live")
    .navigationBarTitleDisplayMode(.inline)
    // No zoom out of the card here: that transition brings a gesture that drags the whole page along with a
    // finger on the picture, and closes it.
    .fullScreenCover(isPresented: $full) { ScreenFull(live: live) }
    .fullScreenCover(item: $camera) { camera in
      CameraFull(live: live, start: camera)
    }
    .onAppear {
      if router.camera { part = .cameras }
      router.camera = false
      shown = true
      follow()
    }
    .onDisappear {
      shown = false
      follow()
    }
    #if DEBUG
      .task {
        guard Demo.show == "full" else { return }
        try? await Task.sleep(for: .seconds(1))
        full = true
      }
    #endif
    .onChange(of: part) { _, _ in
      Haptic.select()
      follow()
    }
    // The owner moved a switch in the car: the picture ends or comes back by itself.
    .onChange(of: session.allowed) { was, now in
      follow()
      if case .failed = session.video.phase, !now.subtracting(was).isDisjoint(with: ["screen", "cameras"]) { live.retry() }
    }
    .onChange(of: session.off) { _, _ in follow() }
    .onChange(of: scene) { _, _ in follow() }
    .onChange(of: session.connection) { _, _ in follow() }
  }

  private func follow() {
    live.use(session)
    if shown && scene != .background && now == .screen && closed.isEmpty {
      live.show(name, .screen, size: 960)
    } else {
      live.hide(name)
    }
  }
}

private struct ScreenPreview: View {
  @Environment(Session.self) private var session
  let live: LiveModel
  let open: () -> Void

  var body: some View {
    VStack(spacing: 16) {
      ZStack {
        Button(action: open) { picture }
          .buttonStyle(PressableStyle(scale: 0.98))
          .accessibilityLabel("The car's screen")
          .accessibilityHint(session.viewOnly ? "Opens it in full screen" : "Opens it in full screen to control it")
        StreamCover(video: session.video, picture: live.player.picture, retry: { live.retry() })
          .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
      }
      .aspectRatio(max(1, live.player.picture.aspect), contentMode: .fit)
      quick
    }
  }

  private var picture: some View {
    ScreenCanvasView(player: live.player, session: session).allowsHitTesting(false)
    .overlay(alignment: .bottomTrailing) {
      Label(session.viewOnly ? "View only" : "Control", systemImage: session.viewOnly ? "eye.fill" : "arrow.up.left.and.arrow.down.right")
        .contentTransition(.symbolEffect(.replace))
        .font(.footnote.weight(.semibold)).foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 9)
        .glass(Capsule())
        .environment(\.colorScheme, .dark)
        .padding(12)
    }
    .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
    .contentShape(Rectangle())
    .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
  }

  private var quick: some View {
    Card("Car screen", systemImage: "display") {
      FlowLayout(spacing: 8) {
        if !session.viewOnly {
          Button("Wake", systemImage: "sun.max") { power(true) }
          Button("Turn off", systemImage: "moon") { power(false) }
        }
        Button("Screenshot", systemImage: "camera.viewfinder") { live.photo("screen") }
        RecordButton(live: live, source: "screen")
      }
      .buttonStyle(PillButtonStyle())
    }
    .animation(.dSmooth, value: session.viewOnly)
  }

  private func power(_ on: Bool) { ScreenKeys.power(on, session) }
}

struct RecordButton: View {
  @Environment(Session.self) private var session
  let live: LiveModel
  let source: String
  var body: some View {
    let on = session.companion.capturing
    Button(on ? "Stop" : "Record", systemImage: on ? "stop.fill" : "record.circle") {
      live.record(source)
    }
    .buttonStyle(PillButtonStyle(prominent: on, tint: on ? .dDanger : nil))
    .disabled(!session.can("files") || session.companion.progress != nil)
  }
}

@MainActor enum ScreenKeys {
  static func press(_ key: String, _ session: Session) {
    Haptic.tap()
    session.send("input.key", ["key": key])
  }

  static func power(_ on: Bool, _ session: Session) {
    Task { @MainActor in
      do {
        _ = try await session.request("screen.power", ["on": on])
        session.toast(on ? "The car's screen is on" : "The car's screen is off", .success)
      } catch {
        session.toast(error.localizedDescription, .error)
      }
    }
  }
}

private struct CameraGrid: View {
  let live: LiveModel
  let open: (CameraInfo) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      switch live.camerasState {
      case .failed(let why) where live.cameras.isEmpty:
        RetryNote(message: why) { Task { await live.loadCameras(force: true) } }
      case .idle, .loading, .failed, .ready:
        if live.cameras.isEmpty && live.camerasState != .ready {
          SkeletonGrid()
        } else if live.cameras.isEmpty {
          EmptyNote("No cameras", systemImage: "video.slash", message: "The car offers none right now.")
        } else {
          ForEach(live.groups, id: \.name) { group in section(group.name, group.cameras) }
        }
      }
    }
    .task { await live.loadCameras() }
  }

  private func section(_ name: String, _ cameras: [CameraInfo]) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      CardTitle(title: name)
      Tiles(minimum: 150, spacing: 12) {
        ForEach(Array(cameras.enumerated()), id: \.element.id) { i, camera in
          Button { open(camera) } label: { CameraCard(camera: camera, still: live.stills[camera.id]) }
            .buttonStyle(PressableStyle())
            .appearStagger(i)
        }
      }
    }
  }
}

private struct CameraCard: View {
  let camera: CameraInfo
  let still: UIImage?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ZStack {
        LinearGradient(
          colors: [Color.dAccent.opacity(0.28), Color.dBlue.opacity(0.14)],
          startPoint: .topLeading, endPoint: .bottomTrailing)
        if let still {
          Image(uiImage: still).resizable().scaledToFill()
        } else {
          Image(systemName: camera.symbol).font(.system(size: 30, weight: .medium))
            .foregroundStyle(Color.dAccent)
        }
      }
      .frame(minWidth: 0, maxWidth: .infinity)
      .frame(height: 96)
      .clipped()
      VStack(alignment: .leading, spacing: 3) {
        Text(camera.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
          .lineLimit(2)
        Text(camera.note.isEmpty ? "\(camera.width) × \(camera.height)" : camera.note)
          .font(.caption).foregroundStyle(Color.dMuted).lineLimit(2)
      }
      .multilineTextAlignment(.leading)
      .padding(12)
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .cardSurface()
    .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(camera.name)
    .accessibilityValue(camera.note)
    .accessibilityAddTraits(.isButton)
  }
}
