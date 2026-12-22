import SwiftUI

/// One camera in full screen: pinch and double tap zoom, a sideways swipe goes to the next one.
struct CameraFull: View {
  @Environment(Session.self) private var session
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scene
  @Environment(\.accessibilityReduceMotion) private var reduce
  let live: LiveModel
  @State private var current: CameraInfo
  @State private var offset: CGFloat = 0
  @State private var bars = true
  @State private var zoomed = false
  @State private var reset = 0
  @State private var size = 0
  @State private var stats = false
  @State private var flash = false

  init(live: LiveModel, start: CameraInfo) {
    self.live = live
    _current = State(initialValue: start)
  }

  private var position: Int { live.cameras.firstIndex(of: current) ?? 0 }

  var body: some View {
    GeometryReader { proxy in
      let width = proxy.size.width
      ZStack {
        CameraCanvasView(
          player: live.player, label: current.name, reset: reset,
          onDrag: { dragged($0, $1, $2, width: width) },
          onTap: { withAnimation(.dSmooth) { bars.toggle() } },
          onZoom: { zoomed = $0 })
        StreamCover(
          video: session.video, picture: live.player.picture, still: live.stills[current.id],
          retry: { live.retry() })
      }
      .offset(x: offset)
      .scaleEffect(1 - min(0.08, abs(offset) / max(1, width) * 0.12))
      .opacity(1 - min(0.6, Double(abs(offset) / max(1, width))))
    }
    .ignoresSafeArea()
    .background(Color.black.ignoresSafeArea())
    .overlay { if flash { Color.white.ignoresSafeArea().transition(.opacity) } }
    .overlay(alignment: .top) { if bars { top.transition(.move(edge: .top).combined(with: .opacity)) } }
    .overlay(alignment: .bottom) {
      if bars { bottom.transition(.move(edge: .bottom).combined(with: .opacity)) }
    }
    .statusBarHidden(!bars)
    .persistentSystemOverlays(bars ? .automatic : .hidden)
    .preferredColorScheme(.dark)
    .environment(\.colorScheme, .dark)
    .staysAwake()
    .onAppear { follow() }
    .onDisappear {
      live.keepStill(of: current.id)
      live.hide("camera")
    }
    .onChange(of: size) { _, _ in follow() }
    .onChange(of: scene) { _, _ in follow() }
    .onChange(of: session.connection) { _, _ in follow() }
    .accessibilityAction(.escape) { dismiss() }
    .accessibilityAction(named: "Next camera") { go(1, width: 0) }
    .accessibilityAction(named: "Previous camera") { go(-1, width: 0) }
  }

  private func follow() {
    if scene == .background {
      live.hide("camera")
    } else {
      live.show("camera", .camera(current.id), size: size)
    }
  }

  // MARK: Swiping

  private func dragged(_ x: CGFloat, _ speed: CGFloat, _ ended: Bool, width: CGFloat) {
    let step = x < 0 ? 1 : -1
    let there = live.cameras.indices.contains(position + step)
    guard ended else {
      offset = there ? x : x * 0.25
      return
    }
    let projected = x + speed * 0.15
    if there && abs(projected) > width * 0.35 && (projected < 0) == (x < 0) {
      go(step, width: width)
    } else {
      withAnimation(.dSmooth) { offset = 0 }
    }
  }

  private func go(_ step: Int, width: CGFloat) {
    let next = position + step
    guard live.cameras.indices.contains(next) else { return }
    live.keepStill(of: current.id)
    Haptic.select()
    let way: CGFloat = reduce ? 0 : CGFloat(-step) * width
    withAnimation(.dSnappy) {
      offset = way
    } completion: {
      pick(live.cameras[next])
      offset = -way * 0.6
      withAnimation(.dSmooth) { offset = 0 }
    }
  }

  private func pick(_ camera: CameraInfo) {
    withAnimation(.dSmooth) { current = camera }
    zoomed = false
    reset += 1
    follow()
  }

  // MARK: Bars

  private var top: some View {
    VStack(spacing: 8) {
      HStack(spacing: 12) {
        DockButton(title: "Close", symbol: "xmark") { dismiss() }.glass(Circle())
        Spacer()
        VStack(spacing: 1) {
          Text(current.name).font(.headline).contentTransition(.opacity)
          if !current.note.isEmpty {
            Text(current.note).font(.caption).foregroundStyle(.white.opacity(0.7))
          }
        }
        .foregroundStyle(.white)
        .lineLimit(1)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .glass(Capsule())
        Spacer()
        Menu {
          QualityMenu(size: $size)
          Toggle("Statistics", systemImage: "chart.xyaxis.line", isOn: $stats)
        } label: {
          DockIcon(symbol: "ellipsis").glass(Circle())
        }
        .accessibilityLabel("More")
      }
      HStack {
        if let since = live.recordingSince, session.companion.capturing { RecordingBadge(since: since) }
        if stats { StatsPill() }
      }
      .animation(.dSmooth, value: stats)
    }
    .padding(.horizontal, 14).padding(.top, 8)
  }

  private var bottom: some View {
    VStack(spacing: 14) {
      HStack(spacing: 22) {
        if zoomed {
          DockButton(title: "Whole picture", symbol: "arrow.down.right.and.arrow.up.left") { reset += 1 }
            .glass(Circle()).transition(.dMorph)
        }
        shutter
        recorder
      }
      .animation(.dBouncy, value: zoomed)
      strip
    }
    .padding(.bottom, 10)
  }

  private var shutter: some View {
    Button {
      live.photo(current.id)
      guard !reduce else { return }
      flash = true
      withAnimation(.easeOut(duration: 0.35)) { flash = false }
    } label: {
      Circle().fill(.white).frame(width: 54, height: 54)
        .padding(5).overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 3))
    }
    .buttonStyle(PressableStyle(scale: 0.88))
    .accessibilityLabel("Save this picture")
  }

  private var recorder: some View {
    let on = session.companion.capturing
    return Button { live.record(current.id) } label: {
      RoundedRectangle(cornerRadius: on ? 6 : 14, style: .continuous).fill(Color.dRed)
        .frame(width: on ? 22 : 28, height: on ? 22 : 28)
        .frame(width: 46, height: 46)
        .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 2))
        .animation(.dBouncy, value: on)
    }
    .buttonStyle(PressableStyle())
    .accessibilityLabel(on ? "Stop recording" : "Record")
    .disabled(session.companion.progress != nil)
  }

  private var strip: some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(live.cameras) { camera in
            let on = camera == current
            Button {
              guard !on else { return }
              live.keepStill(of: current.id)
              Haptic.select()
              pick(camera)
            } label: {
              Text(camera.name).font(.footnote.weight(.semibold))
                .foregroundStyle(on ? Color.dOnAccent : .white)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(Capsule().fill(on ? Color.dAccent : .white.opacity(0.14)))
            }
            .buttonStyle(PressableStyle(haptic: false))
            .accessibilityAddTraits(on ? .isSelected : [])
            .id(camera.id)
          }
        }
        .padding(.horizontal, 16)
      }
      .onAppear { proxy.scrollTo(current.id, anchor: .center) }
      .onChange(of: current) { _, now in
        withAnimation(.dSmooth) { proxy.scrollTo(now.id, anchor: .center) }
      }
    }
  }
}
