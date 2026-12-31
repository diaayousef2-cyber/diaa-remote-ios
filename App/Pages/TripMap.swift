import MapKit
import SwiftUI

/// The shades of a way, from little to much.
enum TripTint {
  static func colors(_ shade: TripTrack.Shade) -> [Color] {
    switch shade {
    case .speed: return [Color(rgb: 0x3E8EF7), Color(rgb: 0x23B5A8), Color(rgb: 0x3FBF5C), Color(rgb: 0xF2A51E), Color(rgb: 0xE5484D)]
    case .use: return [Color(rgb: 0x23B26B), Color(rgb: 0x8FBF2F), Color(rgb: 0xF2B51E), Color(rgb: 0xF2801E), Color(rgb: 0xE5484D)]
    case .height: return [Color(rgb: 0x2FA7A0), Color(rgb: 0x5BB85C), Color(rgb: 0xC9A227), Color(rgb: 0xB9652A), Color(rgb: 0x8A5BC9)]
    }
  }

  private static func parts(_ shade: TripTrack.Shade) -> [(CGFloat, CGFloat, CGFloat)] {
    colors(shade).map { color in
      var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
      UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
      return (r, g, b)
    }
  }

  /// The colour of every moment; grey where nothing is known.
  static func line(_ tones: [Double?], _ shade: TripTrack.Shade) -> [UIColor] {
    let stops = parts(shade)
    return tones.map { tone in
      guard let tone else { return UIColor(red: 0.55, green: 0.6, blue: 0.63, alpha: 1) }
      let at = CGFloat(tone) * CGFloat(stops.count - 1), i = min(stops.count - 2, Int(at)), f = at - CGFloat(i)
      let (a, b) = (stops[i], stops[i + 1])
      return UIColor(red: a.0 + (b.0 - a.0) * f, green: a.1 + (b.1 - a.1) * f, blue: a.2 + (b.2 - a.2) * f, alpha: 1)
    }
  }
}

/// The trip on a map. The way is drawn once per colouring; while the car moves along it only its mark moves.
struct TripMap: UIViewRepresentable {
  let track: TripTrack?
  let route: TripRoute?
  let shade: TripTrack.Shade
  /// Where the car is, 0 to 1; nil hides it.
  let part: Double?
  var follow = false
  var live = false
  /// Metres a second of the replay: the faster, the higher the map is followed from.
  var pace = 0.0
  /// More room at the bottom for what lies over the map.
  var bottom: CGFloat = 40

  final class Mark: NSObject, MKAnnotation {
    enum Kind { case start, finish, car, stop, charge, refuel }
    let kind: Kind
    @objc dynamic var coordinate: CLLocationCoordinate2D
    init(_ kind: Kind, _ at: CLLocationCoordinate2D) {
      self.kind = kind
      coordinate = at
    }
  }
  /// Tells when it has a size: only then can the whole way be brought into view.
  final class SizedMap: MKMapView {
    var sized: (() -> Void)?
    private var last = CGSize.zero
    override func layoutSubviews() {
      super.layoutSubviews()
      guard bounds.size != last else { return }
      last = bounds.size
      sized?()
    }
  }
  final class Halo: MKPolyline {}
  final class Way: MKPolyline {
    var colors = [UIColor]()
    /// Which moments of the trip it covers.
    var moments = 0..<0
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIView(context: Context) -> MKMapView {
    let map = SizedMap()
    map.sized = { [weak map, weak coordinator = context.coordinator] in if let map { coordinator?.frameAgain(map) } }
    map.delegate = context.coordinator
    map.pointOfInterestFilter = .excludingAll
    map.preferredConfiguration = MKStandardMapConfiguration(emphasisStyle: .muted)
    map.isPitchEnabled = false
    map.showsCompass = false
    map.isAccessibilityElement = true
    map.accessibilityLabel = "Map of the trip"
    return map
  }

  func updateUIView(_ map: MKMapView, context: Context) { context.coordinator.show(self, on: map) }

  static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) {
    map.delegate = nil
    map.removeOverlays(map.overlays)
    map.removeAnnotations(map.annotations)
  }

  final class Coordinator: NSObject, MKMapViewDelegate {
    private var drawn = ""
    private var shade = TripTrack.Shade.speed
    private var framed = false
    private var car: Mark?
    private var heading = 0.0
    private var following = false
    private var bottom: CGFloat = 40

    /// It has its size now, or another one after the device was turned.
    func frameAgain(_ map: MKMapView) { if !following { frame(map, animated: false) } }

    func show(_ trip: TripMap, on map: MKMapView) {
      bottom = trip.bottom
      let name = "\(trip.track?.count ?? -1) \(trip.track?.trip ?? 0) \(trip.route == nil)"
      if name != drawn {
        drawn = name
        shade = trip.shade
        draw(trip, on: map)
      } else if trip.shade != shade, let track = trip.track {
        shade = trip.shade
        recolour(track, on: map)
      }
      if !framed { frame(map, animated: false) }
      place(trip, on: map)
      if trip.follow != following {
        following = trip.follow
        if !following { frame(map, animated: true) }
      }
    }

    /// The same way in other colours: it stays on the map meanwhile.
    private func recolour(_ track: TripTrack, on map: MKMapView) {
      let colors = TripTint.line(track.tones(shade), shade)
      for case let way as Way in map.overlays where !way.moments.isEmpty {
        way.colors = Array(colors[way.moments])
        guard let line = map.renderer(for: way) as? MKGradientPolylineRenderer else { continue }
        line.setColors(way.colors, locations: Self.places(way))
        line.setNeedsDisplay()
      }
    }

    private static func places(_ way: Way) -> [CGFloat] { (0..<way.pointCount).map { way.location(atPointIndex: $0) } }

    private func draw(_ trip: TripMap, on map: MKMapView) {
      map.removeOverlays(map.overlays)
      map.removeAnnotations(map.annotations)
      car = nil
      var ends: (CLLocationCoordinate2D, CLLocationCoordinate2D)?
      if let track = trip.track, !track.lines.isEmpty {
        let colors = TripTint.line(track.tones(trip.shade), trip.shade)
        for line in track.lines {
          let points = line.map { CLLocationCoordinate2D(latitude: track.lat[$0] ?? 0, longitude: track.lon[$0] ?? 0) }
          let way = Way(coordinates: points, count: points.count)
          way.colors = Array(colors[line])
          way.moments = line
          map.addOverlay(Halo(coordinates: points, count: points.count), level: .aboveRoads)
          map.addOverlay(way, level: .aboveRoads)
          ends = (ends?.0 ?? points[0], points[points.count - 1])
        }
        for event in track.events {
          guard let lat = event.lat, let lon = event.lon, !event.before else { continue }
          map.addAnnotation(Mark(event.kind == .stop ? .stop : event.kind == .charge ? .charge : .refuel, CLLocationCoordinate2D(latitude: lat, longitude: lon)))
        }
      } else if let route = trip.route {
        for segment in route.segments where segment.count > 1 {
          let points = segment.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
          map.addOverlay(Halo(coordinates: points, count: points.count), level: .aboveRoads)
          map.addOverlay(Way(coordinates: points, count: points.count), level: .aboveRoads)
        }
        ends = (
          CLLocationCoordinate2D(latitude: route.start.latitude, longitude: route.start.longitude),
          CLLocationCoordinate2D(latitude: route.end.latitude, longitude: route.end.longitude)
        )
      }
      if let ends {
        map.addAnnotation(Mark(.start, ends.0))
        if !trip.live { map.addAnnotation(Mark(.finish, ends.1)) }
      }
    }

    private func frame(_ map: MKMapView, animated: Bool) {
      guard map.bounds.width > 60, map.bounds.height > 60 else { return }
      var box = MKMapRect.null
      for overlay in map.overlays { box = box.union(overlay.boundingMapRect) }
      guard !box.isNull else { return }
      framed = true
      let least = 400 * MKMapPointsPerMeterAtLatitude(MKMapPoint(x: box.midX, y: box.midY).coordinate.latitude)
      if box.width < least && box.height < least { box = box.insetBy(dx: (box.width - least) / 2, dy: (box.height - least) / 2) }
      map.setVisibleMapRect(box, edgePadding: UIEdgeInsets(top: 48, left: 40, bottom: bottom, right: 40), animated: animated && !UIAccessibility.isReduceMotionEnabled)
    }

    private func place(_ trip: TripMap, on map: MKMapView) {
      guard let part = trip.part, let at = trip.track?.position(at: part) else {
        if let car { map.removeAnnotation(car) }
        car = nil
        return
      }
      let point = CLLocationCoordinate2D(latitude: at.lat, longitude: at.lon)
      if let car {
        car.coordinate = point
      } else {
        let mark = Mark(.car, point)
        car = mark
        map.addAnnotation(mark)
      }
      heading = at.heading
      if let car, let view = map.view(for: car) { turn(view, map) }
      if trip.follow {
        if following {
          map.setCenter(point, animated: false)
        } else {
          map.setCamera(MKMapCamera(lookingAtCenter: point, fromDistance: min(30_000, max(2500, trip.pace * 3.5)), pitch: 0, heading: 0), animated: false)
        }
      }
    }

    private func turn(_ view: MKAnnotationView, _ map: MKMapView) {
      view.transform = CGAffineTransform(rotationAngle: CGFloat((heading - map.camera.heading) * .pi / 180))
    }

    func mapView(_ map: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
      if let halo = overlay as? Halo {
        let line = MKPolylineRenderer(polyline: halo)
        line.strokeColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.05, alpha: 0.8) : UIColor(white: 1, alpha: 0.95) }
        line.lineWidth = 9
        line.lineCap = .round
        line.lineJoin = .round
        return line
      }
      guard let way = overlay as? Way else { return MKOverlayRenderer(overlay: overlay) }
      let line: MKOverlayPathRenderer
      if way.colors.count == way.pointCount, way.pointCount > 1 {
        let many = MKGradientPolylineRenderer(polyline: way)
        many.setColors(way.colors, locations: Self.places(way))
        line = many
      } else {
        let one = MKPolylineRenderer(polyline: way)
        one.strokeColor = UIColor(Color.dAccent)
        line = one
      }
      line.lineWidth = 5
      line.lineCap = .round
      line.lineJoin = .round
      return line
    }

    func mapView(_ map: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
      guard let mark = annotation as? Mark else { return nil }
      let name = "\(mark.kind)"
      let view = map.dequeueReusableAnnotationView(withIdentifier: name) ?? MKAnnotationView(annotation: annotation, reuseIdentifier: name)
      view.annotation = annotation
      view.transform = .identity
      view.image = Self.picture(mark.kind)
      view.zPriority = mark.kind == .car ? .max : .defaultUnselected
      view.displayPriority = mark.kind == .stop ? .defaultLow : .required
      view.collisionMode = .circle
      view.isAccessibilityElement = false
      if mark.kind == .car { turn(view, map) }
      return view
    }

    private static func picture(_ kind: Mark.Kind) -> UIImage {
      let (symbol, tint, size): (String, UIColor, CGFloat) =
        switch kind {
        case .start: ("", UIColor(Color.dSuccess), 18)
        case .finish: ("flag.checkered", UIColor(Color(rgb: 0x2F7FD0)), 28)
        case .car: ("location.north.fill", UIColor(Color(rgb: 0x138F7C)), 34)
        case .stop: ("parkingsign", UIColor(Color(rgb: 0x5D7480)), 20)
        case .charge: ("bolt.fill", UIColor(Color(rgb: 0x25935A)), 24)
        case .refuel: ("fuelpump.fill", UIColor(Color(rgb: 0xE06A0A)), 24)
        }
      return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
        let circle = CGRect(x: 1.5, y: 1.5, width: size - 3, height: size - 3)
        tint.setFill()
        UIBezierPath(ovalIn: circle).fill()
        UIColor.white.setStroke()
        let ring = UIBezierPath(ovalIn: circle)
        ring.lineWidth = 2.5
        ring.stroke()
        guard !symbol.isEmpty, let icon = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.42, weight: .bold))?.withTintColor(.white, renderingMode: .alwaysOriginal)
        else { return }
        icon.draw(at: CGPoint(x: (size - icon.size.width) / 2, y: (size - icon.size.height) / 2))
      }
    }
  }
}
