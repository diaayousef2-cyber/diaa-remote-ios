import MapKit
import SwiftUI

private extension TripRoute.Point {
  var coordinate: CLLocationCoordinate2D {
    CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
  }
}

struct TripMap: View {
  let route: TripRoute
  @State private var position: MapCameraPosition
  @State private var expanded = false

  init(route: TripRoute) {
    self.route = route
    _position = State(initialValue: Self.overview(route))
  }

  private static func overview(_ route: TripRoute) -> MapCameraPosition {
    .region(MKCoordinateRegion(
      center: route.center.coordinate,
      span: MKCoordinateSpan(latitudeDelta: route.latitudeSpan, longitudeDelta: route.longitudeSpan)
    ))
  }

  private var map: some View {
    Map(position: $position, interactionModes: [.pan, .zoom]) {
      ForEach(route.segments.indices, id: \.self) { i in
        let points = route.segments[i]
        if points.count > 1 {
          MapPolyline(coordinates: points.map(\.coordinate), contourStyle: .geodesic)
            .stroke(Color.diaa, lineWidth: 5)
        }
      }
      if route.start == route.end {
        Marker("Start and finish", systemImage: "mappin", coordinate: route.start.coordinate)
          .tint(Color.diaa)
      } else {
        Marker("Start", systemImage: "location.fill", coordinate: route.start.coordinate)
          .tint(Color.diaa)
        Marker("End", systemImage: "flag.checkered", coordinate: route.end.coordinate)
          .tint(Color.indigo)
      }
    }
    .mapStyle(.standard(pointsOfInterest: .excludingAll))
  }

  var body: some View {
    Group {
      if expanded { Color.clear }
      else { map }
    }
    .frame(height: 300)
    .overlay(alignment: .topTrailing) {
      Button { expanded = true } label: {
        Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 44, height: 44)
          .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Open full-screen trip map")
      .padding(10)
    }
    .listRowInsets(EdgeInsets())
    .fullScreenCover(isPresented: $expanded) {
      NavigationStack {
        map.navigationTitle("Trip route").navigationBarTitleDisplayMode(.inline)
          .toolbar {
            ToolbarItem(placement: .topBarLeading) {
              Button("Fit route", systemImage: "scope") {
                withAnimation { position = Self.overview(route) }
              }
            }
            ToolbarItem(placement: .confirmationAction) {
              Button("Done") { expanded = false }
            }
          }
      }
    }
  }
}
