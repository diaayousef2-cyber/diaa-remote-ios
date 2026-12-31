import SwiftUI
import UIKit

/// The car's animated wallpapers: the one showing now, the gallery, and the playlist that changes them.
struct ThemesPage: View {
  @Environment(Session.self) private var session
  @State private var themes: [CarTheme] = []
  @State private var selected = ""
  @State private var list = ThemePlaylist()
  @State private var state = LoadState.idle
  @State private var category = ""
  @State private var applying = ""
  @State private var editing = false

  private var categories: [(value: String, title: String)] {
    var seen: Set<String> = []
    let names: [String] = themes.map(\.category).filter { seen.insert($0).inserted }
    return [("", "All")] + names.map { ($0, $0) }
  }
  private var visible: [CarTheme] { category.isEmpty ? themes : themes.filter { $0.category == category } }

  var body: some View {
    ScrollView {
      LazyVStack(spacing: 14) {
        if case .failed(let why) = state { RetryNote(message: why) { Task { await load() } } }
        if themes.isEmpty {
          if state != .ready {
            SkeletonGrid(count: 1, height: 210)
            SkeletonGrid(count: 6, height: 132)
          } else {
            EmptyNote("No themes", systemImage: "paintpalette.fill", message: "The car has no themes to show. Update DiaaTool there, or add your own pictures and videos in its Themes tab.")
          }
        } else {
          if let now = themes.first(where: { $0.id == selected }) {
            ThemeStage(theme: now, busy: !applying.isEmpty, playlist: list.on) { step() }
          }
          PlaylistCard(list: list, themes: themes, change: { save($0) }, edit: { editing = true })
          ChipPicker(options: categories, selection: $category)
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 156), spacing: 10)], spacing: 10) {
            ForEach(visible) { theme in
              Button { apply(theme) } label: {
                ThemeCard(
                  theme: theme, on: theme.id == selected, listed: list.entries.contains(theme.id), busy: applying == theme.id)
              }
              .buttonStyle(PressableStyle())
              .contextMenu { menu(theme) }
              .transition(.dArrive)
            }
          }
          .animation(.dSmooth, value: category)
          FeatureRows(section: "themes", title: "Speed, frame rate and dimming")
        }
      }
      .pageColumn(960)
    }
    .refreshable { await load() }
    .needsWiFi(session)
    .pageBackground()
    .navigationTitle("Themes")
    .task(id: session.online) { await load() }
    .sheet(isPresented: $editing) {
      PlaylistSheet(list: list, themes: themes) { entries in save(["entries": entries]) }
    }
  }

  @ViewBuilder private func menu(_ theme: CarTheme) -> some View {
    Button("Show in the car", systemImage: "sparkles.tv") { apply(theme) }
    let listed: Bool = list.entries.contains(theme.id)
    Button(listed ? "Remove from the playlist" : "Add to the playlist", systemImage: listed ? "text.badge.minus" : "text.badge.plus") {
      save(["entries": listed ? list.entries.filter { $0 != theme.id } : list.entries + [theme.id]])
    }
  }

  // MARK: requests

  private func load() async {
    if themes.isEmpty, let known = PageCache.get("themes", session) { take(known) }
    guard session.online, session.can("themes") else { return }
    if themes.isEmpty { state = .loading }
    do {
      let answer = try await session.request("themes.list")
      PageCache.put("themes", answer, session)
      take(answer)
      state = .ready
    } catch {
      if !Task.isCancelled { state = .failed(error.localizedDescription) }
    }
  }

  private func take(_ row: Row) {
    withAnimation(.dSmooth) {
      themes = row.rows("items").map(CarTheme.init)
      selected = row.str("selected")
      list = ThemePlaylist(row.obj("playlist"))
      if !themes.contains(where: { $0.category == category }) { category = "" }
    }
  }

  private func apply(_ theme: CarTheme) {
    guard applying.isEmpty, theme.id != selected else { return }
    Haptic.tap()
    applying = theme.id
    run {
      let answer = try await session.request("themes.apply", ["theme": theme.id])
      withAnimation(.dGentle) { selected = answer.str("selected") }
      if answer.flag("passing") { session.toast("\(theme.name) shows until the playlist's next change") }
    }
  }

  private func step() {
    applying = "next"
    run {
      let answer = try await session.request("themes.next")
      withAnimation(.dGentle) { selected = answer.str("selected") }
      list = ThemePlaylist(try await session.request("themes.playlist"))
    }
  }

  private func save(_ change: Row) {
    Task { @MainActor in
      do {
        let answer = try await session.request("themes.playlist.set", change)
        withAnimation(.dSmooth) { list = ThemePlaylist(answer) }
        Haptic.success()
      } catch {
        Haptic.error()
        session.toast(error.localizedDescription, .error)
      }
    }
  }

  private func run(_ work: @escaping @MainActor () async throws -> Void) {
    Task { @MainActor in
      defer { applying = "" }
      do {
        try await work()
        Haptic.success()
      } catch {
        Haptic.error()
        session.toast(error.localizedDescription, .error)
      }
    }
  }
}

struct CarTheme: Identifiable, Equatable {
  let id: String
  let name: String
  let category: String
  let moving: Bool
  let note: String

  init(_ row: Row) {
    id = row.str("id")
    name = row.str("name")
    category = row.str("category")
    moving = row.flag("moving")
    note = row.str("detail").isEmpty ? row.str("blurb") : row.str("detail")
  }

  var tint: Color {
    switch category {
    case "Nature": return .dSuccess
    case "Space": return .dPurple
    case "Art", "Cartoon": return .dWarning
    case "Science": return .dBlue
    case "Mine": return .dAccent
    default: return .dRegen
    }
  }
}

struct ThemePlaylist: Equatable {
  var on = false
  var shuffle = false
  var amount = 1
  var unit = "days"
  var entries: [String] = []
  var next = ""
  var due: Date?

  init() {}
  init(_ row: Row) {
    on = row.flag("on")
    shuffle = row.flag("shuffle")
    amount = max(1, row.int("amount"))
    unit = row.str("unit").isEmpty ? "days" : row.str("unit")
    entries = row.texts("entries")
    next = row.str("next")
    due = row.int("due") > 0 ? Words.date(row.int("due")) : nil
  }
}

// MARK: - Pictures

/// The car's pictures of its themes: asked for one at a time while they are on screen, kept on this phone.
@MainActor @Observable final class ThemeThumbs {
  static let shared = ThemeThumbs()
  private(set) var known: [String: UIImage] = [:]
  /// Each car has its own files, also under the same name.
  @ObservationIgnored private var car = ""
  @ObservationIgnored private var wanted: [String] = []
  @ObservationIgnored private var refused: Set<String> = []
  @ObservationIgnored private var running = false

  private static let folder: URL = {
    let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Themes")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }()

  private static func file(_ car: String, _ id: String) -> URL {
    let plain = Data((car + "|" + id).utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
    return folder.appendingPathComponent(String(plain.suffix(120)) + ".jpg")
  }

  func want(_ id: String, _ session: Session) {
    let now = session.car?.id ?? ""
    if car != now {
      car = now
      known = [:]
      refused = []
      wanted = []
    }
    guard known[id] == nil, !wanted.contains(id), !refused.contains(id) else { return }
    wanted.append(id)
    guard !running else { return }
    running = true
    Task { await work(session) }
  }

  func drop(_ id: String) { wanted.removeAll { $0 == id } }

  private func work(_ session: Session) async {
    defer { running = false }
    // The newest on screen first: that is where the person looks.
    while let id = wanted.popLast() {
      let car = car, file = Self.file(car, id)
      if let kept = await Self.read(file) {
        if self.car == car { known[id] = kept }
        continue
      }
      guard session.can("themes") else { continue }
      do {
        let answer = try await session.request("themes.thumb", ["theme": id])
        guard let data = Data(base64Encoded: answer.str("jpeg")), let image = UIImage(data: data) else {
          refused.insert(id)
          continue
        }
        if self.car == car { known[id] = image }
        try? data.write(to: file)
      } catch {
        // Not asked again while this run lasts, unless the link was the reason.
        if session.online { refused.insert(id) }
        try? await Task.sleep(for: .milliseconds(400))
      }
    }
  }

  private nonisolated static func read(_ file: URL) async -> UIImage? {
    (try? Data(contentsOf: file)).flatMap(UIImage.init(data:))
  }
}

struct ThemePicture: View {
  let theme: CarTheme
  @Environment(Session.self) private var session

  var body: some View {
    let image: UIImage? = ThemeThumbs.shared.known[theme.id]
    ZStack {
      LinearGradient(
        colors: [theme.tint.opacity(0.75), theme.tint.opacity(0.25), Color.black.opacity(0.7)], startPoint: .topLeading,
        endPoint: .bottomTrailing)
      if let image {
        Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
      } else {
        Image(systemName: theme.id.hasPrefix("file:") ? "film" : "sparkles").font(.title2)
          .foregroundStyle(.white.opacity(0.7))
      }
    }
    .animation(.dSmooth, value: image == nil)
    // Also when the link comes back while it is on screen.
    .task(id: session.can("themes")) { ThemeThumbs.shared.want(theme.id, session) }
    .onDisappear { ThemeThumbs.shared.drop(theme.id) }
    .accessibilityHidden(true)
  }
}

/// The theme in the car right now, drifting a little like the real one.
private struct ThemeStage: View {
  let theme: CarTheme
  let busy: Bool
  let playlist: Bool
  let next: () -> Void

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
    Color.clear
      .frame(height: 220)
      .overlay {
        Ambient(active: theme.moving, fps: 20) { time in
          ThemePicture(theme: theme)
            .scaleEffect(1.12 + 0.05 * sin(time * 0.35))
            .offset(x: 9 * sin(time * 0.23), y: 5 * cos(time * 0.31))
        }
      }
      .overlay {
        LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .center, endPoint: .bottom)
      }
      .overlay(alignment: .bottom) { words }
      .clipShape(shape)
      .overlay { shape.strokeBorder(Color.dBorder.opacity(0.5), lineWidth: 0.5) }
      .shimmer(busy)
  }

  private var words: some View {
    HStack(alignment: .bottom, spacing: 12) {
      VStack(alignment: .leading, spacing: 3) {
        Label("In the car now", systemImage: "sparkles.tv").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
        Text(theme.name).font(.title2.weight(.bold)).foregroundStyle(.white).id(theme.id).transition(.dMorph)
        if !theme.note.isEmpty { Text(theme.note).font(.caption).foregroundStyle(.white.opacity(0.8)).lineLimit(2) }
      }
      Spacer(minLength: 0)
      if playlist {
        Button("Next", systemImage: "forward.fill", action: next)
          .buttonStyle(PillButtonStyle(prominent: true)).disabled(busy)
      }
    }
    .padding(16)
    .accessibilityElement(children: .contain)
  }
}

private struct ThemeCard: View {
  let theme: CarTheme
  let on: Bool
  let listed: Bool
  let busy: Bool

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      Color.clear.frame(height: 100)
        .overlay { ThemePicture(theme: theme) }
        .clipped()
        .overlay(alignment: .topTrailing) {
          HStack(spacing: 5) {
            if listed { mark("text.line.first.and.arrowtriangle.forward", .dPurple) }
            if theme.moving { mark("play.fill", .black.opacity(0.55)) }
          }
          .padding(8)
        }
      HStack(spacing: 6) {
        VStack(alignment: .leading, spacing: 1) {
          Text(theme.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText).lineLimit(1)
          Text(theme.category).font(.caption).foregroundStyle(Color.dMuted).lineLimit(1)
        }
        Spacer(minLength: 0)
        if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.dAccent).transition(.dMorph) }
      }
      .padding(.horizontal, 12).padding(.vertical, 10)
    }
    .cardSurface()
    .clipShape(shape)
    .overlay { shape.strokeBorder(Color.dAccent, lineWidth: on ? 2.5 : 0) }
    .shimmer(busy)
    .animation(.dSmooth, value: on)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(theme.name + ", " + theme.category)
    .accessibilityValue(on ? "In the car now" : "")
    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
  }

  private func mark(_ symbol: String, _ back: Color) -> some View {
    Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
      .frame(width: 24, height: 24).background(Circle().fill(back))
  }
}

// MARK: - Playlist

private struct PlaylistCard: View {
  let list: ThemePlaylist
  let themes: [CarTheme]
  let change: (Row) -> Void
  let edit: () -> Void

  private static let paces: [(id: String, name: String, amount: Int, unit: String)] = [
    ("30m", "Every 30 minutes", 30, "minutes"), ("1h", "Every hour", 1, "hours"), ("3h", "Every 3 hours", 3, "hours"),
    ("12h", "Twice a day", 12, "hours"), ("1d", "Every day", 1, "days"), ("7d", "Every week", 7, "days"),
    ("sun", "At sunrise and sunset", 1, "sun"),
  ]

  private var pace: String {
    Self.paces.first { $0.unit == list.unit && (list.unit == "sun" || $0.amount == list.amount) }?.id ?? "own"
  }

  var body: some View {
    Card("Playlist", systemImage: "play.square.stack.fill", tint: .dPurple) {
      Toggle(isOn: Binding(get: { list.on }, set: { change(["on": $0]) })) {
        VStack(alignment: .leading, spacing: 2) {
          Text(list.on ? "Changes by itself" : "One theme stays").font(.subheadline.weight(.medium)).foregroundStyle(Color.dText)
          if let due = list.due, list.on {
            Text(next(due)).font(.caption).foregroundStyle(Color.dMuted)
          } else if list.entries.count < 2 {
            Text("Needs two themes").font(.caption).foregroundStyle(Color.dMuted)
          }
        }
      }
      .tint(Color.dAccent)
      .disabled(list.entries.count < 2 && !list.on)
      Button(action: edit) { strip }.buttonStyle(PressableStyle(scale: 0.98)).accessibilityLabel("Edit the playlist")
        .accessibilityValue("\(list.entries.count) themes")
      if list.on {
        HStack {
          Menu {
            ForEach(Self.paces, id: \.id) { one in
              Button {
                change(["unit": one.unit, "amount": one.amount])
              } label: {
                if one.id == pace { Label(one.name, systemImage: "checkmark") } else { Text(one.name) }
              }
            }
          } label: {
            Label(paceName, systemImage: list.unit == "sun" ? "sun.horizon.fill" : "clock")
          }
          .buttonStyle(PillButtonStyle())
          Spacer(minLength: 8)
          Button("Shuffle", systemImage: "shuffle") { change(["shuffle": !list.shuffle]) }
            .buttonStyle(PillButtonStyle(prominent: list.shuffle))
            .accessibilityAddTraits(list.shuffle ? .isSelected : [])
        }
        .transition(.opacity)
      }
    }
    .animation(.dSmooth, value: list)
  }

  /// "Deep sea at 4:59 PM", with the day when it is not today.
  private func next(_ due: Date) -> String {
    let clock = due.formatted(date: .omitted, time: .shortened)
    let day = Calendar.current.isDateInToday(due) ? "" : due.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)) + ", "
    // Shuffled, the car has not said which one it takes.
    return (themes.first { $0.id == list.next }?.name ?? "Next one") + (day.isEmpty ? " at " : ", ") + day + clock
  }

  private var paceName: String {
    Self.paces.first { $0.id == pace }?.name ?? "Every \(list.amount) \(list.unit)"
  }

  private var strip: some View {
    HStack(spacing: 8) {
      ForEach(list.entries.prefix(5), id: \.self) { id in
        if let theme = themes.first(where: { $0.id == id }) {
          let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
          Color.clear.frame(width: 46, height: 46).overlay { ThemePicture(theme: theme) }.clipShape(shape)
            .overlay { shape.strokeBorder(Color.dPurple, lineWidth: id == list.next && list.on ? 2 : 0) }
        }
      }
      if list.entries.count > 5 {
        Text("+\(list.entries.count - 5)").font(.footnote.weight(.semibold)).foregroundStyle(Color.dMuted)
      }
      Spacer(minLength: 0)
      Label(list.entries.isEmpty ? "Choose" : "Edit", systemImage: "pencil").font(.footnote.weight(.semibold))
        .foregroundStyle(Color.dAccent)
    }
    .contentShape(Rectangle())
  }
}

private struct PlaylistSheet: View {
  let list: ThemePlaylist
  let themes: [CarTheme]
  let save: ([String]) -> Void
  @State private var entries: [String]
  @Environment(\.dismiss) private var dismiss

  init(list: ThemePlaylist, themes: [CarTheme], save: @escaping ([String]) -> Void) {
    self.list = list
    self.themes = themes
    self.save = save
    _entries = State(initialValue: list.entries)
  }

  var body: some View {
    NavigationStack {
      List {
        Section("In this order") {
          ForEach(entries, id: \.self) { id in
            if let theme = themes.first(where: { $0.id == id }) { row(theme, in: true) }
          }
          .onMove { entries.move(fromOffsets: $0, toOffset: $1) }
        }
        .listRowBackground(Color.dSurface)
        Section("Gallery") {
          ForEach(themes.filter { !entries.contains($0.id) }) { theme in row(theme, in: false) }
        }
        .listRowBackground(Color.dSurface)
      }
      .listSurface()
      .environment(\.editMode, .constant(.active))
      .navigationTitle("Playlist")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            save(entries)
            dismiss()
          }
          .disabled(entries == list.entries || (list.on && entries.count < 2))
        }
      }
    }
    .toastHost()
  }

  private func row(_ theme: CarTheme, in listed: Bool) -> some View {
    HStack(spacing: 12) {
      Button {
        withAnimation(.dSmooth) {
          if listed { entries.removeAll { $0 == theme.id } } else { entries.append(theme.id) }
        }
        Haptic.tap()
      } label: {
        Image(systemName: listed ? "minus.circle.fill" : "plus.circle.fill").font(.title3)
          .foregroundStyle(listed ? Color.dDanger : Color.dSuccess)
      }
      .buttonStyle(.borderless)
      .accessibilityLabel((listed ? "Remove " : "Add ") + theme.name)
      Color.clear.frame(width: 52, height: 34).overlay { ThemePicture(theme: theme) }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
      Text(theme.name).foregroundStyle(Color.dText)
    }
  }
}
