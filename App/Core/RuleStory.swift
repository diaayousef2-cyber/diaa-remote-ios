import Foundation

/// An automation told as a sentence, from the little a list of the car says of it.
enum RuleStory {
  /// What sets it off, in the order of the car's own page.
  enum Group: String, CaseIterable {
    case start, happens, time, person, button, gesture
  }

  static func group(kind: String, section: String) -> Group {
    switch kind {
    case "BUTTON": return .button
    case "GESTURE": return .gesture
    default: break
    }
    if section == "FACE" { return .person }
    return kind == "STARTUP" ? .start : kind == "TIMED" ? .time : .happens
  }

  /// "When Gear is P for 3 s": the car sends at most three conditions, so after the third there may be more.
  static func when(kind: String, runWhen: String, trigger: String, conditions: [String]) -> String {
    let all = joined(conditions), asks = !all.isEmpty && all != "0"
    let asleep = runWhen == "ASLEEP" ? ", while the car sleeps" : runWhen == "ALWAYS" ? ", asleep too" : ""
    switch kind {
    case "BUTTON": return "When " + key(trigger) + " is pressed" + (asks ? ", while " + all : "")
    case "GESTURE": return (trigger.isEmpty ? "On its gesture" : trigger) + (asks ? ", while " + all : "")
    case "STARTUP": return runWhen == "ASLEEP" ? "When the car goes to sleep" : "When the car starts"
    case "TIMED": return "Again and again" + (asks ? ", if " + all : "") + asleep
    default:
      if all == "0" { return "When another automation starts it" }
      return (kind == "ONE_TIME" ? "Once per start, when " : "When ") + (asks ? all : "its conditions are true") + asleep
    }
  }

  /// "set a signal, wait and 3 more", from phrases such as "Set a signal"; `more` were not named.
  static func then(_ phrases: [String], more: Int = 0, most: Int = 4) -> String {
    let words = phrases.map { $0.prefix(1).lowercased() + $0.dropFirst() }
    guard !words.isEmpty else { return more > 0 ? "\(more) steps" : "nothing else happens" }
    // A single one left over is said by its name.
    let shown = more <= 0 && words.count <= most + 1 ? words : Array(words.prefix(most))
    let rest = words.count - shown.count + max(0, more)
    if rest > 0 { return shown.joined(separator: ", ") + " and \(rest) more" }
    guard shown.count > 1 else { return shown[0] }
    return shown.dropLast().joined(separator: ", ") + " and " + shown[shown.count - 1]
  }

  static func joined(_ conditions: [String]) -> String {
    var out = ""
    for (i, raw) in conditions.enumerated() {
      let either = raw.hasPrefix("or "), piece = either ? String(raw.dropFirst(3)) : raw
      if let time = held(piece), !out.isEmpty {
        out += " for " + time
      } else {
        out += (i == 0 ? "" : either ? " or " : " and ") + plain(piece)
      }
    }
    return out + (conditions.count >= 3 ? " …" : "")
  }

  /// One condition of the script language in words; whatever it does not know stays as it is written.
  static func plain(_ condition: String) -> String {
    if let time = held(condition) { return "they stay true for " + time }
    if let time = window(condition) { return time }
    var out = condition
    for (sign, words) in [(" != ", " is not "), (" >= ", " is at least "), (" <= ", " is at most "), (" == ", " is "), (" = ", " is "), (" > ", " is above "), (" < ", " is below ")] {
      out = out.replacingOccurrences(of: sign, with: words)
    }
    return out
  }

  /// "Hold(3s)" → "3 s"
  private static func held(_ piece: String) -> String? {
    guard let inside = arguments("Hold", piece), inside.count == 1 else { return nil }
    let text = inside[0], digits = text.prefix { $0.isNumber || $0 == "." }, unit = text.dropFirst(digits.count).trimmingCharacters(in: .whitespaces)
    guard !digits.isEmpty, ["ms", "s", "min", "h"].contains(unit) else { return nil }
    return digits + " " + unit
  }

  /// Time("22:00", "06:30", "Mon-Fri") → "it is 22:00 to 06:30, Mon-Fri"
  private static func window(_ piece: String) -> String? {
    guard let parts = arguments("Time", piece), !parts.isEmpty, parts.count <= 3, !parts.contains("") else { return nil }
    let clocks = parts.filter { $0.contains(":") }, days = parts.filter { !$0.contains(":") }
    guard clocks.count != 1, days.count <= 1 else { return nil }
    let hours = clocks.count == 2 ? clocks[0] + " to " + clocks[1] : ""
    return "it is " + [hours, days.first ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
  }

  private static func arguments(_ name: String, _ piece: String) -> [String]? {
    let text = piece.trimmingCharacters(in: .whitespaces)
    guard text.hasPrefix(name + "("), text.hasSuffix(")"), text.filter({ $0 == "(" }).count == 1 else { return nil }
    let inside = text.dropFirst(name.count + 1).dropLast()
    // "Mon,Wed" is one argument: only a comma between quotes parts them.
    let quoted = inside.contains("\"")
    let parts = quoted ? inside.split(separator: "\"").map(String.init).filter { !$0.trimmingCharacters(in: CharacterSet(charactersIn: ", ")).isEmpty } : inside.split(separator: ",").map(String.init)
    return parts.map { $0.trimmingCharacters(in: .whitespaces) }
  }

  /// A steering wheel button as Android calls it: "304" or "KEYCODE_MEDIA_NEXT".
  static func key(_ trigger: String) -> String {
    switch trigger {
    case "": return "its button"
    case "304": return "the voice button"
    case "312": return "the LP button"
    default: break
    }
    if Int(trigger) != nil { return "button " + trigger }
    guard trigger.hasPrefix("KEYCODE_") else { return "“\(trigger)”" }
    return "“" + trigger.dropFirst(8).lowercased().replacingOccurrences(of: "_", with: " ") + "”"
  }
}
