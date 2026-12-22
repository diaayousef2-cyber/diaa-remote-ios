import Foundation

#if canImport(CoreGraphics)
  import CoreGraphics
#endif

/// Where the picture is inside its view, and touches as fractions of it.
enum TouchMap {
  static func image(in bounds: CGRect, aspect: CGFloat) -> CGRect {
    guard bounds.width > 0, bounds.height > 0, aspect.isFinite, aspect > 0 else { return .zero }
    let w = min(bounds.width, bounds.height * aspect)
    let h = min(bounds.height, bounds.width / aspect)
    return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
  }

  static func normalized(_ p: CGPoint, in area: CGRect, starting: Bool) -> CGPoint? {
    guard area.width > 0, area.height > 0, p.x.isFinite, p.y.isFinite, !starting || area.contains(p)
    else { return nil }
    return CGPoint(
      x: min(1, max(0, (p.x - area.minX) / area.width)),
      y: min(1, max(0, (p.y - area.minY) / area.height)))
  }
}
