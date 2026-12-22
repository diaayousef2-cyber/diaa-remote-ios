import SwiftUI

/// What the editor opens: a rule of the car, a copy of one, or a new one.
struct RuleDraft: Identifiable {
  let id = UUID()
  let rule: Rule?
  let copy: Bool

  init(_ rule: Rule, copy: Bool = false) {
    self.rule = rule
    self.copy = copy
  }

  private init() {
    rule = nil
    copy = false
  }

  static var new: RuleDraft { RuleDraft() }

  static let fields: Row = [
    "name": "", "kind": "NORMAL", "section": "GENERAL", "runWhen": "AWAKE", "timer": 60000,
    "trigger": 1, "check": 1000, "hold": false, "blockTouch": false, "faceUser": "",
    "faceMatch": "CURRENT", "script": "",
  ]
}

struct AutomationEditor: View {
  @Environment(Session.self) private var session
  @Environment(\.dismiss) private var dismiss
  let draft: RuleDraft
  let model: RulesModel
  @State private var original = Row()
  @State private var fields = Row()
  @State private var automation = 0
  @State private var revision = ""
  @State private var ready = false
  @State private var problem = ""
  @State private var working = false
  @State private var verdict: Verdict?
  @State private var shakes = 0
  @State private var question: Question?

  private struct Verdict: Equatable {
    let good: Bool
    let text: String
  }

  private var isNew: Bool { automation == 0 }
  private var kind: String { fields.str("kind") }
  private var pressed: Bool { kind == "BUTTON" || kind == "GESTURE" }
  private var changed: Row {
    isNew ? fields : fields.filter { !same($0.value, original[$0.key]) }
  }
  private var dirty: Bool { fields.contains { !same($0.value, original[$0.key]) } }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 14) {
          if ready {
            form
          } else if problem.isEmpty {
            SkeletonRows(count: 5)
          } else {
            RetryNote(message: problem) { Task { await load() } }
          }
        }
        .pageColumn()
        .disabled(working)
      }
      .scrollDismissesKeyboard(.interactively)
      .pageBackground()
      .navigationTitle(isNew ? "New automation" : "Automation")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Close", action: close) }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { Task { await save() } }
            .disabled(!ready || working || changed.isEmpty || name.isEmpty)
        }
      }
      .safeAreaInset(edge: .bottom) { verdictBar }
      .asks($question)
    }
    .interactiveDismissDisabled(dirty && ready)
    .task { if !ready { await load() } }
  }

  private var name: String { fields.str("name").trimmingCharacters(in: .whitespaces) }

  private func close() {
    guard dirty && ready else {
      dismiss()
      return
    }
    question = Question(
      title: "Discard the changes?", message: "Nothing has been saved in the car yet.",
      button: "Discard"
    ) { dismiss() }
  }

  // MARK: Form

  @ViewBuilder private var form: some View {
    if let error = draft.rule?.error, !error.isEmpty, !isNew {
      Label(error, systemImage: "exclamationmark.triangle.fill").font(.subheadline)
        .foregroundStyle(Color.dWarning).frame(maxWidth: .infinity, alignment: .leading)
        .padding(14).cardSurface(tint: .dWarning)
    }
    Card {
      TextField("Name", text: text("name")).font(.title3.weight(.semibold)).fieldSurface()
      kinds
    }
    settings
    Card("Script", systemImage: "chevron.left.forwardslash.chevron.right") {
      ScriptEditor(text: text("script"))
        .frame(height: 360)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.dSurfaceAlt))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      HStack {
        Button("Check", systemImage: "checkmark.seal") { Task { await check() } }
          .buttonStyle(PillButtonStyle())
        Spacer()
        Text("\(fields.str("script").utf16.count) of 40 000").font(.caption).monospacedDigit()
          .foregroundStyle(fields.str("script").utf16.count > 40000 ? Color.dDanger : Color.dMuted)
      }
    }
    if isNew { InfoNote(text: "A new automation is saved switched off. Turn it on in the list.") }
  }

  private var kinds: some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 8)], spacing: 8) {
      ForEach(Rule.kinds, id: \.value) { item in
        let on = kind == item.value
        let tint = Rule.tint(kind: item.value)
        Button {
          Haptic.select()
          withAnimation(.dSmooth) { pick(item.value) }
        } label: {
          HStack(spacing: 8) {
            Image(systemName: Rule.symbol(kind: item.value)).foregroundStyle(tint)
            Text(item.title).font(.footnote.weight(.semibold)).foregroundStyle(Color.dText)
              .lineLimit(2).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
          }
          .padding(10).frame(maxWidth: .infinity, minHeight: 50)
          .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
              .fill(tint.opacity(on ? 0.2 : 0.06)))
          .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
              .strokeBorder(tint.opacity(on ? 0.9 : 0), lineWidth: 1.5))
        }
        .buttonStyle(PressableStyle(haptic: false))
        .accessibilityAddTraits(on ? .isSelected : [])
      }
    }
  }

  private func pick(_ kind: String) {
    fields["kind"] = kind
    // A gesture's code means nothing for a button, and the other way round.
    if kind == "GESTURE" {
      let codes = model.gestures.map { $0.int("code") }
      if !codes.contains(fields.int("trigger")), let first = codes.first { fields["trigger"] = first }
    } else if kind == "BUTTON", original.str("kind") != "BUTTON" {
      fields["trigger"] = 304
    } else if kind == original.str("kind") {
      fields["trigger"] = original["trigger"]
    }
  }

  @ViewBuilder private var settings: some View {
    Card("When", systemImage: "clock") {
      if kind == "TIMED" {
        number("Every", "timer", unit: "ms")
        Text(Self.span(fields.int("timer"))).font(.caption).foregroundStyle(Color.dMuted)
      }
      if kind == "GESTURE" {
        Picker("Gesture", selection: whole("trigger")) {
          ForEach(model.gestures.indices, id: \.self) { i in
            Text(model.gestures[i].str("name")).tag(model.gestures[i].int("code"))
          }
        }
        Toggle("Keep the touch from the app below", isOn: flag("blockTouch")).tint(Color.dAccent)
      }
      if kind == "BUTTON" {
        number("Key code", "trigger", unit: "")
        Toggle("While it is held", isOn: flag("hold")).tint(Color.dAccent)
      }
      if pressed { number("Check again after", "check", unit: "ms") }
      if !pressed {
        Picker("For", selection: text("section")) {
          Text("Everyone").tag("GENERAL")
          Text("One person").tag("FACE")
        }
        .pickerStyle(.segmented)
        if fields.str("section") == "GENERAL" {
          Picker("Runs while the car is", selection: text("runWhen")) {
            Text("On").tag("AWAKE")
            Text("Asleep").tag("ASLEEP")
            Text("On or asleep").tag("ALWAYS")
          }
        } else if ["NORMAL", "ONE_TIME", "TIMED"].contains(kind) {
          HStack {
            Text("Person")
            Spacer()
            TextField("Name", text: text("faceUser")).multilineTextAlignment(.trailing)
              .autocorrectionDisabled()
          }
          Picker("Is", selection: text("faceMatch")) {
            Text("Seen now").tag("CURRENT")
            Text("Seen last").tag("LAST")
          }
        }
      }
    }
  }

  private static func span(_ ms: Int) -> String {
    let seconds = Double(ms) / 1000
    if seconds < 60 { return "= " + Words.number(seconds, 2) + " seconds" }
    if seconds < 3600 { return "= " + Words.number(seconds / 60, 1) + " minutes" }
    return "= " + Words.number(seconds / 3600, 2) + " hours"
  }

  private func number(_ title: String, _ key: String, unit: String) -> some View {
    HStack {
      Text(title)
      Spacer()
      TextField(title, value: whole(key), format: .number.grouping(.never))
        .keyboardType(.numberPad).multilineTextAlignment(.trailing).monospacedDigit()
        .frame(maxWidth: 130)
      if !unit.isEmpty { Text(unit).foregroundStyle(Color.dMuted) }
    }
  }

  private func text(_ key: String) -> Binding<String> {
    Binding(
      get: { fields.str(key) },
      set: { value in
        fields[key] = value
        if key == "script" { verdict = nil }
      })
  }
  private func whole(_ key: String) -> Binding<Int> {
    Binding(get: { fields.int(key) }, set: { fields[key] = $0 })
  }
  private func flag(_ key: String) -> Binding<Bool> {
    Binding(get: { fields.flag(key) }, set: { fields[key] = $0 })
  }

  @ViewBuilder private var verdictBar: some View {
    ZStack {
      if let verdict {
        HStack(alignment: .top, spacing: 10) {
          Image(systemName: verdict.good ? "checkmark.seal.fill" : "xmark.octagon.fill")
            .foregroundStyle(verdict.good ? Color.dSuccess : Color.dDanger)
          Text(verdict.text).font(.subheadline).foregroundStyle(Color.dText).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
          Button("Dismiss", systemImage: "xmark") { self.verdict = nil }.labelStyle(.iconOnly)
            .foregroundStyle(Color.dMuted)
        }
        .padding(16)
        .glass(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shake(shakes)
        .padding(12)
        .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .animation(.dSmooth, value: verdict)
  }

  // MARK: The car

  private func load() async {
    problem = ""
    guard let rule = draft.rule else {
      fields = RuleDraft.fields
      original = fields
      ready = true
      return
    }
    do {
      let answer = try await session.request("automations.get", ["automation": rule.id])
      var settings = answer.obj("settings")
      original = settings
      if draft.copy {
        settings["name"] = String(settings.str("name").prefix(110)) + " copy"
      } else {
        automation = rule.id
        revision = answer.str("revision")
      }
      withAnimation(.dSmooth) {
        fields = settings
        ready = true
      }
    } catch {
      problem = error.localizedDescription
    }
  }

  private var envelope: Row {
    var body: Row = ["automation": automation, "settings": changed]
    if automation > 0 { body["revision"] = revision }
    return body
  }

  private func check() async {
    working = true
    defer { working = false }
    do {
      _ = try await session.request("automations.check", envelope)
      Haptic.success()
      verdict = Verdict(good: true, text: "The car's compiler accepts this script.")
    } catch {
      fail(error)
    }
  }

  private func save() async {
    working = true
    defer { working = false }
    do {
      let answer = try await session.request("automations.save", envelope)
      model.take(answer)
      Haptic.success()
      session.toast(isNew ? "Saved, switched off" : "Automation saved", .success)
      dismiss()
    } catch {
      fail(error)
    }
  }

  private func fail(_ error: Error) {
    Haptic.error()
    verdict = Verdict(good: false, text: error.localizedDescription)
    shakes += 1
  }
}
