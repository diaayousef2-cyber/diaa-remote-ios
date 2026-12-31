import MapKit
import SwiftUI

struct SavedPlace: Identifiable, Equatable {
  var id: Int
  var name: String
  var lat: Double
  var lon: Double
  var radius: Double

  var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }

  init?(_ row: Row) {
    guard let lat = row.num("lat"), let lon = row.num("lon") else { return nil }
    id = row.int("id")
    name = row.str("name")
    self.lat = lat
    self.lon = lon
    radius = row.num("radius") ?? 100
  }

  init(at: CLLocationCoordinate2D) {
    id = 0
    name = ""
    lat = at.latitude
    lon = at.longitude
    radius = 100
  }
}

/// The named places of the trips, on a map and as a list.
struct PlacesView: View {
  @Environment(Session.self) private var session
  let model: TripsModel
  @State private var position = MapCameraPosition.automatic
  @State private var center: CLLocationCoordinate2D?
  @State private var editing: SavedPlace?
  @State private var selected: Int?

  private var places: [SavedPlace] { model.places.compactMap(SavedPlace.init) }

  var body: some View {
    let places = places
    Group {
      if case .failed(let why) = model.placesState {
        RetryNote(message: why) { Task { await model.loadPlaces(session, force: true) } }
      }
      map(places)
      Button("Add a place", systemImage: "plus") {
        if let start { editing = SavedPlace(at: start) }
      }
      .buttonStyle(PillButtonStyle(prominent: true))
      .disabled(start == nil)
      if places.isEmpty {
        if model.placesState == .ready {
          EmptyNote(
            "No places yet", systemImage: "mappin.and.ellipse",
            message: "Name home, work and others, and trips say where they went.")
        } else if model.placesState == .loading {
          SkeletonRows(count: 3)
        }
      } else {
        ForEach(places) { place in row(place) }
      }
    }
    .task { await model.loadPlaces(session) }
    .sheet(item: $editing) { place in PlaceEditor(place: place, model: model) }
  }

  /// Where a new place begins: what the map shows, or the car while there is nothing on it yet.
  private var start: CLLocationCoordinate2D? { model.places.isEmpty ? carPlace ?? center : center ?? carPlace }

  private var carPlace: CLLocationCoordinate2D? {
    session.place.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
  }

  private func map(_ places: [SavedPlace]) -> some View {
    Map(position: $position, selection: $selected) {
      ForEach(places) { place in
        MapCircle(center: place.coordinate, radius: place.radius)
          .foregroundStyle(Color.dAccent.opacity(0.18)).stroke(Color.dAccent, lineWidth: 1.5)
        Marker(place.name, systemImage: "mappin", coordinate: place.coordinate)
          .tint(Color.dAccent).tag(place.id)
      }
    }
    .onMapCameraChange(frequency: .onEnd) { center = $0.region.center }
    .onChange(of: selected) { _, id in
      guard let place = places.first(where: { $0.id == id }) else { return }
      selected = nil
      editing = place
    }
    .frame(height: 300)
    .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
  }

  private func row(_ place: SavedPlace) -> some View {
    Button { editing = place } label: {
      HStack(spacing: 14) {
        Image(systemName: "mappin.circle.fill").font(.title2).foregroundStyle(Color.dAccent)
        VStack(alignment: .leading, spacing: 2) {
          Text(place.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
          Text("Within \(Words.number(place.radius, 0)) m").font(.caption).foregroundStyle(Color.dMuted)
        }
        Spacer()
        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Color.dBorder)
          .accessibilityHidden(true)
      }
      .padding(14).cardSurface()
    }
    .buttonStyle(PressableStyle(scale: 0.98))
  }
}

/// The pin stays in the middle, the map moves under it.
private struct PlaceEditor: View {
  @Environment(Session.self) private var session
  @Environment(\.dismiss) private var dismiss
  let model: TripsModel
  @State private var place: SavedPlace
  @State private var position: MapCameraPosition
  @State private var moving = false
  @State private var saving = false
  @State private var question: Question?

  init(place: SavedPlace, model: TripsModel) {
    self.model = model
    _place = State(initialValue: place)
    let meters = max(600, place.radius * 5)
    _position = State(
      initialValue: .region(
        MKCoordinateRegion(center: place.coordinate, latitudinalMeters: meters, longitudinalMeters: meters)))
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 14) {
          map
          Card {
            TextField("Name", text: $place.name).font(.headline).fieldSurface()
            HStack {
              Text("Radius")
              Spacer()
              Text("\(Words.number(place.radius, 0)) m").monospacedDigit().foregroundStyle(Color.dAccent)
                .contentTransition(.numericText())
            }
            // Fine steps for a garage, coarse ones for a district.
            Slider(value: Binding(
              get: { log10(max(10, place.radius)) },
              set: { place.radius = (pow(10, $0) / 10).rounded() * 10 }), in: 1...4) {
              Text("Radius")
            }
            .tint(Color.dAccent)
            .accessibilityValue("\(Int(place.radius)) metres")
          }
          if place.id > 0 {
            Button("Delete this place", systemImage: "trash") {
              question = Question(
                title: "Delete \(place.name)?", message: "Trips keep the name they already have.",
                button: "Delete"
              ) { Task { await remove() } }
            }
            .buttonStyle(PillButtonStyle(tint: .dDanger))
          }
        }
        .pageColumn(600)
      }
      .disabled(saving)
      .shimmer(saving)
      .pageBackground()
      .navigationTitle(place.id > 0 ? "Edit place" : "New place")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { Task { await save() } }
            .disabled(saving || place.name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
      }
      .asks($question)
    }
  }

  private var map: some View {
    Map(position: $position) {
      MapCircle(center: place.coordinate, radius: place.radius)
        .foregroundStyle(Color.dAccent.opacity(0.18)).stroke(Color.dAccent, lineWidth: 2)
    }
    .onMapCameraChange(frequency: .continuous) { change in
      place.lat = change.region.center.latitude
      place.lon = change.region.center.longitude
      if !moving { moving = true }
    }
    .onMapCameraChange(frequency: .onEnd) { _ in moving = false }
    .overlay {
      Image(systemName: "mappin").font(.system(size: 34, weight: .semibold)).foregroundStyle(Color.dAccent)
        .offset(y: moving ? -28 : -17)
        .shadow(radius: moving ? 6 : 2, y: moving ? 8 : 2)
        .animation(.dBouncy, value: moving)
        .allowsHitTesting(false)
    }
    .frame(height: 320)
    .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
    .accessibilityHint("Move the map to place the pin")
  }

  private func save() async {
    let fields: Row = [
      "name": place.name.trimmingCharacters(in: .whitespaces), "lat": place.lat, "lon": place.lon,
      "radius": min(10000, max(1, Int(place.radius))),
    ]
    await send("trips.place.set", ["place": place.id, "settings": fields], "Place saved")
  }

  private func remove() async {
    await send("trips.place.remove", ["place": place.id, "confirmed": true], "Place deleted")
  }

  private func send(_ type: String, _ body: Row, _ words: String) async {
    saving = true
    defer { saving = false }
    do {
      _ = try await session.request(type, body)
      Haptic.success()
      session.toast(words, .success)
      dismiss()
      await model.loadPlaces(session, force: true)
    } catch {
      Haptic.error()
      session.toast(error.localizedDescription, .error)
    }
  }
}
