import SwiftUI

struct ControlSymbol: View {
  let icon: Row, color: String
  private final class Glyph: NSObject {
    let path: Path
    init(_ source: String) {
      var p = Path()
      for instruction in (try? SymbolPath.parse(source)) ?? [] {
        switch instruction {
        case .move(let v): p.move(to: v)
        case .line(let v): p.addLine(to: v)
        case .curve(let a, let b, let v): p.addCurve(to: v, control1: a, control2: b)
        case .quad(let a, let v): p.addQuadCurve(to: v, control: a)
        case .close: p.closeSubpath()
        }
      }
      path = p
    }
  }
  private static let cache: NSCache<NSString, Glyph> = {
    let cache = NSCache<NSString, Glyph>()
    cache.countLimit = 350
    return cache
  }()
  private func path(_ key: String) -> Path {
    let value = icon.str(key)
    guard !value.isEmpty else { return Path() }
    if let glyph = Self.cache.object(forKey: value as NSString) { return glyph.path }
    let glyph = Glyph(value)
    Self.cache.setObject(glyph, forKey: value as NSString)
    return glyph.path
  }
  var ink: Color {
    guard color.count == 7, color.first == "#", let rgb = Int(color.dropFirst(), radix: 16) else {
      return .diaa
    }
    return .adaptive(rgb, rgb)
  }
  var body: some View {
    if !icon.isEmpty {
      ZStack {
        if !icon.str("text").isEmpty {
          Text(icon.str("text")).font(.caption.bold()).minimumScaleFactor(0.6)
        } else {
          path("fill").fill(ink)
          path("stroke").stroke(
            ink, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
      }.foregroundStyle(ink).frame(width: 24, height: 24).clipped().accessibilityHidden(true)
    }
  }
}
