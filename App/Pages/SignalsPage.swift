import Charts
import SwiftUI

/// Signals of the car, read only: those followed on this phone live, and a search over all of them.
struct SignalsPage: View {
  @Environment(Session.self) private var session
  @Environment(\.scenePhase) private var scene
  @State private var search = ""
  @State private var group: SignalGroup?
  @State private var found = [SignalInfo]()
  @State private var groups = [SignalGroup]()
  @State private var next: Int?
  @State private var state = LoadState.idle
  @State private var moreState = LoadState.idle
  @State private var version = 0
  @State private var opened: SignalInfo?
  /// The names of values, for the signals followed: "P" says more than 1.
  @State private var names = [SignalKey: SignalNames]()

  private var searching: Bool { !search.isEmpty || group != nil }

  var body: some View {
    let model = session.signals
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 12) {
        SearchField(prompt: "Search all signals", text: $search)
        if let group { chosen(group).transition(.dArrive) }
        if !searching {
          if model.followed.isEmpty {
            EmptyNote(
              "Nothing followed yet", systemImage: "star.fill",
              message: "Search a signal or open a group, then tap its star. Its value shows here live, with its last changes.")
          } else {
            CardTitle(title: "Followed", systemImage: "star.fill")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), spacing: 12)], spacing: 12) {
              ForEach(model.followed) { signal in
                Button { opened = signal } label: {
                  SignalCard(signal: signal, names: names[signal.id] ?? SignalNames([:]), watching: scene != .background)
                }
                .buttonStyle(PressableStyle())
                .contextMenu {
                  Button("Do not follow", systemImage: "star.slash") {
                    withAnimation(.dSmooth) { model.follow(signal, false) }
                  }
                }
              }
            }
          }
          if !groups.isEmpty { groupTiles } else if state == .loading { SkeletonGrid(count: 6, height: 58) }
        }
        results
      }
      .pageColumn()
      .animation(.dSmooth, value: searching)
      .animation(.dSmooth, value: model.followed)
    }
    .scrollDismissesKeyboard(.interactively)
    .refreshable { await load() }
    .needsWiFi(session)
    .pageBackground()
    .navigationTitle("Signals")
    .sheet(item: $opened) { signal in SignalSheet(signal: signal) }
    .task(id: "\(search)|\(group?.id ?? 0)|\(session.online)") {
      if !search.isEmpty { try? await Task.sleep(for: .milliseconds(400)) }
      if !Task.isCancelled && session.online { await load() }
    }
    .onChange(of: session.car?.id) { _, _ in names = [:] }
    .task(id: "\(model.followed.map(\.id)) \(session.online)") { await name(model.followed) }
  }

  /// One after the other, each asked for once.
  private func name(_ signals: [SignalInfo]) async {
    for signal in signals where names[signal.id] == nil && signal.kind == "whole" {
      let key = "signal \(signal.id)"
      if PageCache.get(key, session) == nil {
        guard session.online, !Task.isCancelled else { return }
        guard let answer = try? await session.request("signals.info", ["signal": signal.id.wire]) else { continue }
        PageCache.put(key, answer, session)
      }
      if let info = PageCache.get(key, session) { names[signal.id] = SignalNames(info) }
    }
  }

  private func chosen(_ group: SignalGroup) -> some View {
    HStack(spacing: 10) {
      IconBadge(symbol: group.symbol, tint: group.tint, size: 34)
      Text(group.name).font(.headline).foregroundStyle(Color.dText)
      Spacer()
      Button("All groups", systemImage: "xmark") { withAnimation(.dSmooth) { self.group = nil } }
        .buttonStyle(PillButtonStyle())
    }
  }

  private var groupTiles: some View {
    VStack(alignment: .leading, spacing: 10) {
      CardTitle(title: "Groups", systemImage: "square.grid.2x2.fill")
      Tiles(minimum: 150) {
        ForEach(groups) { item in
          Button {
            Haptic.select()
            withAnimation(.dSmooth) { group = item }
          } label: {
            HStack(spacing: 10) {
              IconBadge(symbol: item.symbol, tint: item.tint, size: 38)
              VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.footnote.weight(.semibold)).foregroundStyle(Color.dText).lineLimit(2)
                Text("\(item.count)").font(.caption).monospacedDigit().foregroundStyle(Color.dMuted)
              }
              .multilineTextAlignment(.leading)
              Spacer(minLength: 0)
            }
            .padding(10).frame(maxHeight: .infinity).cardSurface(radius: 16, tint: item.tint)
          }
          .buttonStyle(PressableStyle(haptic: false))
        }
      }
    }
    .padding(.top, 6)
  }

  @ViewBuilder private var results: some View {
    if case .failed(let why) = state { RetryNote(message: why) { Task { await load() } } }
    if searching {
      if found.isEmpty {
        if state == .loading { SkeletonRows(count: 6, height: 60) }
        if state == .ready {
          EmptyNote("No signal matches", systemImage: "magnifyingglass", message: "Commands and signals the car cannot read are not listed here.", actionTitle: "Show all") {
            withAnimation(.dSmooth) {
              search = ""
              group = nil
            }
          }
        }
      }
      ForEach(found) { signal in row(signal) }
      if next != nil && !found.isEmpty {
        MoreRows(state: moreState) { Task { await more() } }.id(found.count)
      }
    }
  }

  private func row(_ signal: SignalInfo) -> some View {
    let on = session.signals.follows(signal.id)
    return HStack(spacing: 12) {
      Button { opened = signal } label: {
        HStack(spacing: 12) {
          IconBadge(symbol: signal.symbol, tint: signal.tint, size: 36)
          VStack(alignment: .leading, spacing: 2) {
            Text(signal.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText).lineLimit(2)
            if !signal.address.isEmpty {
              Text(signal.address).font(.caption2.monospaced()).foregroundStyle(Color.dMuted).lineLimit(1)
            }
          }
          .multilineTextAlignment(.leading)
          Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(PressableStyle(scale: 0.98))
      FollowStar(signal: signal, on: on)
    }
    .padding(.horizontal, 12).padding(.vertical, 9)
    .cardSurface(radius: 16)
  }

  // MARK: The car

  private func body(_ after: Int?) -> Row {
    var body = Row()
    let text = search.trimmingCharacters(in: .whitespaces)
    if !text.isEmpty { body["text"] = text }
    if let group { body["group"] = group.wire }
    if let after { body["after"] = after }
    return body
  }

  private func load() async {
    // Without a search only the groups are wanted, and they stay the same.
    if !searching && !groups.isEmpty { return }
    version += 1
    let mine = version
    state = .loading
    moreState = .idle
    if searching { found = [] }
    do {
      let answer = try await session.request("signals.search", body(nil))
      guard mine == version else { return }
      withAnimation(.dSmooth) {
        found = answer.rows("rows").compactMap(SignalInfo.init)
        next = answer.whole("next")
        if !searching { groups = answer.rows("groups").compactMap(SignalGroup.init) }
        state = .ready
      }
    } catch {
      if mine == version { state = Task.isCancelled ? .idle : .failed(error.localizedDescription) }
    }
  }

  private func more() async {
    guard let after = next, moreState != .loading else { return }
    let mine = version
    moreState = .loading
    do {
      let answer = try await session.request("signals.search", body(after))
      guard mine == version else { return }
      let known = Set(found.map(\.id))
      found += answer.rows("rows").compactMap(SignalInfo.init).filter { !known.contains($0.id) }
      next = answer.whole("next")
      moreState = .idle
    } catch {
      if mine == version { moreState = .failed(error.localizedDescription) }
    }
  }
}

struct SignalGroup: Identifiable {
  let wire: Any
  let id: Int
  let name: String
  let count: Int

  init?(_ row: Row) {
    guard let key = row["group"], !(key is NSNull) else { return nil }
    wire = key
    id = row.whole("group") ?? String(describing: key).hashValue
    name = row.str("name")
    count = row.int("count")
  }

  private var look: (String, Color) { SignalLook.of(name) }
  var symbol: String { look.0 }
  var tint: Color { look.1 }
}

private enum SignalLook {
  static func of(_ name: String) -> (String, Color) {
    let name = name.lowercased()
    for (words, symbol, tint) in table where words.contains(where: { name.contains($0) }) {
      return (symbol, tint)
    }
    return ("waveform.path.ecg", .dAccent)
  }

  private static let table: [([String], String, Color)] = [
    (["charg", "plug"], "bolt.fill", .dElectric), (["battery", "cell", "soc", "volt"], "battery.75percent", .dElectric),
    (["tyre", "tire", "wheel press"], "circle.circle.fill", .dWarning), (["seat", "belt"], "carseat.left.fill", .dHeat),
    (["door", "lock", "trunk", "hood", "window", "body"], "car.side.fill", .dBlue),
    (["climate", "temp", "fan", "air", "a/c"], "fan.fill", .dCool), (["light", "lamp", "beam"], "headlight.high.beam.fill", .dAmber),
    (["engine", "fuel", "motor"], "engine.combustion.fill", .dEngine), (["speed", "odo", "trip"], "speedometer", .dBlue),
    (["gear", "drive", "brake", "pedal", "steer", "chassis"], "steeringwheel", .dPurple),
    (["radar", "adas", "park", "camera", "blind"], "sensor.fill", .dDanger),
    (["sound", "audio", "media", "volume", "speaker"], "speaker.wave.2.fill", .dAmber),
    (["screen", "display", "hud", "bright", "theme"], "display", .dPurple), (["time", "date", "clock"], "clock.fill", .dBlue),
  ]
}

private extension SignalInfo {
  var symbol: String { SignalLook.of(name).0 }
  var tint: Color { SignalLook.of(name).1 }
}

private struct FollowStar: View {
  @Environment(Session.self) private var session
  let signal: SignalInfo
  let on: Bool

  var body: some View {
    Button {
      if on { Haptic.tap() } else { Haptic.success() }
      withAnimation(.dBouncy) { session.signals.follow(signal, !on) }
    } label: {
      Image(systemName: on ? "star.fill" : "star").font(.headline)
        .foregroundStyle(on ? Color.dAmber : Color.dMuted)
        .contentTransition(.symbolEffect(.replace))
        .frame(width: 42, height: 42).contentShape(Rectangle())
    }
    .buttonStyle(PressableStyle(haptic: false))
    .accessibilityLabel(on ? "Do not follow" : "Follow")
  }
}

// MARK: - Live

/// The words for a value, when the car has names for it.
private struct SignalNames {
  let names: [Int: String]
  init(_ info: Row) {
    var names = [Int: String]()
    for state in info.rows("states") { if let v = state.whole("value") { names[v] = state.str("name") } }
    self.names = names
  }

  func text(_ live: SignalLive) -> String {
    if let text = live.text { return text }
    guard let value = live.value else { return "—" }
    if value == value.rounded(), abs(value) < 1e9, let name = names[Int(value)] { return name }
    return Words.number(value, 3)
  }
}

/// Is asked for only while it is on screen.
private struct Watching: ViewModifier {
  @Environment(Session.self) private var session
  let id: SignalKey
  let on: Bool
  @State private var shown = false
  @State private var counted = false

  func body(content: Content) -> some View {
    content
      .onAppear { set(shown: true, on: on) }
      .onDisappear { set(shown: false, on: on) }
      .onChange(of: on) { _, now in set(shown: shown, on: now) }
  }

  private func set(shown now: Bool, on: Bool) {
    shown = now
    let wanted = now && on
    guard wanted != counted else { return }
    counted = wanted
    if wanted { session.signals.appear(id) } else { session.signals.disappear(id) }
  }
}

private struct SignalCard: View {
  @Environment(Session.self) private var session
  let signal: SignalInfo
  let names: SignalNames
  let watching: Bool

  var body: some View {
    let live = session.signals.live(signal.id)
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Image(systemName: signal.symbol).foregroundStyle(signal.tint).accessibilityHidden(true)
        Text(signal.name).font(.caption.weight(.semibold)).foregroundStyle(Color.dMuted).lineLimit(1)
        Spacer(minLength: 0)
        StatusDot(color: live.fresh ? .dSuccess : .dMuted, size: 6)
      }
      RollingText(text: names.text(live), size: 24).opacity(live.fresh ? 1 : 0.5).lineLimit(1).minimumScaleFactor(0.6)
      // Not read now: the line of before is only a shadow.
      Spark(points: live.points, tint: signal.tint).frame(height: 38).opacity(live.fresh ? 1 : 0.35)
    }
    .padding(14)
    .cardSurface(tint: signal.tint)
    .modifier(Watching(id: signal.id, on: watching))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(signal.name)
    .accessibilityValue(names.text(live))
  }
}

/// The last changes as steps; the last value reaches to the edge.
private struct Spark: View {
  let points: [SignalLive.Point]
  let tint: Color

  var body: some View {
    TimelineView(.periodic(from: .now, by: 2)) { context in
      Canvas { drawing, size in
        guard let line = path(size, context.date) else { return }
        var under = line
        under.addLine(to: CGPoint(x: size.width, y: size.height))
        under.addLine(to: CGPoint(x: 0, y: size.height))
        under.closeSubpath()
        drawing.fill(under, with: .color(tint.opacity(0.16)))
        drawing.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
      }
    }
    .accessibilityHidden(true)
  }

  private func path(_ size: CGSize, _ now: Date) -> Path? {
    let recent = points.suffix(60)
    guard let first = recent.first, size.width > 0 else { return nil }
    let values = recent.map(\.value)
    let low = values.min() ?? 0
    let span = max((values.max() ?? 1) - low, 0.0001)
    let time = max(10, now.timeIntervalSince(first.at))
    func x(_ at: Date) -> CGFloat { size.width * at.timeIntervalSince(first.at) / time }
    func y(_ v: Double) -> CGFloat {
      values.count < 2 ? size.height / 2 : size.height - 3 - (size.height - 6) * (v - low) / span
    }
    var path = Path()
    path.move(to: CGPoint(x: 0, y: y(first.value)))
    for point in recent.dropFirst() {
      let before = path.currentPoint?.y ?? 0
      path.addLine(to: CGPoint(x: x(point.at), y: before))
      path.addLine(to: CGPoint(x: x(point.at), y: y(point.value)))
    }
    path.addLine(to: CGPoint(x: size.width, y: path.currentPoint?.y ?? 0))
    return path
  }
}

private struct SignalSheet: View {
  @Environment(Session.self) private var session
  @Environment(\.scenePhase) private var scene
  let signal: SignalInfo
  @State private var info = Row()
  @State private var problem = ""

  var body: some View {
    let live = session.signals.live(signal.id)
    let names = SignalNames(info)
    ScrollView {
      VStack(spacing: 16) {
        HStack(spacing: 14) {
          IconBadge(symbol: signal.symbol, tint: signal.tint, size: 52)
          VStack(alignment: .leading, spacing: 2) {
            Text(signal.name).font(.headline).foregroundStyle(Color.dText)
            Text(signal.address).font(.caption.monospaced()).foregroundStyle(Color.dMuted).textSelection(.enabled)
          }
          Spacer(minLength: 0)
          FollowStar(signal: signal, on: session.signals.follows(signal.id))
        }
        VStack(alignment: .leading, spacing: 10) {
          RollingText(text: names.text(live), size: 46).opacity(live.fresh ? 1 : 0.5).lineLimit(2).minimumScaleFactor(0.5)
          if live.points.count > 1 { chart(live) }
          facts(live)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .cardSurface(tint: signal.tint)
        .modifier(Watching(id: signal.id, on: scene != .background))
        if !problem.isEmpty { RetryNote(message: problem) { Task { await load() } } }
        states(names, live)
        if !info.str("notes").isEmpty {
          Card("Notes", systemImage: "note.text") {
            Text(info.str("notes")).font(.footnote).foregroundStyle(Color.dText).textSelection(.enabled)
          }
        }
      }
      .padding(18)
    }
    .background(Color.dBackground.ignoresSafeArea())
    .sheetSizes()
    .task { await load() }
  }

  private func chart(_ live: SignalLive) -> some View {
    Chart(Array(live.points.enumerated()), id: \.offset) { _, point in
      LineMark(x: .value("Time", point.at), y: .value("Value", point.value))
        .interpolationMethod(.stepEnd)
        .foregroundStyle(signal.tint)
        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
    }
    .chartYScale(domain: .automatic(includesZero: false))
    .frame(height: 170)
    .accessibilityLabel("Changes since this page is open")
  }

  private func facts(_ live: SignalLive) -> some View {
    let values = live.points.map(\.value)
    return FlowLayout(spacing: 8) {
      if !live.fresh { FactChip(text: live.known ? "Not read now" : session.online ? "Waiting" : "Not connected", symbol: "clock", tint: .dMuted) }
      if values.count > 1 {
        FactChip(text: Words.number(values.min(), 3), symbol: "arrow.down.to.line", tint: .dBlue)
        FactChip(text: Words.number(values.max(), 3), symbol: "arrow.up.to.line", tint: .dDanger)
      }
      if let range = range {
        FactChip(text: range, symbol: "arrow.left.and.right", tint: .dPurple)
      }
      ForEach(info.texts("groups"), id: \.self) { name in
        FactChip(text: name, symbol: SignalLook.of(name).0, tint: SignalLook.of(name).1)
      }
    }
  }

  private var range: String? {
    guard let both = info["range"] as? [Any], both.count == 2 else { return nil }
    let row: Row = ["a": both[0], "b": both[1]]
    guard let a = row.num("a"), let b = row.num("b") else { return nil }
    return Words.number(a, 2) + " to " + Words.number(b, 2)
  }

  @ViewBuilder private func states(_ names: SignalNames, _ live: SignalLive) -> some View {
    if !names.names.isEmpty {
      Card("States", systemImage: "list.bullet") {
        FlowLayout(spacing: 8) {
          ForEach(names.names.keys.sorted(), id: \.self) { value in
            let on = live.value == Double(value)
            HStack(spacing: 6) {
              Text("\(value)").font(.caption2.monospaced()).foregroundStyle(on ? Color.dOnAccent : Color.dMuted)
              Text(names.names[value] ?? "").foregroundStyle(on ? Color.dOnAccent : Color.dText)
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().fill(on ? Color.dAccent : Color.dSurfaceAlt))
          }
        }
        .animation(.dSnappy, value: live.value)
      }
    }
  }

  private func load() async {
    problem = ""
    let name = "signal \(signal.id)"
    if let known = PageCache.get(name, session) { info = known }
    do {
      let answer = try await session.request("signals.info", ["signal": signal.id.wire])
      PageCache.put(name, answer, session)
      withAnimation(.dSmooth) { info = answer }
    } catch {
      if info.isEmpty { problem = error.localizedDescription }
    }
  }
}
