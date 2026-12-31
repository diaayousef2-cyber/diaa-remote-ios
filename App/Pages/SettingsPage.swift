import SwiftUI

struct SettingsPage: View {
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router
  @AppStorage(Pref.theme) private var theme = 0
  @AppStorage(Pref.automatic) private var automatic = true
  @AppStorage(Pref.avc) private var avc = false
  @AppStorage(Pref.mouse) private var mouse = true
  @AppStorage(Pref.haptics) private var haptics = true
  @AppStorage(Pref.keepAwake) private var keepAwake = false
  @AppStorage(Pref.clipPlaces) private var clipPlaces = true
  @State private var used: Int?

  var body: some View {
    ScrollView {
      VStack(spacing: 14) {
        head
        HealthColumns {
          Card("Appearance", systemImage: "circle.lefthalf.filled") {
            HStack(spacing: 12) {
              ThemeChoice(title: "System", value: 0, theme: $theme)
              ThemeChoice(title: "Light", value: 1, theme: $theme)
              ThemeChoice(title: "Dark", value: 2, theme: $theme)
            }
            option("Haptics", "Small taps while you use controls", "hand.tap", $haptics)
          }
          .appearStagger(0)
          Card("Connection", systemImage: "antenna.radiowaves.left.and.right") {
            option("Connect at launch", "To the car used last, over Wi-Fi or Bluetooth", "bolt.horizontal", $automatic)
            Divider()
            NavigationLink {
              ConnectionLogPage()
            } label: {
              HStack {
                SettingLabel(title: "Connection log", note: "What this app tried and why", symbol: "list.bullet.rectangle")
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Color.dBorder)
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
          }
          .appearStagger(1)
          Card("Places", systemImage: "mappin.and.ellipse") {
            option("Send copied places by itself", "A map link or coordinates on the clipboard open on the car when you open this app", "doc.on.clipboard", $clipPlaces)
            if clipPlaces {
              Divider()
              HStack(spacing: 12) {
                InfoNote(text: "iOS asks before this app reads what another one copied. To be asked no more, choose Paste from Other Apps, Allow, in this app's page of the system's Settings.", symbol: "hand.raised")
                Button("Open") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                  .buttonStyle(PillButtonStyle())
              }
            }
          }
          .appearStagger(2)
          // The picture is a thing of Wi-Fi.
          if session.kind != .bluetooth {
            Card("Live picture", systemImage: "play.rectangle") {
              option("Keep the phone awake", "While a picture from the car plays", "sun.max", $keepAwake)
              option("Mouse shortcuts", "Right click goes back, middle click goes home", "computermouse", $mouse)
              option("Always use H.264", "Needs more data. Only if the picture has faults", "film", $avc)
            }
            .appearStagger(2)
          }
          Card("Notices", systemImage: "bell") { NoticeToggle() }.appearStagger(3)
          storage.appearStagger(4)
          about.appearStagger(5)
        }
      }
      .pageColumn(1120)
    }
    .pageBackground()
    .navigationTitle("Settings")
    .onChange(of: haptics) { _, on in if on { Haptic.success() } }
    .task { used = await Leftovers.size() }
  }

  private func option(_ title: String, _ note: String, _ symbol: String, _ on: Binding<Bool>) -> some View {
    Toggle(isOn: on) { SettingLabel(title: title, note: note, symbol: symbol) }.tint(Color.dAccent)
  }

  /// The car this app is with, and the way to another link or car.
  private var head: some View {
    let connection = session.connection
    return PageHead(
      session.car?.name ?? "No car yet", note: connection.words, symbol: connection.symbol, tint: connection.tint, lit: session.online,
      live: connection.busy
    ) {
      Button("Change") { router.connection = true }.buttonStyle(PillButtonStyle())
    }
  }

  private var storage: some View {
    Card("Storage", systemImage: "internaldrive") {
      HStack {
        SettingLabel(
          title: "Previews and leftovers", note: used.map(Words.bytes) ?? "Counting", symbol: "photo.stack")
        Spacer()
        Button("Clear") {
          Task {
            await Leftovers.clear()
            used = await Leftovers.size()
            Haptic.success()
          }
        }
        .buttonStyle(PillButtonStyle()).disabled(used == 0)
      }
      InfoNote(text: "Received files stay. They are deleted one by one in Share.")
    }
  }

  private var about: some View {
    let info = Bundle.main.infoDictionary ?? [:]
    let version = info["CFBundleShortVersionString"] as? String ?? "—"
    let build = info["CFBundleVersion"] as? String ?? "—"
    return Card("About", systemImage: "info.circle") {
      line("Diaa Remote", version + " (" + build + ")")
      if let car = session.car { line("Car", car.name) }
      if !session.carVersion.isEmpty { line("DiaaTool in the car", session.carVersion) }
    }
  }

  private func line(_ title: String, _ value: String) -> some View {
    HStack {
      Text(title).foregroundStyle(Color.dMuted)
      Spacer()
      Text(value).foregroundStyle(Color.dText).textSelection(.enabled)
    }
    .font(.subheadline)
    .accessibilityElement(children: .combine)
  }
}

struct SettingLabel: View {
  let title: String
  let note: String
  let symbol: String
  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: symbol).foregroundStyle(Color.dAccent).frame(width: 26).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.dText)
        Text(note).font(.caption).foregroundStyle(Color.dMuted)
      }
      .multilineTextAlignment(.leading)
    }
  }
}

/// A little page in the theme's own colours.
private struct ThemeChoice: View {
  let title: String
  let value: Int
  @Binding var theme: Int

  var body: some View {
    let on = theme == value
    Button {
      Haptic.select()
      withAnimation(.dSmooth) { theme = value }
    } label: {
      VStack(spacing: 8) {
        HStack(spacing: 0) {
          if value != 2 { sample.environment(\.colorScheme, .light) }
          if value != 1 { sample.environment(\.colorScheme, .dark) }
        }
        .frame(height: 74)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(on ? Color.dAccent : Color.dBorder, lineWidth: on ? 2.5 : 1)
        }
        Text(title).font(.footnote.weight(on ? .semibold : .regular)).foregroundStyle(Color.dText)
      }
    }
    .buttonStyle(PressableStyle(haptic: false))
    .accessibilityLabel(title)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private var sample: some View {
    ZStack {
      Color.dBackground
      VStack(alignment: .leading, spacing: 6) {
        Capsule().fill(Color.dAccent).frame(width: 22, height: 6)
        RoundedRectangle(cornerRadius: 5).fill(Color.dSurface).frame(height: 18)
        RoundedRectangle(cornerRadius: 5).fill(Color.dSurface).frame(height: 18)
      }
      .padding(10)
    }
  }
}

private struct ConnectionLogPage: View {
  @Environment(Session.self) private var session

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 8) {
        if session.log.isEmpty {
          EmptyNote("Nothing yet", systemImage: "list.bullet.rectangle", message: "Connections are written down here while the app runs.")
        }
        let lines = session.log
        ForEach(lines.indices.reversed(), id: \.self) { i in
          Text(lines[i]).font(.caption.monospaced()).foregroundStyle(Color.dText)
            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      .pageColumn()
    }
    .pageBackground()
    .navigationTitle("Connection log")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        let text = session.log
        ExportLink(
          title: "Share", item: ExportText(name: "Connection log", csv: false) { text.joined(separator: "\n") })
      }
    }
  }
}

/// Files that can be made again: previews, exports, copies of picked photos.
private enum Leftovers {
  private static var folders: [URL] {
    let temporary = FileManager.default.temporaryDirectory
    return [
      Thumbnails.folder, temporary.appendingPathComponent("Export", isDirectory: true),
      temporary.appendingPathComponent("Picked", isDirectory: true),
    ]
  }

  static func size() async -> Int {
    let folders = folders
    return await Task.detached(priority: .utility) { () -> Int in
      var total = 0
      for folder in folders {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        while let file = files?.nextObject() as? URL {
          total += (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        }
      }
      return total
    }.value
  }

  static func clear() async {
    Thumbnails.clear()
    let folders = folders
    await Task.detached(priority: .utility) {
      for folder in folders { try? FileManager.default.removeItem(at: folder) }
    }.value
  }
}
