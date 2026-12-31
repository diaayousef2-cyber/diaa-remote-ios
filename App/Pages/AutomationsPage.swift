import Observation
import SwiftUI

struct Rule: Identifiable {
  let row: Row
  let id: Int
  let name: String
  let kind: String
  let section: String
  let trigger: String
  let error: String
  let running: Bool
  let tracksDone: Bool
  let done: Bool
  let runWhen: String
  /// Function names of its actions in order, and short texts of its conditions, when the car sends them.
  let actions: [String]
  let more: Int
  let conditions: [String]
  /// The car says what it does only when it can read its script.
  let told: Bool
  var enabled: Bool

  init(_ row: Row) {
    self.row = row
    id = row.int("automation")
    name = row.str("name")
    kind = row.str("kind")
    section = row.str("section")
    trigger = row.str("triggerName")
    error = row.str("error")
    running = row.flag("running")
    tracksDone = row.flag("tracksDone")
    done = row.flag("done")
    runWhen = row.str("runWhen")
    actions = row.texts("actions")
    more = row.int("more")
    conditions = row.texts("conditions")
    told = row.has("actions") || row.has("conditions")
    enabled = row.flag("enabled")
  }

  var group: RuleStory.Group { RuleStory.group(kind: kind, section: section) }
  /// What sets it off, and what it then does.
  var when: String { RuleStory.when(kind: kind, runWhen: runWhen, trigger: trigger, conditions: conditions) }
  var then: String { RuleStory.then(actions.map { ScriptWords.look($0).title }, more: more) }

  static let kinds: [(value: String, title: String)] = [
    ("NORMAL", "When something happens"), ("ONE_TIME", "One time"), ("STARTUP", "At car start"),
    ("TIMED", "Every so often"), ("BUTTON", "Steering button"), ("GESTURE", "Screen gesture"),
  ]

  static func symbol(kind: String) -> String {
    switch kind {
    case "ONE_TIME": return "1.circle.fill"
    case "STARTUP": return "power"
    case "TIMED": return "timer"
    case "BUTTON": return "steeringwheel"
    case "GESTURE": return "hand.draw.fill"
    default: return "bolt.fill"
    }
  }

  static func tint(kind: String) -> Color {
    switch kind {
    case "ONE_TIME": return .dAmber
    case "STARTUP": return .dSuccess
    case "TIMED": return .dBlue
    case "BUTTON": return .dPurple
    case "GESTURE": return .dHeat
    default: return .dAccent
    }
  }
}

/// The rules of the current car, kept while the app runs.
@MainActor @Observable final class RulesModel {
  static let shared = RulesModel()

  private(set) var rules = [Rule]()
  private(set) var gestures = [Row]()
  private(set) var engine = true
  private(set) var state = LoadState.idle
  private(set) var moreState = LoadState.idle
  private(set) var next = 0
  private(set) var working = Set<Int>()
  /// The search the rows belong to.
  private(set) var filter = ""
  @ObservationIgnored private var car = ""
  @ObservationIgnored private var version = 0
  @ObservationIgnored private var loaded = Date.distantPast

  private init() {}

  func load(_ session: Session, filter: String, force: Bool = false) async {
    let id = session.car?.id ?? ""
    if id != car {
      car = id
      rules = []
      gestures = []
      state = .idle
    } else if !force && state == .ready && filter == self.filter && Date().timeIntervalSince(loaded) < 30 {
      // What runs and what is on changes in the car too: a page opened again looks again.
      return
    }
    guard session.can("automations") else { return }
    self.filter = filter
    version += 1
    let mine = version
    state = .loading
    moreState = .idle
    do {
      let answer = try await session.request("automations.list", filter.isEmpty ? [:] : ["filter": filter])
      guard mine == version else { return }
      withAnimation(.dSmooth) {
        rules = answer.rows("rows").map(Rule.init)
        engine = answer.flag("active")
        next = answer.int("next")
        if !answer.rows("gestures").isEmpty { gestures = answer.rows("gestures") }
        state = .ready
      }
      loaded = Date()
    } catch {
      if mine == version { state = Task.isCancelled ? .idle : .failed(error.localizedDescription) }
    }
  }

  /// What runs ends within seconds: looked at again until it did. Ends with the page.
  func follow(_ session: Session) async {
    while !Task.isCancelled {
      try? await Task.sleep(for: .seconds(5))
      for rule in rules.filter(\.running).prefix(4) where !Task.isCancelled && !working.contains(rule.id) {
        guard session.online, let answer = try? await session.request("automations.get", ["automation": rule.id]) else { continue }
        take(answer)
      }
    }
  }

  /// A saved rule comes back without its short texts; the list has them.
  func describe(_ rule: Rule, _ session: Session) async {
    guard let answer = try? await session.request("automations.list", ["filter": rule.name]) else { return }
    if let row = answer.rows("rows").first(where: { $0.int("automation") == rule.id }) { take(row) }
  }

  func more(_ session: Session) async {
    guard next > 0, moreState != .loading else { return }
    let mine = version
    moreState = .loading
    var body: Row = ["after": next]
    if !filter.isEmpty { body["filter"] = filter }
    do {
      let answer = try await session.request("automations.list", body)
      guard mine == version else { return }
      let known = Set(rules.map(\.id))
      withAnimation(.dSmooth) {
        rules += answer.rows("rows").map(Rule.init).filter { !known.contains($0.id) }
        next = answer.int("next")
      }
      moreState = .idle
    } catch {
      if mine == version { moreState = .failed(error.localizedDescription) }
    }
  }

  /// Answers of get, save, enable and done describe the whole rule.
  func take(_ answer: Row, edited: Bool = false) {
    var rule = Rule(answer)
    guard rule.id > 0 else { return }
    withAnimation(.dSmooth) {
      if let i = rules.firstIndex(where: { $0.id == rule.id }) {
        if !answer.has("actions") && !edited {
          let kept = rules[i].row.filter { ["actions", "more", "conditions"].contains($0.key) }
          rule = Rule(answer.merging(kept) { now, _ in now })
        }
        rules[i] = rule
      } else {
        rules.append(rule)
      }
    }
  }

  func remove(_ id: Int) { withAnimation(.dSmooth) { rules.removeAll { $0.id == id } } }

  /// Shown at once, sent with the newest revision, taken back when the car refuses.
  func enable(_ rule: Rule, _ on: Bool, _ session: Session) async {
    guard !working.contains(rule.id) else { return }
    set(rule.id, on)
    await change(rule, "automations.enable", ["enabled": on], session)
  }

  func done(_ rule: Rule, _ done: Bool, _ session: Session) async {
    await change(rule, "automations.done", ["done": done, "confirmed": true], session)
  }

  func delete(_ rule: Rule, _ session: Session) async {
    await change(rule, "automations.delete", ["confirmed": true], session)
  }

  private func set(_ id: Int, _ on: Bool) {
    guard let i = rules.firstIndex(where: { $0.id == id }) else { return }
    rules[i].enabled = on
  }

  private func change(_ rule: Rule, _ type: String, _ body: Row, _ session: Session) async {
    guard !working.contains(rule.id) else { return }
    working.insert(rule.id)
    defer { working.remove(rule.id) }
    do {
      let now = try await session.request("automations.get", ["automation": rule.id])
      let key: Row = ["automation": rule.id, "revision": now.str("revision")]
      let answer = try await session.request(type, body.merging(key) { _, new in new })
      if type == "automations.delete" { remove(rule.id) } else { take(answer) }
      Haptic.success()
    } catch {
      set(rule.id, rule.enabled)
      Haptic.error()
      session.toast(error.localizedDescription, .error)
    }
  }
}

extension RuleStory.Group {
  var title: String {
    switch self {
    case .start: return "The car starts"
    case .happens: return "Something happens"
    case .time: return "Again and again"
    case .person: return "A person"
    case .button: return "A wheel button"
    case .gesture: return "A gesture"
    }
  }
  var symbol: String {
    switch self {
    case .start: return Rule.symbol(kind: "STARTUP")
    case .happens: return Rule.symbol(kind: "NORMAL")
    case .time: return Rule.symbol(kind: "TIMED")
    case .person: return "faceid"
    case .button: return Rule.symbol(kind: "BUTTON")
    case .gesture: return Rule.symbol(kind: "GESTURE")
    }
  }
  var tint: Color {
    switch self {
    case .start: return Rule.tint(kind: "STARTUP")
    case .happens: return Rule.tint(kind: "NORMAL")
    case .time: return Rule.tint(kind: "TIMED")
    case .person: return .dAmber
    case .button: return Rule.tint(kind: "BUTTON")
    case .gesture: return Rule.tint(kind: "GESTURE")
    }
  }
}

struct AutomationsPage: View {
  private enum Show: Hashable {
    case all, off, problems
    case group(RuleStory.Group)
  }

  @Environment(Session.self) private var session
  @State private var search = ""
  @State private var show = Show.all
  @State private var editing: RuleDraft?
  @State private var question: Question?
  private let model = RulesModel.shared

  /// The car's own count of today; only while a link stands, for it is of a moment.
  private var today: Row { session.online ? session.homeData.overview.obj("automations") : [:] }

  /// Why its last run failed, for those the car names (four at most, trouble first).
  private var failed: [Int: Row] {
    let rows = today.rows("rows").filter { !$0.str("problem").isEmpty }
    return Dictionary(rows.map { ($0.int("automation"), $0) }) { first, _ in first }
  }

  private func troubled(_ rule: Rule, _ failed: [Int: Row]) -> Bool { !rule.error.isEmpty || rule.enabled && failed[rule.id] != nil }

  private func chips(_ failed: [Int: Row]) -> [(value: Show, title: String)] {
    // Counts only once every page is here, so that they are true.
    let whole = model.next == 0
    func name(_ title: String, _ count: Int) -> String { whole ? "\(title) \(count)" : title }
    let rules = model.rules
    var chips: [(value: Show, title: String)] = [(.all, name("All", rules.count))]
    let trouble = rules.filter { troubled($0, failed) }.count, off = rules.filter { !$0.enabled }.count
    if trouble > 0 || show == .problems { chips.append((.problems, name("Problems", trouble))) }
    for group in RuleStory.Group.allCases {
      let count = rules.filter { $0.group == group }.count
      if count > 0 || show == .group(group) { chips.append((.group(group), name(group.title, count))) }
    }
    if off > 0 || show == .off { chips.append((.off, name("Off", off))) }
    return chips
  }

  private func visible(_ failed: [Int: Row]) -> [Rule] {
    model.rules.filter { rule in
      switch show {
      case .all: return true
      case .off: return !rule.enabled
      case .problems: return troubled(rule, failed)
      case .group(let group): return rule.group == group
      }
    }
  }

  var body: some View {
    let failed = failed
    ScrollView {
      LazyVStack(spacing: 12) {
        if !model.rules.isEmpty && model.filter.isEmpty && search.isEmpty {
          head(failed)
          look(failed)
        }
        if !model.rules.isEmpty || !search.isEmpty || model.state != .ready {
          SearchField(prompt: "Search names and scripts", text: $search)
        }
        if !model.rules.isEmpty { ChipPicker(options: chips(failed), selection: $show) }
        list(failed)
      }
      .pageColumn(1120)
    }
    .scrollDismissesKeyboard(.interactively)
    .refreshable {
      session.homeData.again()
      await model.load(session, filter: search.trimmingCharacters(in: .whitespaces), force: true)
    }
    .needsWiFi(session)
    .pageBackground()
    .navigationTitle("Automations")
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Button("New automation", systemImage: "plus") { editing = RuleDraft.new }
          .disabled(!session.can("automations"))
      }
    }
    .sheet(item: $editing) { draft in AutomationEditor(draft: draft, model: model) }
    #if DEBUG
      .onChange(of: model.rules.count) { _, _ in
        guard let id = Demo.after("rule").flatMap(Int.init) else { return }
        editing = model.rules.first { $0.id == id }.map { RuleDraft($0) }
      }
    #endif
    .asks($question)
    .wants(session.homeData, .overview)
    .task(id: "\(search) \(session.online)") {
      if !search.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
      if !Task.isCancelled {
        await model.load(session, filter: search.trimmingCharacters(in: .whitespaces))
      }
    }
    .task(id: model.rules.contains(where: \.running)) {
      if model.rules.contains(where: \.running) { await model.follow(session) }
    }
  }

  // MARK: The answer

  private func head(_ failed: [Int: Row]) -> some View {
    let rules = model.rules, whole = model.next == 0
    let running = rules.filter(\.running).count
    let on: Int? = whole ? rules.filter(\.enabled).count : today.whole("on")
    let trouble = rules.filter { $0.enabled && troubled($0, failed) }.count
    let title: String
    if !model.engine { title = "Not running" }
    else if running > 0 { title = running == 1 ? "1 is running" : "\(running) are running" }
    else if let on { title = on == 0 ? "All are off" : on == 1 ? "1 is waiting" : "\(on) are waiting" }
    else { title = "Waiting" }
    return PageHead(
      title, note: model.engine ? note(running, on) : "The automation service in the car has stopped.", symbol: "wand.and.stars",
      tint: model.engine ? .dAccent : .dWarning, lit: !model.engine || on != 0, live: model.engine && running > 0,
      below: {
      if trouble > 0 || today.int("ranToday") > 0 {
        FlowLayout(spacing: 8) {
          if today.int("ranToday") > 0 { FactChip(text: "\(today.int("ranToday")) ran today", symbol: "checkmark", tint: .dSuccess) }
          if trouble > 0 { FactChip(text: trouble == 1 ? "1 needs a look" : "\(trouble) need a look", symbol: "exclamationmark", tint: .dDanger) }
        }
      }
    })
  }

  /// How many wait beside those that run; else which ran last.
  private func note(_ running: Int, _ on: Int?) -> String {
    if running > 0 {
      guard let on, on > running else { return "" }
      return on - running == 1 ? "1 more is waiting." : "\(on - running) more are waiting."
    }
    let last = today.rows("rows").filter { $0.int("at") > 0 }.max { $0.int("at") < $1.int("at") }
    return last.map { "Last: \($0.str("name")), " + Self.ago($0.int("at")) } ?? ""
  }

  private static func ago(_ at: Int) -> String {
    let date = Words.date(at)
    return date.timeIntervalSinceNow > -60 ? "just now" : date.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
  }

  /// What runs and what went wrong, before all others.
  @ViewBuilder private func look(_ failed: [Int: Row]) -> some View {
    let some = model.rules.filter { $0.running || $0.enabled && troubled($0, failed) }.sorted { $0.running && !$1.running }
    if !some.isEmpty && show == .all {
      Card("Now", systemImage: "eye.fill") {
        VStack(spacing: 0) {
          ForEach(some.prefix(6)) { rule in
            Button { editing = RuleDraft(rule) } label: {
              HealthRow(
                symbol: rule.running ? "play.circle.fill" : "exclamationmark.triangle.fill", tint: rule.running ? .dSuccess : .dDanger, title: rule.name,
                detail: rule.running ? "Running now" : why(rule, failed[rule.id]))
            }
            .buttonStyle(PressableStyle(scale: 0.98))
          }
        }
      }
      .transition(.dArrive)
    }
  }

  private func why(_ rule: Rule, _ row: Row?) -> String {
    if !rule.error.isEmpty { return "Its script cannot be read. " + rule.error }
    return row?.str("problem") ?? ""
  }

  // MARK: The list

  @ViewBuilder private func list(_ failed: [Int: Row]) -> some View {
    if case .failed(let why) = model.state {
      RetryNote(message: why) { Task { await model.load(session, filter: search.trimmingCharacters(in: .whitespaces), force: true) } }
    }
    let rules = visible(failed)
    if rules.isEmpty && model.next == 0 {
      if model.state == .ready {
        if search.isEmpty && show == .all {
          EmptyNote(
            "No automations yet", systemImage: "wand.and.stars",
            message: "An automation does something by itself: when the car starts, when a door opens, when you press a wheel button.",
            actionTitle: "New automation") { editing = RuleDraft.new }
        } else {
          EmptyNote("Nothing matches", systemImage: "line.3.horizontal.decrease.circle", message: "No automation fits the search and the choice above.", actionTitle: "Show all") {
            withAnimation(.dSmooth) {
              search = ""
              show = .all
            }
          }
        }
      } else if model.state == .loading || model.state == .idle {
        SkeletonRows(count: 6)
      }
    }
    ForEach(RuleStory.Group.allCases, id: \.self) { group in
      let mine = rules.filter { $0.group == group }
      if !mine.isEmpty {
        header(group, mine)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: 12, alignment: .top)], spacing: 12) {
          ForEach(mine) { rule in card(rule, failed[rule.id]).transition(.dArrive) }
        }
      }
    }
    if model.next > 0 && model.state == .ready {
      MoreRows(state: model.moreState) { Task { await model.more(session) } }.id(model.next)
    }
  }

  private func header(_ group: RuleStory.Group, _ rules: [Rule]) -> some View {
    HStack(spacing: 10) {
      IconBadge(symbol: group.symbol, tint: group.tint, size: 30)
      Text(group.title).font(.subheadline.weight(.bold)).foregroundStyle(Color.dText)
      Spacer()
      if model.next == 0 {
        Text("\(rules.filter(\.enabled).count) of \(rules.count) on").font(.caption.weight(.medium))
          .monospacedDigit().foregroundStyle(Color.dMuted).contentTransition(.numericText())
      }
    }
    .padding(.top, 10)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
  }

  private func card(_ rule: Rule, _ trouble: Row?) -> some View {
    let busy = model.working.contains(rule.id), tint = rule.group.tint
    return HStack(alignment: .top, spacing: 12) {
      Button { editing = RuleDraft(rule) } label: { RuleWords(rule: rule, problem: why(rule, rule.enabled ? trouble : nil)) }
        .buttonStyle(PressableStyle(scale: 0.98))
        .accessibilityHint("Opens the automation")
      Toggle(rule.name, isOn: Binding(
        get: { rule.enabled },
        set: { on in
          Haptic.tap()
          Task { await model.enable(rule, on, session) }
        }))
        .labelsHidden().tint(tint)
        .disabled(busy || (!rule.enabled && !rule.error.isEmpty))
    }
    .padding(14)
    .cardSurface(tint: rule.enabled ? tint : nil)
    .shimmer(busy)
    .animation(.dSmooth, value: rule.enabled)
    .contextMenu { actions(rule) }
  }

  @ViewBuilder private func actions(_ rule: Rule) -> some View {
    Button("Duplicate", systemImage: "plus.square.on.square") { editing = RuleDraft(rule, copy: true) }
    if rule.tracksDone {
      Button(
        rule.done ? "Make it ready again" : "Mark as done",
        systemImage: rule.done ? "arrow.counterclockwise" : "checkmark.circle"
      ) { Task { await model.done(rule, !rule.done, session) } }
    }
    Button("Delete", systemImage: "trash", role: .destructive) {
      question = Question(
        title: "Delete \(rule.name)?", message: "The car forgets this automation for good.",
        button: "Delete"
      ) { Task { await model.delete(rule, session) } }
    }
  }
}

/// An automation read like a sentence, with a picture of the first thing it does.
private struct RuleWords: View {
  let rule: Rule
  let problem: String

  var body: some View {
    let look = rule.actions.first.map(ScriptWords.look) ?? ScriptWords.Look(title: "", symbol: rule.group.symbol, tint: rule.group.tint)
    HStack(alignment: .top, spacing: 12) {
      IconBadge(symbol: look.symbol, tint: rule.enabled ? look.tint : .dMuted, size: 40)
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 7) {
          if rule.running { StatusDot(color: .dSuccess, pulsing: true) }
          Text(rule.name).font(.headline).foregroundStyle(Color.dText)
        }
        if rule.told {
          Text("\(Text(rule.when).foregroundStyle(Color.dText)), \(rule.then).").font(.subheadline).foregroundStyle(Color.dMuted)
        }
        if rule.tracksDone && rule.done { note("Done for this start", "checkmark.circle.fill", .dSuccess) }
        if !problem.isEmpty { note(problem, "exclamationmark.triangle.fill", .dDanger).padding(.top, 2) }
      }
      .multilineTextAlignment(.leading)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .opacity(rule.enabled || !problem.isEmpty ? 1 : 0.7)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityValue(rule.running ? "Running" : "")
  }

  private func note(_ text: String, _ symbol: String, _ tint: Color) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
      Text(text).foregroundStyle(Color.dText).lineLimit(3)
    }
    .font(.caption)
  }
}
