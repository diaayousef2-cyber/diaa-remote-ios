import CoreTransferable
import PhotosUI
import QuickLook
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Text, files, apps and captures between the phone and the car.
struct SharePage: View {
  @Environment(Session.self) private var session
  @State private var preview: URL?
  @State private var importing = false
  @State private var apk = false
  @State private var downloads = false
  @State private var opened: CarFile?
  @State private var bin = Bin()
  @State private var trash = CarTrash()
  @State private var question: Question?
  @Namespace private var zoom

  private var board: CompanionClient { session.companion }
  private var files: Bool { session.can("files") }

  var body: some View {
    ScrollView {
      VStack(spacing: 14) {
        DevicesCard()
        if files && !board.offers.isEmpty { OffersCard().transition(.dArrive) }
        TextCard(downloads: downloads).appearStagger(0)
        if !board.inbox.isEmpty { ReceivedClip(text: board.inbox).transition(.dArrive) }
        if files {
          ActionTiles(downloads: $downloads) { asApk in
            apk = asApk
            importing = true
          }
          .appearStagger(1)
          CarGallery(opened: $opened, trash: trash, space: zoom, ask: ask).appearStagger(2)
        } else {
          FilesAway().appearStagger(1)
        }
        if files || !board.localItems.isEmpty { LibraryCard(preview: $preview, bin: bin).appearStagger(3) }
      }
      .pageColumn(860)
      .animation(.dSmooth, value: files)
      .animation(.dSmooth, value: board.offers.count)
      .animation(.dSmooth, value: board.inbox)
    }
    .scrollDismissesKeyboard(.interactively)
    .pageBackground()
    .navigationTitle("Share")
    .overlay(alignment: .bottom) { UndoBar(bin: bin) }
    .quickLookPreview($preview, in: board.localItems)
    .sheet(item: $opened) { file in
      CarFileSheet(
        item: file.item, delete: file.capture && trash.can(session) ? { after { ask(file.item) } } : nil
      ) { local in after { preview = local } }
      .zoomed(from: file.id, in: zoom)
    }
    .asks($question)
    .fileImporter(isPresented: $importing, allowedContentTypes: types) { result in
      switch result {
      case .success(let url): board.upload(url, apk: apk, downloads: downloads)
      case .failure(let error): session.toast(error.localizedDescription, .error)
      }
    }
    .task(id: files) {
      if board.localItems.isEmpty { board.refreshLibrary() }
      if files { board.settings() }
    }
    .refreshable {
      board.refreshLibrary()
      if files { board.settings() }
    }
    .onDisappear {
      bin.empty(board)
      if files { board.releaseList() }
    }
  }

  /// The sheet has to be gone before the next thing can come.
  private func after(_ next: @escaping () -> Void) {
    opened = nil
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(450))
      next()
    }
  }

  private func ask(_ item: CompanionItem) {
    question = Question(
      title: "Delete this capture?", message: item.name + " is deleted in the car for good.", button: "Delete"
    ) { Task { await trash.delete(item, session) } }
  }

  private var types: [UTType] { apk ? [UTType(filenameExtension: "apk") ?? .item] : [.item] }
}

// MARK: - The two devices

/// This phone and the car, with what travels between them.
private struct DevicesCard: View {
  @Environment(Session.self) private var session
  @State private var note = ""
  @State private var seen: String?

  var body: some View {
    let board = session.companion
    let busy = board.progress != nil
    // Core words a download this way; everything else goes to the car.
    let incoming = board.capturing || board.message.hasPrefix("Receiving")
    VStack(spacing: 14) {
      HStack(spacing: 12) {
        device(Own.symbol, "This \(Own.name)", .dAccent)
        middle(board, busy: busy, incoming: incoming)
        device("car.side.fill", session.car?.name ?? "No car", session.online ? .dBlue : .dMuted)
      }
      if busy || !note.isEmpty {
        HStack(spacing: 10) {
          Text(note.isEmpty ? board.message : note).font(.footnote.weight(.medium))
            .foregroundStyle(Color.dText).lineLimit(2).contentTransition(.opacity)
          Spacer(minLength: 0)
          if busy {
            Button("Cancel") { board.cancelFile() }.buttonStyle(PillButtonStyle(tint: .dDanger))
          }
        }
        .transition(.opacity)
        .accessibilityAddTraits(.updatesFrequently)
      }
    }
    .padding(18)
    .cardSurface(tint: busy || board.capturing ? .dAccent : nil)
    .animation(.dSmooth, value: busy)
    .animation(.dSmooth, value: note)
    .onChange(of: busy) { was, now in if was && !now { Haptic.success() } }
    .task(id: board.message) {
      // What was said before the page opened is old news, unless it is still going on.
      let old = seen == nil && !busy && !board.capturing
      seen = board.message
      note = old ? "" : board.message
      guard !old else { return }
      try? await Task.sleep(for: .seconds(6))
      if !Task.isCancelled && !board.capturing { note = "" }
    }
  }

  private func device(_ symbol: String, _ name: String, _ tint: Color) -> some View {
    VStack(spacing: 7) {
      IconBadge(symbol: symbol, tint: tint, size: 58)
      Text(name).font(.caption.weight(.semibold)).foregroundStyle(Color.dText).lineLimit(1).minimumScaleFactor(0.6)
    }
    .frame(width: 92)
    .accessibilityElement(children: .combine)
  }

  private func middle(_ board: CompanionClient, busy: Bool, incoming: Bool) -> some View {
    ZStack {
      FlowDots(active: busy || board.capturing, tint: .dAccent, reversed: incoming, count: 6)
      if let progress = board.progress {
        RingGauge(value: progress, tint: .dAccent, lineWidth: 6) {
          Text("\(Int(progress * 100))").font(.footnote.weight(.bold)).monospacedDigit()
            .contentTransition(.numericText())
        }
        .frame(width: 58, height: 58)
        .background(Circle().fill(Color.dSurface))
        .transition(.dMorph)
        .accessibilityLabel("Transfer")
        .accessibilityValue("\(Int(progress * 100)) percent")
      } else {
        Image(systemName: session.kind?.symbol ?? "wifi.slash").font(.subheadline.weight(.bold))
          .foregroundStyle(session.online ? Color.dAccent : Color.dMuted)
          .frame(width: 38, height: 38)
          .background(Circle().fill(Color.dSurface))
          .overlay(Circle().stroke(Color.dBorder.opacity(0.6), lineWidth: 1))
          .transition(.dMorph)
          .accessibilityLabel(session.connection.words)
      }
    }
    .frame(maxWidth: .infinity).frame(height: 60)
    .padding(.bottom, 20)
  }
}

/// Why there is only text here now, and what will come with Wi-Fi.
private struct FilesAway: View {
  @Environment(Session.self) private var session
  @Environment(Router.self) private var router

  var body: some View {
    EmptyNote(
      session.online ? "Files need Wi-Fi" : session.connection.busy ? "Looking for the car" : "Not connected", systemImage: "wifi",
      message: session.online
        ? "Text goes over Bluetooth too. Files, photos, screenshots and recordings appear as soon as the car is on Wi-Fi with this \(Own.name)."
        : "Text you send now waits here and goes out by itself. Files, screenshots and recordings appear once the car is reached over Wi-Fi.",
      actionTitle: "Connection", action: { router.connection = true })
  }
}

// MARK: - Offers from the car

private struct OffersCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let board = session.companion
    Card("For you", systemImage: "tray.and.arrow.down.fill") {
      ForEach(board.offers) { offer in
        HStack(spacing: 12) {
          CarThumbView(item: offer, ratio: 1).frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
          VStack(alignment: .leading, spacing: 5) {
            Text(offer.name).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
            FactChip(text: Words.bytes(offer.size), symbol: "doc.fill", tint: .dBlue)
          }
          Spacer(minLength: 4)
          Button("Dismiss", systemImage: "xmark") { withAnimation(.dSmooth) { board.dismiss(offer) } }
            .labelStyle(.iconOnly).foregroundStyle(Color.dMuted).frame(width: 34, height: 44)
          Button("Receive", systemImage: "arrow.down") { board.download(offer) }
            .labelStyle(.iconOnly)
            .buttonStyle(PillButtonStyle(prominent: true))
            .disabled(board.progress != nil || board.capturing)
        }
      }
    }
  }
}

// MARK: - Text

struct PastedText: Transferable {
  let text: String
  static var transferRepresentation: some TransferRepresentation {
    ProxyRepresentation(importing: { (url: URL) in PastedText(text: url.absoluteString) })
    ProxyRepresentation(importing: { (text: String) in PastedText(text: text) })
  }
}

/// Something dropped on the page from another app.
private struct Dropped: Transferable {
  let text: String?
  let file: URL?
  static var transferRepresentation: some TransferRepresentation {
    ProxyRepresentation(importing: { (paste: PastedText) in Dropped(text: paste.text, file: nil) })
    ProxyRepresentation(importing: { (media: PickedMedia) in Dropped(text: nil, file: media.url) })
  }
}

private struct TextCard: View {
  @Environment(Session.self) private var session
  let downloads: Bool
  @State private var draft = ""
  @State private var chosen = ""
  @State private var over = false
  @FocusState private var typing: Bool

  private var board: CompanionClient { session.companion }
  private var target: String {
    if session.cars.contains(where: { $0.id == chosen }) { return chosen }
    return session.car?.id ?? session.cars.first?.id ?? ""
  }
  private var fits: Bool { (1...8192).contains(draft.utf8.count) }

  var body: some View {
    let kind = ClipKind(draft)
    let zone = RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
    VStack(alignment: .leading, spacing: 12) {
      if session.cars.count > 1 {
        Picker("Send to", selection: Binding(get: { target }, set: { chosen = $0 })) {
          ForEach(session.cars) { car in Text(car.name).tag(car.id) }
        }
      }
      HStack(alignment: .top, spacing: 12) {
        IconBadge(
          symbol: draft.isEmpty ? "square.and.arrow.down.on.square" : kind.symbol,
          tint: draft.isEmpty ? .dAccent : kind.tint)
        TextField("Write something for the car", text: $draft, axis: .vertical)
          .lineLimit(1...6).focused($typing).frame(minHeight: 44)
      }
      if case .place = kind { ClipPreview(text: draft).transition(.dArrive) }
      buttons
      if board.queued.contains(target) { waiting.transition(.opacity) }
      if board.textFileNeedsRetry {
        Button("Save the received text file again", systemImage: "arrow.clockwise") {
          board.importTextFile()
        }
        .buttonStyle(PillButtonStyle(tint: .dWarning))
      }
    }
    .padding(16)
    .background(zone.fill(over ? Color.dAccent.opacity(0.18) : Color.dSurface))
    .overlay {
      zone.strokeBorder(
        Color.dAccent.opacity(over ? 1 : 0.55),
        style: StrokeStyle(lineWidth: over ? 2.5 : 1.5, dash: [7, 5]))
    }
    .disabled(session.cars.isEmpty)
    .animation(.dSmooth, value: draft.isEmpty)
    .animation(.dSmooth, value: kind.name)
    .animation(.dSnappy, value: over)
    .animation(.dSmooth, value: board.queued)
    .dropDestination(for: Dropped.self) { items, _ in
      guard let first = items.first else { return false }
      if let text = first.text { send(text) }
      if let file = first.file { board.upload(file, apk: false, downloads: downloads) }
      return true
    } isTargeted: { over = $0 }
  }

  private var buttons: some View {
    FlowLayout(spacing: 8) {
      PasteButton(payloadType: PastedText.self) { items in
        let text = items.first?.text ?? ""
        Task { @MainActor in send(text) }
      }
      .buttonBorderShape(.capsule).tint(Color.dAccent)
      .accessibilityLabel("Paste and send to the car")
      if !draft.isEmpty {
        Button("Send", systemImage: "paperplane.fill") {
          send(draft)
          draft = ""
        }
        .buttonStyle(PillButtonStyle(prominent: true)).disabled(!fits)
        Button("As file", systemImage: "doc.text") {
          if board.sendTextFile(draft, car: target) {
            draft = ""
            Haptic.success()
          }
        }
        .buttonStyle(PillButtonStyle()).disabled(!fits)
      }
      if draft.utf8.count > 8192 {
        FactChip(text: "Up to 8 KB", symbol: "exclamationmark.triangle.fill", tint: .dDanger)
      }
    }
  }

  private var waiting: some View {
    HStack {
      FactChip(
        text: session.online ? "Sending" : "Waits for the car", symbol: "clock.fill", tint: .dWarning)
      Spacer()
      if session.online {
        Button("Send again") { board.flush() }.font(.caption.weight(.semibold))
      }
    }
  }

  private func send(_ text: String) {
    guard !text.isEmpty else { return }
    board.sendClipboard(text, car: target)
    typing = false
    Haptic.tap()
  }
}

// MARK: - Actions

struct PickedMedia: Transferable {
  let url: URL
  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(importedContentType: .item) { received in
      let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "Picked", isDirectory: true)
      try? FileManager.default.removeItem(at: folder)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let copy = folder.appendingPathComponent(received.file.lastPathComponent)
      try FileManager.default.copyItem(at: received.file, to: copy)
      return PickedMedia(url: copy)
    }
  }
}

private struct ActionTiles: View {
  @Environment(Session.self) private var session
  @Binding var downloads: Bool
  let pick: (Bool) -> Void
  @State private var media: PhotosPickerItem?
  @State private var preparing = false
  private let live = LiveModel.shared

  var body: some View {
    let board = session.companion
    VStack(spacing: 12) {
      grid(board, busy: board.progress != nil || preparing)
      if board.customFolder {
        HStack {
          CardTitle(title: "Goes to", systemImage: "folder.fill")
          Spacer()
          Picker("Folder in the car", selection: $downloads) {
            Text("Your folder").tag(false)
            Text("Downloads").tag(true)
          }
          .labelsHidden()
        }
        .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 5)
        .cardSurface()
      }
      if !board.installMessage.isEmpty {
        Banner(text: board.installMessage, symbol: "shippingbox.fill", tint: .dPurple)
          .transition(.dArrive)
      }
    }
    .animation(.dSmooth, value: board.installMessage)
    .onChange(of: media) { _, item in
      guard let item else { return }
      media = nil
      Task { await send(item) }
    }
    .task {
      live.use(session)
      await live.loadCameras()
    }
  }

  private func grid(_ board: CompanionClient, busy: Bool) -> some View {
    Tiles(minimum: 100) {
      Group {
        Button { pick(false) } label: { TileLabel("Send file", "doc.fill", .dAccent) }
        PhotosPicker(selection: $media, matching: .any(of: [.images, .videos])) {
          TileLabel("Send photo", "photo.fill.on.rectangle.fill", .dBlue)
        }
        Button { pick(true) } label: { TileLabel("Install app", "shippingbox.fill", .dPurple) }
        Button { board.capture("screen", photo: true) } label: {
          TileLabel("Screenshot", "camera.viewfinder", .dAmber)
        }
      }
      .disabled(busy || board.capturing)
      Button {
        if board.capturing { board.stopCapture() } else { board.capture("screen", photo: false) }
      } label: {
        TileLabel(
          board.capturing ? "Stop" : "Record screen",
          board.capturing ? "stop.circle.fill" : "record.circle", .dDanger, on: board.capturing)
      }
      .disabled(busy)
      Menu {
        ForEach(live.cameras) { camera in
          Button(camera.name, systemImage: camera.symbol) { board.capture(camera.id, photo: true) }
        }
      } label: {
        TileLabel("Camera photo", "camera.fill", .dSuccess)
      }
      .disabled(busy || board.capturing || live.cameras.isEmpty)
    }
    .buttonStyle(PressableStyle())
    .shimmer(preparing)
  }

  private func send(_ item: PhotosPickerItem) async {
    preparing = true
    defer { preparing = false }
    do {
      guard let picked = try await item.loadTransferable(type: PickedMedia.self) else { return }
      session.companion.upload(picked.url, apk: false, downloads: downloads)
    } catch {
      session.toast(error.localizedDescription, .error)
    }
  }
}

private struct TileLabel: View {
  private let title: String
  private let symbol: String
  private let tint: Color
  private let on: Bool
  @Environment(\.isEnabled) private var enabled

  init(_ title: String, _ symbol: String, _ tint: Color, on: Bool = false) {
    self.title = title
    self.symbol = symbol
    self.tint = tint
    self.on = on
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
    VStack(spacing: 9) {
      Image(systemName: symbol).font(.title2.weight(.semibold)).foregroundStyle(tint)
        .contentTransition(.symbolEffect(.replace))
        .frame(height: 30)
      Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Color.dText)
        .lineLimit(1).minimumScaleFactor(0.7)
    }
    .frame(maxWidth: .infinity).padding(.vertical, 16).padding(.horizontal, 6)
    .cardSurface(tint: tint)
    .overlay { if on { shape.strokeBorder(tint, lineWidth: 2.5) } }
    .opacity(enabled ? 1 : 0.45)
    .animation(.dSnappy, value: on)
  }
}

// MARK: - Gallery of the car

private struct CarFile: Identifiable {
  let item: CompanionItem
  /// DiaaTool's own, not the dashcam's.
  let capture: Bool
  var id: String { item.id }
}

private struct CarGallery: View {
  @Environment(Session.self) private var session
  @Binding var opened: CarFile?
  let trash: CarTrash
  let space: Namespace.ID
  let ask: (CompanionItem) -> Void
  @State private var dvr = false

  private var board: CompanionClient { session.companion }
  private var items: [CompanionItem] { board.remoteItems.filter { !trash.gone.contains($0.id) } }

  var body: some View {
    Card("On the car", systemImage: "photo.stack.fill") {
      Picker("Files on the car", selection: $dvr) {
        Text("Captures").tag(false)
        Text("Dashcam").tag(true)
      }
      .pickerStyle(.segmented)
      list
    }
    .task(id: dvr) { board.list(dvr: dvr) }
    .onChange(of: board.capturing) { was, now in if was && !now && !dvr { board.list(dvr: false) } }
  }

  @ViewBuilder private var list: some View {
    if board.loading {
      SkeletonGrid(count: 4, height: 118)
    } else if !board.listProblem.isEmpty {
      RetryNote(message: board.listProblem) { board.list(dvr: dvr, offset: board.currentPage) }
    } else if dvr && !board.dvrConfigured {
      PictureNote(text: "Choose the recording folder in Remote on the car", symbol: "folder.badge.gearshape")
    } else if items.isEmpty {
      PictureNote(
        text: dvr ? "No recordings in this folder" : "Take a screenshot or a photo above",
        symbol: "photo.badge.plus")
    } else {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
        ForEach(items) { item in
          Button { opened = CarFile(item: item, capture: !dvr) } label: { cell(item) }
            .buttonStyle(PressableStyle())
            .zoomSource(item.id, in: space)
            .contextMenu { menu(item) }
            .transition(.dArrive)
        }
      }
      if dvr && (board.currentPage > 0 || board.nextPage > 0) { pager }
    }
  }

  @ViewBuilder private func menu(_ item: CompanionItem) -> some View {
    if board.saved(item) == nil {
      Button("Bring to this \(Own.name)", systemImage: "arrow.down.circle") { board.download(item) }
        .disabled(board.progress != nil || board.capturing)
    }
    // Recordings of the dashcam are not DiaaTool's: the car deletes only its own captures.
    if !dvr && trash.can(session) {
      Button("Delete in the car", systemImage: "trash", role: .destructive) { ask(item) }
    }
  }

  private func cell(_ item: CompanionItem) -> some View {
    let saved = board.saved(item) != nil
    return VStack(alignment: .leading, spacing: 0) {
      CarThumbView(item: item)
        .overlay(alignment: .topTrailing) {
          if saved {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, Color.dSuccess)
              .font(.headline).padding(7)
          }
        }
      VStack(alignment: .leading, spacing: 1) {
        Text(when(item)).font(.caption.weight(.semibold)).foregroundStyle(Color.dText).lineLimit(1)
        Text(Words.bytes(item.size)).font(.caption2).foregroundStyle(Color.dMuted)
      }
      .padding(.horizontal, 10).padding(.vertical, 8)
    }
    .background(Color.dSurfaceAlt)
    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(item.name)
    .accessibilityValue(saved ? "On this \(Own.name)" : Words.bytes(item.size))
  }

  private func when(_ item: CompanionItem) -> String {
    guard let date = FileDates.date(of: item) else { return item.name }
    let clock = date.formatted(date: .omitted, time: .shortened)
    if Calendar.current.isDateInToday(date) { return "Today, " + clock }
    if Calendar.current.isDateInYesterday(date) { return "Yesterday, " + clock }
    return date.formatted(.dateTime.day().month(.abbreviated)) + ", " + clock
  }

  private var pager: some View {
    HStack {
      if board.currentPage > 0 {
        Button("Newest", systemImage: "chevron.left") { board.list(dvr: true) }
      }
      Spacer()
      if board.nextPage > 0 {
        Button { board.list(dvr: true, offset: board.nextPage) } label: {
          HStack(spacing: 6) {
            Text("Older")
            Image(systemName: "chevron.right")
          }
        }
      }
    }
    .buttonStyle(PillButtonStyle())
  }
}

/// Captures deleted in the car: gone from the list at once, back when the car refuses.
@MainActor @Observable final class CarTrash {
  private(set) var gone = Set<String>()
  /// Cars whose DiaaTool has no such command yet.
  private static var without = Set<String>()
  private var asked = 0

  func can(_ session: Session) -> Bool {
    _ = asked
    return session.can("files") && !Self.without.contains(session.car?.id ?? "")
  }

  func delete(_ item: CompanionItem, _ session: Session) async {
    withAnimation(.dSmooth) { _ = gone.insert(item.id) }
    do {
      _ = try await session.request("files.delete", ["item": item.id])
      Haptic.success()
    } catch {
      withAnimation(.dSmooth) { _ = gone.remove(item.id) }
      Haptic.error()
      guard (error as? RemoteError)?.code == "unknown_type" else {
        return session.toast(error.localizedDescription, .error)
      }
      Self.without.insert(session.car?.id ?? "")
      asked += 1
      session.toast("DiaaTool in the car cannot delete captures yet. Update it there.", .warning)
    }
  }
}

/// A picture and a few words where a list is still empty.
struct PictureNote: View {
  let text: String
  let symbol: String
  var body: some View {
    VStack(spacing: 10) {
      IconBadge(symbol: symbol, tint: .dAccent, size: 56)
      Text(text).font(.footnote).foregroundStyle(Color.dMuted).multilineTextAlignment(.center)
    }
    .frame(maxWidth: .infinity).padding(.vertical, 18)
  }
}

private extension CompanionClient {
  /// The same file, already on this phone.
  func saved(_ item: CompanionItem) -> URL? {
    localItems.first { $0.lastPathComponent == item.name }
  }
}

/// One file of the car, large; opened in full once it is on the phone.
private struct CarFileSheet: View {
  @Environment(Session.self) private var session
  let item: CompanionItem
  /// Nil when this file cannot be deleted from here.
  let delete: (() -> Void)?
  let open: (URL) -> Void

  var body: some View {
    let board = session.companion
    VStack(spacing: 16) {
      CarThumbView(item: item, ratio: 16 / 10)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
      Text(item.name).font(.headline).foregroundStyle(Color.dText).lineLimit(2)
        .truncationMode(.middle).multilineTextAlignment(.center)
      HStack(spacing: 8) {
        FactChip(text: Words.bytes(item.size), symbol: "internaldrive.fill", tint: .dBlue)
        if let date = FileDates.date(of: item) {
          FactChip(
            text: date.formatted(date: .abbreviated, time: .shortened), symbol: "calendar", tint: .dPurple)
        }
      }
      if let progress = board.progress {
        RingGauge(value: progress, tint: .dAccent, lineWidth: 8) {
          Text("\(Int(progress * 100))%").font(.subheadline.weight(.bold)).monospacedDigit()
            .contentTransition(.numericText())
        }
        .frame(width: 84, height: 84).transition(.dMorph)
      } else if let file = board.saved(item) {
        Button("Open", systemImage: "eye.fill") { open(file) }
          .buttonStyle(PillButtonStyle(prominent: true)).transition(.dMorph)
      } else {
        Button("Bring to this \(Own.name)", systemImage: "arrow.down.circle.fill") { board.download(item) }
          .buttonStyle(PillButtonStyle(prominent: true)).disabled(board.capturing)
          .transition(.dMorph)
      }
      if let delete, board.progress == nil {
        Button("Delete in the car", systemImage: "trash", action: delete).buttonStyle(PillButtonStyle(tint: .dDanger))
      }
    }
    .padding(22)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .background(Color.dBackground.ignoresSafeArea())
    .animation(.dSmooth, value: board.progress == nil)
    .animation(.dSmooth, value: board.localItems.count)
    .sheetSizes()
  }
}

// MARK: - Library on the phone

/// Files being deleted: gone from the list at once, from the disk when the undo time is over.
@MainActor @Observable final class Bin {
  fileprivate(set) var files = [URL]()
  @ObservationIgnored private var task: Task<Void, Never>?

  func put(_ file: URL, _ board: CompanionClient) {
    withAnimation(.dSmooth) { files.append(file) }
    task?.cancel()
    task = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(5))
      if !Task.isCancelled { self?.empty(board) }
    }
  }

  func undo() {
    task?.cancel()
    withAnimation(.dSmooth) { files = [] }
  }

  func empty(_ board: CompanionClient) {
    task?.cancel()
    let gone = files
    for file in gone { board.delete(file) }
    guard !gone.isEmpty else { return }
    withAnimation(.dSmooth) { files = [] }
  }
}

private struct UndoBar: View {
  let bin: Bin
  var body: some View {
    ZStack {
      if !bin.files.isEmpty {
        HStack {
          Text(bin.files.count == 1 ? "File deleted" : "\(bin.files.count) files deleted")
            .contentTransition(.numericText())
          Spacer()
          Button("Undo") {
            Haptic.tap()
            bin.undo()
          }
          .fontWeight(.bold)
        }
        .font(.subheadline)
        .padding(.horizontal, 20).padding(.vertical, 14)
        .frame(maxWidth: 420)
        .glass(Capsule())
        .padding(16)
        .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .animation(.dSmooth, value: bin.files.count)
  }
}

private struct LibraryCard: View {
  @Environment(Session.self) private var session
  @Binding var preview: URL?
  let bin: Bin
  @State private var export: URL?

  private var items: [URL] {
    session.companion.localItems.filter { !bin.files.contains($0) }
  }

  var body: some View {
    let items = items
    Card("On this \(Own.name)", systemImage: Own.symbol) {
      if items.isEmpty {
        PictureNote(text: "What the car sends lands here", symbol: "tray.fill")
      } else {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 14) {
          ForEach(items, id: \.self) { file in cell(file) }
        }
      }
    }
    .animation(.dSmooth, value: items)
    .sheet(isPresented: Binding(get: { export != nil }, set: { if !$0 { export = nil } })) {
      if let export { FileExport(url: export) }
    }
  }

  private func cell(_ file: URL) -> some View {
    Button { preview = file } label: {
      VStack(spacing: 6) {
        Thumbnail(file: file)
        Text(file.lastPathComponent).font(.caption2).foregroundStyle(Color.dText)
          .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center)
      }
      .frame(maxWidth: .infinity)
    }
    .buttonStyle(PressableStyle())
    .contextMenu {
      Button("Save to Files", systemImage: "folder") { export = file }
      if PhotoSaver.kind(of: file) != nil {
        Button("Save to Photos", systemImage: "photo.badge.plus") { photos(file) }
      }
      ShareLink(item: file)
      Button("Delete", systemImage: "trash", role: .destructive) { bin.put(file, session.companion) }
    }
    .transition(.dArrive)
    .accessibilityHint("Opens it. Hold for more.")
  }

  private func photos(_ file: URL) {
    Task { @MainActor in
      do {
        try await PhotoSaver.save(file)
        Haptic.success()
        session.toast("Saved to Photos", .success)
      } catch {
        session.toast(error.localizedDescription, .error)
      }
    }
  }
}

struct FileMark: View {
  let name: String

  private var look: (String, Color) {
    guard let type = UTType(filenameExtension: (name as NSString).pathExtension) else {
      return name.lowercased().hasSuffix(".apk") ? ("shippingbox.fill", .dPurple) : ("doc.fill", .dMuted)
    }
    if type.conforms(to: .image) { return ("photo.fill", .dBlue) }
    if type.conforms(to: .movie) { return ("film.fill", .dPurple) }
    if type.conforms(to: .audio) { return ("waveform", .dWarning) }
    if type.conforms(to: .text) { return ("doc.text.fill", .dAccent) }
    if name.lowercased().hasSuffix(".apk") { return ("shippingbox.fill", .dPurple) }
    return ("doc.fill", .dMuted)
  }

  var body: some View {
    let look = look
    Image(systemName: look.0).font(.headline).foregroundStyle(look.1)
      .frame(width: 42, height: 42)
      .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(look.1.opacity(0.14)))
      .accessibilityHidden(true)
  }
}

struct FileExport: UIViewControllerRepresentable {
  let url: URL
  func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
    UIDocumentPickerViewController(forExporting: [url], asCopy: true)
  }
  func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
