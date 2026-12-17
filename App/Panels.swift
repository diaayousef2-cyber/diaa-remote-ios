import SwiftUI

func title(_ key: String) -> String {
  let expanded = key.replacingOccurrences(
    of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
  return expanded.replacingOccurrences(of: "_", with: " ").capitalized
}
func reading(_ live: Row, _ key: String, _ art: String) -> String {
  guard live[key] != nil, !(live[key] is NSNull) else { return "—" }
  let n = live.int(key)
  let v = live.label(key)
  switch key {
  case "gear": return [1: "P", 2: "R", 3: "N", 4: "D"][n] ?? "—"
  case "lock": return [1: "Unlocked", 2: "Locked"][n] ?? "—"
  case "trunk": return [1: "Open", 2: "Closed", 3: "Moving"][n] ?? "—"
  case "speed": return v + " km/h"
  case "ev", "fuel", "range": return v + " km"
  case "level" where art == "battery" || art == "fuel": return v + "%"
  case "inside", "outside", "set": return v + (art == "air" ? " µg/m³" : " °C")
  case "hours", "minutes": return n == 255 ? "—" : v
  case "power" where art == "power": return v + " kW"
  case "volt": return v + " V"
  case "amp": return v + " A"
  default:
    if key.hasPrefix("door_") || key == "hood" { return n == 0 ? "Closed" : "Open" }
    if art == "lights" {
      if key == "turn" { return [0: "Off", 2: "Left", 4: "Right", 6: "Hazard"][n] ?? v }
      return n == 1 ? "On" : "Off"
    }
    if art == "seats" && key != "wheel" { return [1: "Off", 2: "Low", 3: "High"][n] ?? v }
    if art == "energy_flow" && key == "state" {
      switch n {
      case 0: return "Idle"
      case 1...3: return "Electric"
      case 4...6: return "Regenerating"
      case 7...9: return "Hybrid"
      case 10: return "Series"
      case 17: return "Engine drive"
      case 18: return "Engine charging"
      case 23: return "Engine on"
      default: return v
      }
    }
    if key.hasPrefix("p_") { return v + " kPa" }
    if key.hasPrefix("t_") { return v + " °C" }
    if key.hasPrefix("win_") || art == "pedals" { return v + "%" }
    if art == "parking" { return n == 1023 ? "Clear" : v + " cm" }
    if art == "belts" { return n == 1 ? "Buckled" : "Open" }
    return v
  }
}
struct StatusStrip: View {
  @EnvironmentObject var s: Session
  var items: [String] {
    var values = [String]()
    for item in s.status.rows("controls") {
      let art = item.str("art")
      let live = item.obj("live")
      let keys =
        [
          "gear": ["gear"], "speed": ["speed"], "battery": ["level"], "fuel": ["level"],
          "car": ["lock"], "climate": ["inside", "outside"], "power": ["power"],
        ][art] ?? []
      for key in keys where live[key] != nil {
        values.append(title(key == "level" ? art : key) + "  " + reading(live, key, art))
      }
      if art == "car" {
        for key in live.keys.sorted() where reading(live, key, art) == "Open" {
          values.append(title(key) + " open")
        }
      }
    }
    if values.isEmpty && !s.charge.isEmpty {
      values = ["Battery  " + s.charge.label("soc") + "%", s.charge.str("stateName")]
    }
    return values
  }
  var body: some View {
    let labels = items
    if !labels.isEmpty {
      ScrollView(.horizontal, showsIndicators: false) {
        Button {
          if s.access.allowed.contains("status") { s.page = .status }
        } label: {
          HStack(spacing: 20) {
            ForEach(labels.indices, id: \.self) { i in
              Text(labels[i]).foregroundStyle(
                labels[i].hasSuffix(" open") ? Color.orange : Color.diaa)
            }
          }
          .font(.subheadline.weight(.medium).monospacedDigit()).padding()
        }
      }.background(Color.surface)
    }
  }
}
struct Panel: View {
  @EnvironmentObject var s: Session
  let status: Bool
  @State private var search = ""
  @AppStorage("favorites") var favorites = ""
  var panel: Row { status ? s.status : s.controls }
  var panelName: String { status ? "statuscenter" : "controls" }
  func token(_ id: Int) -> String { "|\(s.active?.id ?? "")-\(status)-\(id)|" }
  struct Group: Identifiable { var id: Int, name: String, items: [Row] }
  var groups: [Group] {
    let items = panel.rows("controls").filter {
      search.isEmpty || $0.str("name").localizedCaseInsensitiveContains(search)
    }
    let lookup = Dictionary(items.map { ($0.int("id"), $0) }, uniquingKeysWith: { a, _ in a })
    var used = Set<Int>()
    var groups = [Group]()
    let pinned = items.filter { favorites.contains(token($0.int("id"))) }
    if !pinned.isEmpty { groups.append(Group(id: -1, name: "Pinned", items: pinned)) }
    for g in panel.rows("groups") {
      let members = g.rows("controls").compactMap { lookup[$0.int("control")] }
      used.formUnion(members.map { $0.int("id") })
      if !members.isEmpty {
        groups.append(Group(id: g.int("id"), name: g.str("name"), items: members))
      }
    }
    let others = items.filter { !used.contains($0.int("id")) }
    if !others.isEmpty { groups.append(Group(id: -2, name: "Library", items: others)) }
    return groups
  }
  var body: some View {
    let sections = groups
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 18) {
        if panel.isEmpty {
          ProgressView("Reading from car…")
        } else if sections.isEmpty {
          ContentUnavailableView.search(text: search)
        }
        if !status && !panel.isEmpty && !panel.flag("automations") {
          Label("Automation engine is stopped", systemImage: "exclamationmark.triangle")
            .foregroundStyle(.orange)
        }
        ForEach(sections) { section in
          Text(section.name).font(.title3.bold())
          LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], alignment: .leading,
            spacing: 14
          ) {
            ForEach(section.items.indices, id: \.self) { i in
              let row = section.items[i]
              let key = token(row.int("id"))
              Tile(item: row, icons: panel.obj("icons"), pinned: favorites.contains(key)) {
                if favorites.contains(key) {
                  favorites = favorites.replacingOccurrences(of: key, with: "")
                } else {
                  favorites += key
                }
              }.id(row.int("id"))
            }
          }
        }
        if panel.int("next") > 0 {
          Button("Load more", systemImage: "arrow.down.circle") {
            s.requestPanel(panelName, offset: panel.int("next"))
          }.buttonStyle(.bordered).disabled(s.loadingPanels.contains(panelName))
          if s.loadingPanels.contains(panelName) { ProgressView() }
        }
      }.padding(20)
    }.searchable(text: $search, prompt: "Find in library")
      .refreshable { s.requestPanel(panelName) }
  }
}
struct Tile: View {
  @EnvironmentObject var s: Session
  var item: Row, icons: Row, pinned: Bool, toggle: () -> Void
  @State private var draft: Double?
  var id: Int { item.int("id") }
  var commandLocked: Bool { s.busy.contains(id) || s.ble && !s.busy.isEmpty }
  func act(_ action: String, _ args: Row = [:]) {
    guard !commandLocked else { return }
    s.busy.insert(id)
    s.send("control." + action, args.merging(["control": id]) { _, b in b }) { [weak s] _ in
      s?.busy.remove(id)
    }
  }
  var body: some View {
    let states = item.rows("states")
    let idx = item.int("state")
    let live = item.obj("live")
    let state = states.indices.contains(idx) ? states[idx] : [:]
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        let display = states.isEmpty ? item : state
        ControlSymbol(icon: icons.obj(display.str("icon")), color: display.str("color"))
        Text(item.str("name")).font(.headline)
        Spacer()
        if s.busy.contains(id) { ProgressView() }
        Button(action: toggle) { Image(systemName: pinned ? "pin.fill" : "pin") }
          .accessibilityLabel(pinned ? "Unpin" : "Pin")
      }
      switch item.str("kind") {
      case "button":
        HStack {
          Button(state.str("name").isEmpty ? "Switch" : state.str("name")) { act("press") }
            .buttonStyle(.borderedProminent)
          Spacer()
          Menu {
            ForEach(states.indices, id: \.self) { i in
              Button(states[i].str("name")) { act("select", ["state": i]) }
            }
          } label: {
            Image(systemName: "ellipsis.circle").font(.title2)
          }.accessibilityLabel("Choose state")
        }.disabled(commandLocked)
      case "stepper":
        HStack {
          Button("Less", systemImage: "minus") { act("step", ["direction": -1]) }.labelStyle(
            .iconOnly
          ).buttonRepeatBehavior(.enabled)
          Spacer()
          Text(item.str("text")).monospacedDigit()
          Spacer()
          Button("More", systemImage: "plus") { act("step", ["direction": 1]) }.labelStyle(
            .iconOnly
          ).buttonRepeatBehavior(.enabled)
        }.buttonStyle(.bordered).disabled(commandLocked)
      case "slider":
        let low = Double(item.int("min"))
        let high = Double(item.int("max"))
        Text(
          draft.map { raw in
            let digits = min(6, max(0, item.int("decimals")))
            return String(format: "%.*f", digits, raw / pow(10.0, Double(digits))) + " "
              + item.str("unit")
          }
            ?? item.str("text")
        ).monospacedDigit()
        if high > low {
          Slider(
            value: Binding(get: { draft ?? Double(item.int("value")) }, set: { draft = $0 }),
            in: low...high, step: Double(max(1, item.int("step")))
          ) { editing in
            if !editing, let v = draft {
              act("slide", ["value": v])
              draft = nil
            }
          }.environment(\.layoutDirection, item.flag("inverted") ? .rightToLeft : .leftToRight)
            .disabled(commandLocked)
        }
      default:
        if live.isEmpty {
          Text(item.str("named").isEmpty ? item.str("text") : item.str("named")).font(
            .title2.bold()
          ).foregroundStyle(Color.diaa)
        } else {
          ForEach(live.keys.sorted(), id: \.self) { k in
            let value = reading(live, k, item.str("art"))
            LabeledContent(title(k), value: value).foregroundStyle(
              ["Open", "Unlocked", "Moving"].contains(value) ? Color.orange : Color.primary)
          }.font(.subheadline.monospacedDigit())
        }
      }
    }.frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading).card()
      .overlay {
        if state.flag("lit") { RoundedRectangle(cornerRadius: 20).stroke(Color.diaa, lineWidth: 2) }
      }
  }
}
