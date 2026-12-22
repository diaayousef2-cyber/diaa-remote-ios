import MapKit
import Observation
import SwiftUI

/// Somewhere to drive to.
struct Destination: Codable, Identifiable, Equatable {
  var name: String
  var detail: String
  var lat: Double
  var lon: Double
  var id: String { Self.pair(lat, lon) }

  var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }

  /// The car recognises this as a Google Maps link; dot decimals in every language.
  var link: String {
    "https://www.google.com/maps/dir/?api=1&destination=" + Self.pair(lat, lon)
  }

  static func pair(_ lat: Double, _ lon: Double) -> String {
    let posix = Locale(identifier: "en_US_POSIX")
    return String(format: "%.6f", locale: posix, lat) + "," + String(format: "%.6f", locale: posix, lon)
  }

  /// Coordinates in a pasted text or map link, when it has them.
  static func parse(_ text: String) -> CLLocationCoordinate2D? {
    let plain = text.removingPercentEncoding ?? text
    let pattern = #"(?<![\d.])([-+]?\d{1,2}(?:\.\d+)?)\s*,\s*([-+]?\d{1,3}(?:\.\d+)?)(?![\d.])"#
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
    let whole = NSRange(plain.startIndex..., in: plain)
    let isLink = plain.contains("://") || plain.hasPrefix("geo:")
    for match in regex.matches(in: plain, range: whole) {
      guard let a = Range(match.range(at: 1), in: plain), let b = Range(match.range(at: 2), in: plain),
        let lat = Double(plain[a]), let lon = Double(plain[b]), abs(lat) <= 90, abs(lon) <= 180
      else { continue }
      // In a longer text or link, only numbers with decimals are places.
      let exact = plain[a].contains(".") && plain[b].contains(".")
      if exact || (!isLink && match.range.length == whole.length) {
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
      }
    }
    return nil
  }
}

@MainActor @Observable final class DestinationModel: NSObject, @preconcurrency MKLocalSearchCompleterDelegate {
  static let shared = DestinationModel()
  private static let key = "destinations"

  private(set) var recents: [Destination]
  private(set) var suggestions = [MKLocalSearchCompletion]()
  private(set) var searching = false
  @ObservationIgnored private let completer = MKLocalSearchCompleter()
  @ObservationIgnored private var pause: Task<Void, Never>?

  private override init() {
    let data = UserDefaults.standard.data(forKey: Self.key) ?? Data()
    recents = (try? JSONDecoder().decode([Destination].self, from: data)) ?? []
    super.init()
    completer.delegate = self
    completer.resultTypes = [.address, .pointOfInterest]
  }

  func search(_ text: String, near region: MKCoordinateRegion?) {
    pause?.cancel()
    let query = text.trimmingCharacters(in: .whitespaces)
    guard query.count > 1 else {
      completer.cancel()
      suggestions = []
      searching = false
      return
    }
    searching = true
    pause = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(300))
      guard !Task.isCancelled, let self else { return }
      if let region { self.completer.region = region }
      self.completer.queryFragment = query
    }
  }

  func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
    suggestions = Array(completer.results.prefix(12))
    searching = false
  }

  func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
    searching = false
  }

  func resolve(_ suggestion: MKLocalSearchCompletion) async -> Destination? {
    let search = MKLocalSearch(request: MKLocalSearch.Request(completion: suggestion))
    guard let item = try? await search.start().mapItems.first else { return nil }
    let at = item.placemark.coordinate
    return Destination(
      name: suggestion.title, detail: suggestion.subtitle, lat: at.latitude, lon: at.longitude)
  }

  func remember(_ place: Destination) {
    if recents.first == place { return }
    recents.removeAll { $0.id == place.id }
    recents.insert(place, at: 0)
    if recents.count > 12 { recents.removeLast(recents.count - 12) }
    store()
  }

  func forget(_ place: Destination) {
    recents.removeAll { $0.id == place.id }
    store()
  }

  private func store() {
    UserDefaults.standard.set(try? JSONEncoder().encode(recents), forKey: Self.key)
  }
}

/// Finds a place and hands it to the car's navigation.
struct DestinationPage: View {
  private enum Sending: Equatable { case no, waiting, done }

  @Environment(Session.self) private var session
  @State private var text = ""
  @State private var place: Destination?
  @State private var pasted: String?
  @State private var position = MapCameraPosition.automatic
  @State private var region: MKCoordinateRegion?
  @State private var sending = Sending.no
  @State private var resolving = false
  @State private var framed = false
  private let model = DestinationModel.shared

  var body: some View {
    VStack(spacing: 0) {
      map
        .overlay(alignment: .bottom) {
          if let place { sheet(place).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .overlay(alignment: .top) { finder }
    }
    .animation(.dSmooth, value: place)
    .navigationTitle("Send a destination")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear(perform: frame)
    .task(id: text) {
      // Coordinates count when typing pauses, not after each digit.
      if Destination.parse(text) != nil { try? await Task.sleep(for: .milliseconds(700)) }
      if !Task.isCancelled { typed(text) }
    }
    .task(id: sending) {
      guard sending == .waiting else { return }
      try? await Task.sleep(for: .seconds(12))
      guard !Task.isCancelled, sending == .waiting, session.online else { return }
      sending = .no
      session.toast("The car has not taken it yet. Try again.", .warning)
    }
    .onChange(of: waitingInQueue) { _, waits in
      if !waits && sending == .waiting {
        sending = .done
        Haptic.success()
      }
    }
  }

  private var waitingInQueue: Bool {
    session.companion.queued.contains(session.car?.id ?? "")
  }

  // MARK: Map

  private var map: some View {
    MapReader { proxy in
      Map(position: $position) {
        if let place {
          Marker(place.name, systemImage: "flag.checkered", coordinate: place.coordinate)
            .tint(Color.dAccent)
        }
        if let car = session.place {
          Marker(
            car.parked ? "Car parked" : "Car", systemImage: "car.side.fill",
            coordinate: CLLocationCoordinate2D(latitude: car.lat, longitude: car.lon)
          )
          .tint(Color.dBlue)
        }
      }
      .mapControls {
        MapCompass()
        MapScaleView()
      }
      .onMapCameraChange(frequency: .onEnd) { region = $0.region }
      .simultaneousGesture(
        LongPressGesture(minimumDuration: 0.45)
          .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
          .onChanged { value in
            if case .second(true, let drag?) = value, sending != .waiting {
              drop(at: proxy.convert(drag.startLocation, from: .local))
            }
          }
          .onEnded { value in
            if case .second(true, let drag?) = value, sending != .waiting {
              drop(at: proxy.convert(drag.startLocation, from: .local))
            }
          })
    }
    .ignoresSafeArea(.container, edges: .bottom)
    .accessibilityHint("Hold on the map to drop a pin")
  }

  private func frame() {
    guard !framed else { return }
    framed = true
    let start = session.place.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
      ?? model.recents.first?.coordinate
    if let start { position = Self.near(start, 0.08) }
  }

  private static func near(_ at: CLLocationCoordinate2D, _ span: Double) -> MapCameraPosition {
    .region(
      MKCoordinateRegion(
        center: at, span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)))
  }

  private func drop(at: CLLocationCoordinate2D?) {
    guard let at, CLLocationCoordinate2DIsValid(at) else { return }
    if let place, Destination.pair(place.lat, place.lon) == Destination.pair(at.latitude, at.longitude) {
      return
    }
    Haptic.tap()
    choose(Destination(name: "Dropped pin", detail: "", lat: at.latitude, lon: at.longitude), move: false)
    name(at)
  }

  /// The address of a pin, when Apple's servers know it.
  private func name(_ at: CLLocationCoordinate2D) {
    let id = Destination.pair(at.latitude, at.longitude)
    Task { @MainActor in
      let where_ = CLLocation(latitude: at.latitude, longitude: at.longitude)
      guard let found = try? await CLGeocoder().reverseGeocodeLocation(where_).first,
        var now = place, now.id == id
      else { return }
      now.name = found.name ?? now.name
      now.detail = [found.locality, found.country].compactMap { $0 }.joined(separator: ", ")
      place = now
    }
  }

  private func choose(_ new: Destination, move: Bool = true, link: String? = nil) {
    UIApplication.shared.sendAction(
      #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    pasted = link
    sending = .no
    place = new
    if move { withAnimation(.dGentle) { position = Self.near(new.coordinate, 0.02) } }
  }

  // MARK: Search

  private var finder: some View {
    VStack(spacing: 8) {
      HStack(spacing: 8) {
        SearchField(prompt: "Place, address, link or coordinates", text: $text)
        PasteButton(payloadType: String.self) { texts in
          let first = texts.first ?? ""
          Task { @MainActor in text = first }
        }
        .labelStyle(.iconOnly).buttonBorderShape(.capsule).tint(Color.dAccent)
      }
      if !text.isEmpty { results } else if place == nil && !model.recents.isEmpty { recents }
    }
    .padding(10)
    .glass(RoundedRectangle(cornerRadius: 24, style: .continuous))
    .frame(maxWidth: 560)
    .padding(12)
    .animation(.dSmooth, value: model.suggestions)
    .animation(.dSmooth, value: text.isEmpty)
  }

  private func typed(_ now: String) {
    let trimmed = now.trimmingCharacters(in: .whitespacesAndNewlines)
    let link = trimmed.contains("://") || trimmed.hasPrefix("geo:")
    if let at = Destination.parse(trimmed) {
      model.search("", near: nil)
      choose(
        Destination(
          name: link ? "Place from a link" : "Coordinates", detail: Destination.pair(at.latitude, at.longitude),
          lat: at.latitude, lon: at.longitude), link: link ? trimmed : nil)
      name(at)
    } else {
      model.search(link ? "" : trimmed, near: region)
    }
  }

  @ViewBuilder private var results: some View {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.contains("://") {
      if place == nil || pasted != trimmed {
        Button {
          send(trimmed)
        } label: {
          line("Send this link to the car", trimmed, "link")
        }
        .buttonStyle(PressableStyle())
      }
    } else if model.suggestions.isEmpty {
      if model.searching { line("Searching", "", "magnifyingglass").shimmer(true) }
    } else {
      ScrollView {
        VStack(spacing: 0) {
          ForEach(model.suggestions, id: \.self) { item in
            Button { pick(item) } label: { line(item.title, item.subtitle, "mappin.circle.fill") }
              .buttonStyle(PressableStyle(scale: 0.98))
          }
        }
      }
      .frame(maxHeight: 280)
      .scrollBounceBehavior(.basedOnSize)
      .disabled(resolving)
      .shimmer(resolving)
    }
  }

  private var recents: some View {
    ScrollView {
      VStack(spacing: 0) {
        ForEach(model.recents.prefix(6)) { item in
          Button { choose(item) } label: { line(item.name, item.detail, "clock.arrow.circlepath") }
            .buttonStyle(PressableStyle(scale: 0.98))
            .contextMenu {
              Button("Remove", systemImage: "trash", role: .destructive) {
                withAnimation(.dSmooth) { model.forget(item) }
              }
            }
        }
      }
    }
    .frame(maxHeight: 220)
    .fixedSize(horizontal: false, vertical: true)
    .scrollBounceBehavior(.basedOnSize)
  }

  private func line(_ title: String, _ detail: String, _ symbol: String) -> some View {
    HStack(spacing: 12) {
      Image(systemName: symbol).font(.title3).foregroundStyle(Color.dAccent).frame(width: 28)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 1) {
        Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.dText).lineLimit(1)
        if !detail.isEmpty {
          Text(detail).font(.caption).foregroundStyle(Color.dMuted).lineLimit(1)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.vertical, 9).padding(.horizontal, 6)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  private func pick(_ item: MKLocalSearchCompletion) {
    resolving = true
    Task { @MainActor in
      defer { resolving = false }
      guard let found = await model.resolve(item) else {
        session.toast("This place could not be found", .warning)
        return
      }
      text = ""
      choose(found)
    }
  }

  // MARK: Sending

  private func sheet(_ place: Destination) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 3) {
          Text(place.name).font(.headline).foregroundStyle(Color.dText)
          Text(place.detail.isEmpty ? Destination.pair(place.lat, place.lon) : place.detail)
            .font(.subheadline).foregroundStyle(Color.dMuted)
        }
        Spacer()
        Button("Close", systemImage: "xmark.circle.fill") {
          self.place = nil
          if pasted != nil { text = "" }
        }
        .labelStyle(.iconOnly).font(.title2).foregroundStyle(Color.dMuted)
      }
      HStack(spacing: 10) {
        Button {
          model.remember(place)
          send(pasted ?? place.link)
        } label: {
          Label(sendTitle, systemImage: sending == .done ? "checkmark" : "paperplane.fill")
            .contentTransition(.symbolEffect(.replace))
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PillButtonStyle(prominent: true, tint: sending == .done ? .dSuccess : nil))
        .shimmer(sending == .waiting)
        .disabled(sending == .waiting || session.car == nil)
        if let url = URL(string: place.link) {
          ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
            .buttonStyle(PillButtonStyle()).accessibilityLabel("Share")
        }
      }
      if sending == .done {
        InfoNote(text: "Tap the map prompt on the car's screen to open it.", symbol: "hand.tap")
          .transition(.opacity)
      } else if sending == .waiting && !session.online {
        InfoNote(text: "Goes out as soon as the car is connected.", symbol: "clock")
      }
    }
    .padding(18)
    .glass(RoundedRectangle(cornerRadius: 26, style: .continuous))
    .frame(maxWidth: 560)
    .padding(12)
    .animation(.dSmooth, value: sending)
  }

  private var sendTitle: String {
    switch sending {
    case .no: return "Send to the car"
    case .waiting: return "Sending"
    case .done: return "Sent to the car's clipboard"
    }
  }

  private func send(_ link: String) {
    guard let car = session.car?.id else {
      session.toast("Connect to a car first", .warning)
      return
    }
    Haptic.tap()
    session.companion.sendClipboard(link, car: car)
    sending = .waiting
    if place == nil { session.toast("Sending the link to the car's clipboard") }
  }
}
