import SwiftUI

struct LogsPage: View {
  private enum Part: String, CaseIterable {
    case activity = "Activity"
    case system = "System"
    case session = "This app"
    case settings = "Settings"
  }

  @Environment(Session.self) private var session
  @State private var part = Part.activity
  @State private var search = ""
  @State private var level = ""
  @State private var question: Question?
  private let model = LogsModel.shared

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 10) {
        Picker("Log", selection: $part) {
          ForEach(Part.allCases, id: \.self) { part in Text(part.rawValue).tag(part) }
        }
        .pickerStyle(.segmented)
        if part != .settings { SearchField(prompt: "Search", text: $search) }
        if !levels.isEmpty { ChipPicker(options: levels, selection: $level) }
        switch part {
        case .activity: activity
        case .system: system
        case .session: own
        case .settings: LogSettingsView()
        }
      }
      .pageColumn()
      .animation(.dSmooth, value: part)
    }
    .scrollDismissesKeyboard(.interactively)
    .refreshable { await load(force: true) }
    .needsWiFi(session)
    .pageBackground()
    .navigationTitle("Logs")
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        if part != .settings {
          Menu("Log actions", systemImage: "ellipsis.circle") {
            ExportLink(title: "Share what is shown", item: export)
            if part == .activity && model.newest > 0 {
              Button("Clear the activity log", systemImage: "trash", role: .destructive, action: askClear)
            }
          }
        }
      }
    }
    .asks($question)
    .onChange(of: part) { _, _ in
      Haptic.select()
      search = ""
      level = ""
    }
    .task(id: "\(part.rawValue) \(session.online)") { await load() }
  }

  private func load(force: Bool = false) async {
    switch part {
    case .activity: await model.loadActivity(session, force: force)
    case .system: await model.loadSystem(session, force: force)
    case .session, .settings: break
    }
  }

  // MARK: Filters

  private var levels: [(value: String, title: String)] {
    let known: [String]
    switch part {
    case .activity: known = Array(Set(model.entries.map(\.level)).filter { !$0.isEmpty }).sorted()
    case .system: known = ["F", "E", "W"].filter { level in model.lines.contains { $0.level == level } }
    case .session, .settings: known = []
    }
    guard known.count > 1 else { return [] }
    return [("", "All")] + known.map { ($0, LogLine.title(of: $0)) }
  }

  private func fits(_ text: String, _ its: String) -> Bool {
    (level.isEmpty || its == level) && (search.isEmpty || text.localizedCaseInsensitiveContains(search))
  }

  private var entries: [LogEntry] { model.entries.filter { fits($0.text + " " + $0.source, $0.level) } }
  private var lines: [LogLine] { model.lines.filter { fits($0.text, $0.level) } }
  private var ownLines: [String] {
    session.log.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
  }

  private var export: ExportText {
    let name = part.rawValue + " log " + Words.wire(Date(), "yyyy-MM-dd HH.mm")
    switch part {
    case .activity:
      let rows = entries.map(\.row)
      return ExportText(name: name, csv: true) { csv(rows) }
    case .system:
      let text = lines.map(\.text)
      return ExportText(name: name, csv: false) { text.joined(separator: "\n") }
    case .session, .settings:
      let text = ownLines
      return ExportText(name: name, csv: false) { text.joined(separator: "\n") }
    }
  }

  private func askClear() {
    question = Question(
      title: "Clear the activity log?",
      message: "Entries up to the newest one shown here are deleted in the car for good.", button: "Clear"
    ) { Task { await model.clear(session) } }
  }

  // MARK: Lists

  @ViewBuilder private var activity: some View {
    if case .failed(let why) = model.activityState {
      RetryNote(message: why) { Task { await load(force: true) } }
    }
    let shown = entries
    if shown.isEmpty && model.next == 0 {
      if model.activityState == .ready { none }
      if model.activityState == .loading { SkeletonRows(count: 8, height: 60) }
    }
    ForEach(shown) { entry in EntryRow(entry: entry) }
    if model.next > 0 {
      MoreRows(state: model.moreState) { Task { await model.moreActivity(session) } }.id(model.next)
    }
  }

  @ViewBuilder private var system: some View {
    if case .failed(let why) = model.systemState {
      RetryNote(message: why) { Task { await load(force: true) } }
    } else if model.systemState == .loading && model.lines.isEmpty {
      SkeletonRows(count: 8, height: 60)
    } else if lines.isEmpty && model.systemState == .ready {
      none
    }
    ForEach(lines) { line in
      LogText(text: line.text, tint: LogLine.tint(of: line.level))
    }
  }

  @ViewBuilder private var own: some View {
    let shown = ownLines
    if shown.isEmpty { none }
    ForEach(shown.indices.reversed(), id: \.self) { i in LogText(text: shown[i], tint: .dBorder) }
  }

  private var none: some View {
    EmptyNote("Nothing to show", systemImage: "list.bullet.rectangle", message: "No entry matches.")
  }
}

struct LogEntry: Identifiable {
  let id: Int
  let row: Row
  let time: Int
  let level: String
  let source: String
  let text: String

  init(_ id: Int, _ row: Row) {
    self.id = id
    self.row = row
    time = row.int("time")
    level = row.str("level")
    source = row.str("source")
    text = row.str("text")
  }
}

struct LogLine: Identifiable {
  let id: Int
  let text: String
  let level: String

  /// The level of a logcat line in its usual forms: " E/Tag" or " 123 456 E Tag:".
  init(_ id: Int, _ text: String) {
    self.id = id
    self.text = text
    let found = text.split(separator: " ", maxSplits: 8).prefix(8).first { part in
      guard let first = part.first, "VDIWEF".contains(first) else { return false }
      return part.count == 1 || part.dropFirst().first == "/"
    }
    level = found.map { String($0.prefix(1)) } ?? ""
  }

  static func title(of level: String) -> String {
    switch level {
    case "F": return "Fatal"
    case "E": return "Errors"
    case "W": return "Warnings"
    default: return Words.title(level)
    }
  }

  static func tint(of level: String) -> Color {
    let level = level.uppercased()
    if level.hasPrefix("E") || level.hasPrefix("F") { return .dDanger }
    if level.hasPrefix("W") { return .dWarning }
    if level.hasPrefix("S") { return .dSuccess }
    if level.hasPrefix("I") { return .dBlue }
    return .dBorder
  }
}

private struct EntryRow: View {
  let entry: LogEntry
  @State private var open = false

  var body: some View {
    let tint = LogLine.tint(of: entry.level)
    HStack(alignment: .top, spacing: 12) {
      Capsule().fill(tint).frame(width: 4)
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          Text(Words.date(entry.time).formatted(.dateTime.day().month().hour().minute().second()))
            .monospacedDigit()
          if !entry.source.isEmpty { Text("· " + entry.source).lineLimit(1) }
          Spacer(minLength: 0)
          if !entry.level.isEmpty { Text(Words.title(entry.level)).foregroundStyle(tint).fontWeight(.semibold) }
        }
        .font(.caption2).foregroundStyle(Color.dMuted)
        Text(entry.text).font(.footnote).foregroundStyle(Color.dText).lineLimit(open ? nil : 3)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding(12)
    .cardSurface(radius: 14)
    .onTapGesture { withAnimation(.dSmooth) { open.toggle() } }
    .contextMenu {
      Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = entry.text }
    }
    .accessibilityElement(children: .combine)
  }
}

private struct LogText: View {
  let text: String
  let tint: Color
  var body: some View {
    HStack(alignment: .top, spacing: 8) {
      Capsule().fill(tint).frame(width: 3)
      Text(text).font(.caption2.monospaced()).foregroundStyle(Color.dText).textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .fixedSize(horizontal: false, vertical: true)
  }
}

private struct LogSettingsView: View {
  var body: some View {
    SettingsForm(get: "logs.settings.get", set: "logs.settings.set", sections: Self.sections)
  }

  private static let sections: [SettingSection] = [
    SettingSection(title: "What the car writes down", symbol: "square.and.pencil", fields: [
      SettingField(key: "logs_enabled", title: "Keep an activity log", kind: .toggle),
      SettingField(key: "log_successful_automations", title: "Automations that ran", kind: .toggle),
      SettingField(key: "log_failed_holds", title: "Holds that failed", kind: .toggle),
      SettingField(key: "log_scanned_conditions", title: "Every checked condition", kind: .toggle,
        note: "Very detailed. For finding a problem only."),
      SettingField(key: "log_detection_errors", title: "Detection errors", kind: .toggle),
      SettingField(key: "log_limit", title: "Entries to keep", kind: .optional(unit: "", hint: "Number")),
    ])
  ]
}
