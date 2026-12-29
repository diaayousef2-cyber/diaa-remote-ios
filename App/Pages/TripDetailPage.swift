import SwiftUI

/// One trip: its way on a map in the colours of speed, consumption or height, its curves with one cursor
/// through all of them and the map, a replay, and everything measured.
struct TripDetailPage: View {
  @Environment(Session.self) private var session
  let id: Int
  let model: TripsModel
  @State private var problem = ""
  @State private var replay = Replay()
  @State private var shade = TripTrack.Shade.speed
  @State private var full = false

  var body: some View {
    let detail: TripDetail? = model.details[id]
    let track: TripTrack? = model.tracks[id]
    ScrollView {
      VStack(spacing: 14) {
        if let detail {
          content(detail, track)
        } else if !problem.isEmpty {
          RetryNote(message: problem) { Task { await load() } }
        } else {
          RoundedRectangle(cornerRadius: Metrics.radius).fill(Color.dSurfaceAlt).frame(height: 320).shimmer(true)
          SkeletonGrid(count: 4, height: 84)
        }
      }
      .pageColumn(1000)
    }
    .scrollDismissesKeyboard(.interactively)
    .pageBackground()
    .navigationTitle(title(detail))
    .navigationBarTitleDisplayMode(.inline)
    .task { await load() }
    .onDisappear { replay.pause() }
    .fullScreenCover(isPresented: $full) {
      if let detail { FullRoute(detail: detail, track: track, replay: replay, shade: $shade) }
    }
    #if DEBUG
      .task {
        guard Demo.show.contains("+") else { return }
        try? await Task.sleep(for: .seconds(1.5))
        if Demo.show.contains("+height") { shade = .height }
        if Demo.show.contains("+use") { shade = .use }
        if Demo.show.contains("+at") { replay.seek(0.62) }
        if Demo.show.contains("+map") { full = true }
      }
    #endif
  }

  private func title(_ detail: TripDetail?) -> String {
    let trip: Trip? = detail?.trip ?? model.trips.first { $0.id == id }
    return trip?.start.formatted(date: .abbreviated, time: .shortened) ?? "Trip"
  }

  /// The one being driven is asked for again while it is looked at.
  private func load() async {
    problem = ""
    let live: Bool = model.live?.id == id
    do {
      async let curves: Void = model.track(id, session, again: live)
      try await model.detail(id, session, again: live)
      await curves
    } catch {
      problem = error.localizedDescription
    }
    replay.length(of: model.details[id]?.trip)
    while live, !Task.isCancelled {
      try? await Task.sleep(for: .seconds(10))
      guard !Task.isCancelled, session.online, !full else { continue }
      try? await model.detail(id, session, again: true)
      await model.track(id, session, again: true)
    }
  }

  @ViewBuilder private func content(_ detail: TripDetail, _ track: TripTrack?) -> some View {
    let trip: Trip = detail.trip
    if detail.route != nil || track?.lines.isEmpty == false {
      map(detail, track)
    } else {
      Card { InfoNote(text: trip.parked ? "The car stayed where it was." : "No positions were recorded on this trip.", symbol: trip.parked ? "parkingsign.circle" : "map") }
    }
    if let track { LanesCard(track: track, replay: replay) }
    HealthColumns {
      HeadCard(detail: detail)
      if !trip.parked { MotionCard(detail: detail) }
      if let track, !track.events.isEmpty { EventsCard(track: track) { replay.seek($0) } }
      TripCompare(trip: trip, model: model)
      NoteCard(id: id, detail: detail, model: model)
    }
  }

  private func map(_ detail: TripDetail, _ track: TripTrack?) -> some View {
    VStack(spacing: 0) {
      // One map at a time: while the big one is open the small one rests.
      Group {
        if full { Color.dSurfaceAlt } else { ReplayMap(detail: detail, track: track, replay: replay, shade: shade, follow: false) }
      }
      .frame(height: 330)
      .overlay(alignment: .topTrailing) {
        Button { full = true } label: {
          Image(systemName: "arrow.up.left.and.arrow.down.right").font(.headline).frame(width: 44, height: 44).glass(Circle())
        }
        .buttonStyle(PressableStyle()).padding(12).accessibilityLabel("Full screen map")
      }
      VStack(spacing: 12) {
        if let track {
          ShadeBar(track: track, shade: $shade)
          ReplayBar(replay: replay, track: track)
        }
      }
      .padding(track == nil ? 0 : 14)
    }
    .cardSurface()
    .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
  }
}

// MARK: - Replay

/// One place on the trip for the map, the curves and the words. Played, it runs through in 8 to 24 seconds.
@MainActor @Observable final class Replay {
  private(set) var playing = false
  private(set) var part = 1.0
  /// Somebody moved the cursor: before that the car stays off the map.
  private(set) var used = false
  @ObservationIgnored private var began = Date()
  @ObservationIgnored private var from = 0.0
  @ObservationIgnored private(set) var seconds = 12.0

  func length(of trip: Trip?) { seconds = min(24, max(8, 7 + (trip?.km ?? 0) / 4)) }

  func toggle() {
    used = true
    if playing { return pause() }
    from = part >= 0.999 ? 0 : part
    part = from
    began = Date()
    playing = true
  }

  func pause() { playing = false }

  func seek(_ to: Double) {
    used = true
    playing = false
    part = min(1, max(0, to))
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

/// Runs its content with the replay, and only then.
private struct Playing<Content: View>: View {
  let replay: Replay
  @ViewBuilder let content: (Double) -> Content

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !replay.playing)) { context in content(replay.value(at: context.date)) }
  }
}

private struct ReplayMap: View {
  let detail: TripDetail
  let track: TripTrack?
  let replay: Replay
  let shade: TripTrack.Shade
  let follow: Bool
  var bottom: CGFloat = 40

  var body: some View {
    Playing(replay: replay) { part in
      TripMap(
        track: track, route: detail.route, shade: shade, part: replay.used || follow ? part : nil, follow: follow, live: !detail.editable && !detail.trip.parked,
        pace: (detail.trip.km ?? 0) * 1000 / replay.seconds, bottom: bottom)
        .onChange(of: part) { _, now in replay.settle(now) }
    }
  }
}

private struct FullRoute: View {
  let detail: TripDetail
  let track: TripTrack?
  let replay: Replay
  @Binding var shade: TripTrack.Shade
  @Environment(\.dismiss) private var dismiss
  @State private var follow = false

  var body: some View {
    ReplayMap(detail: detail, track: track, replay: replay, shade: shade, follow: follow, bottom: 210)
      .ignoresSafeArea()
      .overlay(alignment: .top) {
        HStack {
          Button { dismiss() } label: { Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44).glass(Circle()) }
            .accessibilityLabel("Close")
          Spacer()
          if track != nil {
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
        }
        .buttonStyle(PressableStyle())
        .padding(14)
      }
      .overlay(alignment: .bottom) {
        if let track {
          VStack(spacing: 12) {
            ShadeBar(track: track, shade: $shade)
            ReplayBar(replay: replay, track: track)
          }
          .padding(16)
          .glass(RoundedRectangle(cornerRadius: 26, style: .continuous))
          .frame(maxWidth: 560)
          .padding(14)
        }
      }
  }
}

/// What the colours of the way mean, and the choice of them.
private struct ShadeBar: View {
  let track: TripTrack
  @Binding var shade: TripTrack.Shade

  private static func title(_ shade: TripTrack.Shade) -> String { shade == .speed ? "Speed" : shade == .use ? "Consumption" : "Height" }
  private static func unit(_ shade: TripTrack.Shade) -> String { shade == .speed ? "km/h" : shade == .use ? "kWh/100 km" : "m" }

  var body: some View {
    let there: [TripTrack.Shade] = TripTrack.Shade.allCases.filter { track.scale($0) != nil }
    VStack(spacing: 9) {
      if there.count > 1 {
        Picker("Colour of the way", selection: $shade) { ForEach(there) { Text(Self.title($0)).tag($0) } }.pickerStyle(.segmented)
      }
      if let scale = track.scale(shade) {
        HStack(spacing: 8) {
          Text(Words.number(scale.lowerBound, 0))
          Capsule().fill(LinearGradient(colors: TripTint.colors(shade), startPoint: .leading, endPoint: .trailing)).frame(height: 6)
          Text((shade == .height ? "" : "≥ ") + Words.number(scale.upperBound, 0) + " " + Self.unit(shade))
        }
        .font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(Color.dMuted)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .combine)
      }
    }
    .onAppear { if !there.contains(shade), let first = there.first { shade = first } }
  }
}

private struct ReplayBar: View {
  let replay: Replay
  let track: TripTrack

  var body: some View {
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
      .accessibilityLabel(replay.playing ? "Pause" : "Drive it again")
      Playing(replay: replay) { part in
        HStack(spacing: 12) {
          Slider(value: Binding(get: { part }, set: { replay.seek($0) }), in: 0...1) { Text("Place on the trip") }.tint(Color.dAccent)
          Text(Words.number(track.km[track.index(at: part)]) + " km").font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Color.dMuted)
            .frame(width: 70, alignment: .trailing)
        }
      }
    }
  }
}

// MARK: - The curves

private extension TripTrack.Curve {
  var title: String {
    switch self {
    case .speed: return "Speed"
    case .height: return "Height"
    case .use: return "Consumption"
    case .battery: return "Battery"
    }
  }
  var unit: String {
    switch self {
    case .speed: return "km/h"
    case .height: return "m"
    case .use: return "kWh/100 km"
    case .battery: return "%"
    }
  }
  var tint: Color {
    switch self {
    case .speed: return .dBlue
    case .height: return .dAmber
    case .use: return .dElectric
    case .battery: return .dAccent
    }
  }
}

/// Speed, height, consumption and battery above each other: a finger moves one cursor through all of them.
private struct LanesCard: View {
  let track: TripTrack
  let replay: Replay

  var body: some View {
    let curves: [TripTrack.Curve] = TripTrack.Curve.allCases.filter { track.has($0) }
    if !curves.isEmpty {
      Card {
        Playing(replay: replay) { part in Reading(track: track, i: track.index(at: part)) }
        ZStack(alignment: .topLeading) {
          VStack(spacing: 10) {
            ForEach(curves) { curve in
              VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                  Circle().fill(curve.tint).frame(width: 7, height: 7)
                  Text(curve.title).font(.caption.weight(.semibold)).foregroundStyle(Color.dMuted)
                  Spacer(minLength: 4)
                  Playing(replay: replay) { part in
                    Text(value(curve, track.index(at: part))).font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(Color.dText)
                  }
                }
                Lane(track: track, curve: curve).frame(height: 58)
              }
            }
          }
          Playing(replay: replay) { part in
            GeometryReader { proxy in
              Capsule().fill(Color.dText).frame(width: 2).offset(x: proxy.size.width * CGFloat(part) - 1)
            }
            .allowsHitTesting(false)
          }
          Scrubber { part, _ in replay.seek(Double(part)) }
        }
        .environment(\.layoutDirection, .leftToRight)
        HStack {
          Text(track.alongWay ? "0 km" : "Start")
          Spacer()
          Text(track.alongWay ? Words.number(track.km[track.count - 1]) + " km" : Words.duration(Int(track.t[track.count - 1]) * 1000))
        }
        .font(.caption2).monospacedDigit().foregroundStyle(Color.dMuted)
        if track.engine.contains(true) {
          HStack(spacing: 6) {
            Capsule().fill(Color.dEngine).frame(width: 16, height: 4)
            Text("The engine ran").font(.caption2).foregroundStyle(Color.dMuted)
          }
        }
      }
      .accessibilityElement(children: .contain)
    }
  }

  private func value(_ curve: TripTrack.Curve, _ i: Int) -> String {
    guard let value = track.values(curve)[i] else { return "–" }
    return Words.number(value, curve == .use ? 1 : 0) + " " + curve.unit
  }
}

/// Where the cursor stands: when, how far, and what was used until there.
private struct Reading: View {
  let track: TripTrack
  let i: Int

  var body: some View {
    let seconds: Double = track.t[i]
    HStack(spacing: 0) {
      figure(Self.clock(seconds), "driven")
      figure(Words.number(track.km[i]) + " km", "so far")
      figure(track.kwh[i].map { Words.number($0, 1) + " kWh" } ?? "–", "electricity")
      if let fuel = track.fuel[i], (track.fuel.last ?? nil) ?? 0 > 0 { figure(Words.number(fuel, 1) + " L", "fuel") }
    }
  }

  private static func clock(_ seconds: Double) -> String {
    let all = Int(seconds)
    return all >= 3600 ? String(format: "%d:%02d:%02d", all / 3600, all / 60 % 60, all % 60) : String(format: "%d:%02d", all / 60, all % 60)
  }

  private func figure(_ value: String, _ name: String) -> some View {
    VStack(spacing: 1) {
      Text(value).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Color.dText).lineLimit(1).minimumScaleFactor(0.7)
      Text(name).font(.caption2).foregroundStyle(Color.dMuted)
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .combine)
  }
}

private struct Lane: View {
  let track: TripTrack
  let curve: TripTrack.Curve
  @State private var drawn: CGFloat = 0

  var body: some View {
    let shape = LaneShape(place: track.place, values: track.values(curve), floor: curve == .speed || curve == .use ? 0 : nil)
    ZStack(alignment: .bottom) {
      shape.area.fill(LinearGradient(colors: [curve.tint.opacity(0.32), curve.tint.opacity(0.03)], startPoint: .top, endPoint: .bottom)).opacity(drawn)
      shape.trim(from: 0, to: drawn).stroke(curve.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
      if curve == .speed, track.engine.contains(true) {
        EngineBand(place: track.place, engine: track.engine).fill(Color.dEngine).frame(height: 4)
      }
    }
    .background(alignment: .bottom) { Rectangle().fill(Color.dBorder.opacity(0.5)).frame(height: 0.5) }
    .onAppear { withAnimation(.dMotion(.easeOut(duration: 0.8))) { drawn = 1 } }
    .accessibilityHidden(true)
  }
}

/// A curve with its gaps; the scale is its own, from 0 where that says something.
private struct LaneShape: Shape {
  let place: [Double]
  let values: [Double?]
  let floor: Double?
  var filled = false

  var area: LaneShape { LaneShape(place: place, values: values, floor: floor, filled: true) }

  func path(in rect: CGRect) -> Path {
    var path = Path()
    let known = values.compactMap { $0 }
    guard let least = known.min(), let most = known.max() else { return path }
    let low = floor ?? (most - least < 4 ? least - 2 : least), high = max(most, low + (floor == nil ? 4 : 1))
    var start: CGFloat?, last = CGPoint.zero
    func close() {
      if filled, let start {
        path.addLine(to: CGPoint(x: last.x, y: rect.maxY))
        path.addLine(to: CGPoint(x: start, y: rect.maxY))
        path.closeSubpath()
      }
      start = nil
    }
    for i in values.indices {
      guard let value = values[i] else {
        close()
        continue
      }
      let y = rect.maxY - 2 - (rect.height - 5) * CGFloat((max(low, value) - low) / (high - low))
      let point = CGPoint(x: rect.minX + rect.width * CGFloat(place[i]), y: y)
      if start == nil {
        start = point.x
        path.move(to: point)
      } else {
        path.addLine(to: point)
      }
      last = point
    }
    close()
    return path
  }
}

private struct EngineBand: Shape {
  let place: [Double]
  let engine: [Bool]

  func path(in rect: CGRect) -> Path {
    var path = Path()
    var from: Double?
    for i in 0...engine.count {
      if i < engine.count, engine[i] {
        if from == nil { from = place[i] }
      } else if let start = from {
        let end = place[min(i, engine.count - 1)]
        path.addRect(CGRect(x: rect.width * CGFloat(start), y: 0, width: max(2, rect.width * CGFloat(end - start)), height: rect.height))
        from = nil
      }
    }
    return path
  }
}

// MARK: - Everything measured

private struct HeadCard: View {
  let detail: TripDetail

  private struct Figure: Identifiable {
    let id: String
    let value: String, unit: String
  }

  private var figures: [Figure] {
    let trip = detail.trip
    var out: [Figure] = []
    func add(_ name: String, _ value: Double?, _ unit: String, _ digits: Int) {
      if let value { out.append(Figure(id: name, value: Words.number(value, digits), unit: unit)) }
    }
    if !trip.parked { add("Distance", trip.km, "km", 1) }
    add("Electricity", trip.kwh, "kWh", 2)
    add("kWh per 100 km", trip.kwhPer100, "", 1)
    if (trip.fuel ?? 0) > 0 {
      add("Fuel", trip.fuel, "L", 2)
      add("Fuel per 100 km", trip.fuelPer100, "L", 1)
    }
    add("Cost", trip.cost, trip.currency, 2)
    add("Cost per 100 km", trip.costPer100, trip.currency, 2)
    add("Climb", detail.climb, "m", 0)
    add("Descent", detail.descent, "m", 0)
    return out
  }

  var body: some View {
    let trip = detail.trip
    Card {
      VStack(alignment: .leading, spacing: 4) {
        Text(trip.title).font(.title3.weight(.bold)).foregroundStyle(Color.dText)
        Text(trip.start.formatted(date: .complete, time: .omitted)).font(.subheadline).foregroundStyle(Color.dMuted)
      }
      HStack(spacing: 10) {
        Label(trip.start.formatted(date: .omitted, time: .shortened), systemImage: "play.circle.fill").foregroundStyle(Color.dSuccess).fixedSize()
        Rectangle().fill(Color.dBorder).frame(height: 1)
        Text(Words.duration(trip.duration)).foregroundStyle(Color.dMuted).fixedSize()
        Rectangle().fill(Color.dBorder).frame(height: 1)
        Label(trip.end.formatted(date: .omitted, time: .shortened), systemImage: "flag.checkered").foregroundStyle(Color.dBlue).fixedSize()
      }
      .font(.footnote.weight(.semibold)).monospacedDigit().lineLimit(1).dynamicTypeSize(...DynamicTypeSize.xxLarge)
      Tiles(minimum: 96, spacing: 14) { ForEach(figures) { HealthFigure(label: $0.id, value: $0.value, unit: $0.unit, size: 22) } }
      if let part = trip.electric, part < 0.995 {
        VStack(alignment: .leading, spacing: 6) {
          GeometryReader { proxy in
            HStack(spacing: 3) {
              Capsule().fill(Color.dElectric).frame(width: max(4, proxy.size.width * CGFloat(part)))
              Capsule().fill(Color.dEngine)
            }
          }
          .frame(height: 9)
          .environment(\.layoutDirection, .leftToRight)
          Text(Words.number(trip.evKm) + " km electric, the rest with the engine").font(.caption).foregroundStyle(Color.dMuted)
        }
      }
      if let a = trip.socStart, let b = trip.socEnd { SocBar(from: a, to: b) }
    }
  }
}

/// How the time went and how fast it was.
private struct MotionCard: View {
  let detail: TripDetail

  private var mean: Double? {
    guard let km = detail.trip.km, detail.trip.moving > 60000 else { return nil }
    return km / (Double(detail.trip.moving) / 3_600_000)
  }

  var body: some View {
    let moving: Int = detail.trip.moving
    let whole: Int = moving + detail.stopped
    if whole > 0 || detail.maxSpeed != nil {
      Card("On the move", systemImage: "gauge.with.dots.needle.67percent", tint: .dBlue) {
        if mean != nil || detail.maxSpeed != nil {
          HStack(spacing: 12) {
            if let mean { gauge(mean, "Average", .dBlue) }
            if let top = detail.maxSpeed { gauge(top, "Top speed", .dDanger) }
          }
        }
        if whole > 0 { split(moving, Double(moving) / Double(whole)) }
      }
    }
  }

  private func gauge(_ speed: Double, _ name: String, _ tint: Color) -> some View {
    VStack(spacing: 2) {
      Meter(fraction: min(1, speed / 180), text: Words.number(speed, 0), unit: "km/h", tint: tint)
        .frame(height: 112)
      Text(name).font(.caption.weight(.semibold)).foregroundStyle(Color.dMuted)
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(name)
    .accessibilityValue(Words.number(speed, 0) + " kilometres an hour")
  }

  private func split(_ moving: Int, _ part: Double) -> some View {
    VStack(spacing: 7) {
      GeometryReader { proxy in
        HStack(spacing: 3) {
          Capsule().fill(Color.dBlue).frame(width: max(4, (proxy.size.width - 3) * part))
          Capsule().fill(Color.dAmber)
        }
      }
      .frame(height: 10)
      HStack {
        Label(Words.duration(moving), systemImage: "car.side.fill").foregroundStyle(Color.dBlue)
        Spacer()
        Label(Words.duration(detail.stopped), systemImage: "pause.circle.fill").foregroundStyle(Color.dAmber)
      }
      .font(.caption.weight(.semibold)).monospacedDigit()
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Moving \(Words.duration(moving)), stopped \(Words.duration(detail.stopped))")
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
          Capsule().fill((gained ? Color.dSuccess : Color.dWarning).opacity(0.55)).frame(width: width * (shown ? high : low))
          Capsule().fill(Color.dElectric).frame(width: width * low)
        }
      }
      .frame(height: 10)
      Text("Battery \(Words.number(from, 0))% to \(Words.number(to, 0))%").font(.caption).foregroundStyle(Color.dMuted).monospacedDigit()
    }
    .onAppear { withAnimation(.dGentle.delay(0.25)) { shown = true } }
    .accessibilityElement(children: .combine)
  }
}

/// Stops, charges and refuels; a tap brings the cursor there.
private struct EventsCard: View {
  let track: TripTrack
  let go: (Double) -> Void

  var body: some View {
    let start: Date? = track.events.map(\.at).min()
    Card("On the way", systemImage: "mappin.and.ellipse", tint: .dPurple) {
      VStack(spacing: 0) {
        ForEach(track.events) { event in
          if event.id != track.events.first?.id { Divider().overlay(Color.dBorder.opacity(0.4)) }
          Button {
            Haptic.tap()
            if !event.before, let place = place(event) { go(place) }
          } label: {
            HealthRow(symbol: symbol(event), tint: tint(event), title: title(event), detail: detail(event), opens: false)
          }
          .buttonStyle(PressableStyle(scale: 0.98))
          .disabled(event.before)
        }
      }
    }
    .accessibilityHint(start == nil ? "" : "Moves the cursor")
  }

  /// Along the way by its position, the nearest moment there.
  private func place(_ event: TripTrack.Event) -> Double? {
    guard let lat = event.lat, let lon = event.lon else { return nil }
    let near = track.lat.indices.min { a, b in distance(a, lat, lon) < distance(b, lat, lon) }
    return near.map { track.place[$0] }
  }

  private func distance(_ i: Int, _ lat: Double, _ lon: Double) -> Double {
    guard let y = track.lat[i], let x = track.lon[i] else { return .infinity }
    return (y - lat) * (y - lat) + (x - lon) * (x - lon)
  }

  private func symbol(_ event: TripTrack.Event) -> String { event.kind == .stop ? "parkingsign.circle.fill" : event.kind == .charge ? "bolt.circle.fill" : "fuelpump.circle.fill" }
  private func tint(_ event: TripTrack.Event) -> Color { event.kind == .stop ? .dMuted : event.kind == .charge ? .dElectric : .dEngine }

  private func title(_ event: TripTrack.Event) -> String {
    switch event.kind {
    case .stop: return "Stood in P for " + Words.duration(event.duration)
    case .charge: return event.before ? "Charged before the trip" : "Charged on the way"
    case .refuel: return event.before ? "Refuelled before the trip" : "Refuelled on the way"
    }
  }

  private func detail(_ event: TripTrack.Event) -> String {
    var out: [String] = [event.at.formatted(date: .omitted, time: .shortened)]
    if event.kind != .stop, let a = event.from, let b = event.to { out.append("\(Words.number(a, 0))% to \(Words.number(b, 0))%") }
    if event.kind == .stop, let kwh = event.kwh, kwh > 0 { out.append(Words.number(kwh, 1) + " kWh") }
    if event.kind == .stop, let fuel = event.fuel, fuel > 0 { out.append(Words.number(fuel, 1) + " L") }
    return out.joined(separator: " · ")
  }
}

/// This trip against the period it was opened from.
private struct TripCompare: View {
  let trip: Trip
  let model: TripsModel

  var body: some View {
    if let stats = model.stats, stats.totals.drives > 2, !trip.parked, (trip.km ?? 0) >= 1 {
      let usual = stats.totals
      let pace: Double? = trip.moving > 60_000 ? trip.km.map { $0 / (Double(trip.moving) / 3_600_000) } : nil
      Card("Against " + TripWords.span(stats.from, stats.to, today: stats.today, kind: model.shown?.kind == .custom ? .custom : model.shown?.kind ?? .custom), systemImage: "scalemass.fill") {
        bar("Electricity", "leaf.fill", trip.kwhPer100, usual.kwhPer100, "kWh/100 km", 1, .dElectric)
        if (trip.fuel ?? 0) > 0 { bar("Fuel", "fuelpump.fill", trip.fuelPer100, usual.fuelPer100, "L/100 km", 1, .dEngine) }
        bar("Cost", "creditcard.fill", trip.costPer100, usual.costPer100, trip.currency + "/100 km", 2, .dPurple)
        bar("Speed", "gauge.with.dots.needle.50percent", pace, usual.speed, "km/h", 0, .dBlue)
        InfoNote(text: "The mark is the average of these days.", symbol: "line.diagonal")
      }
    }
  }

  @ViewBuilder private func bar(_ title: String, _ symbol: String, _ value: Double?, _ usual: Double?, _ unit: String, _ digits: Int, _ tint: Color) -> some View {
    if let value, let usual, value >= 0, usual > 0 {
      let top: Double = max(value, usual) * 1.15
      VStack(spacing: 6) {
        HStack {
          Label(title, systemImage: symbol).foregroundStyle(tint)
          Spacer()
          Text(Words.number(value, digits) + " " + unit).monospacedDigit().foregroundStyle(Color.dText)
        }
        .font(.footnote.weight(.semibold))
        GeometryReader { proxy in
          ZStack(alignment: .leading) {
            Capsule().fill(Color.dSurfaceAlt)
            Capsule().fill(tint).frame(width: proxy.size.width * value / top)
            Capsule().fill(Color.dText).frame(width: 3, height: 20).offset(x: proxy.size.width * usual / top - 1.5)
          }
          .frame(maxHeight: .infinity)
        }
        .frame(height: 12).padding(.vertical, 4)
        .environment(\.layoutDirection, .leftToRight)
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(title)
      .accessibilityValue("\(Words.number(value, digits)) \(unit), on average \(Words.number(usual, digits))")
    }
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
        Text(detail.note.isEmpty ? "This trip is still going on." : detail.note).font(.subheadline)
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
