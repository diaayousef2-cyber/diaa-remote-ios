import SwiftUI
import UIKit

/// The car's settings as a file: made by the car, brought here, kept where the owner wants.
struct BackupPage: View {
  private struct Part: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let tint: Color
    let holds: [String]
  }

  @Environment(Session.self) private var session
  @State private var chosen = "all"
  @State private var question: Question?
  @State private var making = false
  @State private var name = ""  // of the file under way or just made
  @State private var export = false
  @State private var agreed = Set<String>()
  @State private var before = Set<URL>()  // what was here already

  private let parts = [
    Part(id: "all", title: "Everything", symbol: "externaldrive.fill", tint: .dAccent,
      holds: ["Signals", "Automations", "Controls", "Settings"]),
    Part(id: "signals", title: "Signals", symbol: "waveform.path.ecg", tint: .dBlue, holds: ["Signals"]),
    Part(id: "automations", title: "Automations", symbol: "wand.and.stars", tint: .dPurple, holds: ["Automations"]),
    Part(id: "controls", title: "Controls", symbol: "switch.2", tint: .dAmber, holds: ["Controls"]),
  ]

  private var part: Part { parts.first { $0.id == chosen } ?? parts[0] }
  private var file: URL? {
    guard !name.isEmpty, session.companion.progress == nil else { return nil }
    return session.companion.localItems.first {
      $0.lastPathComponent == name && !before.contains($0)
    }
  }
  private var busy: Bool { making || session.companion.progress != nil }

  var body: some View {
    ScrollView {
      VStack(spacing: 14) {
        journey
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
          ForEach(parts) { item in tile(item) }
        }
        .disabled(busy)
        contents
        if let file { made(file).transition(.dArrive) } else { start.transition(.dArrive) }
        Banner(
          text: "Restoring happens only on the car, in Settings, Backup. It replaces everything there, FaceID entries in DiaaTool included.",
          symbol: "arrow.uturn.backward.circle.fill", tint: .dWarning)
      }
      .pageColumn(700)
      .animation(.dSmooth, value: busy)
      .animation(.dSmooth, value: file)
      .animation(.dSmooth, value: chosen)
    }
    .needsWiFi(session)
    .pageBackground()
    .navigationTitle("Backup")
    .asks($question)
    .sheet(isPresented: $export) { if let file { FileExport(url: file) } }
    .onChange(of: file) { was, now in if was == nil && now != nil { Haptic.success() } }
  }

  // MARK: Pictures

  private var journey: some View {
    let progress = session.companion.progress
    return HStack(spacing: 12) {
      IconBadge(symbol: "car.side.fill", tint: .dBlue, size: 58)
      ZStack {
        FlowDots(active: busy, tint: part.tint, count: 6)
        if let progress {
          RingGauge(value: progress, tint: part.tint, lineWidth: 6) {
            Text("\(Int(progress * 100))").font(.footnote.weight(.bold)).monospacedDigit()
              .contentTransition(.numericText())
          }
          .frame(width: 58, height: 58).background(Circle().fill(Color.dSurface)).transition(.dMorph)
        } else {
          IconBadge(symbol: file == nil ? part.symbol : "checkmark.seal.fill", tint: file == nil ? part.tint : .dSuccess, size: 46)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.dSurface))
            .transition(.dMorph)
        }
      }
      .frame(maxWidth: .infinity)
      IconBadge(symbol: "iphone", tint: .dAccent, size: 58)
    }
    .padding(18)
    .cardSurface(tint: part.tint)
    .shimmer(making)
    .accessibilityElement(children: .combine)
  }

  private func tile(_ item: Part) -> some View {
    let on = item.id == chosen
    let shape = RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
    return Button {
      Haptic.select()
      chosen = item.id
      name = ""
    } label: {
      HStack(spacing: 12) {
        IconBadge(symbol: item.symbol, tint: item.tint)
        Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
          .lineLimit(1).minimumScaleFactor(0.7)
        Spacer(minLength: 0)
      }
      .padding(12)
      .cardSurface(tint: item.tint)
      .overlay { if on { shape.strokeBorder(item.tint, lineWidth: 2.5) } }
    }
    .buttonStyle(PressableStyle(haptic: false))
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private var contents: some View {
    Card("In the file", systemImage: "doc.zipper") {
      FlowLayout(spacing: 8) {
        ForEach(part.holds, id: \.self) { name in
          FactChip(text: name, symbol: "checkmark.circle.fill", tint: .dSuccess)
        }
        FactChip(text: "No FaceID people", symbol: "person.crop.circle.badge.xmark", tint: .dMuted)
      }
    }
  }

  private var start: some View {
    Button {
      ask()
    } label: {
      Label(making ? "The car is writing it" : busy ? "On its way" : "Make a backup", systemImage: "arrow.down.doc.fill")
        .frame(maxWidth: .infinity)
    }
    .buttonStyle(PillButtonStyle(prominent: true))
    .disabled(busy || !session.can("backup") || session.companion.capturing)
  }

  private func made(_ file: URL) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 12) {
        IconBadge(symbol: "checkmark.seal.fill", tint: .dSuccess)
        VStack(alignment: .leading, spacing: 2) {
          Text(file.lastPathComponent).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
            .lineLimit(2).truncationMode(.middle)
          Text("Also in Share, until you delete it").font(.caption).foregroundStyle(Color.dMuted)
        }
        Spacer(minLength: 0)
      }
      FlowLayout(spacing: 8) {
        Button("Save to Files", systemImage: "folder.fill") { export = true }
          .buttonStyle(PillButtonStyle(prominent: true))
        ShareLink(item: file) { Label("Share", systemImage: "square.and.arrow.up") }
          .buttonStyle(PillButtonStyle())
        Button("Delete here", systemImage: "trash") {
          session.companion.delete(file)
          name = ""
        }
        .buttonStyle(PillButtonStyle(tint: .dDanger))
      }
    }
    .padding(16)
    .cardSurface(tint: .dSuccess)
  }

  // MARK: The car

  private func ask() {
    guard !agreed.contains(chosen) else {
      Task { await make() }
      return
    }
    question = Question(
      title: "Bring the backup to this phone?",
      message: "The file holds: \(part.holds.joined(separator: ", ").lowercased()), with every name in them. It is not locked: anyone who gets it can read it.",
      button: "Make it"
    ) {
      agreed.insert(chosen)
      Task { await make() }
    }
  }

  private func make() async {
    making = true
    defer { making = false }
    do {
      let answer = try await session.request("backup.export", ["part": chosen])
      guard let item = CompanionItem(answer) else {
        session.toast("The car's answer about the file was not usable", .error)
        return
      }
      before = Set(session.companion.localItems)
      name = item.name
      session.companion.download(item)
      if session.companion.progress == nil {
        name = ""
        session.toast(session.companion.message, .warning)
      }
    } catch {
      Haptic.error()
      session.toast(error.localizedDescription, .error)
    }
  }
}
