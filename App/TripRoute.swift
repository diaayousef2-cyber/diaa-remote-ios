import Foundation
#if canImport(CoreFoundation)
  import CoreFoundation
#endif

struct TripRoute {
  struct Point: Equatable {
    let latitude: Double
    let longitude: Double
  }

  static let maxPoints = 384
  let segments: [[Point]]
  let start: Point
  let end: Point
  let center: Point
  let latitudeSpan: Double
  let longitudeSpan: Double

  init?(_ value: Any?) {
    guard let rows = value as? [[NSNumber]], (1...Self.maxPoints).contains(rows.count) else {
      return nil
    }
    var remaining = Self.maxPoints
    var segments = [[Point]]()
    for row in rows {
      guard row.count >= 2, row.count.isMultiple(of: 2), row.count / 2 <= remaining else {
        return nil
      }
      var points = [Point]()
      for i in stride(from: 0, to: row.count, by: 2) {
        guard let latitude = Self.coordinate(row[i], limit: 90_000_000),
          let longitude = Self.coordinate(row[i + 1], limit: 180_000_000)
        else { return nil }
        points.append(Point(latitude: latitude, longitude: longitude))
      }
      segments.append(points)
      remaining -= points.count
    }
    guard let start = segments.first?.first, let end = segments.last?.last else { return nil }
    self.segments = segments
    self.start = start
    self.end = end

    let points = segments.flatMap { $0 }
    let latitudes = points.map { min(85, max(-85, $0.latitude)) }
    let south = latitudes.min() ?? 0
    let north = latitudes.max() ?? 0
    let longitudes = points.map(\.longitude).sorted()
    // Frame the smaller longitude arc when the route crosses the date line.
    var west = longitudes[0]
    var gap = west + 360 - longitudes[longitudes.count - 1]
    for (left, right) in zip(longitudes, longitudes.dropFirst()) where right - left > gap {
      gap = right - left
      west = right
    }
    let midpoint = west + (360 - gap) / 2
    center = Point(latitude: (south + north) / 2, longitude: midpoint > 180 ? midpoint - 360 : midpoint)
    latitudeSpan = max(0.005, min(170, (north - south) * 1.25))
    longitudeSpan = max(0.005, min(360, (360 - gap) * 1.25))
  }

  private static func coordinate(_ value: NSNumber, limit: Double) -> Double? {
#if canImport(CoreFoundation)
    guard CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
#else
    let type = String(cString: value.objCType)
    guard type != "c", type != "B" else { return nil }
#endif
    let degrees = value.doubleValue
    guard degrees.isFinite, abs(degrees) <= limit, degrees.rounded(.towardZero) == degrees
    else { return nil }
    return degrees / 1_000_000
  }
}
