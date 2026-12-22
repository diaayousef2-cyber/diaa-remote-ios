import SwiftUI

/// The car's screen in full screen. Landscape: the picture alone with a glass dock that folds away;
/// portrait: the picture on top, a remote control below.
struct ScreenFull: View {
  @Environment(Session.self) private var session
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scene
  let live: LiveModel
  @State private var keyboard = false
  @State private var open = true
  @State private var stats = false
  @State private var size = 0
  @State private var turned = false

  var body: some View {
    GeometryReader { proxy in
      let wide = proxy.size.width > proxy.size.height || keyboard
      let layout = wide ? AnyLayout(ZStackLayout()) : AnyLayout(VStackLayout(spacing: 0))
      layout {
        picture(wide: wide)
        if !wide { RemotePad(
            live: live, keyboard: $keyboard, size: $size, stats: $stats, turn: turn, close: close)
        }
      }
      .frame(width: proxy.size.width, height: proxy.size.height)
      .overlay {
        if wide {
          Dock(open: $open) { dock(tall: proxy.size.height) }
        }
      }
      .overlay(alignment: .bottom) {
        if wide && open && session.viewOnly { ViewOnlyPill().padding(12).transition(.dArrive) }
      }
      .overlay(alignment: .bottom) {
        if keyboard { KeyRow(keyboard: $keyboard).transition(.move(edge: .bottom)) }
      }
      .animation(.dSmooth, value: wide)
      .animation(.dSmooth, value: keyboard)
      .animation(.dSmooth, value: session.viewOnly)
    }
    .background(Color.black.ignoresSafeArea())
    .overlay(alignment: .top) { badges }
    .statusBarHidden()
    .persistentSystemOverlays(.hidden)
    .defersSystemGestures(on: .all)
    .preferredColorScheme(.dark)
    .onAppear { follow() }
    .onDisappear {
      live.hide("full")
      if turned { Turn.landscape(false) }
    }
    .onChange(of: session.viewOnly) { _, now in
      guard now else { return }
      keyboard = false
      withAnimation(.dSmooth) { open = true }
    }
    .onChange(of: size) { _, _ in follow() }
    .onChange(of: scene) { _, _ in follow() }
    .onChange(of: session.connection) { _, _ in follow() }
    .accessibilityAction(.escape) { close() }
  }

  private func follow() {
    if scene == .background { live.hide("full") } else { live.show("full", .screen, size: size) }
  }

  private func turn() {
    turned.toggle()
    Turn.landscape(turned)
  }

  private func close() {
    keyboard = false
    dismiss()
  }

  private func picture(wide: Bool) -> some View {
    let picture = live.player.picture
    return ZStack {
      ScreenCanvasView(
        player: live.player, session: session, control: true,
        interactive: session.online && !session.viewOnly && picture.showing && session.video.source == .screen,
        keyboard: keyboard,
        onTouch: { if open { withAnimation(.dSmooth) { open = false } } })
      StreamCover(video: session.video, picture: picture, retry: { live.retry() })
    }
    .aspectRatio(max(0.3, picture.aspect), contentMode: .fit)
    .frame(maxWidth: .infinity, maxHeight: wide ? .infinity : nil)
    .ignoresSafeArea(.container, edges: wide ? .all : [])
    .layoutPriority(1)
  }

  private var badges: some View {
    HStack {
      if let since = live.recordingSince, session.companion.capturing { RecordingBadge(since: since) }
      if stats { StatsPill() }
    }
    .padding(.top, 8)
    .transition(.move(edge: .top).combined(with: .opacity))
    .animation(.dSmooth, value: stats)
    .animation(.dSmooth, value: session.companion.capturing)
  }

  @ViewBuilder private func dock(tall: CGFloat) -> some View {
    let content = VStack(spacing: 2) {
      DockButton(title: "Close", symbol: "xmark", action: close)
      if !session.viewOnly {
        DockButton(title: "Back", symbol: "chevron.backward") { ScreenKeys.press("back", session) }
        DockButton(title: "Home", symbol: "house") { ScreenKeys.press("home", session) }
        DockButton(title: "Recent apps", symbol: "square.on.square") {
          ScreenKeys.press("recents", session)
        }
        VolumeMenu()
        MediaMenu()
        DockButton(title: "Keyboard", symbol: "keyboard", on: keyboard) { keyboard.toggle() }
      }
      moreMenu
    }
    .padding(5)
    ViewThatFits(in: .vertical) {
      content
      ScrollView(showsIndicators: false) { content }
    }
    .frame(maxHeight: tall)
    .fixedSize(horizontal: true, vertical: false)
  }

  private var moreMenu: some View {
    Menu {
      ScreenMenuItems(live: live, size: $size, stats: $stats)
      if Turn.isPhone {
        Button("Rotate the phone view", systemImage: "rotate.right", action: turn)
      }
    } label: {
      DockIcon(symbol: "ellipsis")
    }
    .accessibilityLabel("More")
  }
}

/// Folds itself into a small handle at the side; the handle can be dragged to any height and side.
private struct Dock<Content: View>: View {
  @Binding var open: Bool
  @ViewBuilder let content: () -> Content
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @State private var right = true
  @State private var height: CGFloat = 0.5
  @State private var drag = CGSize.zero

  var body: some View {
    GeometryReader { proxy in
      ZStack {
        if open || voiceOver {
          content()
            .glass(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .transition(.scale(scale: 0.4, anchor: right ? .trailing : .leading).combined(with: .opacity))
        } else {
          handle(proxy.size).transition(.scale.combined(with: .opacity))
        }
      }
      .environment(\.colorScheme, .dark)
      .frame(
        maxWidth: .infinity, maxHeight: .infinity, alignment: right ? .trailing : .leading)
      .padding(.horizontal, 6)
    }
    .task(id: open) {
      guard open, !voiceOver else { return }
      try? await Task.sleep(for: .seconds(8))
      if !Task.isCancelled { withAnimation(.dSmooth) { open = false } }
    }
  }

  private func handle(_ room: CGSize) -> some View {
    DockIcon(symbol: "slider.horizontal.3")
      .glass(Circle(), interactive: true)
      .opacity(drag == .zero ? 0.75 : 1)
      .offset(y: (height - 0.5) * (room.height - 60))
      .offset(drag)
      .onTapGesture {
        Haptic.tap()
        withAnimation(.dBouncy) { open = true }
      }
      .gesture(
        DragGesture(minimumDistance: 6)
          .onChanged { drag = $0.translation }
          .onEnded { value in
            let y = height + value.predictedEndTranslation.height / max(1, room.height - 60)
            let x = (right ? room.width : 0) + value.predictedEndTranslation.width
            Haptic.select()
            withAnimation(.dBouncy) {
              right = x > room.width / 2
              height = min(1, max(0, y))
              drag = .zero
            }
          }
      )
      .accessibilityLabel("Show controls")
      .accessibilityAddTraits(.isButton)
  }
}

private struct VolumeMenu: View {
  @Environment(Session.self) private var session
  var body: some View {
    Menu {
      ControlGroup {
        Button("Quieter", systemImage: "speaker.minus") { ScreenKeys.press("volume_down", session) }
        Button("Mute", systemImage: "speaker.slash") { ScreenKeys.press("mute", session) }
        Button("Louder", systemImage: "speaker.plus") { ScreenKeys.press("volume_up", session) }
      }
      .menuActionDismissBehavior(.disabled)
    } label: {
      DockIcon(symbol: "speaker.wave.2")
    }
    .accessibilityLabel("Volume")
  }
}

private struct MediaMenu: View {
  @Environment(Session.self) private var session
  var body: some View {
    Menu {
      ControlGroup {
        Button("Previous", systemImage: "backward.fill") { ScreenKeys.press("previous", session) }
        Button("Play or pause", systemImage: "playpause.fill") {
          ScreenKeys.press("play_pause", session)
        }
        Button("Next", systemImage: "forward.fill") { ScreenKeys.press("next", session) }
      }
      .menuActionDismissBehavior(.disabled)
    } label: {
      DockIcon(symbol: "playpause")
    }
    .accessibilityLabel("Media")
  }
}

private struct ScreenMenuItems: View {
  @Environment(Session.self) private var session
  let live: LiveModel
  @Binding var size: Int
  @Binding var stats: Bool

  var body: some View {
    QualityMenu(size: $size)
    Section {
      Button("Save this picture", systemImage: "camera.viewfinder") { live.photo("screen") }
      let on = session.companion.capturing
      Button(on ? "Stop recording" : "Record", systemImage: on ? "stop.circle" : "record.circle") {
        live.record("screen")
      }
    }
    if !session.viewOnly {
      Section {
        Button("Wake the screen", systemImage: "sun.max") { ScreenKeys.power(true, session) }
        Button("Turn the screen off", systemImage: "moon") { ScreenKeys.power(false, session) }
      }
    }
    Toggle("Statistics", systemImage: "chart.xyaxis.line", isOn: $stats)
  }
}

/// Why the fingers do nothing here, and where that is changed.
private struct ViewOnlyPill: View {
  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: "eye.fill").font(.headline).foregroundStyle(Color.dAccent)
      VStack(alignment: .leading, spacing: 1) {
        Text("View only").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
        Text("Touch is off in the car's Remote tab").font(.caption).foregroundStyle(.white.opacity(0.75))
      }
    }
    .padding(.horizontal, 18).padding(.vertical, 10)
    .glass(Capsule())
    .environment(\.colorScheme, .dark)
    .accessibilityElement(children: .combine)
  }
}

/// Portrait: the keys of the car within reach of the thumb.
private struct RemotePad: View {
  @Environment(Session.self) private var session
  let live: LiveModel
  @Binding var keyboard: Bool
  @Binding var size: Int
  @Binding var stats: Bool
  let turn: () -> Void
  let close: () -> Void

  var body: some View {
    VStack(spacing: 14) {
      HStack {
        DockButton(title: "Close", symbol: "xmark", action: close).glass(Circle())
        Spacer()
        if Turn.isPhone {
          DockButton(title: "Landscape", symbol: "rotate.right", action: turn)
            .glass(Circle())
        }
        Menu {
          ScreenMenuItems(live: live, size: $size, stats: $stats)
        } label: {
          DockIcon(symbol: "ellipsis").glass(Circle())
        }
        .accessibilityLabel("More")
      }
      Spacer(minLength: 0)
      if session.viewOnly {
        ViewOnlyPill().transition(.dArrive)
      } else {
        ViewThatFits(in: .vertical) {
          VStack(spacing: 18) {
            arrows
            rows
          }
          rows
        }
        .transition(.dArrive)
      }
      Spacer(minLength: 0)
    }
    .padding(16)
    .frame(maxWidth: 520, maxHeight: .infinity)
  }

  private var rows: some View {
    VStack(spacing: 14) {
      strip([("Back", "chevron.backward", "back"), ("Home", "house.fill", "home"),
        ("Recent apps", "square.on.square", "recents")], keys: true)
      strip([("Quieter", "speaker.minus.fill", "volume_down"), ("Mute", "speaker.slash.fill", "mute"),
        ("Louder", "speaker.plus.fill", "volume_up")], keys: false)
      strip([("Previous", "backward.fill", "previous"), ("Play or pause", "playpause.fill", "play_pause"),
        ("Next", "forward.fill", "next")], keys: false)
    }
  }

  private func strip(_ items: [(String, String, String)], keys: Bool) -> some View {
    HStack(spacing: 10) {
      ForEach(items, id: \.2) { item in
        PadKey(title: item.0, symbol: item.1) { ScreenKeys.press(item.2, session) }
      }
      if keys { PadKey(title: "Keyboard", symbol: "keyboard") { keyboard = true } }
    }
  }

  private var arrows: some View {
    VStack(spacing: 4) {
      arrow("Up", "chevron.up", "up")
      HStack(spacing: 4) {
        arrow("Left", "chevron.left", "left")
        Button { ScreenKeys.press("center", session) } label: {
          Text("OK").font(.headline).foregroundStyle(Color.dOnAccent)
            .frame(width: 66, height: 66).background(Circle().fill(Color.dAccent))
        }
        .buttonStyle(PressableStyle(haptic: false, scale: 0.92))
        arrow("Right", "chevron.right", "right")
      }
      arrow("Down", "chevron.down", "down")
    }
    .padding(8)
    .background(Circle().fill(.white.opacity(0.07)))
    .environment(\.layoutDirection, .leftToRight)
  }

  private func arrow(_ title: String, _ symbol: String, _ key: String) -> some View {
    Button { ScreenKeys.press(key, session) } label: {
      Image(systemName: symbol).font(.title3.weight(.bold)).foregroundStyle(.white)
        .frame(width: 58, height: 50).contentShape(Rectangle())
    }
    .buttonStyle(PressableStyle(haptic: false, scale: 0.85))
    .buttonRepeatBehavior(.enabled)
    .accessibilityLabel(title)
  }
}

private struct PadKey: View {
  let title: String
  let symbol: String
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(.white)
        .frame(maxWidth: .infinity).frame(height: 54)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(0.1)))
    }
    .buttonStyle(PressableStyle(haptic: false, scale: 0.93))
    .accessibilityLabel(title)
  }
}

/// Over the keyboard: what a phone keyboard lacks, and pasting a whole text at once.
private struct KeyRow: View {
  @Environment(Session.self) private var session
  @Binding var keyboard: Bool

  private let keys: [(String, String, String)] = [
    ("Tab", "arrow.right.to.line", "tab"), ("Left", "arrow.left", "left"), ("Up", "arrow.up", "up"),
    ("Down", "arrow.down", "down"), ("Right", "arrow.right", "right"),
    ("Enter", "return", "enter"), ("Escape", "escape", "escape"),
  ]

  var body: some View {
    HStack(spacing: 4) {
      PasteButton(payloadType: String.self) { texts in
        let text = texts.joined(separator: "\n")
        Task { @MainActor in ScreenCanvas.type(text, session) }
      }
      .labelStyle(.iconOnly)
      .buttonBorderShape(.capsule)
      .tint(Color.dAccent)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 0) {
          ForEach(keys, id: \.2) { key in
            DockButton(title: key.0, symbol: key.1) { ScreenKeys.press(key.2, session) }
          }
        }
      }
      DockButton(title: "Hide keyboard", symbol: "keyboard.chevron.compact.down") { keyboard = false }
    }
    .padding(.horizontal, 8)
    .frame(maxWidth: 560)
    .glass(Capsule())
    .environment(\.colorScheme, .dark)
    .environment(\.layoutDirection, .leftToRight)
    .padding(8)
  }
}
