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
    enabled = row.flag("enabled")
  }

  static let kinds: [(value: String, title: String)] = [
    ("NORMAL", "When something happens"), ("ONE_TIME", "One time"), ("STARTUP", "At car start"),
    ("TIMED", "Every so often"), ("BUTTON", "Steering button"), ("GESTURE", "Screen gesture"),
  ]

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
    case "ONE_TIME": return .dWarning
    case "STARTUP": return .dSuccess
    case "TIMED": return .dBlue
    case "BUTTON", "GESTURE": return .dPurple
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
  func take(_ answer: Row) {
    let rule = Rule(answer)
    guard rule.id > 0 else { return }
    withAnimation(.dSmooth) {
      if let i = rules.firstIndex(where: { $0.id == rule.id }) {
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
    var chips: [(value: Show, title: String)] = [(.all, "All"), (.on, "On"), (.off, "Off")]
    if model.rules.contains(where: { !$0.error.isEmpty }) { chips.append((.problems, "Problems")) }
    let used = Set(model.rules.map(\.kind))
    for kind in Rule.kinds where used.contains(kind.value) { chips.append((.kind(kind.value), kind.title)) }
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
          Label("The automation engine in the car is not running", systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline).foregroundStyle(Color.dWarning)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14).cardSurface(tint: .dWarning)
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
    ForEach(rules) { rule in row(rule).transition(.dArrive) }
    if model.next > 0 && model.state == .ready {
      MoreRows(state: model.moreState) { Task { await model.more(session) } }.id(model.next)
    }
  }

  private func row(_ rule: Rule) -> some View {
    let busy = model.working.contains(rule.id)
    let tint = Rule.tint(kind: rule.kind)
    return HStack(spacing: 14) {
      Button { editing = RuleDraft(rule) } label: {
        HStack(spacing: 14) {
          Image(systemName: Rule.symbol(kind: rule.kind)).font(.headline).foregroundStyle(tint)
            .symbolEffect(.pulse, isActive: rule.running)
            .frame(width: 44, height: 44)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(tint.opacity(0.14)))
          VStack(alignment: .leading, spacing: 3) {
            Text(rule.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
              .lineLimit(2)
            Text(rule.error.isEmpty ? subtitle(rule) : rule.error).font(.caption)
              .foregroundStyle(rule.error.isEmpty ? Color.dMuted : Color.dDanger).lineLimit(2)
          }
          .multilineTextAlignment(.leading)
          Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(PressableStyle(scale: 0.98))
      Toggle(rule.name, isOn: Binding(
        get: { rule.enabled },
        set: { on in
          Haptic.tap()
          Task { await model.enable(rule, on, session) }
        }))
        .labelsHidden().tint(Color.dAccent)
        .disabled(busy || (!rule.enabled && !rule.error.isEmpty))
    }
    .padding(14)
    .opacity(rule.enabled ? 1 : 0.75)
    .cardSurface()
    .shimmer(busy)
    .contextMenu { actions(rule) }
  }

  private func subtitle(_ rule: Rule) -> String {
    var parts = [Rule.title(kind: rule.kind)]
    if !rule.trigger.isEmpty { parts.append(rule.trigger) }
    if rule.section == "FACE" { parts.append("For one person") }
    if rule.running { parts.append("Running") }
    if rule.tracksDone && rule.done { parts.append("Done") }
    return parts.joined(separator: " · ")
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
