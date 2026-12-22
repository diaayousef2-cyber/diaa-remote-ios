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
    enabled = row.flag("enabled")
  }

  static let kinds: [(value: String, title: String)] = [
    ("NORMAL", "When something happens"), ("ONE_TIME", "One time"), ("STARTUP", "At car start"),
    ("TIMED", "Every so often"), ("BUTTON", "Steering button"), ("GESTURE", "Screen gesture"),
  ]

  /// The known kinds in their order, then any the car has that this app does not know yet.
  static func groups(_ rules: [Rule]) -> [(value: String, title: String)] {
    let known = Set(kinds.map(\.value))
    let others = Set(rules.map(\.kind)).subtracting(known).sorted()
    return kinds + others.map { (value: $0, title: Words.title($0)) }
  }

  static func title(kind: String) -> String {
    kinds.first { $0.value == kind }?.title ?? Words.title(kind)
  }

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
  @ObservationIgnored private var filter = ""
  @ObservationIgnored private var car = ""
  @ObservationIgnored private var version = 0

  private init() {}

  func load(_ session: Session, filter: String, force: Bool = false) async {
    let id = session.car?.id ?? ""
    if id != car {
      car = id
      rules = []
      gestures = []
      state = .idle
    } else if !force && state == .ready && filter == self.filter {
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
    } catch {
      if mine == version { state = Task.isCancelled ? .idle : .failed(error.localizedDescription) }
    }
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

struct AutomationsPage: View {
  private enum Show: Hashable {
    case all, on, off, problems
    case kind(String)
  }

  @Environment(Session.self) private var session
  @State private var search = ""
  @State private var show = Show.all
  @State private var editing: RuleDraft?
  @State private var question: Question?
  private let model = RulesModel.shared

  private var chips: [(value: Show, title: String)] {
    // Counts only once every page is here, so that they are true.
    let whole = model.next == 0
    func name(_ title: String, _ count: Int) -> String { whole ? "\(title) \(count)" : title }
    let rules = model.rules
    let on = rules.filter(\.enabled).count
    var chips: [(value: Show, title: String)] = [
      (.all, name("All", rules.count)), (.on, name("On", on)), (.off, name("Off", rules.count - on)),
    ]
    let broken = rules.filter { !$0.error.isEmpty }.count
    if broken > 0 { chips.append((.problems, name("Problems", broken))) }
    for kind in Rule.kinds {
      let count = rules.filter { $0.kind == kind.value }.count
      if count > 0 { chips.append((.kind(kind.value), name(kind.title, count))) }
    }
    return chips
  }

  private var visible: [Rule] {
    model.rules.filter { rule in
      switch show {
      case .all: return true
      case .on: return rule.enabled
      case .off: return !rule.enabled
      case .problems: return !rule.error.isEmpty
      case .kind(let kind): return rule.kind == kind
      }
    }
  }

  var body: some View {
    ScrollView {
      LazyVStack(spacing: 12) {
        SearchField(prompt: "Search names and scripts", text: $search)
        if !model.rules.isEmpty { ChipPicker(options: chips, selection: $show) }
        if model.state == .ready && !model.engine {
          Banner(
            text: "The automation engine in the car is not running", symbol: "exclamationmark.triangle.fill",
            tint: .dWarning)
        }
        list
      }
      .pageColumn()
    }
    .scrollDismissesKeyboard(.interactively)
    .refreshable { await model.load(session, filter: search, force: true) }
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
    .task(id: "\(search) \(session.online)") {
      if !search.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
      if !Task.isCancelled {
        await model.load(session, filter: search.trimmingCharacters(in: .whitespaces))
      }
    }
  }

  @ViewBuilder private var list: some View {
    if case .failed(let why) = model.state {
      RetryNote(message: why) { Task { await model.load(session, filter: search, force: true) } }
    }
    let rules = visible
    if rules.isEmpty && model.next == 0 {
      if model.state == .ready {
        EmptyNote(
          "Nothing here", systemImage: "wand.and.stars",
          message: search.isEmpty && show == .all
            ? "Write the first automation of this car." : "No automation matches.")
      } else if model.state == .loading || model.state == .idle {
        SkeletonRows(count: 6)
      }
    }
    ForEach(Rule.groups(rules), id: \.value) { kind in
      let group = rules.filter { $0.kind == kind.value }
      if !group.isEmpty {
        header(kind.value, kind.title, group)
        ForEach(group) { rule in card(rule).transition(.dArrive) }
      }
    }
    if model.next > 0 && model.state == .ready {
      MoreRows(state: model.moreState) { Task { await model.more(session) } }.id(model.next)
    }
  }

  private func header(_ kind: String, _ title: String, _ group: [Rule]) -> some View {
    HStack(spacing: 10) {
      IconBadge(symbol: Rule.symbol(kind: kind), tint: Rule.tint(kind: kind), size: 30)
      Text(title).font(.subheadline.weight(.bold)).foregroundStyle(Color.dText)
      Spacer()
      Text("\(group.filter(\.enabled).count) of \(group.count) on").font(.caption.weight(.medium))
        .monospacedDigit().foregroundStyle(Color.dMuted).contentTransition(.numericText())
    }
    .padding(.top, 10)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
  }

  private func card(_ rule: Rule) -> some View {
    let busy = model.working.contains(rule.id)
    return VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 12) {
        Button { editing = RuleDraft(rule) } label: {
          HStack(spacing: 10) {
            Text(rule.name).font(.headline).foregroundStyle(Color.dText).lineLimit(2)
              .multilineTextAlignment(.leading)
            if rule.running { StatusDot(color: .dSuccess, pulsing: true) }
            Spacer(minLength: 0)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .accessibilityValue(rule.running ? "Running" : "")
        Toggle(rule.name, isOn: Binding(
          get: { rule.enabled },
          set: { on in
            Haptic.tap()
            Task { await model.enable(rule, on, session) }
          }))
          .labelsHidden().tint(Rule.tint(kind: rule.kind))
          .disabled(busy || (!rule.enabled && !rule.error.isEmpty))
      }
      Button { editing = RuleDraft(rule) } label: { RuleFlow(rule: rule) }
        .buttonStyle(PressableStyle(scale: 0.98))
      if !rule.error.isEmpty {
        HStack(alignment: .top, spacing: 8) {
          Image(systemName: "xmark.octagon.fill").foregroundStyle(Color.dDanger).accessibilityHidden(true)
          Text(rule.error).foregroundStyle(Color.dText).lineLimit(2)
        }
        .font(.caption)
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(
          RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.dDanger.opacity(0.14)))
      }
    }
    .padding(14)
    .cardSurface(tint: rule.enabled ? Rule.tint(kind: rule.kind) : nil)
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

/// What starts a rule, what has to be true, and what it then does, read from left to right.
private struct RuleFlow: View {
  let rule: Rule

  var body: some View {
    let tint = Rule.tint(kind: rule.kind)
    // On one line with as many actions as fit; only a long list of conditions takes a second one.
    ViewThatFits(in: .horizontal) {
      line(tint, 9)
      line(tint, 5)
      line(tint, 4)
      line(tint, 3)
      line(tint, 2)
      VStack(alignment: .leading, spacing: 8) {
        FlowLayout(spacing: 7) { start(tint) }
        HStack(spacing: 7) { finish(6) }
      }
    }
    .opacity(rule.enabled ? 1 : 0.55)
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(words)
    .accessibilityHint("Opens the automation")
  }

  private func line(_ tint: Color, _ most: Int) -> some View {
    HStack(spacing: 7) {
      start(tint)
      finish(most)
    }
  }

  /// What sets it off, and what must be true.
  @ViewBuilder private func start(_ tint: Color) -> some View {
    Image(systemName: Rule.symbol(kind: rule.kind)).font(.footnote.weight(.bold)).foregroundStyle(.white)
      .frame(width: 32, height: 32).background(Circle().fill(tint))
    if !rule.trigger.isEmpty { FactChip(text: rule.trigger, symbol: "hand.point.up.fill", tint: tint) }
    if rule.section == "FACE" { FactChip(text: "One person", symbol: "faceid", tint: .dPurple) }
    if rule.runWhen == "ASLEEP" { FactChip(text: "Asleep", symbol: "moon.zzz.fill", tint: .dPurple) }
    if rule.runWhen == "ALWAYS" { FactChip(text: "Also asleep", symbol: "moon.fill", tint: .dPurple) }
    ForEach(rule.conditions.indices, id: \.self) { i in
      FactChip(text: rule.conditions[i], symbol: "line.3.horizontal.decrease", tint: .dBlue)
    }
  }

  /// What it then does: the first actions, and how many more there are.
  @ViewBuilder private func finish(_ most: Int) -> some View {
    let shown = min(most, rule.actions.count)
    let rest = rule.actions.count - shown + rule.more
    Image(systemName: "arrow.forward").font(.footnote.weight(.bold)).foregroundStyle(Color.dMuted)
      .frame(height: 32)
    if rule.actions.isEmpty {
      action(ScriptWords.Look(title: "Actions", symbol: "gearshape.fill", tint: .dAccent))
    }
    ForEach(0..<shown, id: \.self) { i in action(ScriptWords.look(rule.actions[i])) }
    if rest > 0 {
      Text("+\(rest)").font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(Color.dMuted).fixedSize()
    }
    if rule.tracksDone && rule.done { FactChip(text: "Done", symbol: "checkmark", tint: .dSuccess) }
  }

  private func action(_ look: ScriptWords.Look) -> some View {
    Image(systemName: look.symbol).font(.footnote.weight(.semibold)).foregroundStyle(look.tint)
      .frame(width: 32, height: 32)
      .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(look.tint.opacity(0.18)))
  }

  private var words: String {
    let parts = [Rule.title(kind: rule.kind), rule.trigger] + rule.conditions
      + rule.actions.map { ScriptWords.look($0).title }
    return parts.filter { !$0.isEmpty }.joined(separator: ", ")
  }
}
