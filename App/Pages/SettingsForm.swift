import SwiftUI

/// How one setting of the car is shown and edited.
struct SettingField: Identifiable {
  enum Kind {
    case toggle
    case number(ClosedRange<Double>, step: Double, unit: String)
    case optional(unit: String, hint: String)   // empty = the car decides
    case text
    case choice([(value: String, title: String)])
  }
  let key: String
  let title: String
  let kind: Kind
  var note = ""
  var id: String { key }
}

struct SettingSection: Identifiable {
  let title: String
  let symbol: String
  let fields: [SettingField]
  var id: String { title }
}

/// Reads a settings object of the car, edits a copy and sends only what changed.
struct SettingsForm: View {
  @Environment(Session.self) private var session
  let get: String
  let set: String
  let sections: [SettingSection]
  @State private var original = Row()
  @State private var fields = Row()
  @State private var numbers = [String: String]()
  @State private var state = LoadState.idle
  @State private var saving = false
  /// The keys that differ from the car's.
  @State private var changed = Set<String>()
  @State private var wrong = ""
  @State private var shakes = 0

  var body: some View {
    VStack(spacing: 14) {
      if case .failed(let why) = state { RetryNote(message: why) { Task { await load() } } }
      if original.isEmpty {
        if state == .loading || state == .idle { SkeletonRows(count: 4) }
      } else {
        HealthColumns {
          ForEach(Array(sections.enumerated()), id: \.element.id) { i, section in
            card(section).appearStagger(i)
          }
        }
      }
    }
    .animation(.dSmooth, value: changed)
    .disabled(saving)
    .task { if original.isEmpty { await load() } }
  }

  private var saveBar: some View {
    HStack {
      Button("Discard") { take(original) }.buttonStyle(PillButtonStyle())
      Spacer()
      Button("Save", systemImage: "checkmark") { Task { await save() } }
        .buttonStyle(PillButtonStyle(prominent: true))
    }
    .shimmer(saving)
    .shake(shakes)
  }

  private func card(_ section: SettingSection) -> some View {
    Card(section.title, systemImage: section.symbol) {
      let shown: [SettingField] = section.fields.filter(known)
      VStack(spacing: 0) {
        ForEach(shown) { field in
          if field.id != shown.first?.id { Divider().overlay(Color.dBorder.opacity(0.4)) }
          VStack(alignment: .leading, spacing: 4) {
            row(field).font(.subheadline).foregroundStyle(Color.dText)
            if !field.note.isEmpty {
              Text(field.note).font(.caption).foregroundStyle(Color.dMuted)
            }
            if wrong == field.key {
              Label("Check this value", systemImage: "exclamationmark.triangle.fill").font(.caption.weight(.semibold)).foregroundStyle(Color.dDanger)
            }
          }
          .padding(.vertical, 9)
          .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        }
      }
      // Where the change was made, not at the end of the page.
      if shown.contains(where: { changed.contains($0.key) }) { saveBar.transition(.dArrive) }
    }
  }

  private func known(_ field: SettingField) -> Bool {
    if case .optional = field.kind { return true }
    return original[field.key] != nil
  }

  @ViewBuilder private func row(_ field: SettingField) -> some View {
    switch field.kind {
    case .toggle:
      Toggle(field.title, isOn: Binding(
        get: { fields.flag(field.key) }, set: { put(field.key, $0) }))
        .tint(Color.dAccent)
    case .number(let range, let step, let unit):
      let value = fields.num(field.key) ?? range.lowerBound
      Stepper(
        value: Binding(
          get: { value },
          set: { new in
            Haptic.select()
            if step >= 1 { put(field.key, Int(new.rounded())) } else { put(field.key, new) }
          }), in: range, step: step
      ) {
        HStack {
          Text(field.title)
          Spacer()
          Text(Words.number(value, step < 1 ? 2 : 0) + unit).monospacedDigit()
            .foregroundStyle(Color.dAccent).contentTransition(.numericText())
        }
      }
    case .optional(let unit, let hint):
      HStack {
        Text(field.title)
        Spacer()
        TextField(hint, text: Binding(
          get: { numbers[field.key] ?? "" },
          set: { text in
            numbers[field.key] = text
            count()
          }))
          .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 110)
          .monospacedDigit()
        if !unit.isEmpty { Text(unit).foregroundStyle(Color.dMuted) }
      }
    case .text:
      HStack {
        Text(field.title)
        Spacer()
        TextField(field.title, text: Binding(
          get: { fields.str(field.key) }, set: { put(field.key, $0) }))
          .multilineTextAlignment(.trailing).autocorrectionDisabled().frame(maxWidth: 160)
      }
    case .choice(let options):
      Picker(field.title, selection: Binding(
        get: { fields.str(field.key) }, set: { put(field.key, $0) })
      ) {
        ForEach(options, id: \.value) { option in Text(option.title).tag(option.value) }
      }
      .pickerStyle(.menu)
    }
  }

  private func put(_ key: String, _ value: Any) {
    fields[key] = value
    count()
  }

  /// A number that cannot be read counts too: saving it says so.
  private func count() {
    changed = Set(sections.flatMap(\.fields).filter { field in
      guard let one = try? difference([field]) else { return true }
      return !one.isEmpty
    }.map(\.key))
  }

  private func difference(_ fields: [SettingField]) throws -> Row {
    var result = Row()
    for field in fields {
      let key = field.key
      let old: Any = original[key] ?? NSNull()
      switch field.kind {
      case .optional:
        let text = (numbers[key] ?? "").trimmingCharacters(in: .whitespaces)
        if text == Self.plain(old) { continue }
        if text.isEmpty {
          result[key] = NSNull()
        } else if let value = NumberText.parse(text) {
          result[key] = value
        } else {
          throw InvalidField(key: key)
        }
      case .toggle:
        if fields.flag(key) != original.flag(key) { result[key] = fields.flag(key) }
      case .number:
        if fields.num(key) != original.num(key), let new = fields[key] { result[key] = new }
      case .text, .choice:
        if fields.str(key) != original.str(key) { result[key] = fields.str(key) }
      }
    }
    return result
  }

  private static func plain(_ value: Any) -> String {
    if let whole = value as? Int { return String(whole) }
    if let number = value as? Double { return NumberText.plain(number) }
    return ""
  }

  private func take(_ row: Row) {
    withAnimation(.dSmooth) {
      original = row
      fields = row
      numbers = row.mapValues { Self.plain($0) }
      changed = []
      wrong = ""
    }
  }

  private func load() async {
    if original.isEmpty, let known = PageCache.get(get, session) { take(known) }
    state = .loading
    do {
      let answer = try await session.request(get)
      PageCache.put(get, answer, session)
      if changed.isEmpty { take(answer) }
      state = .ready
    } catch {
      state = .failed(error.localizedDescription)
    }
  }

  private func save() async {
    let body: Row
    do {
      body = try difference(sections.flatMap(\.fields))
    } catch {
      wrong = (error as? InvalidField)?.key ?? ""
      shakes += 1
      Haptic.error()
      return
    }
    saving = true
    defer { saving = false }
    do {
      let answer = try await session.request(set, ["settings": body])
      take(original.merging(body) { _, new in new }.merging(answer) { _, new in new })
      PageCache.put(get, original, session)
      Haptic.success()
      session.toast("Saved in the car", .success)
    } catch {
      shakes += 1
      Haptic.error()
      session.toast(error.localizedDescription, .error)
    }
  }
}

enum NumberText {
  /// Accepts the phone's own digits and decimal sign.
  static func parse(_ text: String) -> Double? {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.usesGroupingSeparator = false
    let plain = text.replacingOccurrences(of: ",", with: ".")
    let value = Double(plain) ?? formatter.number(from: text)?.doubleValue
    guard let value, value.isFinite else { return nil }
    return value
  }

  static func plain(_ value: Double) -> String {
    value == value.rounded() && abs(value) < 1e12 ? String(Int(value)) : String(value)
  }
}
