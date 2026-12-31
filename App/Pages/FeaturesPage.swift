import SwiftUI

/// DiaaTool's own settings on the car: whatever sections and rows it sends, drawn one way.
struct FeaturesPage: View {
  @Environment(Session.self) private var session
  @State private var sections: [FeatureSection] = []
  @State private var state = LoadState.idle

  var body: some View {
    ScrollView {
      VStack(spacing: 14) {
        AwayNote(known: !sections.isEmpty, symbol: "slider.horizontal.3", message: "What DiaaTool does on the car, and its settings, appear here as soon as it is reached.")
        if case .failed(let why) = state, session.online { RetryNote(message: why) { Task { await load() } } }
        if sections.isEmpty {
          if session.online && state != .ready { SkeletonGrid(count: 8, height: 118) }
        } else {
          head
          Tiles {
            ForEach(Array(sections.enumerated()), id: \.element.id) { i, section in
              NavigationLink {
                FeatureSectionPage(section: section.id, title: section.title)
              } label: {
                FeatureTile(section: section)
              }
              .buttonStyle(PressableStyle())
              .appearStagger(i)
            }
          }
        }
      }
      .pageColumn(1120)
      .animation(.dSmooth, value: session.online)
    }
    .refreshable { await load() }
    .pageBackground()
    .navigationTitle("DiaaTool settings")
    .task(id: session.online) { await load() }
  }

  private var head: some View {
    let switched: [FeatureSection] = sections.filter { $0.on != nil }
    let on: Int = switched.filter { $0.on == true }.count
    return PageHead(
      on == switched.count ? "All \(on) on" : "\(on) of \(switched.count) on", note: "What DiaaTool does on the car. A change works there at once.",
      symbol: "switch.2", lit: on > 0)
  }

  private func load() async {
    if sections.isEmpty, let known = PageCache.get("features", session) { take(known) }
    guard session.online else { return }
    state = .loading
    do {
      let answer = try await session.request("features.list")
      PageCache.put("features", answer, session)
      take(answer)
      state = .ready
    } catch {
      if !Task.isCancelled { state = .failed(error.localizedDescription) }
    }
  }

  private func take(_ row: Row) {
    withAnimation(.dSmooth) { sections = row.rows("sections").map(FeatureSection.init) }
  }
}

struct FeatureSection: Identifiable, Equatable {
  let id: String
  let title: String
  let on: Bool?
  let count: Int

  init(_ row: Row) {
    id = row.str("section")
    title = row.str("title")
    on = row.has("on") ? row.flag("on") : nil
    count = row.int("count")
  }

  /// What it does, in a few words; empty for a section this app does not know yet.
  static func about(_ id: String) -> String {
    switch id {
    case "panels": return "The gestures that open them"
    case "split": return "Two apps side by side"
    case "blindspot": return "The side cameras while indicating"
    case "themes": return "Moving pictures behind everything"
    case "sounds": return "What people around the car hear"
    case "weather": return "The forecast on the car's screen"
    case "wifi": return "Finds its Wi-Fi again by itself"
    case "faceid": return "Sees who sits at the wheel"
    case "sleep": return "What goes on while it sleeps"
    case "links": return "How they reach the car"
    default: return ""
    }
  }

  static func symbol(_ id: String) -> String {
    switch id {
    case "panels": return "hand.draw.fill"
    case "split": return "rectangle.split.2x1.fill"
    case "blindspot": return "eye.trianglebadge.exclamationmark.fill"
    case "themes": return "photo.on.rectangle.angled"
    case "sounds": return "speaker.wave.3.fill"
    case "weather": return "cloud.sun.fill"
    case "wifi": return "wifi"
    case "faceid": return "faceid"
    case "sleep": return "moon.zzz.fill"
    case "links": return "antenna.radiowaves.left.and.right"
    default: return "slider.horizontal.3"
    }
  }

  static func tint(_ id: String) -> Color {
    switch id {
    case "panels", "themes", "faceid": return .dPurple
    case "split", "wifi", "weather": return .dBlue
    case "blindspot": return .dDanger
    case "sounds": return .dWarning
    case "sleep": return .dMuted
    default: return .dAccent
    }
  }
}

private struct FeatureTile: View {
  let section: FeatureSection
  var body: some View {
    let off: Bool = section.on == false
    let tint: Color = off ? .dMuted : FeatureSection.tint(section.id)
    let about: String = FeatureSection.about(section.id)
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top) {
        IconBadge(symbol: FeatureSection.symbol(section.id), tint: tint)
        Spacer(minLength: 0)
        if let on = section.on { ArtTag(text: on ? "On" : "Off", tint: on ? .dSuccess : .dMuted) }
      }
      VStack(alignment: .leading, spacing: 3) {
        Text(section.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
        Text(about.isEmpty ? Health.count(section.count, "setting", "settings") : about).font(.caption).foregroundStyle(Color.dMuted)
      }
      .multilineTextAlignment(.leading)
      .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .padding(14)
    .cardSurface(tint: off ? nil : tint)
    .accessibilityElement(children: .combine)
  }
}

// MARK: - One section

struct FeatureRow: Identifiable, Equatable {
  enum Kind: Equatable {
    case toggle(Bool)
    case number(Int)
    case choice(String)
  }
  struct Choice: Equatable, Identifiable {
    let value: String
    let name: String
    var id: String { value }
  }

  let id: String
  let title: String
  let help: String
  let kind: Kind
  let low: Int
  let high: Int
  let step: Int
  let unit: String
  let choices: [Choice]
  let cutsLink: Bool
  let blocked: String

  init?(_ row: Row) {
    id = row.str("key")
    guard !id.isEmpty else { return nil }
    title = row.str("title")
    help = row.str("help")
    switch row.str("type") {
    case "bool": kind = .toggle(row.flag("value"))
    case "int": kind = .number(row.int("value"))
    case "choice": kind = .choice(row.str("value"))
    default: return nil
    }
    low = row.int("min")
    high = max(low, row.has("max") ? row.int("max") : 100)
    step = max(1, row.int("step"))
    unit = row.str("unit")
    choices = row.rows("choices").map { Choice(value: $0.str("value"), name: $0.str("name")) }
    cutsLink = row.flag("cutsLink")
    blocked = row.str("blocked")
  }
}

private struct FeatureSectionPage: View {
  let section: String
  let title: String

  var body: some View {
    ScrollView {
      VStack(spacing: 14) {
        PageHead(title, note: FeatureSection.about(section), symbol: FeatureSection.symbol(section), tint: FeatureSection.tint(section))
        FeatureRows(section: section)
      }
      .pageColumn(640)
    }
    .pageBackground()
    .navigationTitle("Settings")
    .navigationBarTitleDisplayMode(.inline)
  }
}

/// The settings of one section in one card, each changed at once; also inside the pages they belong to.
struct FeatureRows: View {
  let section: String
  /// What stands over them on a page of its own subject.
  var title: String?
  /// A setting was changed: the page may say something else now.
  var changed: () -> Void = {}
  @Environment(Session.self) private var session
  @State private var rows: [FeatureRow] = []
  @State private var state = LoadState.idle
  @State private var working: Set<String> = []
  @State private var question: Question?

  var body: some View {
    VStack(spacing: 14) {
      if case .failed(let why) = state { RetryNote(message: why) { Task { await load() } } }
      if rows.isEmpty {
        if session.online && state != .ready { SkeletonRows(count: 3) }
      } else {
        Card(title, systemImage: "slider.horizontal.3") {
          VStack(spacing: 0) {
            ForEach(rows) { row in
              if row.id != rows.first?.id { Divider().overlay(Color.dBorder.opacity(0.4)) }
              FeatureEditor(row: row, busy: working.contains(row.id)) { value in change(row, value) }
                .transition(.opacity)
            }
          }
        }
      }
    }
    .disabled(!session.online)
    .animation(.dSmooth, value: rows)
    .asks($question)
    .task(id: session.online) { await load() }
  }

  private func load() async {
    let key = "features." + section
    if rows.isEmpty, let known = PageCache.get(key, session) { take(known) }
    guard session.online else { return }
    state = .loading
    do {
      let answer = try await session.request("features.list", ["section": section])
      PageCache.put(key, answer, session)
      take(answer)
      state = .ready
    } catch {
      if !Task.isCancelled { state = .failed(error.localizedDescription) }
    }
  }

  private func take(_ row: Row) { rows = row.rows("rows").compactMap(FeatureRow.init) }

  private func change(_ row: FeatureRow, _ value: Any) {
    guard row.cutsLink else { return send(row, value, confirmed: false) }
    question = Question(
      title: "This can end the connection",
      message: "\(row.title) is part of how this \(Own.name) reaches the car. After the change the app may not be able to come back by itself.",
      button: "Change it"
    ) { send(row, value, confirmed: true) }
  }

  private func send(_ row: FeatureRow, _ value: Any, confirmed: Bool) {
    guard !working.contains(row.id) else { return }
    working.insert(row.id)
    var body: Row = ["key": row.id, "value": value]
    if confirmed { body["confirmed"] = true }
    Task { @MainActor in
      defer { working.remove(row.id) }
      do {
        let answer = try await session.request("features.set", body)
        guard let now = FeatureRow(answer.obj("row")), let i = rows.firstIndex(where: { $0.id == now.id }) else { return }
        rows[i] = now
        Haptic.success()
        changed()
        // One setting can open or close others.
        await load()
      } catch {
        Haptic.error()
        session.toast(error.localizedDescription, .error)
      }
    }
  }
}

private struct FeatureEditor: View {
  let row: FeatureRow
  let busy: Bool
  let change: (Any) -> Void
  @State private var draft: Double?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      control
      if !row.help.isEmpty {
        Text(row.help).font(.caption).foregroundStyle(Color.dMuted).fixedSize(horizontal: false, vertical: true)
      }
      if !row.blocked.isEmpty {
        FactChip(text: row.blocked, symbol: "lock.fill", tint: .dWarning)
      } else if row.cutsLink {
        FactChip(text: "Can end this connection", symbol: "wifi.exclamationmark", tint: .dWarning)
      }
    }
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .shimmer(busy)
    .disabled(busy || !row.blocked.isEmpty)
    .opacity(row.blocked.isEmpty ? 1 : 0.65)
  }

  private var name: some View {
    Text(row.title).font(.subheadline.weight(.medium)).foregroundStyle(Color.dText)
  }

  @ViewBuilder private var control: some View {
    switch row.kind {
    case .toggle(let on):
      Toggle(isOn: Binding(get: { on }, set: { change($0) })) { name }.tint(Color.dAccent)
    case .number(let value): number(value)
    case .choice(let value): choice(value)
    }
  }

  private func number(_ value: Int) -> some View {
    let shown: Double = draft ?? Double(value)
    let whole = Int(shown.rounded())
    return VStack(spacing: 6) {
      HStack {
        name
        Spacer(minLength: 8)
        RollingText(text: row.unit.isEmpty ? "\(whole)" : "\(whole) \(row.unit)", size: 17, color: .dAccent)
      }
      if row.high > row.low {
        Slider(
          value: Binding(get: { min(Double(row.high), max(Double(row.low), shown)) }, set: { draft = $0 }),
          in: Double(row.low)...Double(row.high), step: Double(row.step)
        ) {
          Text(row.title)
        } onEditingChanged: { editing in
          guard !editing, let draft else { return }
          let next = Int(draft.rounded())
          if next != value { change(next) } else { self.draft = nil }
        }
        .tint(Color.dAccent)
        .onChange(of: value) { _, _ in draft = nil }
        .onChange(of: busy) { _, now in if !now { draft = nil } }
      }
    }
  }

  @ViewBuilder private func choice(_ value: String) -> some View {
    let pick = Binding(get: { value }, set: { if $0 != value { change($0) } })
    if row.choices.count <= 3 && row.choices.allSatisfy({ $0.name.count < 14 }) {
      VStack(alignment: .leading, spacing: 8) {
        name
        Picker(row.title, selection: pick) {
          ForEach(row.choices) { Text($0.name).tag($0.value) }
        }
        .pickerStyle(.segmented)
      }
    } else {
      HStack {
        name
        Spacer(minLength: 8)
        Picker(row.title, selection: pick) {
          ForEach(row.choices) { Text($0.name).tag($0.value) }
        }
        .labelsHidden().pickerStyle(.menu)
      }
    }
  }
}
