import SwiftUI

/// The car's own icons (24 × 24 path data), parsed by the panel once and kept here as SwiftUI paths.
final class GlyphPaths {
  let source: Glyph
  let stroke: Path
  let fill: Path
  let text: String?

  init(_ glyph: Glyph) {
    source = glyph
    switch glyph {
    case .path(let strokes, let fills):
      stroke = Self.path(strokes)
      fill = Self.path(fills)
      text = nil
    case .text(let words):
      stroke = Path()
      fill = Path()
      text = words
    }
  }

  private static func path(_ segments: [Segment]) -> Path {
    var p = Path()
    for segment in segments {
      switch segment {
      case .move(let to): p.move(to: to)
      case .line(let to): p.addLine(to: to)
      case .curve(let a, let b, let to): p.addCurve(to: to, control1: a, control2: b)
      case .quad(let a, let to): p.addQuadCurve(to: to, control: a)
      case .close: p.closeSubpath()
      }
    }
    return p
  }

  private static var known: [ObjectIdentifier: [String: GlyphPaths]] = [:]

  static func find(_ key: String, in panel: Panel) -> GlyphPaths? {
    guard !key.isEmpty, let glyph = panel.symbol(key) else { return nil }
    let owner = ObjectIdentifier(panel)
    if let kept = known[owner]?[key], kept.source == glyph { return kept }
    let made = GlyphPaths(glyph)
    known[owner, default: [:]][key] = made
    return made
  }
}

private struct ScaledPath: Shape {
  let source: Path
  func path(in rect: CGRect) -> Path {
    let k: CGFloat = min(rect.width, rect.height) / 24
    let move = CGAffineTransform(
      translationX: rect.midX - 12 * k, y: rect.midY - 12 * k)
    return source.applying(move.scaledBy(x: k, y: k))
  }
}

struct GlyphView: View {
  let panel: Panel
  let key: String
  var tint: Color = .dAccent
  var size: CGFloat = 24

  var body: some View {
    let glyph: GlyphPaths? = GlyphPaths.find(key, in: panel)
    ZStack {
      if let glyph {
        if let text = glyph.text {
          Text(text).font(.system(size: size * 0.6, weight: .bold)).minimumScaleFactor(0.5).lineLimit(1)
        } else {
          ScaledPath(source: glyph.fill).fill()
          ScaledPath(source: glyph.stroke)
            .stroke(style: StrokeStyle(lineWidth: size / 12, lineCap: .round, lineJoin: .round))
        }
      } else {
        Image(systemName: "circle.dashed").font(.system(size: size * 0.8))
      }
    }
    .foregroundStyle(tint)
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

/// The icon in its round seat; morphs when the state changes. `lit` fills the seat.
struct GlyphBadge: View {
  let panel: Panel
  let key: String
  let tint: Color
  let lit: Bool
  var size: CGFloat = 42

  var body: some View {
    ZStack {
      Circle().fill(lit ? tint : tint.opacity(0.15))
      GlyphView(panel: panel, key: key, tint: lit ? .dSurface : tint, size: size * 0.54)
        .id(key)
        .transition(.dMorph)
    }
    .frame(width: size, height: size)
    .animation(.dBouncy, value: key)
    .animation(.dSmooth, value: lit)
  }
}
