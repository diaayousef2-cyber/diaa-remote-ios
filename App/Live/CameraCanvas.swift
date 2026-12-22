import SwiftUI
import UIKit

/// A camera picture with the system's own zoom: pinch, inertia, elastic edges, double tap.
/// Not zoomed, a sideways drag is reported for the switch to the next camera.
final class CameraCanvas: UIScrollView, PlayerHost, UIScrollViewDelegate {
  let player: Player
  var onDrag: ((_ offset: CGFloat, _ velocity: CGFloat, _ ended: Bool) -> Void)?
  var onTap: (() -> Void)?
  var onZoom: ((Bool) -> Void)?

  private let picture = UIView()
  private let side = UIPanGestureRecognizer()
  private var fitted = CGRect.zero
  private var zoomed = false

  var hostLayer: CALayer { picture.layer }

  init(player: Player) {
    self.player = player
    super.init(frame: .zero)
    backgroundColor = .clear
    delegate = self
    minimumZoomScale = 1
    maximumZoomScale = 6
    showsHorizontalScrollIndicator = false
    showsVerticalScrollIndicator = false
    contentInsetAdjustmentBehavior = .never
    decelerationRate = .fast
    addSubview(picture)

    side.addTarget(self, action: #selector(dragged(_:)))
    side.maximumNumberOfTouches = 1
    addGestureRecognizer(side)

    let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
    double.numberOfTapsRequired = 2
    addGestureRecognizer(double)
    let single = UITapGestureRecognizer(target: self, action: #selector(tapped))
    single.require(toFail: double)
    addGestureRecognizer(single)
    isAccessibilityElement = true
    accessibilityTraits = .image
  }

  required init?(coder: NSCoder) { nil }

  override func layoutSubviews() {
    super.layoutSubviews()
    layoutPlayer()
  }

  func layoutPlayer() {
    let whole = CGRect(origin: .zero, size: bounds.size)
    let area = TouchMap.image(in: whole, aspect: player.picture.aspect)
    if area != fitted {
      fitted = area
      if zoomScale != 1 { zoomScale = 1 }
      picture.frame = CGRect(origin: .zero, size: area.size)
      contentSize = area.size
      center()
      contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
    }
    guard player.layer.superlayer === picture.layer else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    player.layer.frame = picture.bounds
    CATransaction.commit()
  }

  private func center() {
    let x = max(0, (bounds.width - contentSize.width) / 2)
    let y = max(0, (bounds.height - contentSize.height) / 2)
    let inset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    if contentInset != inset { contentInset = inset }
  }

  func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

  func scrollViewDidZoom(_ scrollView: UIScrollView) {
    center()
    let now = zoomScale > 1.01
    guard now != zoomed else { return }
    zoomed = now
    onZoom?(now)
  }

  func resetZoom() { setZoomScale(1, animated: !UIAccessibility.isReduceMotionEnabled) }

  @objc private func tapped() { onTap?() }

  @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
    if zoomScale > 1.01 {
      resetZoom()
      return
    }
    let point = tap.location(in: picture)
    let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
    let origin = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
    zoom(to: CGRect(origin: origin, size: size), animated: !UIAccessibility.isReduceMotionEnabled)
  }

  override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
    if gesture === side {
      let speed = side.velocity(in: self)
      return zoomScale <= 1.01 && abs(speed.x) > abs(speed.y)
    }
    if gesture === panGestureRecognizer { return zoomScale > 1.01 }
    return super.gestureRecognizerShouldBegin(gesture)
  }

  @objc private func dragged(_ pan: UIPanGestureRecognizer) {
    let cancelled = pan.state == .cancelled || pan.state == .failed
    let ended = cancelled || pan.state == .ended
    let offset = cancelled ? 0 : pan.translation(in: window).x
    let speed = cancelled ? 0 : pan.velocity(in: window).x
    onDrag?(offset, speed, ended)
  }
}

struct CameraCanvasView: UIViewRepresentable {
  let player: Player
  let label: String
  var reset = 0
  var onDrag: ((CGFloat, CGFloat, Bool) -> Void)?
  var onTap: (() -> Void)?
  var onZoom: ((Bool) -> Void)?

  final class Coordinator { var reset = 0 }
  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIView(context: Context) -> CameraCanvas {
    let view = CameraCanvas(player: player)
    context.coordinator.reset = reset
    player.attach(view)
    return view
  }

  func updateUIView(_ view: CameraCanvas, context: Context) {
    view.onDrag = onDrag
    view.onTap = onTap
    view.onZoom = onZoom
    view.accessibilityLabel = label
    if context.coordinator.reset != reset {
      context.coordinator.reset = reset
      view.resetZoom()
    }
  }

  static func dismantleUIView(_ view: CameraCanvas, coordinator: Coordinator) {
    view.player.detach(view)
  }
}
