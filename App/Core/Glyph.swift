import Foundation

#if canImport(CoreGraphics)
  import CoreGraphics
#endif

enum Segment: Equatable {
  case move(CGPoint)
  case line(CGPoint)
  case curve(CGPoint, CGPoint, CGPoint)
  case quad(CGPoint, CGPoint)
  case close
}
/// An icon ready to draw on a 24 × 24 grid.
enum Glyph: Equatable {
  case path(stroke: [Segment], fill: [Segment])
  case text(String)

  init?(_ icon: Row) {
    let text = icon.str("text")
    if !text.isEmpty {
      self = .text(text)
      return
    }
    let stroke = (try? SymbolPath.parse(icon.str("stroke"))) ?? []
    let fill = (try? SymbolPath.parse(icon.str("fill"))) ?? []
    guard !stroke.isEmpty || !fill.isEmpty else { return nil }
    self = .path(stroke: stroke, fill: fill)
  }
}

/// SVG path data as segments.
enum SymbolPath {
  static func parse(_ text: String) throws -> [Segment] {
    guard text.utf8.count <= 8000 else { throw WireError.tooLong }
    let scan = Scanner(string: text)
    scan.locale = Locale(identifier: "en_US_POSIX")
    scan.charactersToBeSkipped = CharacterSet.whitespacesAndNewlines.union(
      CharacterSet(charactersIn: ","))
    let commands = CharacterSet(charactersIn: "MmLlHhVvCcSsQqTtAaZz")
    var out = [Segment]()
    var point = CGPoint.zero
    var start = CGPoint.zero
    var control = CGPoint.zero
    var cmd = ""
    var previous = ""
    func number() throws -> CGFloat {
      guard let value = scan.scanDouble(), value.isFinite, abs(value) <= 100000 else {
        throw WireError.invalid
      }
      return CGFloat(value)
    }
    while !scan.isAtEnd {
      if let command = scan.scanCharacters(from: commands) {
        if command.count > 1 {
          // Closed contours are often immediately followed by another move.
          guard command.count == 2, command.first?.uppercased() == "Z", !out.isEmpty else {
            throw WireError.invalid
          }
          point = start
          out.append(.close)
          previous = "Z"
        }
        cmd = String(command.suffix(1))
      }
      let kind = cmd.uppercased()
      guard !out.isEmpty || kind == "M" else { throw WireError.invalid }
      let origin = cmd == kind ? CGPoint.zero : point
      func pair() throws -> CGPoint { try CGPoint(x: origin.x + number(), y: origin.y + number()) }
      let reflected = CGPoint(x: 2 * point.x - control.x, y: 2 * point.y - control.y)
      switch kind {
      case "M":
        point = try pair()
        out.append(.move(point))
        start = point
        cmd = cmd == "M" ? "L" : "l"
      case "L":
        point = try pair()
        out.append(.line(point))
      case "H":
        point.x = try origin.x + number()
        out.append(.line(point))
      case "V":
        point.y = try origin.y + number()
        out.append(.line(point))
      case "C", "S":
        let first = kind == "C" ? try pair() : ["C", "S"].contains(previous) ? reflected : point
        control = try pair()
        point = try pair()
        out.append(.curve(first, control, point))
      case "Q", "T":
        control = kind == "Q" ? try pair() : ["Q", "T"].contains(previous) ? reflected : point
        point = try pair()
        out.append(.quad(control, point))
      case "A":
        let rx = try number()
        let ry = try number()
        let angle = try number()
        let large = try number()
        let sweep = try number()
        let end = try pair()
        guard [0, 1].contains(large), [0, 1].contains(sweep) else { throw WireError.invalid }
        out += arc(point, end, abs(rx), abs(ry), angle, large == 1, sweep == 1)
        point = end
      case "Z":
        out.append(.close)
        point = start
        cmd = ""
      default: throw WireError.invalid
      }
      previous = kind
    }
    return out
  }
  private static func arc(
    _ p: CGPoint, _ q: CGPoint, _ a: CGFloat, _ b: CGFloat, _ degrees: CGFloat, _ large: Bool,
    _ sweep: Bool
  ) -> [Segment] {
    guard p != q, a > 0.00001, b > 0.00001 else { return [.line(q)] }
    let angle = degrees * .pi / 180
    let c = cos(angle)
    let s = sin(angle)
    let dx = (p.x - q.x) / 2
    let dy = (p.y - q.y) / 2
    let x = c * dx + s * dy
    let y = c * dy - s * dx
    let scale = max(1, hypot(x / a, y / b))
    let rx = a * scale
    let ry = b * scale
    let u = x / rx
    let v = y / ry
    let length = u * u + v * v
    guard length > 0.000000000000001 else { return [.line(q)] }
    let k = (large == sweep ? -1.0 : 1.0) * sqrt(max(0, (1 - length) / length))
    let cx = k * v
    let cy = -k * u
    let center = CGPoint(
      x: (p.x + q.x) / 2 + c * rx * cx - s * ry * cy, y: (p.y + q.y) / 2 + s * rx * cx + c * ry * cy
    )
    var t = atan2(v - cy, u - cx)
    var delta = atan2(-v - cy, -u - cx) - t
    if sweep && delta < 0 { delta += 2 * .pi }
    if !sweep && delta > 0 { delta -= 2 * .pi }
    let count = max(1, Int(ceil(abs(delta) / (.pi / 2))))
    let step = delta / CGFloat(count)
    let h = 4 * tan(step / 4) / 3
    func at(_ t: CGFloat, _ offset: CGFloat) -> CGPoint {
      let dx = rx * (cos(t) - offset * sin(t))
      let dy = ry * (sin(t) + offset * cos(t))
      return CGPoint(x: center.x + c * dx - s * dy, y: center.y + s * dx + c * dy)
    }
    var segments = [Segment]()
    for i in 0..<count {
      segments.append(.curve(at(t, h), at(t + step, -h), i == count - 1 ? q : at(t + step, 0)))
      t += step
    }
    return segments
  }
}
