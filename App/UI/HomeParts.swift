import MapKit
import SwiftUI

// Small pictures the widgets of Home are made of.

struct HeroState: View {
  let pose: CarPose
  let known: Bool
  /// Whether every door was read.
  let doors: Bool

  private var open: Int {
    let doors: Int = pose.doors.filter { $0 > 0 }.count
    return doors + (pose.hood > 0 ? 1 : 0) + (pose.trunk > 0 ? 1 : 0)
  }
  private var windows: Int { pose.windows.filter { $0 > 0.02 }.count }

  var body: some View {
    if known {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) { chips }
        VStack(spacing: 8) { chips }
      }
      .animation(.dSmooth, value: pose)
    }
  }

  @ViewBuilder private var chips: some View {
    if pose.lock > 0 {
      HeroChip(
        symbol: pose.lock == 2 ? "lock.fill" : "lock.open.fill",
        text: pose.lock == 2 ? "Locked" : "Unlocked", tint: pose.lock == 2 ? .dSuccess : .dWarning)
    }
    if doors || open > 0 {
      HeroChip(
        symbol: open == 0 ? "car.side.fill" : "car.side.front.open.fill",
        text: open == 0 ? "All closed" : "\(open) open", tint: open == 0 ? .dSuccess : .dWarning)
    }
    if windows > 0 {
      HeroChip(
        symbol: "window.vertical.open", text: windows == 1 ? "1 window" : "\(windows) windows",
        tint: .dBlue)
    }
  }
}

struct HeroChip: View {
  let symbol: String
  let text: String
  let tint: Color
  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: symbol).contentTransition(.symbolEffect(.replace))
      Text(text).contentTransition(.numericText())
    }
    .font(.footnote.weight(.semibold))
    .lineLimit(1)
    .foregroundStyle(tint)
    .padding(.horizontal, 12).padding(.vertical, 7)
    .background(Capsule().fill(tint.opacity(0.14)))
  }
}

struct BatteryRing: View {
  let item: PanelItem?
  var body: some View {
    let live: [String: Double] = item?.live ?? [:]
    let level: Double? = live["level"]
    let charging: Bool = live["charging"] == 1
    VStack(spacing: 8) {
      RingGauge(value: (level ?? 0) / 100, tint: BatteryArt.tone(level, charging: charging), lineWidth: 8) {
        VStack(spacing: 0) {
          if charging {
            Image(systemName: "bolt.fill").font(.caption2).foregroundStyle(Color.dElectric).transition(.dMorph)
          }
          RollingText(text: Show.percent(level), size: 19)
        }
        .padding(.horizontal, 6)
        .dynamicTypeSize(...DynamicTypeSize.large)
      }
      .frame(width: 80, height: 80)
      VStack(spacing: 0) {
        RollingText(text: live["range"].map { Show.whole($0) + " km" } ?? "—", size: 16, weight: .semibold)
        Text("electric").font(.caption2).foregroundStyle(Color.dMuted)
      }
    }
    .animation(.dSmooth, value: charging)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Battery")
    .accessibilityValue(Show.whole(level) + " percent" + (charging ? ", charging" : ""))
  }
}

struct ClimateGlance: View {
  let item: PanelItem?
  var body: some View {
    let live: [String: Double] = item?.live ?? [:]
    let on: Bool = (live["power"] ?? 0) != 0
    let fan: Double = on ? max(0, live["fan"] ?? 0) : 0
    let tint: Color = !on ? .dMuted : live["ac"] == 1 ? .dCool : .dAccent
    VStack(spacing: 8) {
      Fan(level: fan, tint: tint).frame(width: 72, height: 72).padding(4)
      VStack(spacing: 0) {
        RollingText(text: Show.number(live["inside"], "°"), size: 16, weight: .semibold)
        Text("inside").font(.caption2).foregroundStyle(Color.dMuted)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Inside")
    .accessibilityValue(Show.number(live["inside"], " degrees") + (live["power"] == nil ? "" : on ? ", climate on" : ", climate off"))
  }
}

struct TyreRow: View {
  let live: [String: Double]
  private static let names = ["Front left", "Front right", "Rear left", "Rear right"]

  var body: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 10) {
      ForEach(0..<4, id: \.self) { i in
        let kpa: Double? = live["p_" + CarPose.wheels[i]]
        let tone: Color = TyresArt.tone(kpa)
        HStack(spacing: 10) {
          Capsule().fill(tone).frame(width: 5, height: 34)
          VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
              RollingText(text: Show.whole(kpa), size: 18, weight: .semibold)
              if kpa != nil { Text("kPa").font(.caption2).foregroundStyle(Color.dMuted) }
            }
            Text(Self.names[i]).font(.caption2).foregroundStyle(Color.dMuted)
          }
          Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
      }
    }
    .environment(\.layoutDirection, .leftToRight)
  }
}

/// The weather's picture: one symbol in its own colours.
struct WeatherMark: View {
  let family: String
  var size: CGFloat = 30
  var body: some View {
    Image(systemName: Self.symbol(family)).font(.system(size: size))
      .symbolRenderingMode(.multicolor)
      .accessibilityHidden(true)
  }
  static func symbol(_ family: String) -> String {
    switch family {
    case "sun": return "sun.max.fill"
    case "partly": return "cloud.sun.fill"
    case "rain": return "cloud.rain.fill"
    case "storm": return "cloud.bolt.rain.fill"
    case "snow": return "cloud.snow.fill"
    case "fog": return "cloud.fog.fill"
    default: return "cloud.fill"
    }
  }
}

/// The parked car in the phone's own maps.
@MainActor enum CarOnMap {
  static func link(_ place: ParkedPlace) -> URL {
    let at = Destination.pair(place.lat, place.lon)
    return URL(string: "https://maps.apple.com/?ll=" + at + "&q=" + at) ?? URL(fileURLWithPath: "/")
  }

  static func walk(to place: ParkedPlace, name: String) {
    let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: place.lat, longitude: place.lon)))
    item.name = name
    item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
  }
}

/// A still picture of the map: a live map would cost far more for a card.
struct MapPicture: View {
  let lat: Double
  let lon: Double
  @Environment(\.colorScheme) private var scheme
  @State private var image: UIImage?
  @State private var width: CGFloat = 0

  private struct Key: Equatable {
    let lat: Double
    let lon: Double
    let dark: Bool
    let width: Int
  }

  var body: some View {
    ZStack {
      Color.dSurfaceAlt
      if let image {
        // As large as its place, whatever the picture's shape is.
        Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped().transition(.opacity)
      } else {
        Image(systemName: "map").font(.title).foregroundStyle(Color.dMuted.opacity(0.6))
      }
      Image(systemName: "car.circle.fill").font(.system(size: 34))
        .foregroundStyle(Color.dOnAccent, Color.dAccent)
        .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
    }
    .frame(maxWidth: .infinity)
    .clipped()
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    .task(id: Key(lat: lat, lon: lon, dark: scheme == .dark, width: Int(width))) { await load() }
    .accessibilityLabel("Map of where the car is")
  }

  private func load() async {
    guard width > 40 else { return }
    let options = MKMapSnapshotter.Options()
    options.region = MKCoordinateRegion(
      center: CLLocationCoordinate2D(latitude: lat, longitude: lon), latitudinalMeters: 420,
      longitudinalMeters: 420)
    options.size = CGSize(width: width, height: 320)
    options.traitCollection = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
    guard let shot = try? await MKMapSnapshotter(options: options).start(), !Task.isCancelled else { return }
    withAnimation(.dSmooth) { image = shot.image }
  }
}
