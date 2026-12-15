import SwiftUI

let defaultRule: Row = [
  "name": "", "kind": "NORMAL", "section": "GENERAL", "runWhen": "AWAKE", "timer": 60000,
  "trigger": 1, "check": 1000, "hold": false, "blockTouch": false, "faceUser": "",
  "faceMatch": "CURRENT", "script": "",
]
private let choices = [
  "kind": ["NORMAL", "ONE_TIME", "STARTUP", "TIMED", "BUTTON", "GESTURE"],
  "section": ["GENERAL", "FACE"], "runWhen": ["AWAKE", "ASLEEP", "ALWAYS"],
  "faceMatch": ["CURRENT", "LAST"],
  "map_style": ["auto", "light", "dark", "satellite", "offline"],
  "route_color": ["speed", "engine", "plain"], "repeat": ["once", "daily"],
]
private let labels = [
  "timer": "Interval (ms)", "check": "Trigger check (ms)", "radius": "Radius (m)",
  "lat": "Latitude", "lon": "Longitude", "margin": "Resume margin (%)", "trigger": "Trigger code",
  "repeat": "Repeat", "loss_pct": "Charging loss (%)", "elec_price": "Electricity price / kWh",
  "fuel_price": "Fuel price / L", "lowest_pct": "Minimum battery (%)",
  "capacity_kwh": "Capacity (kWh)", "tank_l": "Tank (L)",
]
struct Editor: View {
  @EnvironmentObject var s: Session
  @Environment(\.dismiss) var dismiss
  let record: Record, gestures: [Row], done: () -> Void
  @State private var fields = Row()
  @State private var numbers = [String: String]()
  @State private var sending = false
  @State private var message = ""
  @State private var clone = false
  @State private var confirm: Confirm?
  private let tripRoute: TripRoute?

  init(record: Record, gestures: [Row], done: @escaping () -> Void) {
    self.record = record
    self.gestures = gestures
    self.done = done
    tripRoute = TripRoute(record.detail["routeE6"])
  }
  var rule: Bool { record.command == "automations.save" }
  var trip: Bool { record.command == "trips.note.set" }
  var existing: Bool { record.args.int("automation") > 0 && !clone }
  var keys: [String] {
    let priority = [
      "name", "enabled", "kind", "section", "runWhen", "repeat", "onceStart", "onceEndOn",
      "onceEnd", "dailyStart", "dailyEnd", "lat", "lon", "radius",
    ]
    return priority.filter { fields[$0] != nil }
      + fields.keys.filter { !priority.contains($0) && $0 != "script" }.sorted()
      + (rule ? ["script"] : [])
  }
  func visible(_ k: String) -> Bool {
    let kind = fields.str("kind")
    let daily = fields.str("repeat") == "daily"
    switch k {
    case "timer": return kind == "TIMED"
    case "trigger", "check": return kind == "GESTURE" || kind == "BUTTON"
    case "hold": return kind == "BUTTON"
    case "blockTouch": return kind == "GESTURE"
    case "section": return !["GESTURE", "BUTTON"].contains(kind)
    case "runWhen":
      return !["GESTURE", "BUTTON"].contains(kind) && fields.str("section") == "GENERAL"
    case "faceUser", "faceMatch":
      return ["NORMAL", "ONE_TIME", "TIMED"].contains(kind) && fields.str("section") == "FACE"
    case "dailyStart", "dailyEnd": return daily
    case "onceStart", "onceEndOn": return !daily
    case "onceEnd": return !daily && fields.flag("onceEndOn")
    default: return true
    }
  }
  var body: some View {
    NavigationStack {
      Form {
        if trip {
          Section("Route") {
            if let tripRoute {
              TripMap(route: tripRoute)
            } else {
              let message = record.detail["routeE6"] == nil
                ? "Update DiaaTool on the car to view this route."
                : "No GPS positions were recorded for this trip."
              Label(message, systemImage: "map").foregroundStyle(.secondary)
            }
          }
          tripDetail
        }
        if rule && !record.detail.str("error").isEmpty {
          Text(record.detail.str("error")).foregroundStyle(.orange)
        }
        if record.command == "charging.schedule.set" {
          Text("Times use the clock on the head unit.").font(.footnote)
        }
        if !trip || record.detail.flag("editable") {
          ForEach(keys.filter(visible), id: \.self) { key in field(key) }
        }
        if rule { actions }
        if record.args.int("place") > 0 {
          Button("Remove place", role: .destructive) {
            ask("Remove place", "trips.place.remove", [:])
          }
        }
      }
      .disabled(sending)
      .safeAreaInset(edge: .bottom) {
        if !message.isEmpty {
          Text(message).padding().frame(maxWidth: .infinity).background(.regularMaterial)
        }
      }
      .navigationTitle(clone ? "Duplicate draft" : record.name).navigationBarTitleDisplayMode(
        .inline
      )
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
        if !trip || record.detail.flag("editable") {
          ToolbarItem(placement: .confirmationAction) {
            Button("Save") { save(false) }.disabled(sending)
          }
        }
      }
      .interactiveDismissDisabled(sending)
      .onAppear {
        fields = record.fields
        for (key, v) in fields { if let n = v as? NSNumber { numbers[key] = n.stringValue } }
      }
      .confirmationDialog(
        confirm?.label ?? "",
        isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
        titleVisibility: .visible, presenting: confirm
      ) { c in Button(c.label, role: .destructive) { c.action() } }
    }
  }
  @ViewBuilder func field(_ key: String) -> some View {
    let label = labels[key] ?? title(key)
    let text = Binding<String>(get: { fields.str(key) }, set: { fields[key] = $0 })
    if let options = choices[key] {
      Picker(label, selection: text) {
        ForEach(options, id: \.self) { v in Text(title(v.lowercased())).tag(v) }
      }
    } else if key == "script" || key == "note" {
      Section(label) {
        TextEditor(text: text).font(.body.monospaced()).autocorrectionDisabled()
          .textInputAutocapitalization(.never).frame(minHeight: key == "script" ? 240 : 110)
      }
    } else if key == "trigger" && fields.str("kind") == "GESTURE" && !gestures.isEmpty {
      Picker(
        "Gesture",
        selection: Binding(
          get: { Int(numbers[key] ?? "") ?? 0 }, set: { numbers[key] = String($0) })
      ) {
        ForEach(gestures.indices, id: \.self) { i in
          Text(gestures[i].str("name")).tag(gestures[i].int("code"))
        }
      }
    } else if ["dailyStart", "dailyEnd", "onceStart", "onceEnd"].contains(key) {
      let daily = key.hasPrefix("daily")
      let pattern = daily ? "HH:mm" : "yyyy-MM-dd HH:mm"
      let date = Binding<Date>(
        get: {
          let f = DateFormatter()
          f.locale = Locale(identifier: "en_US_POSIX")
          f.dateFormat = pattern
          return f.date(from: fields.str(key)) ?? Date()
        }, set: { fields[key] = dateString($0, pattern) })
      if fields.str(key).isEmpty {
        Button("Set " + label) { fields[key] = dateString(Date(), pattern) }
      } else {
        DatePicker(
          label, selection: date,
          displayedComponents: daily ? [.hourAndMinute] : [.date, .hourAndMinute])
      }
    } else if let n = fields[key] as? NSNumber, String(cString: n.objCType) == "c" {
      Toggle(label, isOn: Binding(get: { fields.flag(key) }, set: { fields[key] = $0 }))
    } else if fields[key] is NSNumber || fields[key] is NSNull {
      LabeledContent(label) {
        TextField("Auto", text: Binding(get: { numbers[key] ?? "" }, set: { numbers[key] = $0 }))
          .multilineTextAlignment(.trailing).keyboardType(.numbersAndPunctuation)
      }
    } else {
      LabeledContent(label) {
        TextField(label, text: text).multilineTextAlignment(.trailing).autocorrectionDisabled()
      }
    }
  }
  var actions: some View {
    Section("Automation") {
      Button("Check script") { save(true) }
      if existing {
        Button("Duplicate as disabled draft") {
          clone = true
          fields["name"] = fields.str("name") + " copy"
        }
        let enabled = record.detail.flag("enabled")
        Button(enabled ? "Disable" : "Enable") {
          ask(enabled ? "Disable rule" : "Enable rule", "automations.enable", ["enabled": !enabled])
        }
        if record.detail.flag("tracksDone") {
          let completed = record.detail.flag("done")
          Button(completed ? "Rearm" : "Mark complete") {
            ask(completed ? "Rearm" : "Mark complete", "automations.done", ["done": !completed])
          }
        }
        Button("Delete rule", role: .destructive) { ask("Delete rule", "automations.delete", [:]) }
      }
    }
  }
  func ask(_ label: String, _ command: String, _ more: Row) {
    var args = record.args.merging(more) { _, b in b }
    args["confirmed"] = true
    confirm = Confirm(label: label) { submit(command, args) }
  }
  func save(_ check: Bool) {
    let changed: Row
    let complete =
      trip || (rule && !existing)
      || (record.command == "trips.place.set" && record.args.int("place") == 0)
    do {
      changed = try changedSettings(
        fields, original: record.fields, numbers: numbers, all: complete)
    } catch let error as InvalidField {
      message = "Check " + title(error.key)
      return
    } catch {
      message = "Check the entered values"
      return
    }
    var args: Row = clone ? ["automation": 0] : record.args
    args["settings"] = changed
    submit(check ? "automations.check" : record.command, args)
  }
  func submit(_ command: String, _ args: Row) {
    guard !sending else { return }
    sending = true
    message = ""
    s.send(command, args) { r in
      sending = false
      if r.str("type") == "error" {
        message = r.str("message").isEmpty ? "Request timed out" : r.str("message")
        s.issue = ""
        return
      }
      if command == "automations.check" {
        message = "Script passed the car’s compiler."
      } else {
        done()
      }
    }
  }
  var tripDetail: some View {
    Section {
      Metrics(
        data: record.detail.filter {
          !["type", "re", "route", "routeE6", "note", "editable", "id"].contains($0.key)
        })
      if !record.detail.flag("editable") { Text(record.detail.str("note")) }
    }
  }
}
