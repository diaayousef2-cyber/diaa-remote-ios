import SwiftUI
import UIKit

/// The car's screen: shows it, and in full screen passes fingers, pointer, wheel and keys on.
final class ScreenCanvas: UIView, PlayerHost, UIKeyInput {
  let player: Player
  weak var session: Session?
  var onTouch: (() -> Void)?
  var interactive = false {
    didSet {
      guard interactive != oldValue else { return }
      if interactive { takeKeys() } else { releaseAll() }
    }
  }
  /// The on-screen keyboard; hardware keys work without it.
  var softKeyboard = false {
    didSet {
      guard softKeyboard != oldValue else { return }
      takeKeys()
      reloadInputViews()
    }
  }

  var hostLayer: CALayer { layer }

  private struct Finger {
    let slot: Int
    var at: CGPoint
    var moved = false
  }
  private var fingers = [ObjectIdentifier: Finger]()
  private var ticker: CADisplayLink?
  private var lastFlush: TimeInterval = 0
  private var wheel = CGPoint.zero
  private var lastWheel: TimeInterval = 0
  private var laidOut = CGSize.zero
  private let noKeyboard = UIView()

  init(player: Player, session: Session, control: Bool) {
    self.player = player
    self.session = session
    super.init(frame: .zero)
    backgroundColor = .black
    clipsToBounds = true
    isMultipleTouchEnabled = control
    isUserInteractionEnabled = control
    if control { addPointer() }
  }

  required init?(coder: NSCoder) { nil }

  func layoutPlayer() {
    guard player.layer.superlayer === layer else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    player.layer.frame = bounds
    CATransaction.commit()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if laidOut != bounds.size {
      laidOut = bounds.size
      releaseAll()
    }
    layoutPlayer()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window == nil {
      releaseAll()
    } else if interactive {
      takeKeys()
    }
  }

  // MARK: Fingers

  private var area: CGRect { TouchMap.image(in: bounds, aspect: player.picture.aspect) }
  private var live: Bool { interactive && player.picture.showing }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    onTouch?()
    guard live else { return }
    if let event, !event.buttonMask.isEmpty, !event.buttonMask.contains(.primary) { return }
    let area = area
    for touch in touches {
      let used = Set(fingers.values.map(\.slot))
      guard let slot = (0..<10).first(where: { !used.contains($0) }),
        let point = TouchMap.normalized(touch.location(in: self), in: area, starting: true)
      else { continue }
      fingers[ObjectIdentifier(touch)] = Finger(slot: slot, at: point)
      send("down", slot, point)
    }
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard !fingers.isEmpty else { return }
    let area = area
    for touch in touches {
      let id = ObjectIdentifier(touch)
      guard var finger = fingers[id],
        let point = TouchMap.normalized(touch.location(in: self), in: area, starting: false),
        point != finger.at
      else { continue }
      finger.at = point
      finger.moved = true
      fingers[id] = finger
    }
    flush()
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches, "up") }
  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    lift(touches, "cancel")
  }

  private func lift(_ touches: Set<UITouch>, _ action: String) {
    let area = area
    for touch in touches {
      guard let finger = fingers.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
      let point = TouchMap.normalized(touch.location(in: self), in: area, starting: false)
      send(action, finger.slot, point ?? finger.at)
    }
    if fingers.isEmpty { stopTicker() }
  }

  func releaseAll() {
    let held = Array(fingers.values)
    fingers.removeAll()
    stopTicker()
    for finger in held { send("cancel", finger.slot, finger.at) }
  }

  /// Newest place of every moved finger, at most 60 times a second and 270 moves a second in all.
  /// What has to wait goes out with the next tick, so the last place is never lost.
  @objc private func flush() {
    let now = CACurrentMediaTime()
    let gap = max(1.0 / 62, Double(fingers.count) / 270)
    guard now - lastFlush >= gap else {
      startTicker()
      return
    }
    let moved = fingers.filter { $0.value.moved }
    for (id, finger) in moved {
      send("move", finger.slot, finger.at)
      fingers[id]?.moved = false
    }
    if moved.isEmpty { stopTicker() } else { lastFlush = now }
  }

  private func startTicker() {
    guard ticker == nil else { return }
    let link = CADisplayLink(target: self, selector: #selector(flush))
    link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
    link.add(to: .main, forMode: .common)
    ticker = link
  }

  private func stopTicker() {
    ticker?.invalidate()
    ticker = nil
  }

  private func send(_ action: String, _ slot: Int, _ point: CGPoint) {
    let x = (Double(point.x) * 10000).rounded() / 10000
    let y = (Double(point.y) * 10000).rounded() / 10000
    session?.send("input.touch", ["action": action, "pointer": slot, "x": x, "y": y])
  }

  // MARK: Pointer

  private func addPointer() {
    let scroll = UIPanGestureRecognizer(target: self, action: #selector(scrolled(_:)))
    scroll.allowedScrollTypesMask = .all
    scroll.allowedTouchTypes = []
    addGestureRecognizer(scroll)
    guard UserDefaults.standard.object(forKey: Pref.mouse) as? Bool != false else { return }
    for mask in [UIEvent.ButtonMask.secondary, UIEvent.ButtonMask.button(3)] {
      let tap = UITapGestureRecognizer(target: self, action: #selector(clicked(_:)))
      tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
      tap.buttonMaskRequired = mask
      addGestureRecognizer(tap)
    }
  }

  @objc private func clicked(_ tap: UITapGestureRecognizer) {
    guard live else { return }
    key(tap.buttonMaskRequired == .secondary ? "back" : "home")
  }

  @objc private func scrolled(_ pan: UIPanGestureRecognizer) {
    let delta = pan.translation(in: self)
    pan.setTranslation(.zero, in: self)
    guard live else { return }
    if pan.state == .began { wheel = .zero }
    wheel.x += delta.x / 45
    wheel.y += delta.y / 45
    let now = CACurrentMediaTime()
    let done = pan.state == .ended || pan.state == .cancelled
    guard done || now - lastWheel >= 1.0 / 60, wheel != .zero,
      let point = TouchMap.normalized(pan.location(in: self), in: area, starting: false)
    else { return }
    lastWheel = now
    let turn: Row = [
      "x": Double(point.x), "y": Double(point.y), "h": Double(wheel.x), "v": Double(wheel.y),
    ]
    session?.send("input.scroll", turn)
    wheel = .zero
  }

  // MARK: Keys

  private func key(_ name: String) { session?.send("input.key", ["key": name]) }

  private func takeKeys() {
    if window != nil && interactive && !isFirstResponder { _ = becomeFirstResponder() }
  }

  override var canBecomeFirstResponder: Bool { interactive }
  override var inputView: UIView? { softKeyboard ? nil : noKeyboard }
  var hasText: Bool { true }
  var autocorrectionType: UITextAutocorrectionType = .no
  var autocapitalizationType: UITextAutocapitalizationType = .none
  var spellCheckingType: UITextSpellCheckingType = .no
  var smartQuotesType: UITextSmartQuotesType = .no
  var smartDashesType: UITextSmartDashesType = .no

  func insertText(_ text: String) {
    guard interactive else { return }
    if text == "\n" { key("enter") } else { Self.type(text, session) }
  }

  func deleteBackward() { if interactive { key("delete") } }

  /// The car takes up to 2000 characters at a time.
  static func type(_ text: String, _ session: Session?) {
    var piece = ""
    var length = 0
    for character in text {
      let more = String(character).utf16.count
      if length + more > 1900 && length > 0 {
        session?.send("input.text", ["text": piece])
        piece = ""
        length = 0
      }
      piece.append(character)
      length += more
    }
    if !piece.isEmpty { session?.send("input.text", ["text": piece]) }
  }

  private static let special: [String: String] = [
    UIKeyCommand.inputEscape: "back", UIKeyCommand.inputUpArrow: "up",
    UIKeyCommand.inputDownArrow: "down", UIKeyCommand.inputLeftArrow: "left",
    UIKeyCommand.inputRightArrow: "right", "\t": "tab",
  ]

  override var keyCommands: [UIKeyCommand]? {
    Self.special.keys.map { input in
      let command = UIKeyCommand(input: input, modifierFlags: [], action: #selector(pressed(_:)))
      command.wantsPriorityOverSystemBehavior = true
      return command
    }
  }

  @objc private func pressed(_ command: UIKeyCommand) {
    guard interactive, let name = Self.special[command.input ?? ""] else { return }
    key(name)
  }

  override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
    if action == #selector(paste(_:)) { return interactive && UIPasteboard.general.hasStrings }
    return super.canPerformAction(action, withSender: sender)
  }

  override func paste(_ sender: Any?) {
    if let text = UIPasteboard.general.string { Self.type(text, session) }
  }
}

struct ScreenCanvasView: UIViewRepresentable {
  let player: Player
  let session: Session
  var control = false
  var interactive = false
  var keyboard = false
  var onTouch: (() -> Void)?

  func makeUIView(context: Context) -> ScreenCanvas {
    let view = ScreenCanvas(player: player, session: session, control: control)
    player.attach(view)
    return view
  }

  func updateUIView(_ view: ScreenCanvas, context: Context) {
    view.onTouch = onTouch
    view.interactive = control && interactive
    view.softKeyboard = keyboard
  }

  static func dismantleUIView(_ view: ScreenCanvas, coordinator: ()) {
    view.interactive = false
    view.resignFirstResponder()
    view.player.detach(view)
  }
}
