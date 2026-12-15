import AVFoundation

import SwiftUI

final class Player {
  let layer = AVSampleBufferDisplayLayer()
  var aspect: CGFloat = 16 / 9
  init() { layer.videoGravity = .resizeAspect }
  var hevc = false, waiting = true
  var sets = [Int: Data]()
  var format: CMVideoFormatDescription?
  var recover: (() -> Void)?
  private var requested = -TimeInterval.infinity
  private var flushedForRecovery = false
  func clear() {
    layer.flushAndRemoveImage()
    sets.removeAll()
    format = nil
    waiting = true
    requested = -.infinity
    flushedForRecovery = false
  }
  func configure(_ h: Bool) {
    clear()
    hevc = h
  }
  func lost() {
    if !flushedForRecovery {
      layer.flush()
      flushedForRecovery = true
    }
    waiting = true
    let now = ProcessInfo.processInfo.systemUptime
    if now - requested > 0.7 {
      requested = now
      recover?()
    }
  }
  private func descriptionForSets() -> CMVideoFormatDescription? {
    let ids = hevc ? [32, 33, 34] : [7, 8]
    let blocks = ids.compactMap { sets[$0] as NSData? }
    guard blocks.count == ids.count else { return nil }
    return withExtendedLifetime(blocks) {
      let pointers = blocks.map { $0.bytes.assumingMemoryBound(to: UInt8.self) }
      let sizes = blocks.map { $0.length }
      var desc: CMFormatDescription?
      let status: OSStatus
      if hevc {
        status = CMVideoFormatDescriptionCreateFromHEVCParameterSets(
          allocator: nil, parameterSetCount: pointers.count, parameterSetPointers: pointers,
          parameterSetSizes: sizes, nalUnitHeaderLength: 4, extensions: nil,
          formatDescriptionOut: &desc)
      } else {
        status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
          allocator: nil, parameterSetCount: pointers.count, parameterSetPointers: pointers,
          parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &desc)
      }
      return status == noErr ? desc : nil
    }
  }
  func feed(_ data: Data, flags: Int) {
    var sample = Data()
    var hasSlice = false
    var key = flags & 2 != 0
    for nal in Annex.units(data) {
      guard let first = nal.first else { continue }
      let kind = hevc ? Int((first >> 1) & 63) : Int(first & 31)
      if hevc ? (32...34).contains(kind) : (kind == 7 || kind == 8) {
        guard nal.count <= 65536 else {
          lost()
          return
        }
        if sets[kind] != nal {
          sets[kind] = Data(nal)
          format = nil
          waiting = true
        }
        continue
      }
      if hevc ? kind <= 31 : (1...5).contains(kind) { hasSlice = true }
      if hevc ? (16...21).contains(kind) : kind == 5 { key = true }
      var count = UInt32(nal.count).bigEndian
      withUnsafeBytes(of: &count) { sample.append(contentsOf: $0) }
      sample.append(nal)
    }
    guard hasSlice else { return }
    if layer.status == .failed { lost() }
    if waiting && !key {
      lost()
      return
    }
    if format == nil { format = descriptionForSets() }
    guard let format, layer.isReadyForMoreMediaData else {
      lost()
      return
    }
    var block: CMBlockBuffer?
    let size = sample.count
    guard
      CMBlockBufferCreateWithMemoryBlock(
        allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: kCFAllocatorDefault,
        customBlockSource: nil, offsetToData: 0, dataLength: size, flags: 0, blockBufferOut: &block)
        == noErr, let block,
      sample.withUnsafeBytes({ buf in
        CMBlockBufferReplaceDataBytes(
          with: buf.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: size)
      }) == noErr
    else {
      lost()
      return
    }
    var buffer: CMSampleBuffer?
    var length = size
    var timing = CMSampleTimingInfo(
      duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
      decodeTimeStamp: .invalid)
    guard
      CMSampleBufferCreateReady(
        allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
        sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1,
        sampleSizeArray: &length, sampleBufferOut: &buffer) == noErr, let buffer
    else {
      lost()
      return
    }
    if let entries = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: true)
      as? [NSMutableDictionary]
    {
      entries.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
    }
    if waiting {
      let size = CMVideoFormatDescriptionGetPresentationDimensions(
        format, usePixelAspectRatio: true, useCleanAperture: true)
      if size.width > 0 && size.height > 0 { aspect = size.width / size.height }
    }
    waiting = false
    flushedForRecovery = false
    layer.enqueue(buffer)
  }
}
final class Display: UIView, UIKeyInput, UIGestureRecognizerDelegate {
  weak var session: Session?
  var fingers = [UITouch: Int](), last = [Int: TimeInterval]()
  var interactive = false
  var zoom = CameraZoom()
  var zoomReset = 0
  private var pinchCenter: CGPoint?
  private weak var cameraPinch: UIPinchGestureRecognizer?
  private weak var cameraPan: UIPanGestureRecognizer?
  private var layoutSize = CGSize.zero
  var owner = 0
  var streamOwner = 0
  private var canControl: Bool {
    guard let session else { return false }
    return interactive && session.picture && !session.cameraVideo && session.generation == owner
      && session.streamEpoch == streamOwner
  }
  override var canBecomeFirstResponder: Bool { canControl }
  var hasText: Bool { true }
  func insertText(_ text: String) {
    guard canControl else { return }
    if text == "\n" {
      session?.send("input.key", ["key": "enter"])
    } else {
      session?.send("input.text", ["text": text])
    }
  }
  func deleteBackward() { if canControl { session?.send("input.key", ["key": "delete"]) } }
  override var keyCommands: [UIKeyCommand]? {
    [
      UIKeyCommand.inputEscape, UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow,
      UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow, "\t",
    ].map { UIKeyCommand(input: $0, modifierFlags: [], action: #selector(special(_:))) }
  }
  @objc func special(_ command: UIKeyCommand) {
    guard canControl else { return }
    let keys = [
      UIKeyCommand.inputEscape: "back", UIKeyCommand.inputUpArrow: "up",
      UIKeyCommand.inputDownArrow: "down", UIKeyCommand.inputLeftArrow: "left",
      UIKeyCommand.inputRightArrow: "right", "\t": "tab",
    ]
    if let key = keys[command.input ?? ""] { session?.send("input.key", ["key": key]) }
  }
  override func layoutSubviews() {
    super.layoutSubviews()
    if layoutSize != bounds.size {
      layoutSize = bounds.size
      releaseAll()
      pinchCenter = nil
    }
    layoutVideo()
  }
  func layoutVideo() {
    guard let player = session?.player, player.layer.superlayer === layer else { return }
    let image = TouchMap.image(in: bounds, aspect: player.aspect)
    zoom.constrain(image: image, viewport: bounds)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    player.layer.bounds = CGRect(origin: .zero, size: bounds.size)
    player.layer.position = CGPoint(x: bounds.midX + zoom.offset.x, y: bounds.midY + zoom.offset.y)
    player.layer.setAffineTransform(CGAffineTransform(scaleX: zoom.scale, y: zoom.scale))
    CATransaction.commit()
  }
  @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
    guard gesture.state == .began || gesture.state == .changed,
      gesture.numberOfTouches == 2, let player = session?.player
    else {
      pinchCenter = nil
      return
    }
    let center = gesture.location(in: self)
    if gesture.state == .changed, let previous = pinchCenter {
      zoom.change(by: gesture.scale, from: previous, to: center,
        in: TouchMap.image(in: bounds, aspect: player.aspect))
      layoutVideo()
    }
    pinchCenter = center
    gesture.scale = 1
  }
  func addCameraGestures() {
    let pinch = UIPinchGestureRecognizer(target: self, action: #selector(Display.pinch(_:)))
    let pan = UIPanGestureRecognizer(target: self, action: #selector(Display.panZoom(_:)))
    pan.maximumNumberOfTouches = 1
    pinch.delegate = self
    pan.delegate = self
    addGestureRecognizer(pinch)
    addGestureRecognizer(pan)
    cameraPinch = pinch
    cameraPan = pan
  }
  override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    if gestureRecognizer === cameraPan && zoom.scale == 1 { return false }
    return super.gestureRecognizerShouldBegin(gestureRecognizer)
  }
  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer,
    shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
  ) -> Bool {
    (gestureRecognizer === cameraPan && otherGestureRecognizer === cameraPinch)
      || (gestureRecognizer === cameraPinch && otherGestureRecognizer === cameraPan)
  }
  @objc func panZoom(_ gesture: UIPanGestureRecognizer) {
    guard gesture.state == .changed else { return }
    let delta = gesture.translation(in: self)
    gesture.setTranslation(.zero, in: self)
    guard pinchCenter == nil, zoom.scale > 1, let player = session?.player else { return }
    zoom.change(by: 1, from: .zero, to: delta, in: TouchMap.image(in: bounds, aspect: player.aspect))
    layoutVideo()
  }
  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window == nil { releaseAll() }
  }
  func route(_ touches: Set<UITouch>, _ action: String) {
    guard canControl, let session else { return }
    if session.player.waiting {
      releaseAll()
      return
    }
    let area = TouchMap.image(in: bounds, aspect: session.player.aspect)
    guard area.width > 0, area.height > 0 else {
      releaseAll()
      return
    }
    for t in touches {
      guard let p = TouchMap.normalized(t.location(in: self), in: area, starting: action == "down")
      else { continue }
      if action == "down",
        let slot = (0..<10).first(where: { !fingers.values.contains($0) })
      {
        fingers[t] = slot
      }
      guard let id = fingers[t] else { continue }
      if action == "move",
        t.timestamp - (last[id] ?? 0)
          < max(0.016, Double(fingers.count) / 270)
      {
        continue
      }
      last[id] = t.timestamp
      session.send(
        "input.touch",
        [
          "action": action, "pointer": id, "x": p.x, "y": p.y,
        ])
      if action == "up" || action == "cancel" {
        fingers[t] = nil
        last[id] = nil
      }
    }
  }
  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    if let event, !event.buttonMask.isEmpty, !event.buttonMask.contains(.primary) { return }
    route(touches, "down")
  }
  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    route(touches, "move")
  }
  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { route(touches, "up") }
  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    route(touches, "cancel")
  }
  func releaseAll() {
    let held = Array(fingers.values)
    fingers.removeAll()
    last.removeAll()
    guard let session, session.generation == owner else { return }
    for id in held {
      session.send("input.touch", ["action": "cancel", "pointer": id, "x": 0, "y": 0])
    }
  }
  @objc func mouse(_ g: UITapGestureRecognizer) {
    guard canControl else { return }
    session?.send("input.key", ["key": g.buttonMaskRequired == .secondary ? "back" : "home"])
  }
  @objc func wheel(_ g: UIPanGestureRecognizer) {
    let d = g.translation(in: self)
    g.setTranslation(.zero, in: self)
    if canControl {
      session?.send("input.scroll", ["x": 0.5, "y": 0.5, "h": d.x / 45, "v": d.y / 45])
    }
  }
}
struct CanvasView: UIViewRepresentable {
  enum Mode { case preview, control, camera }
  let session: Session
  let mode: Mode
  var keyboard = false
  var zoomReset = 0
  func makeUIView(context: Context) -> Display {
    let view = Display()
    view.session = session
    view.owner = session.generation
    view.streamOwner = session.streamEpoch
    view.interactive = mode == .control
    view.backgroundColor = .black
    view.clipsToBounds = true
    view.isMultipleTouchEnabled = true
    if mode == .camera {
      view.addCameraGestures()
    } else if mode == .control {
      if session.picture { session.cancelScreenTouches = { [weak view] in view?.releaseAll() } }
      let scroll = UIPanGestureRecognizer(target: view, action: #selector(Display.wheel(_:)))
      scroll.allowedScrollTypesMask = .all
      scroll.allowedTouchTypes = []
      view.addGestureRecognizer(scroll)
    }
    if mode == .control && UserDefaults.standard.object(forKey: "mouse") as? Bool != false {
      for mask in [UIEvent.ButtonMask.secondary, UIEvent.ButtonMask(rawValue: 4)] {
        let tap = UITapGestureRecognizer(target: view, action: #selector(Display.mouse(_:)))
        tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        tap.buttonMaskRequired = mask
        view.addGestureRecognizer(tap)
      }
    }
    return view
  }
  func updateUIView(_ view: Display, context: Context) {
    if view.zoomReset != zoomReset {
      view.zoomReset = zoomReset
      view.zoom = CameraZoom()
    }
    if session.stream > 0, view.owner == session.generation, view.streamOwner == session.streamEpoch,
      session.picture == (mode != .preview)
    {
      if session.player.layer.superlayer !== view.layer { view.layer.addSublayer(session.player.layer) }
      view.layoutVideo()
    }
    if keyboard && !view.isFirstResponder { view.becomeFirstResponder() }
    if !keyboard && view.isFirstResponder { view.resignFirstResponder() }
  }
  static func dismantleUIView(_ view: Display, coordinator: ()) {
    view.releaseAll()
    if view.session?.player.layer.superlayer === view.layer {
      view.session?.player.layer.removeFromSuperlayer()
    }
  }
}
struct ScreenPreview: View {
  @EnvironmentObject var s: Session

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        if s.access.permits("screen.start") {
          Button {
            s.openScreenControl()
          } label: {
            ZStack(alignment: .bottomTrailing) {
              Color.black
              if s.stream > 0 && !s.picture {
                CanvasView(session: s, mode: .preview).id(s.streamEpoch)
                  .allowsHitTesting(false).accessibilityHidden(true)
              }
              if s.stream > 0 && !s.videoReady {
                ProgressView("Waiting for video…").tint(.white).foregroundStyle(.white)
                  .frame(maxWidth: .infinity, maxHeight: .infinity)
              }
              Label("Full screen", systemImage: "arrow.up.left.and.arrow.down.right")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                .padding(12).background(.black.opacity(0.72), in: Capsule()).padding(12)
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 16))
          }
          .buttonStyle(.plain)
          .disabled(s.stream == 0)
          .accessibilityLabel("Open live screen in full screen and control it")
          if s.openingVideo { ProgressView("Starting screen preview…") }
          if s.stream == 0 && !s.openingVideo {
            Button("Start screen preview", systemImage: "play.display") { s.play() }
              .buttonStyle(.borderedProminent)
          }
        } else {
          ContentUnavailableView("Connect over Wi-Fi", systemImage: "wifi", description:
            Text("Wi-Fi is required to view and control the car’s screen."))
          Button("Go to Cars", systemImage: "car.side") { s.page = .cars }
        }
      }.frame(maxWidth: 960).padding(16).frame(maxWidth: .infinity)
    }.task(id: s.generation) { if s.access.permits("screen.start") { s.play() } }
  }
}

struct FullScreenVideo: View {
  @EnvironmentObject var s: Session
  let camera: Bool
  @State private var keyboard = false
  @State private var hidden = false
  @State private var text = ""
  @State private var zoomReset = 0

  var body: some View {
    VStack(spacing: 12) {
      if !hidden {
        HStack {
          Button("Close", systemImage: "xmark") { s.closeFullScreen() }
          Spacer()
          Text(
            [s.formatLabel, s.stats].filter { !$0.isEmpty }
              .joined(separator: " · ")
          ).font(.caption.monospacedDigit()).lineLimit(2)
          Menu("Quality") {
              ForEach([0, 720, 1080, 1440, 1920], id: \.self) { q in
                Button(q == 0 ? "Automatic" : "\(q) px") {
                  var args: Row = ["stream": s.stream]
                  if q == 0 { args["quality"] = "auto" } else { args["maxSize"] = q }
                  s.send("stream.quality", args) { _ in }
                }
              }
          }
          if camera {
            Button("Reset zoom", systemImage: "1.magnifyingglass") { zoomReset += 1 }
              .labelStyle(.iconOnly)
          }
          Button("Hide controls", systemImage: "arrow.up.left.and.arrow.down.right") {
            keyboard = false
            hidden = true
          }.labelStyle(.iconOnly)
        }
      }
      ZStack {
        CanvasView(session: s, mode: camera ? .camera : .control, keyboard: keyboard, zoomReset: zoomReset)
          .id(s.streamEpoch)
        if !s.videoReady { ProgressView("Waiting for video…").allowsHitTesting(false) }
        if hidden {
          Button("Show controls", systemImage: "arrow.down.right.and.arrow.up.left") {
            hidden = false
          }.labelStyle(.iconOnly).padding().background(.ultraThinMaterial, in: Circle()).frame(
            maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
      }.frame(minHeight: 130)
      if !camera && !hidden {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack {
            ForEach(
              [
                "back", "home", "recents", "volume_down", "mute", "volume_up", "previous",
                "play_pause", "next", "up", "left", "center", "right", "down", "enter", "delete",
                "tab",
              ], id: \.self
            ) { key in
              Button(key.replacingOccurrences(of: "_", with: " ").capitalized) {
                s.send("input.key", ["key": key]) { _ in }
              }
            }
            Menu("Display") {
              Button("Wake") { s.send("screen.power", ["on": true]) { _ in } }
              Button("Turn off") { s.send("screen.power", ["on": false]) { _ in } }
            }
          }.buttonStyle(.bordered)
        }
        HStack {
          Button("Keyboard", systemImage: "keyboard") { keyboard.toggle() }.labelStyle(.iconOnly)
          TextField("Type or paste into the car", text: $text).textFieldStyle(.roundedBorder)
          Button("Send") {
            s.send("input.text", ["text": text]) { _ in }
            text = ""
          }.disabled(text.isEmpty || text.utf16.count > 2000)
        }
      }
    }.padding(hidden ? 0 : 16).background(Color.black.ignoresSafeArea())
  }
}
