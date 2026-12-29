import SwiftUI

/// Every widget there is, by the part of the app it comes from.
struct WidgetGallery: View {
  let add: (WidgetKind) -> Void
  @Environment(Session.self) private var session
  @Environment(\.dismiss) private var dismiss
  @State private var search = ""

  var body: some View {
    NavigationStack {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 20) {
          SearchField(prompt: "Find a widget", text: $search)
          ForEach(WidgetKind.Area.allCases, id: \.self) { area in
            let kinds: [WidgetKind] = WidgetKind.allCases.filter { $0.area == area && fits($0) }
            if !kinds.isEmpty {
              VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: area.rawValue)
                Tiles(minimum: 156, spacing: 10) { ForEach(kinds, id: \.self) { tile($0) } }
              }
            }
          }
        }
        .padding(18)
      }
      .background(Color.dBackground.ignoresSafeArea())
      .navigationTitle("Add a widget")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
    .presentationDetents([.large])
    .environment(\.nested, false)
  }

  private func fits(_ kind: WidgetKind) -> Bool {
    search.isEmpty || kind.title.localizedCaseInsensitiveContains(search) || kind.note.localizedCaseInsensitiveContains(search)
  }

  private func tile(_ kind: WidgetKind) -> some View {
    // One that shows no choice twice says the same twice.
    let there: Bool = !kind.several && session.home.layout.widgets.contains { $0.kind == kind }
    return Button {
      add(kind)
      dismiss()
    } label: {
      VStack(alignment: .leading, spacing: 9) {
        HStack {
          IconBadge(symbol: kind.symbol, tint: kind.tint, size: 40)
          Spacer(minLength: 0)
          Image(systemName: there ? "checkmark.circle.fill" : "plus.circle.fill").font(.title3).foregroundStyle(there ? Color.dMuted : .dAccent)
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(kind.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
          Text(there ? "On Home already" : kind.note).font(.caption).foregroundStyle(Color.dMuted)
        }
        .multilineTextAlignment(.leading)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .padding(13)
      .cardSurface()
    }
    .buttonStyle(PressableStyle())
    .disabled(there)
    .opacity(there ? 0.6 : 1)
    .accessibilityElement(children: .combine)
  }
}

extension WidgetKind {
  var symbol: String {
    switch self {
    case .car: return "car.top.door.front.left.open.fill"
    case .battery: return "bolt.batteryblock.fill"
    case .range: return "road.lanes"
    case .doors: return "lock.fill"
    case .tyres: return "tirepressure"
    case .climate: return "fan.fill"
    case .driving: return "steeringwheel"
    case .attention: return "exclamationmark.triangle.fill"
    case .place: return "mappin.and.ellipse"
    case .energy: return "arrow.triangle.branch"
    case .reading: return "gauge.with.dots.needle.50percent"
    case .charge: return "ev.charger.fill"
    case .limit: return "flag.checkered"
    case .control: return "switch.2"
    case .controls: return "square.grid.2x2.fill"
    case .scene, .scenes: return "sparkles"
    case .lastTrip: return "point.topleft.down.to.point.bottomright.curvepath.fill"
    case .trips: return "chart.bar.fill"
    case .weather: return "cloud.sun.fill"
    case .diagnostics: return "stethoscope"
    case .automations: return "wand.and.stars"
    case .themes: return "photo.on.rectangle.angled"
    case .logs: return "list.bullet.rectangle.fill"
    case .live: return "play.rectangle.fill"
    case .talk: return "megaphone.fill"
    case .sounds: return "speaker.wave.3.fill"
    case .send: return "paperplane.fill"
    case .files: return "photo.fill"
    case .page: return "arrow.up.forward.square.fill"
    }
  }

  var tint: Color {
    switch area {
    case .car: return .dAccent
    case .charging: return .dElectric
    case .controls: return .dPurple
    case .trips: return .dBlue
    case .send: return .dDanger
    case .media: return .dWarning
    case .tool: return .dRegen
    }
  }
}

/// What a widget shows, how large it is and where it stands.
struct WidgetOptions: View {
  let id: String
  @Environment(Session.self) private var session
  @Environment(\.dismiss) private var dismiss

  private var store: HomeStore { session.home }

  var body: some View {
    NavigationStack {
      List {
        if let widget = store.layout[id] {
          size(widget)
          choice(widget)
          order(widget)
          Section {
            Button("Remove from Home", systemImage: "trash", role: .destructive) {
              withAnimation(.dSmooth) { store.change { $0.remove(id) } }
              dismiss()
            }
          }
          .listRowBackground(Color.dSurface)
        }
      }
      .listSurface()
      .navigationTitle(store.layout[id]?.kind.title ?? "Widget")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
    .sheetSizes()
  }

  private func change(_ work: (inout HomeWidget) -> Void) {
    guard var widget = store.layout[id] else { return }
    work(&widget)
    Haptic.select()
    withAnimation(.dSmooth) { store.change { $0.change(widget) } }
  }

  @ViewBuilder private func size(_ widget: HomeWidget) -> some View {
    if widget.kind.sizes.count > 1 {
      Section("Size") {
        Picker("Size", selection: Binding(get: { widget.size }, set: { size in change { $0.size = size } })) {
          ForEach(WidgetSize.allCases.filter { widget.kind.sizes.contains($0) }, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
      }
      .listRowBackground(Color.dSurface)
    }
  }

  @ViewBuilder private func choice(_ widget: HomeWidget) -> some View {
    switch widget.kind.choice {
    case .none, .sound: EmptyView()
    case .item: items(widget, widget.kind == .control ? session.controls : session.status, many: false)
    case .items: items(widget, session.controls, many: true)
    case .scene: list(widget, "Scene", session.scenes.scenes.map { ($0.id.uuidString, $0.name, $0.symbol) })
    case .period: list(widget, "Period", [("week", "This week", "calendar"), ("month", "This month", "calendar"), ("year", "This year", "calendar"), ("all", "All trips", "infinity")])
    case .view: list(widget, "What it opens", [("screen", "The car's screen", "play.rectangle.fill"), ("cameras", "The cameras", "video.fill")])
    case .page: list(widget, "Page", Page.allCases.filter { $0 != .home }.map { ($0.rawValue, $0.title, $0.symbol) })
    }
  }

  private func list(_ widget: HomeWidget, _ title: String, _ rows: [(id: String, name: String, symbol: String)]) -> some View {
    Section(title) {
      if rows.isEmpty { Text("There are none yet.").foregroundStyle(Color.dMuted) }
      ForEach(rows, id: \.id) { row in
        Button { change { $0.pick = row.id } } label: { choiceRow(row.name, on: widget.pick == row.id) { Image(systemName: row.symbol).foregroundStyle(Color.dAccent) } }
      }
    }
    .listRowBackground(Color.dSurface)
  }

  private func choiceRow<Icon: View>(_ name: String, on: Bool, @ViewBuilder _ icon: () -> Icon) -> some View {
    HStack(spacing: 12) {
      icon().frame(width: 28)
      Text(name).foregroundStyle(Color.dText)
      Spacer()
      if on { Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(Color.dAccent) }
    }
    .contentShape(Rectangle())
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  @ViewBuilder private func items(_ widget: HomeWidget, _ panel: Panel, many: Bool) -> some View {
    if many {
      Section {
        Text(widget.items.isEmpty ? "Shows your favourites. Choose controls to show those instead." : "\(widget.items.count) of \(HomeLayout.maxItems) chosen, shown in the order you tapped them.")
          .font(.footnote).foregroundStyle(Color.dMuted)
        if !widget.items.isEmpty { Button("Show the favourites", systemImage: "star") { change { $0.items = [] } } }
      }
      .listRowBackground(Color.dSurface)
    }
    ForEach(panel.sections) { section in
      Section(section.name.isEmpty ? "All" : section.name) {
        ForEach(section.items) { item in
          let at: Int? = widget.items.firstIndex { $0.id == item.id }
          Button { choose(item, at, many: many) } label: {
            choiceRow(item.name + (many && at != nil ? "  ·  \((at ?? 0) + 1)" : ""), on: at != nil) {
              GlyphView(panel: panel, key: item.currentState?.icon ?? item.icon, tint: .item(item.color), size: 22)
            }
          }
        }
      }
      .listRowBackground(Color.dSurface)
    }
  }

  private func choose(_ item: PanelItem, _ at: Int?, many: Bool) {
    change { widget in
      let pick = HomeWidget.Pick(id: item.id, name: item.name)
      if !many { widget.items = [pick] } else if let at { widget.items.remove(at: at) } else if widget.items.count < HomeLayout.maxItems { widget.items.append(pick) }
    }
  }

  private func order(_ widget: HomeWidget) -> some View {
    let at: Int = store.layout.widgets.firstIndex { $0.id == id } ?? 0
    return Section("Place") {
      Button("Move earlier", systemImage: "arrow.up") { withAnimation(.dSmooth) { store.change { $0.move(id, to: at - 1) } } }.disabled(at == 0)
      Button("Move later", systemImage: "arrow.down") { withAnimation(.dSmooth) { store.change { $0.move(id, to: at + 1) } } }.disabled(at + 1 >= store.layout.widgets.count)
    }
    .listRowBackground(Color.dSurface)
  }
}
