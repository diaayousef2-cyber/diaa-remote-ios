import SwiftUI

func timestamp(_ ms: Int) -> String {
  ms > 0
    ? Date(timeIntervalSince1970: Double(ms) / 1000).formatted(date: .abbreviated, time: .shortened)
    : "—"
}
func dateString(_ day: Date, _ format: String) -> String {
  let formatter = DateFormatter()
  formatter.locale = Locale(identifier: "en_US_POSIX")
  formatter.dateFormat = format
  return formatter.string(from: day)
}
struct Record: Identifiable {
  var id = UUID()
  var name: String
  var command: String
  var fields: Row
  var args: Row = [:]
  var detail: Row = [:]
}
struct Confirm: Identifiable {
  var id = UUID()
  var label: String
  var action: () -> Void
}
struct Metrics: View {
  let data: Row
  var body: some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 125))], alignment: .leading) {
      ForEach(data.keys.sorted(), id: \.self) { key in
        VStack(alignment: .leading, spacing: 5) {
          Text(title(key)).font(.caption).foregroundStyle(.secondary)
          Text(value(key)).font(.headline.monospacedDigit()).textSelection(.enabled)
        }.padding(.vertical, 4)
      }
    }
  }
  func value(_ key: String) -> String {
    if ["duration", "moving", "stopped"].contains(key) {
      let sec = data.int(key) / 1000
      return String(format: "%d:%02d:%02d", sec / 3600, sec / 60 % 60, sec % 60)
    }
    if ["start", "end", "time"].contains(key) { return timestamp(data.int(key)) }
    return data.label(key)
  }
}
struct Workspace: View {
  @EnvironmentObject var s: Session
  let page: Page
  @State private var tab = 0
  @State private var period = "all"
  @State private var day = Date()
  @State private var search = ""
  @State private var filter = ""
  @State private var rows = [Row]()
  @State private var data = Row()
  @State private var cursor = Row()
  @State private var loading = false
  @State private var displayedRequest = ""
  @State private var revision = 0
  @State private var edit: Record?
  @State private var loadingTrip: Int?
  @State private var confirm: Confirm?
  @State private var limit = 80
  @State private var enabled = false
  var tabs: [String] {
    switch page {
    case .trips: return ["History", "Range", "Places", "Settings"]
    case .charging: return ["Battery", "Schedule", "Events"]
    case .logs: return ["Activity", "System", "Session", "Settings"]
    default: return []
    }
  }
  var request: String {
    switch page {
    case .trips: return ["trips.get", "trips.range", "trips.places", "trips.settings.get"][tab]
    case .charging: return ["charging.get", "charging.schedule.get", "charging.history"][tab]
    case .logs: return ["logs.activity", "logs.system", "", "logs.settings.get"][tab]
    case .automations: return "automations.list"
    default: return ""
    }
  }
  var results: [Row] {
    search.isEmpty
      ? rows
      : rows.filter { row in
        row.values.contains { String(describing: $0).localizedCaseInsensitiveContains(search) }
      }
  }
  func fetch(_ more: Bool = false) {
    guard !more || loadingTrip == nil else { return }
    revision += 1
    let version = revision
    let command = request
    if !more {
      loadingTrip = nil
      if page != .charging || displayedRequest != command {
        rows = []
        data = [:]
      }
      cursor = [:]
      filter = search
    }
    guard !command.isEmpty else {
      loading = false
      return
    }
    loading = true
    var args = cursor
    if command == "trips.get" {
      args["period"] = period
      args["anchor"] = dateString(day, "yyyy-MM-dd")
    }
    if command == "automations.list" && !filter.isEmpty { args["filter"] = filter }
    s.send(command, args) { r in
      guard revision == version else { return }
      loading = false
      guard r.str("type") == command + ".result" else { return }
      if !more {
        data = r
        if command == "charging.get" {
          limit = max(30, min(100, r.int("target")))
          enabled = r.flag("enabled")
        }
      }
      if more { rows += r.rows("rows") } else { rows = r.rows("rows") }
      displayedRequest = command
      cursor = [:]
      if r.int("nextId") > 0 {
        cursor = ["beforeId": r.int("nextId"), "beforeTime": r.int("nextTime")]
      }
      if r.int("next") > 0 {
        cursor = [command == "logs.activity" ? "before" : "after": r.int("next")]
      }
    }
  }
  func change(_ command: String, _ args: Row) {
    guard !loading else { return }
    loading = true
    s.send(command, args) { r in
      loading = false
      guard r.str("type") != "error" else { return }
      if command.hasPrefix("restart.") {
        s.acceptedRestart(command, r)
      } else {
        fetch()
      }
    }
  }
  private var tabPicker: some View {
    Picker("View", selection: $tab) {
      ForEach(tabs.indices, id: \.self) { i in Text(tabs[i]).tag(i) }
    }.pickerStyle(.segmented)
  }

  @ViewBuilder private var pageContents: some View {
      if page == .restart {
        maintenance
      } else {
        if request == "trips.get" { dates }
        if ["logs.activity", "logs.system", "automations.list", "trips.get", "trips.places"]
          .contains(request)
        {
          TextField("Search", text: $search).onSubmit { if page == .automations { fetch() } }
        }
        if request == "automations.list" {
          Button("New disabled draft", systemImage: "plus") {
            edit = Record(
              name: "New automation", command: "automations.save", fields: defaultRule,
              args: ["automation": 0])
          }
        }
        if request == "trips.places" {
          Button("Add saved place", systemImage: "mappin.and.ellipse") { place([:]) }
        }
        if loading { ProgressView() }
        if !data.isEmpty { summary }
        if request == "" && page == .logs {
          ForEach(s.history.indices, id: \.self) { i in
            Text(s.history[i]).font(.caption.monospaced()).textSelection(.enabled)
          }
        }
        if !rows.isEmpty {
          entries
        } else if !loading
          && ["logs.activity", "automations.list", "trips.get", "trips.places", "charging.history"]
            .contains(request)
        {
          Text("No entries").foregroundStyle(.secondary)
        }
        if !cursor.isEmpty { Button("Load more") { fetch(true) }.disabled(loading || loadingTrip != nil) }
      }
  }

  var body: some View {
    Group {
      if page == .charging {
        VStack(spacing: 0) {
          tabPicker.padding([.horizontal, .top], 16).padding(.bottom, 10)
          ScrollView {
            VStack(alignment: .leading, spacing: 16) { pageContents }
              .frame(maxWidth: 860, alignment: .leading)
              .padding(16).frame(maxWidth: .infinity)
          }
        }
      } else {
        List {
          if !tabs.isEmpty { tabPicker }
          pageContents
        }
      }
    }.task {
        if page == .charging { s.showBatteryPanel(tab == 0) }
        fetch()
      }
      .onDisappear { if page == .charging { s.showBatteryPanel(false) } }
      .onChange(of: tab) { _, _ in
        if page == .charging { s.showBatteryPanel(tab == 0) }
        search = ""
        fetch()
      }
      .onChange(of: period) { _, _ in fetch() }
      .onChange(of: day) { _, _ in fetch() }
      .toolbar {
        if !request.isEmpty {
          Button("Refresh", systemImage: "arrow.clockwise") { fetch() }.disabled(loading)
        }
      }
      .sheet(item: $edit) { record in
        Editor(record: record, gestures: data.rows("gestures")) {
          edit = nil
          fetch()
        }.environmentObject(s)
      }
      .confirmationDialog(
        confirm?.label ?? "",
        isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
        titleVisibility: .visible, presenting: confirm
      ) { choice in Button(choice.label, role: .destructive) { choice.action() } }
  }
  var dates: some View {
    HStack {
      Picker("Period", selection: $period) {
        ForEach(["all", "week", "month", "year"], id: \.self) { v in Text(v.capitalized).tag(v) }
      }
      if period != "all" {
        DatePicker("Anchor", selection: $day, displayedComponents: .date).labelsHidden()
      }
    }
  }
  @ViewBuilder var summary: some View {
    switch request {
    case "trips.get":
      Section("Period totals") { Metrics(data: data.obj("totals")) }
      if rows.count > 1 { Section("Distance · latest drives") { DriveChart(rows: rows) } }
      if !data.obj("live").isEmpty { Section("Current trip") { trip(data.obj("live")) } }
    case "trips.range": Section("Estimated range · km") { Metrics(data: data.obj("range")) }
    case "charging.get":
      VStack(alignment: .leading, spacing: 14) {
        if !s.charge.isEmpty {
          Text("\(s.charge.label("soc"))%  ·  \(s.charge.str("stateName"))").font(.title2.bold())
          ProgressView(value: Double(max(0, min(100, s.charge.int("soc")))), total: 100)
          Metrics(data: s.charge.filter { !["type", "stateName", "soc"].contains($0.key) })
        }
        Toggle("Limit charging", isOn: $enabled)
        Stepper("Target · \(limit)%", value: $limit, in: 30...100)
        Button("Apply target") { change("charging.set", ["enabled": enabled, "limit": limit]) }
          .disabled(loading)
        let paused = (s.charge["paused"] as? Bool) ?? data.flag("paused")
        Button(paused ? "Resume charging" : "Pause charging") {
          confirm = Confirm(label: paused ? "Resume charging" : "Pause charging") {
            change("charging.set", ["paused": !paused])
          }
        }
      }.frame(maxWidth: .infinity, alignment: .leading).card()
    case "logs.system":
      let lines = data.str("text").components(separatedBy: "\n").filter {
        search.isEmpty || $0.localizedCaseInsensitiveContains(search)
      }.joined(separator: "\n")
      ShareLink(item: lines)
      Text(lines).font(.caption.monospaced()).textSelection(.enabled)
    case "logs.activity":
      if data.int("newest") > 0 {
        Button("Clear through this snapshot", role: .destructive) {
          let args: Row = [
            "through": data.int("newest"), "generation": data.str("generation"), "confirmed": true,
          ]
          confirm = Confirm(label: "Clear stored activity through this snapshot") {
            change("logs.clear", args)
          }
        }
      }
    case "trips.settings.get", "charging.schedule.get", "logs.settings.get":
      let fields = data.filter { !["type", "re"].contains($0.key) }
      Button("Edit " + tabs[tab].lowercased(), systemImage: "pencil") {
        edit = Record(name: tabs[tab], command: String(request.dropLast(3)) + "set", fields: fields)
      }
      Metrics(data: fields)
    case "automations.list":
      if !data.flag("active") { Text("Automation engine stopped").foregroundStyle(.orange) }
    default: EmptyView()
    }
  }
  var entries: some View {
    let visible = results
    return Section {
      ForEach(visible.indices, id: \.self) { i in
        let r = visible[i]
        switch request {
        case "trips.get": trip(r)
        case "trips.places": Button(r.str("name")) { place(r) }
        case "automations.list":
          Button {
            rule(r)
          } label: {
            VStack(alignment: .leading) {
              Text(r.str("name")).font(.headline)
              Text(
                [
                  r.str("kind"), r.str("triggerName"), r.flag("enabled") ? "Enabled" : "Disabled",
                  r.str("error"),
                ].filter { !$0.isEmpty }.joined(separator: " · ")
              ).font(.caption)
            }
          }
        default:
          VStack(alignment: .leading, spacing: 6) {
            Text(
              [timestamp(r.int("time")), r.str("source"), r.str("level")].joined(separator: "  ")
            ).foregroundStyle(.secondary).font(.caption)
            Text(r.str("text")).textSelection(.enabled)
          }
        }
      }
    } header: {
      HStack {
        Text("\(visible.count) shown")
        Spacer()
        Button("Copy CSV") {
          UIPasteboard.general.string = csv(visible)
          s.notice = "Copied \(visible.count) rows"
        }
      }
    }
  }
  func trip(_ r: Row) -> some View {
    let id = r.int("id")
    return Button {
      guard id > 0, loadingTrip == nil else { return }
      loadingTrip = id
      let version = revision
      s.send("trips.detail", ["trip": id]) { d in
        guard revision == version, loadingTrip == id else { return }
        loadingTrip = nil
        guard d.str("type") == "trips.detail.result" else { return }
        edit = Record(
          name: timestamp(d.int("start")), command: "trips.note.set",
          fields: ["note": d.str("note")], args: ["trip": id], detail: d)
      }
    } label: {
      HStack {
        VStack(alignment: .leading, spacing: 6) {
          Text(timestamp(r.int("start"))).font(.caption).foregroundStyle(.secondary)
          Text([r.str("from"), r.str("to")].filter { !$0.isEmpty }.joined(separator: " → "))
            .font(.headline)
          Text(
            "\(r.label("km")) km   ·   \(r.label("kwh")) kWh   ·   \(r.label("cost")) \(r.str("currency"))"
          ).monospacedDigit()
        }
        Spacer()
        if loadingTrip == id { ProgressView() }
        else { Image(systemName: "map").foregroundStyle(.secondary) }
      }
    }.disabled(id <= 0 || loadingTrip != nil)
  }
  func place(_ row: Row) {
    let fields: Row =
      row.isEmpty
      ? ["name": "", "lat": 0.0, "lon": 0.0, "radius": 100] : row.filter { $0.key != "id" }
    edit = Record(
      name: "Saved place", command: "trips.place.set", fields: fields,
      args: ["place": row.int("id")])
  }
  func rule(_ row: Row) {
    s.send("automations.get", ["automation": row.int("automation")]) { r in
      guard r.str("type") == "automations.get.result" else { return }
      edit = Record(
        name: r.str("name"), command: "automations.save", fields: r.obj("settings"),
        args: ["automation": r.int("automation"), "revision": r.str("revision")], detail: r)
    }
  }
  var maintenance: some View {
    Section("Restart") {
      Text(
        "Park with the car on and fully stopped. The receiver checks these conditions before accepting a restart."
      )
      ForEach(["app", "headunit"], id: \.self) { key in
        let label = key == "app" ? "Restart DiaaTool" : "Restart infotainment"
        Button(label, role: .destructive) {
          confirm = Confirm(label: label) { change("restart." + key, ["confirmed": true]) }
        }.disabled(loading || s.recovery != nil)
      }
      if s.recovery != nil {
        Button("Stop waiting for verification") {
          s.recovery = nil
          s.notice = "Restart unverified"
        }
      }
    }
  }
}
