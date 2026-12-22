import MapKit
import SwiftUI

/// One drive: its way, replayed along the route, and everything measured on it.
struct TripDetailPage: View {
  @Environment(Session.self) private var session
  let id: Int
  let model: TripsModel
  @State private var problem = ""

  var body: some View {
    ScrollView {
      VStack(spacing: 14) {
        if let detail = model.details[id] {
          content(detail)
        } else if !problem.isEmpty {
          RetryNote(message: problem) { Task { await load() } }
        } else {
          RoundedRectangle(cornerRadius: Metrics.radius).fill(Color.dSurfaceAlt).frame(height: 320)
            .shimmer(true)
          SkeletonGrid(count: 4, height: 84)
        }
      }
      .pageColumn()
    }
    .scrollDismissesKeyboard(.interactively)
    .pageBackground()
    .navigationTitle(title)
    .navigationBarTitleDisplayMode(.inline)
    .task { await load() }
  }

  private var title: String {
    guard let start = model.details[id]?.trip.start ?? model.trips.first(where: { $0.id == id })?.start
    else { return "Drive" }
    return start.formatted(date: .abbreviated, time: .shortened)
  }

  private func load() async {
    problem = ""
    do {
      try await model.detail(id, session)
    } catch {
      problem = error.localizedDescription
    }
  }

  @ViewBuilder private func content(_ detail: TripDetail) -> some View {
    let trip = detail.trip
    if let line = detail.route {
      ReplayMap(line: line, trip: trip)
    } else {
      Card { InfoNote(text: "No positions were recorded on this trip.", symbol: "map") }
    }
    Card {
      Text(trip.title).font(.title3.weight(.semibold)).foregroundStyle(Color.dText)
      Text(trip.start.formatted(date: .complete, time: .omitted)).font(.subheadline)
        .foregroundStyle(Color.dMuted)
      HStack {
        Label(trip.start.formatted(date: .omitted, time: .shortened), systemImage: "play.circle")
        Image(systemName: "arrow.right").foregroundStyle(Color.dMuted).accessibilityHidden(true)
        Label(trip.end.formatted(date: .omitted, time: .shortened), systemImage: "flag.checkered")
      }
      .font(.subheadline.weight(.medium)).monospacedDigit()
      if let a = trip.socStart, let b = trip.socEnd { SocBar(from: a, to: b) }
    }
    if !trip.parked { MotionCard(detail: detail) }
    CompareCard(trip: trip, facts: TripFacts(model.trips))
    tiles(detail)
    NoteCard(id: id, detail: detail, model: model)
  }

  private func tiles(_ detail: TripDetail) -> some View {
    let trip = detail.trip
    return LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
      if !trip.parked {
        MetricTile("Distance", value: Words.number(trip.km), unit: "km", systemImage: "road.lanes")
      }
      MetricTile("Duration", value: Words.duration(trip.duration), systemImage: "clock", tint: .dPurple)
      if let kwh = trip.kwh {
        MetricTile("Energy", value: Words.number(kwh, 2), unit: "kWh", systemImage: "bolt", tint: .dSuccess)
      }
      if let used = trip.consumption {
        MetricTile(
          "Consumption", value: Words.number(used), unit: "kWh/100 km", systemImage: "leaf", tint: .dSuccess)
      }
      if let fuel = trip.fuel, fuel > 0 {
        MetricTile("Fuel", value: Words.number(fuel, 2), unit: "L", systemImage: "fuelpump", tint: .dWarning)
      }
      if let cost = trip.cost {
        MetricTile(
          "Cost", value: Words.number(cost, 2), unit: trip.currency, systemImage: "creditcard", tint: .dPurple)
      }
      if let climb = detail.climb {
        MetricTile("Climb", value: Words.number(climb, 0), unit: "m", systemImage: "arrow.up.right", tint: .dWarning)
      }
      if let descent = detail.descent {
        MetricTile(
          "Descent", value: Words.number(descent, 0), unit: "m", systemImage: "arrow.down.right", tint: .dBlue)
      }
    }
  }
}

/// How the time went and how fast it was.
private struct MotionCard: View {
  let detail: TripDetail

  private var mean: Double? {
    guard let km = detail.trip.km, detail.moving > 60000 else { return nil }
    return km / (Double(detail.moving) / 3_600_000)
  }

  var body: some View {
    let whole = detail.moving + detail.stopped
    if whole > 0 || detail.maxSpeed != nil {
      Card {
        if mean != nil || detail.maxSpeed != nil {
          HStack(spacing: 12) {
            if let mean { gauge(mean, "Average", .dBlue) }
            if let top = detail.maxSpeed { gauge(top, "Top speed", .dDanger) }
          }
        }
        if whole > 0 { split(Double(detail.moving) / Double(whole)) }
      }
    }
  }

  private func gauge(_ speed: Double, _ name: String, _ tint: Color) -> some View {
    VStack(spacing: 2) {
      Meter(fraction: min(1, speed / 180), text: Words.number(speed, 0), unit: "km/h", tint: tint)
        .frame(height: 118)
      Text(name).font(.caption.weight(.semibold)).foregroundStyle(Color.dMuted)
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(name)
    .accessibilityValue(Words.number(speed, 0) + " kilometres an hour")
  }

  private func split(_ part: Double) -> some View {
    VStack(spacing: 7) {
      GeometryReader { proxy in
        HStack(spacing: 3) {
          Capsule().fill(Color.dBlue).frame(width: max(4, (proxy.size.width - 3) * part))
          Capsule().fill(Color.dAmber)
        }
      }
      .frame(height: 10)
      HStack {
        Label(Words.duration(detail.moving), systemImage: "car.side.fill").foregroundStyle(Color.dBlue)
        Spacer()
        Label(Words.duration(detail.stopped), systemImage: "pause.circle.fill")
          .foregroundStyle(Color.dAmber)
      }
      .font(.caption.weight(.semibold)).monospacedDigit()
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      "Moving \(Words.duration(detail.moving)), stopped \(Words.duration(detail.stopped))")
  }
}

private struct SocBar: View {
  let from: Double
  let to: Double
  @State private var shown = false

  var body: some View {
    let low = min(from, to) / 100
    let high = max(from, to) / 100
    let gained = to > from
    VStack(alignment: .leading, spacing: 6) {
      GeometryReader { proxy in
        let width = proxy.size.width
        ZStack(alignment: .leading) {
          Capsule().fill(Color.dSurfaceAlt)
          Capsule().fill((gained ? Color.dSuccess : Color.dWarning).opacity(0.55))
            .frame(width: width * (shown ? high : low))
          Capsule().fill(Color.dElectric).frame(width: width * low)
        }
      }
      .frame(height: 10)
      Text("Battery \(Words.number(from, 0))% to \(Words.number(to, 0))%").font(.caption)
        .foregroundStyle(Color.dMuted).monospacedDigit()
    }
    .onAppear { withAnimation(.dGentle.delay(0.25)) { shown = true } }
    .accessibilityElement(children: .combine)
  }
}

private struct NoteCard: View {
  @Environment(Session.self) private var session
  let id: Int
  let detail: TripDetail
  let model: TripsModel
  @State private var text = ""
  @State private var saving = false
  @FocusState private var typing: Bool

  var body: some View {
    Card("Note", systemImage: "note.text") {
      if detail.editable {
        TextField("Add a note", text: $text, axis: .vertical).lineLimit(1...8).focused($typing)
          .fieldSurface()
        if text != detail.note {
          Button("Save note", systemImage: "checkmark") { Task { await save() } }
            .buttonStyle(PillButtonStyle(prominent: true)).disabled(saving).shimmer(saving)
            .transition(.dArrive)
        }
      } else {
        Text(detail.note.isEmpty ? "This drive is still going on." : detail.note).font(.subheadline)
          .foregroundStyle(Color.dMuted)
      }
    }
    .animation(.dSmooth, value: text != detail.note)
    .onAppear { text = detail.note }
  }

  private func save() async {
    saving = true
    defer { saving = false }
    do {
      try await model.note(text, trip: id, session)
      typing = false
      Haptic.success()
      session.toast("Note saved", .success)
    } catch {
      Haptic.error()
      session.toast(error.localizedDescription, .error)
    }
  }
}

// MARK: - Replay

/// Plays the drive in 8 to 20 seconds. Everything is derived from one progress value.
@MainActor @Observable private final class Replay {
  private(set) var playing = false
  var part = 1.0
  @ObservationIgnored private var began = Date()
  @ObservationIgnored private var from = 0.0
  @ObservationIgnored let seconds: Double

  init(meters: Double) { seconds = min(20, max(8, 6 + meters / 2500)) }

  func toggle() {
    if playing {
      pause()
    } else {
      from = part >= 0.999 ? 0 : part
      part = from
      began = Date()
      playing = true
    }
  }

  func pause() { playing = false }

  func seek(_ to: Double) {
    playing = false
    part = to
  }

  func value(at date: Date) -> Double {
    guard playing else { return part }
    return min(1, from + max(0, date.timeIntervalSince(began)) / seconds)
  }

  func settle(_ value: Double) {
    guard playing else { return }
    part = value
    if value >= 1 {
      playing = false
      Haptic.success()
    }
  }
}

private struct ReplayMap: View {
  let line: RouteLine
  let trip: Trip
  @State private var replay: Replay
  @State private var full = false

  init(line: RouteLine, trip: Trip) {
    self.line = line
    self.trip = trip
    _replay = State(initialValue: Replay(meters: line.length))
  }

  var body: some View {
    VStack(spacing: 0) {
      // One map at a time: while the big one is open the small one rests.
      Group {
        if full { Color.dSurfaceAlt } else { RouteMap(line: line, replay: replay, follow: false) }
      }
      .frame(height: 320)
      .overlay(alignment: .topTrailing) {
        Button { full = true } label: {
          Image(systemName: "arrow.up.left.and.arrow.down.right").font(.headline)
            .frame(width: 44, height: 44).glass(Circle())
        }
        .buttonStyle(PressableStyle()).padding(12).accessibilityLabel("Full screen map")
      }
      ReplayBar(replay: replay, line: line, trip: trip).padding(14)
    }
    .cardSurface()
    .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
    .onDisappear { replay.pause() }
    .fullScreenCover(isPresented: $full) { FullRoute(line: line, trip: trip, replay: replay) }
  }
}

private struct FullRoute: View {
  let line: RouteLine
  let trip: Trip
  let replay: Replay
  @Environment(\.dismiss) private var dismiss
  @State private var follow = false

  var body: some View {
    RouteMap(line: line, replay: replay, follow: follow)
      .ignoresSafeArea()
      .overlay(alignment: .top) {
        HStack {
          Button { dismiss() } label: {
            Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44).glass(Circle())
          }
          .accessibilityLabel("Close")
          Spacer()
          Button {
            Haptic.select()
            follow.toggle()
          } label: {
            Label(follow ? "Following" : "Follow", systemImage: follow ? "location.fill" : "location")
              .font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 44)
              .contentTransition(.symbolEffect(.replace))
              .glass(Capsule())
          }
        }
        .buttonStyle(PressableStyle())
        .padding(14)
      }
      .overlay(alignment: .bottom) {
        ReplayBar(replay: replay, line: line, trip: trip)
          .padding(16)
          .glass(RoundedRectangle(cornerRadius: 26, style: .continuous))
          .frame(maxWidth: 560)
          .padding(14)
      }
  }
}

private struct RouteMap: View {
  let line: RouteLine
  let replay: Replay
  let follow: Bool
  @State private var position: MapCameraPosition

  init(line: RouteLine, replay: Replay, follow: Bool) {
    self.line = line
    self.replay = replay
    self.follow = follow
    _position = State(initialValue: Self.whole(line.route))
  }

  static func whole(_ route: TripRoute) -> MapCameraPosition {
    let center = CLLocationCoordinate2D(latitude: route.center.latitude, longitude: route.center.longitude)
    let span = MKCoordinateSpan(latitudeDelta: route.latitudeSpan, longitudeDelta: route.longitudeSpan)
    return .region(MKCoordinateRegion(center: center, span: span))
  }

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !replay.playing)) { context in
      let part = replay.value(at: context.date)
      map(part)
        .onChange(of: part) { _, now in
          replay.settle(now)
          if follow && replay.playing { chase(now) }
        }
    }
    .onChange(of: follow) { _, on in
      withAnimation(.dGentle) {
        if on { chase(replay.part) } else { position = Self.whole(line.route) }
      }
    }
    .accessibilityLabel("Map of the drive")
  }

  private func chase(_ part: Double) {
    let spot = line.spot(part)
    let height = min(4000, max(900, line.length / 6))
    position = .camera(MapCamera(centerCoordinate: spot.at, distance: height, heading: 0, pitch: 45))
  }

  private func map(_ part: Double) -> some View {
    let spot = line.spot(part)
    let moving = part < 0.999
    return Map(position: $position, interactionModes: [.pan, .zoom, .rotate]) {
      ForEach(line.segments.indices, id: \.self) { i in
        if line.segments[i].count > 1 {
          MapPolyline(coordinates: line.segments[i])
            .stroke(
              Color.dAccent.opacity(moving ? 0.35 : 1),
              style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        }
      }
      if moving {
        ForEach(spot.done.indices, id: \.self) { i in
          MapPolyline(coordinates: spot.done[i])
            .stroke(Color.dAccent, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
        }
      }
      Annotation("Start", coordinate: line.start) {
        Circle().fill(Color.dSuccess).stroke(.white, lineWidth: 3).frame(width: 18, height: 18)
      }
      .annotationTitles(.hidden)
      Annotation("Finish", coordinate: line.end) {
        Image(systemName: "flag.checkered.circle.fill").font(.title2)
          .foregroundStyle(.white, Color.dBlue)
      }
      .annotationTitles(.hidden)
      if moving {
        Annotation("Car", coordinate: spot.at) {
          Image(systemName: "location.north.fill").font(.system(size: 17, weight: .bold))
            .foregroundStyle(Color.dOnAccent)
            .rotationEffect(.degrees(spot.heading))
            .frame(width: 34, height: 34)
            .background(Circle().fill(Color.dAccent).stroke(.white, lineWidth: 2.5))
            .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
        }
        .annotationTitles(.hidden)
      }
    }
    .mapStyle(.standard(pointsOfInterest: .excludingAll))
  }
}

private struct ReplayBar: View {
  let replay: Replay
  let line: RouteLine
  let trip: Trip

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !replay.playing)) { context in
      let part = replay.value(at: context.date)
      HStack(spacing: 14) {
        Button {
          Haptic.tap()
          replay.toggle()
        } label: {
          Image(systemName: replay.playing ? "pause.fill" : "play.fill").font(.headline)
            .contentTransition(.symbolEffect(.replace))
            .foregroundStyle(Color.dOnAccent).frame(width: 44, height: 44)
            .background(Circle().fill(Color.dAccent))
        }
        .buttonStyle(PressableStyle(haptic: false))
        .accessibilityLabel(replay.playing ? "Pause" : "Replay the drive")
        Slider(value: Binding(get: { part }, set: { replay.seek($0) }), in: 0...1) {
          Text("Position on the route")
        }
        .tint(Color.dAccent)
        Text(Words.number((trip.km ?? line.length / 1000) * part) + " km")
          .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Color.dMuted)
          .frame(width: 74, alignment: .trailing)
      }
    }
  }
}
