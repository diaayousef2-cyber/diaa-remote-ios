import Charts
import SwiftUI
import UIKit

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
  @State private var level: LogLevel?
  @State private var bin: Int?
  @State private var question: Question?
  private let model = LogsModel.shared

  var body: some View {
    let items = items
    let bins = LogBins(items)
    let found = items.filter { fits($0, bins) }
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 10) {
        Picker("Log", selection: $part) {
          ForEach(Part.allCases, id: \.self) { part in Text(part.rawValue).tag(part) }
        }
        .pickerStyle(.segmented)
        switch part {
        case .settings: LogSettingsView()
        case .session: own
        case .activity, .system:
          if !items.isEmpty {
            if part == .activity { head(items) }
            LevelTiles(items: items, level: $level)
            if let bins { LogHistogram(bins: bins, level: level, bin: $bin) }
          }
          SearchField(prompt: "Search", text: $search)
          list(found)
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
            ExportLink(title: "Share what is shown", item: export(found))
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
      level = nil
      bin = nil
    }
    .onChange(of: model.entries.count) { _, _ in bin = nil }
    .task(id: "\(part.rawValue) \(session.online)") { await load() }
  }

  private var items: [LogItem] {
    switch part {
    case .activity: return model.entries
    case .system: return model.lines
    case .session, .settings: return []
    }
  }

  private func fits(_ item: LogItem, _ bins: LogBins?) -> Bool {
    if let level, item.level != level { return false }
    if let bin, let bins, !bins.contains(item.date, in: bin) { return false }
    guard !search.isEmpty else { return true }
    return item.text.localizedCaseInsensitiveContains(search)
      || item.source.localizedCaseInsensitiveContains(search)
  }

  private func load(force: Bool = false) async {
    switch part {
    case .activity: await model.loadActivity(session, force: force)
    case .system: await model.loadSystem(session, force: force)
    case .session, .settings: break
    }
  }

  private func export(_ found: [LogItem]) -> ExportText {
    let name = part.rawValue + " log " + Words.wire(Date(), "yyyy-MM-dd HH.mm")
    if part == .activity {
      let rows = found.map(\.row)
      return ExportText(name: name, csv: true) { csv(rows) }
    }
    let text = part == .session ? session.log : found.reversed().map { $0.row.str("text") }
    return ExportText(name: name, csv: false) { text.joined(separator: "\n") }
  }

  private func askClear() {
    question = Question(
      title: "Clear the activity log?",
      message: "Entries up to the newest one shown here are deleted in the car for good.", button: "Clear"
    ) { Task { await model.clear(session) } }
  }

  // MARK: Lists

  @ViewBuilder private func list(_ found: [LogItem]) -> some View {
    let state = part == .activity ? model.activityState : model.systemState
    let more = part == .activity && model.next > 0
    if case .failed(let why) = state {
      RetryNote(message: why) { Task { await load(force: true) } }
    }
    if found.isEmpty && !more {
      if state == .ready {
        if narrowed {
          EmptyNote("Nothing matches", systemImage: "line.3.horizontal.decrease.circle", message: "No line fits the search and the choices above.", actionTitle: "Show all") {
            widen()
          }
        } else {
          EmptyNote(
            part == .activity ? "The log is empty" : "Nothing went wrong", systemImage: "checkmark.seal.fill",
            message: part == .activity ? "What DiaaTool does on the car is written down here: automations, charging, links, faults." : "Android has no warnings or errors to show.")
        }
      } else if state == .loading {
        SkeletonRows(count: 8, height: 64)
      }
    }
    let groups = LogGroup.collapse(found)
    ForEach(groups.indices, id: \.self) { i in
      if let title = heading(groups, i) {
        Text(title).font(.subheadline.weight(.bold)).foregroundStyle(Color.dText)
          .padding(.top, 8).accessibilityAddTraits(.isHeader)
      }
      LogRow(group: groups[i], search: search)
    }
    if more {
      MoreRows(state: model.moreState) { Task { await model.moreActivity(session) } }.id(model.next)
    }
  }

  private var narrowed: Bool { level != nil || bin != nil || !search.isEmpty }

  private func widen() {
    withAnimation(.dSmooth) {
      level = nil
      bin = nil
      search = ""
    }
  }

  /// Whether something went wrong today; a plus while older lines of today are not loaded yet.
  private func head(_ items: [LogItem]) -> some View {
    let today: [LogItem] = items.filter { $0.date.map(Calendar.current.isDateInToday) ?? false }
    let wrong: [LogItem] = today.filter { $0.level == .error }
    let all: Bool = model.next == 0 || today.count < items.count
    let title: String = wrong.isEmpty ? (all ? "No errors today" : "No errors so far") : "\(wrong.count)" + (all ? "" : "+") + (wrong.count == 1 && all ? " error today" : " errors today")
    return Button {
      guard !wrong.isEmpty else { return }
      Haptic.select()
      withAnimation(.dSnappy) { level = level == .error ? nil : .error }
    } label: {
      PageHead(
        title, note: wrong.first.map { "Last: " + $0.text } ?? (today.isEmpty ? "Nothing was written down today." : Health.count(today.count, "line", "lines") + (all ? "" : " or more") + " today"),
        symbol: wrong.isEmpty ? "checkmark.seal.fill" : "exclamationmark.triangle.fill", tint: wrong.isEmpty ? .dSuccess : .dDanger)
    }
    .buttonStyle(PressableStyle(haptic: false, scale: 0.98))
    .disabled(wrong.isEmpty)
    .accessibilityHint(wrong.isEmpty ? "" : "Shows only the errors")
  }

  /// Said once at the first line of each hour.
  private func heading(_ groups: [LogGroup], _ i: Int) -> String? {
    guard let date = groups[i].item.date else { return nil }
    if i > 0, let before = groups[i - 1].item.date,
      Calendar.current.isDate(before, equalTo: date, toGranularity: .hour)
    {
      return nil
    }
    let start = Calendar.current.dateInterval(of: .hour, for: date)?.start ?? date
    let clock = start.formatted(date: .omitted, time: .shortened)
    if Calendar.current.isDateInToday(date) { return "Today, " + clock }
    if Calendar.current.isDateInYesterday(date) { return "Yesterday, " + clock }
    return date.formatted(.dateTime.weekday().day().month()) + ", " + clock
  }

  @ViewBuilder private var own: some View {
    let lines = session.log.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
    SearchField(prompt: "Search", text: $search)
    if lines.isEmpty {
      EmptyNote(
        search.isEmpty ? "Nothing yet" : "Nothing matches", systemImage: "iphone.radiowaves.left.and.right",
        message: search.isEmpty ? "What this app tries to reach the car appears here." : "No line has these words.")
    }
    ForEach(lines.indices.reversed(), id: \.self) { i in
      OwnLine(line: lines[i])
    }
  }
}

/// One line of this app: when, then what.
private struct OwnLine: View {
  let line: String

  var body: some View {
    let parts: [String] = line.components(separatedBy: "  ")
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      Text(parts[0]).font(.caption2).monospacedDigit().foregroundStyle(Color.dMuted).fixedSize()
      Text(parts.dropFirst().joined(separator: "  ")).font(.footnote).foregroundStyle(Color.dText).textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 12).padding(.vertical, 9).cardSurface(radius: 12)
    .accessibilityElement(children: .combine)
  }
}

// MARK: - Summary

private struct LevelTiles: View {
  let items: [LogItem]
  @Binding var level: LogLevel?

  var body: some View {
    let counts = Dictionary(grouping: items, by: \.level).mapValues(\.count)
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 10) {
        ForEach(LogLevel.allCases.filter { counts[$0] != nil }, id: \.self) { item in
          tile(item, counts[item] ?? 0)
        }
      }
    }
    .scrollClipDisabled()
  }

  private func tile(_ item: LogLevel, _ count: Int) -> some View {
    let on = level == item
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    return Button {
      Haptic.select()
      withAnimation(.dSnappy) { level = on ? nil : item }
    } label: {
      HStack(spacing: 10) {
        Image(systemName: item.symbol).font(.title3).foregroundStyle(item.tint)
        VStack(alignment: .leading, spacing: 0) {
          RollingText(text: "\(count)", size: 22)
          Text(item.title).font(.caption2.weight(.medium)).foregroundStyle(Color.dMuted)
        }
      }
      .padding(.horizontal, 14).padding(.vertical, 10)
      .cardSurface(radius: 16, tint: item.tint)
      .overlay { if on { shape.strokeBorder(item.tint, lineWidth: 2) } }
      .opacity(level == nil || on ? 1 : 0.55)
    }
    .buttonStyle(PressableStyle(haptic: false))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(item.title)
    .accessibilityValue("\(count)")
    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
  }
}

/// When it was busy. A tap on a bar shows only that time.
private struct LogHistogram: View {
  let bins: LogBins
  let level: LogLevel?
  @Binding var bin: Int?
  @State private var touched: Int?

  var body: some View {
    Card {
      HStack {
        Image(systemName: "chart.bar.xaxis").foregroundStyle(Color.dAccent)
        Text(bin.map(bins.words) ?? "All of it").monospacedDigit().contentTransition(.numericText())
        Spacer()
        if bin != nil {
          Button("Show all", systemImage: "xmark.circle.fill") { withAnimation(.dSnappy) { bin = nil } }
            .labelStyle(.iconOnly).foregroundStyle(Color.dMuted).transition(.dMorph)
        }
      }
      .font(.footnote.weight(.semibold)).foregroundStyle(Color.dText)
      Chart(bins.bars.filter { level == nil || $0.level == level }) { bar in
        BarMark(x: .value("Time", bar.bin), y: .value("Lines", bar.count), width: .fixed(8))
          .foregroundStyle(bar.level.tint.opacity(bin == nil || bin == bar.bin ? 1 : 0.3))
          .cornerRadius(2)
      }
      .chartXScale(domain: -1...LogBins.count)
      .chartXAxis(.hidden)
      .chartYAxis(.hidden)
      .chartXSelection(value: $touched)
      .frame(height: 76)
      .accessibilityLabel("Lines over time")
      HStack {
        Text(edge(0))
        Spacer()
        Text(edge(LogBins.count))
      }
      .font(.caption2).monospacedDigit().foregroundStyle(Color.dMuted)
    }
    .animation(.dSmooth, value: level)
    .onChange(of: touched) { _, now in
      guard let now, bins.bars.contains(where: { $0.bin == now }), now != bin else { return }
      Haptic.select()
      bin = now
    }
  }

  private func edge(_ bin: Int) -> String {
    let date = bins.start.addingTimeInterval(bins.width * Double(bin))
    let today = Calendar.current.isDateInToday(date)
    return date.formatted(date: today ? .omitted : .abbreviated, time: .shortened)
  }
}

// MARK: - Rows

private struct LogRow: View {
  let group: LogGroup
  let search: String
  @State private var open = false

  var body: some View {
    let item = group.item
    let look = item.look
    HStack(alignment: .top, spacing: 12) {
      Capsule().fill(item.level.tint).frame(width: 4)
      IconBadge(symbol: look.symbol, tint: look.tint, size: 34)
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          Text(item.source.isEmpty ? item.level.title : item.source).fontWeight(.semibold)
            .foregroundStyle(look.tint).lineLimit(1)
          Spacer(minLength: 0)
          if group.count > 1 {
            Text("×\(group.count)").fontWeight(.bold).foregroundStyle(item.level.tint)
              .padding(.horizontal, 7).padding(.vertical, 2)
              .background(Capsule().fill(item.level.tint.opacity(0.16)))
          }
          if let date = item.date {
            Group {
              if open {
                Text(date.formatted(date: .abbreviated, time: .standard))
              } else {
                AgeText(date: date)
              }
            }
            .foregroundStyle(Color.dMuted).monospacedDigit()
          }
        }
        .font(.caption2)
        Text(marked(item.text)).font(.footnote).foregroundStyle(Color.dText).lineLimit(open ? nil : 2)
          .frame(maxWidth: .infinity, alignment: .leading)
        if open, group.count > 1, let first = group.oldest {
          Text("First at " + first.formatted(date: .omitted, time: .standard)).font(.caption2)
            .foregroundStyle(Color.dMuted)
        }
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding(12)
    .cardSurface(radius: 16, tint: item.level == .error ? .dDanger : nil)
    .onTapGesture { withAnimation(.dSmooth) { open.toggle() } }
    .contextMenu {
      Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = item.row.str("text") }
    }
    .accessibilityElement(children: .combine)
    .accessibilityValue(item.level.title)
  }

  /// What was searched for stands out.
  private func marked(_ text: String) -> AttributedString {
    var out = AttributedString(text)
    guard !search.isEmpty else { return out }
    var from = out.startIndex
    while from < out.endIndex, let hit = out[from...].range(of: search, options: .caseInsensitive) {
      out[hit].backgroundColor = Color.dAmber.opacity(0.45)
      out[hit].inlinePresentationIntent = .stronglyEmphasized
      from = hit.upperBound
    }
    return out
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
