import SwiftUI

struct ControlsPage: View {
  @Environment(Session.self) private var session
  @State private var search = ""
  @State private var folded: Set<Int> = [Self.libraryID]
  @State private var spotted = Spotted()
  @State private var current: Int?
  @State private var sorting = false

  static let favoritesID = -10
  static let libraryID = -11

  private var panel: Panel { session.controls }

  private var sections: [PanelSection] {
    var out: [PanelSection] = []
    let pinned: [PanelItem] = Favorites.shared.items(session)
    if !pinned.isEmpty {
      out.append(PanelSection(id: Self.favoritesID, name: "Favourites", color: 0xEFB34C, items: pinned))
    }
    out += panel.sections
    if !panel.library.isEmpty {
      out.append(PanelSection(id: Self.libraryID, name: "Library", color: nil, items: panel.library))
    }
    return out
  }

  private var matches: [PanelItem] {
    let words = search.trimmingCharacters(in: .whitespaces)
    let all: [PanelItem] = panel.sections.flatMap(\.items) + panel.library
    return all.filter { item in
      item.name.localizedCaseInsensitiveContains(words)
        || item.states.contains { $0.name.localizedCaseInsensitiveContains(words) }
    }
  }

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 14) {
          if search.isEmpty { everything } else { results }
        }
        .padding([.horizontal, .bottom], Metrics.margin)
        // An edit on the car, a pin or a search moves the tiles; it never jumps.
        .animation(.dSmooth, value: sections.map { $0.items.map(\.id) })
      }
      #if DEBUG
        .task { await Demo.scroll(proxy, panel) }
      #endif
      .topBar {
        if search.isEmpty && sections.count > 1 {
          JumpBar(sections: sections, current: current) { id in
            folded.remove(id)
            withAnimation(.dSmooth) { proxy.scrollTo(id, anchor: .top) }
          }
        }
      }
    }
    .pageBackground()
    .navigationTitle("Controls")
    .navigationBarTitleDisplayMode(.inline)
    .searchable(text: $search, prompt: "Find a control")
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button("Arrange favourites", systemImage: "star") { sorting = true }
      }
    }
    .sheet(isPresented: $sorting) { FavoritesSheet() }
    #if DEBUG
      .onAppear {
        if Demo.show == "favorites" { sorting = true }
        if let words = Demo.after("search") { search = words }
      }
    #endif
  }

  @ViewBuilder private var everything: some View {
    if panel.phase != .ready {
      PanelWaiting(loading: panel.phase == .loading || session.connection.busy)
    } else {
      PanelBanner(panel: panel)
      ForEach(sections) { section in
        let open: Bool = !folded.contains(section.id)
        SectionHeader(section: section, open: open, spot: { up in
          show(spotted.heading(section.id, up, among: sections))
        }) {
          withAnimation(.dSmooth) {
            if open { folded.insert(section.id) } else { folded.remove(section.id) }
          }
        }
        .id(section.id)
        if open {
          TileGrid(items: section.items, panel: panel, owner: "controls.\(section.id)") { shown in
            show(spotted.note(section.id, shown, among: sections))
          }
          .transition(.opacity)
        }
      }
    }
  }

  private func show(_ section: Int?) { if section != current { current = section } }

  @ViewBuilder private var results: some View {
    let found = matches
    if found.isEmpty {
      ContentUnavailableView.search(text: search).padding(.top, 40)
    } else {
      TileGrid(items: found, panel: panel, owner: "controls.search") { _ in }
    }
  }
}

/// Tiles on screen per section; kept outside the view so that scrolling redraws nothing.
final class Spotted {
  private var count: [Int: Int] = [:]
  /// Headings on screen, and whether they are up at the bar already.
  private var headings: [Int: Bool] = [:]

  func note(_ section: Int, _ shown: Bool, among sections: [PanelSection]) -> Int? {
    count[section, default: 0] += shown ? 1 : -1
    return first(sections)
  }

  func heading(_ section: Int, _ up: Bool?, among sections: [PanelSection]) -> Int? {
    headings[section] = up
    return first(sections)
  }

  /// The section being read: the last one whose heading reached the bar, else the first with a tile on
  /// screen (the rows above it still lie under the bar).
  private func first(_ sections: [PanelSection]) -> Int? {
    sections.last { headings[$0.id] == true }?.id ?? sections.first { (count[$0.id] ?? 0) > 0 }?.id
  }
}

private struct TileGrid: View {
  let items: [PanelItem]
  let panel: Panel
  let owner: String
  let shown: (Bool) -> Void
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let least: CGFloat = type.isAccessibilitySize ? 280 : 162
    LazyVGrid(columns: [GridItem(.adaptive(minimum: least), spacing: 10)], spacing: 10) {
      ForEach(items) { item in
        ControlTile(item: item, panel: panel, owner: owner)
          .onAppear { shown(true) }
          .onDisappear { shown(false) }
      }
    }
  }
}

/// Without a catalog yet: placeholders that breathe, or how to get one.
struct PanelWaiting: View {
  let loading: Bool
  @Environment(Router.self) private var router
  var body: some View {
    if loading {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 156), spacing: 10)], spacing: 10) {
        ForEach(0..<12, id: \.self) { _ in
          RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
            .fill(Color.dSurface).frame(height: 78).shimmer(true)
        }
      }
      .accessibilityLabel("Loading")
    } else {
      EmptyNote(
        "Nothing here yet", systemImage: "car.fill",
        message: "Connect to the car once. After that everything opens at once, also without it.",
        actionTitle: "Connect", action: { router.connection = true })
    }
  }
}

/// Says when what is shown is not live, or that the car's automation engine rests.
struct PanelBanner: View {
  let panel: Panel
  @Environment(Session.self) private var session
  var body: some View {
    VStack(spacing: 8) {
      if !panel.live {
        HStack(spacing: 8) {
          Image(systemName: "clock.arrow.circlepath")
          if let date = panel.updated {
            AgeText(date: date, prefix: "Last known, ")
          } else {
            Text("Waiting for the car")
          }
          Spacer(minLength: 0)
        }
        .font(.footnote.weight(.medium)).foregroundStyle(Color.dMuted)
        .transition(.opacity)
      }
      if panel.live && panel.center == .control && !panel.automationsRunning {
        HStack(spacing: 10) {
          Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.dWarning)
          Text("Automations are stopped on the car, so controls that run them do nothing.")
            .font(.footnote).foregroundStyle(Color.dText)
          Spacer(minLength: 0)
        }
        .padding(12)
        .cardSurface(tint: .dWarning)
        .transition(.dArrive)
      }
    }
    .animation(.dSmooth, value: panel.live)
  }
}

struct SectionHeader: View {
  let section: PanelSection
  let open: Bool
  /// Whether it is up at the bar; nil once it left the screen.
  let spot: (Bool?) -> Void
  let toggle: () -> Void
  var body: some View {
    Button(action: toggle) {
      HStack(spacing: 9) {
        Circle().fill(Color.item(section.color)).frame(width: 9, height: 9)
        Text(section.name.isEmpty ? "All" : section.name).font(.title3.weight(.bold)).foregroundStyle(Color.dText)
        Text("\(section.items.count)").font(.footnote.monospacedDigit()).foregroundStyle(Color.dMuted)
        Spacer(minLength: 0)
        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Color.dMuted)
          .rotationEffect(.degrees(open ? 90 : 0))
      }
      .padding(.top, 8)
      .contentShape(Rectangle())
    }
    .buttonStyle(PressableStyle(scale: 0.99))
    .onGeometryChange(for: Bool.self) { $0.frame(in: .global).minY < 230 } action: { spot($0) }
    .onDisappear { spot(nil) }
    .accessibilityAddTraits(.isHeader)
    .accessibilityValue(open ? "Expanded" : "Collapsed")
  }
}

struct JumpBar: View {
  let sections: [PanelSection]
  let current: Int?
  let go: (Int) -> Void

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          ForEach(sections) { section in chip(section).id(section.id) }
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.vertical, 8)
      }
      .onChange(of: current) { _, now in
        withAnimation(.dSmooth) { proxy.scrollTo(now, anchor: .center) }
      }
    }
    .frame(maxWidth: .infinity)
  }

  private func chip(_ section: PanelSection) -> some View {
    Chip(title: section.name.isEmpty ? "All" : section.name, on: section.id == current) { go(section.id) }
  }
}

struct FavoritesSheet: View {
  @Environment(Session.self) private var session
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let panel = session.controls
    let pinned: [PanelItem] = Favorites.shared.items(session)
    let ids = Set(pinned.map(\.id))
    NavigationStack {
      List {
        Section("Favourites") {
          ForEach(pinned) { item in row(item, panel, pinned: true) }
            .onMove { from, to in Favorites.shared.move(from, to, session) }
        }
        .listRowBackground(Color.dSurface)
        ForEach(panel.sections) { section in
          Section(section.name) {
            ForEach(section.items.filter { !ids.contains($0.id) }) { item in row(item, panel, pinned: false) }
          }
          .listRowBackground(Color.dSurface)
        }
      }
      .listSurface()
      .environment(\.editMode, .constant(.active))
      .navigationTitle("Favourites")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
  }

  private func row(_ item: PanelItem, _ panel: Panel, pinned: Bool) -> some View {
    HStack(spacing: 12) {
      Button {
        withAnimation(.dSmooth) { Favorites.shared.toggle(item, session) }
        Haptic.tap()
      } label: {
        Image(systemName: pinned ? "minus.circle.fill" : "plus.circle.fill")
          .font(.title3).foregroundStyle(pinned ? Color.dDanger : Color.dSuccess)
      }
      .buttonStyle(.borderless)
      .accessibilityLabel((pinned ? "Remove " : "Add ") + item.name)
      GlyphView(panel: panel, key: item.currentState?.icon ?? item.icon, tint: .item(item.color), size: 22)
      Text(item.name).foregroundStyle(Color.dText)
    }
  }
}
