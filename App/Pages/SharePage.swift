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
  @State private var bin = Bin()

  private var board: CompanionClient { session.companion }
  private var files: Bool { session.can("files") }

  var body: some View {
    ScrollView {
      VStack(spacing: 14) {
        TransferCard()
        if files && !board.offers.isEmpty { OffersCard().transition(.dArrive) }
        TextCard().appearStagger(0)
        if files {
          SendCard(downloads: $downloads) { asApk in
            apk = asApk
            importing = true
          }
          .appearStagger(1)
          CarFilesCard().appearStagger(2)
        } else if session.online {
          InfoNote(text: "Files, apps and captures need Wi-Fi. Text works over Bluetooth too.", symbol: "wifi")
            .padding(14).cardSurface()
        }
        LibraryCard(preview: $preview, bin: bin).appearStagger(3)
      }
      .pageColumn(760)
      .animation(.dSmooth, value: files)
      .animation(.dSmooth, value: board.offers.count)
    }
    .scrollDismissesKeyboard(.interactively)
    .pageBackground()
    .navigationTitle("Share")
    .overlay(alignment: .bottom) { UndoBar(bin: bin) }
    .quickLookPreview($preview, in: board.localItems)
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

  private var types: [UTType] { apk ? [UTType(filenameExtension: "apk") ?? .item] : [.item] }
}

// MARK: - Transfer in progress

private struct TransferCard: View {
  @Environment(Session.self) private var session
  @State private var note = ""
  @State private var seen: String?

  var body: some View {
    let board = session.companion
    let busy = board.progress != nil
    VStack {
      if busy || !note.isEmpty {
        HStack(spacing: 14) {
          if let progress = board.progress {
            RingGauge(value: progress, tint: .dAccent, lineWidth: 6) {
              Text("\(Int(progress * 100))").font(.caption.weight(.bold)).monospacedDigit()
                .contentTransition(.numericText())
            }
            .frame(width: 52, height: 52)
            .transition(.dMorph)
          } else {
            Image(systemName: "text.bubble").foregroundStyle(Color.dAccent).font(.title3)
          }
          Text(board.message).font(.subheadline).foregroundStyle(Color.dText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentTransition(.opacity)
          if busy { Button("Cancel") { board.cancelFile() }.buttonStyle(PillButtonStyle(tint: .dDanger)) }
        }
        .padding(14)
        .cardSurface(tint: busy ? .dAccent : nil)
        .transition(.dArrive)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.updatesFrequently)
      }
    }
    .animation(.dSmooth, value: busy)
    .animation(.dSmooth, value: note)
    .onChange(of: busy) { was, now in if was && !now { Haptic.success() } }
    .task(id: board.message) {
      // Each new message shows for a while, then the card leaves.
      // What was said before the page opened is old news, unless it is still going on.
      let old = seen == nil && !busy && !board.capturing
      seen = board.message
      note = old ? "" : board.message
      guard !old else { return }
      try? await Task.sleep(for: .seconds(6))
      if !Task.isCancelled && !board.capturing { note = "" }
    }
  }
}

// MARK: - Offers from the car

private struct OffersCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let board = session.companion
    Card("The car wants to send", systemImage: "tray.and.arrow.down.fill") {
      ForEach(board.offers) { offer in
        HStack(spacing: 12) {
          FileMark(name: offer.name)
          VStack(alignment: .leading, spacing: 2) {
            Text(offer.name).font(.subheadline.weight(.medium)).lineLimit(2)
            Text(Words.bytes(offer.size)).font(.caption).foregroundStyle(Color.dMuted)
          }
          Spacer(minLength: 4)
          Button("Dismiss", systemImage: "xmark") { withAnimation(.dSmooth) { board.dismiss(offer) } }
            .labelStyle(.iconOnly).foregroundStyle(Color.dMuted)
          Button("Receive") { board.download(offer) }
            .buttonStyle(PillButtonStyle(prominent: true))
            .disabled(board.progress != nil || board.capturing)
        }
      }
    }
  }
}

// MARK: - Text

private struct PastedText: Transferable {
  let text: String
  static var transferRepresentation: some TransferRepresentation {
    ProxyRepresentation(importing: { (url: URL) in PastedText(text: url.absoluteString) })
    ProxyRepresentation(importing: { (text: String) in PastedText(text: text) })
  }
}

private struct TextCard: View {
  @Environment(Session.self) private var session
  @State private var draft = ""
  @State private var chosen = ""
  @State private var sent = 0
  @FocusState private var typing: Bool

  private var board: CompanionClient { session.companion }
  private var target: String {
    if session.cars.contains(where: { $0.id == chosen }) { return chosen }
    return session.car?.id ?? session.cars.first?.id ?? ""
  }
  private var fits: Bool { (1...8192).contains(draft.utf8.count) }

  var body: some View {
    Card("Text", systemImage: "text.quote") {
      if session.cars.isEmpty {
        InfoNote(text: "Pair a car first.", symbol: "car")
      } else {
        if session.cars.count > 1 {
          Picker("Send to", selection: Binding(get: { target }, set: { chosen = $0 })) {
            ForEach(session.cars) { car in Text(car.name).tag(car.id) }
          }
        }
        TextField("Text or link for the car", text: $draft, axis: .vertical)
          .lineLimit(1...6).focused($typing).fieldSurface()
        FlowLayout(spacing: 8) {
          PasteButton(payloadType: PastedText.self) { items in
            let text = items.first?.text ?? ""
            Task { @MainActor in send(text) }
          }
          .buttonBorderShape(.capsule).tint(Color.dAccent)
          .accessibilityLabel("Paste and send to the car")
          Button {
            send(draft)
            if fits { draft = "" }
          } label: {
            Label("To clipboard", systemImage: "paperplane.fill").symbolEffect(.bounce, value: sent)
          }
          .buttonStyle(PillButtonStyle(prominent: fits)).disabled(!fits)
          Button("As text file", systemImage: "doc.text") {
            if board.sendTextFile(draft, car: target) {
              draft = ""
              Haptic.success()
            }
          }
          .buttonStyle(PillButtonStyle()).disabled(!fits)
        }
        if draft.utf8.count > 8192 {
          Text("Up to 8 KB at a time").font(.caption).foregroundStyle(Color.dDanger)
        }
        if board.queued.contains(target) { waiting }
      }
      if board.textFileNeedsRetry {
        Button("Save the received text file again") { board.importTextFile() }
          .buttonStyle(PillButtonStyle(tint: .dWarning))
      }
      if !board.inbox.isEmpty { inbox.transition(.dArrive) }
    }
    .animation(.dSmooth, value: board.inbox)
    .animation(.dSmooth, value: board.queued)
  }

  private var waiting: some View {
    HStack {
      Label(session.online ? "Sending" : "Goes out as soon as the car is connected", systemImage: "clock")
        .font(.caption).foregroundStyle(Color.dMuted)
      Spacer()
      if session.online { Button("Send again") { board.flush() }.font(.caption.weight(.semibold)) }
    }
  }

  private var inbox: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("From the car").font(.caption.weight(.semibold)).foregroundStyle(Color.dMuted)
        Spacer()
        if let link = link {
          Link(destination: link) { Label("Open", systemImage: "safari") }.font(.caption.weight(.semibold))
        }
        ShareLink(item: board.inbox) { Image(systemName: "square.and.arrow.up") }.font(.caption)
        Button("Copy", systemImage: "doc.on.doc") {
          UIPasteboard.general.string = board.inbox
          Haptic.success()
        }
        .font(.caption.weight(.semibold))
      }
      Text(board.inbox).font(.subheadline).lineLimit(8).textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(12)
    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.dSurfaceAlt))
  }

  private var link: URL? {
    let text = board.inbox.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: text), url.scheme == "https" || url.scheme == "http", url.host != nil
    else { return nil }
    return url
  }

  private func send(_ text: String) {
    board.sendClipboard(text, car: target)
    typing = false
    sent += 1
    Haptic.tap()
  }
}

// MARK: - Files to the car

private struct PickedMedia: Transferable {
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

private struct SendCard: View {
  @Environment(Session.self) private var session
  @Binding var downloads: Bool
  let pick: (Bool) -> Void
  @State private var media: PhotosPickerItem?
  @State private var preparing = false

  var body: some View {
    let board = session.companion
    let busy = board.progress != nil || board.capturing || preparing
    Card("Send to the car", systemImage: "arrow.up.doc") {
      HStack(spacing: 10) {
        Button { pick(false) } label: { BigAction(title: "File", symbol: "doc", tint: .dAccent) }
        PhotosPicker(selection: $media, matching: .any(of: [.images, .videos])) {
          BigAction(title: "Photo", symbol: "photo.on.rectangle", tint: .dBlue)
        }
        Button { pick(true) } label: { BigAction(title: "App (APK)", symbol: "shippingbox", tint: .dPurple) }
      }
      .buttonStyle(PressableStyle())
      .disabled(busy)
      .opacity(busy ? 0.5 : 1)
      .shimmer(preparing)
      if board.customFolder {
        Picker("Folder in the car", selection: $downloads) {
          Text("Chosen folder").tag(false)
          Text("Downloads").tag(true)
        }
        .pickerStyle(.segmented)
      } else {
        InfoNote(text: "Files land in the car's Downloads folder. Another one can be chosen in Remote on the car.")
      }
      if !board.installMessage.isEmpty {
        Label(board.installMessage, systemImage: "shippingbox").font(.subheadline)
          .foregroundStyle(Color.dText).transition(.dArrive)
      }
    }
    .animation(.dSmooth, value: board.installMessage)
    .onChange(of: media) { _, item in
      guard let item else { return }
      media = nil
      Task { await send(item) }
    }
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

private struct BigAction: View {
  let title: String
  let symbol: String
  let tint: Color
  var body: some View {
    VStack(spacing: 8) {
      Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(tint)
      Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Color.dText)
        .lineLimit(1).minimumScaleFactor(0.7)
    }
    .frame(maxWidth: .infinity).padding(.vertical, 16)
    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(tint.opacity(0.12)))
  }
}

// MARK: - Files on the car

private struct CarFilesCard: View {
  @Environment(Session.self) private var session
  @State private var dvr = false

  private var board: CompanionClient { session.companion }

  var body: some View {
    Card("On the car", systemImage: "car.side") {
      FlowLayout(spacing: 8) {
        Button("Screenshot", systemImage: "camera.viewfinder") { board.capture("screen", photo: true) }
          .buttonStyle(PillButtonStyle()).disabled(busy)
        if board.capturing {
          Button("Stop recording", systemImage: "stop.fill") { board.stopCapture() }
            .buttonStyle(PillButtonStyle(prominent: true, tint: .dDanger))
        } else {
          Button("Record the screen", systemImage: "record.circle") {
            board.capture("screen", photo: false)
          }
          .buttonStyle(PillButtonStyle()).disabled(busy)
        }
      }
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

  private var busy: Bool { board.progress != nil || board.capturing }

  @ViewBuilder private var list: some View {
    if board.loading {
      SkeletonRows(count: 3, height: 60)
    } else if dvr && !board.dvrConfigured {
      InfoNote(text: "Choose the recording folder in Remote on the car first.", symbol: "folder.badge.gearshape")
    } else if board.remoteItems.isEmpty {
      InfoNote(text: dvr ? "No videos in this folder." : "No captures yet.", symbol: "tray")
    } else {
      LazyVStack(spacing: 4) {
        ForEach(board.remoteItems) { item in row(item) }
      }
      if dvr && (board.currentPage > 0 || board.nextPage > 0) { pager }
    }
  }

  private func row(_ item: CompanionItem) -> some View {
    HStack(spacing: 12) {
      FileMark(name: item.name)
      VStack(alignment: .leading, spacing: 2) {
        Text(item.name).font(.subheadline).lineLimit(1).truncationMode(.middle)
        Text(Words.bytes(item.size)).font(.caption).foregroundStyle(Color.dMuted)
      }
      Spacer(minLength: 4)
      Button { board.download(item) } label: {
        Image(systemName: saved(item) ? "checkmark" : "arrow.down").font(.subheadline.weight(.bold))
          .foregroundStyle(saved(item) ? Color.dSuccess : Color.dAccent)
          .contentTransition(.symbolEffect(.replace))
          .frame(width: 40, height: 40)
          .background(Circle().fill(Color.dAccent.opacity(0.14)))
      }
      .buttonStyle(PressableStyle()).disabled(busy)
      .accessibilityLabel(saved(item) ? "Download again" : "Download")
    }
    .padding(.vertical, 6)
  }

  private func saved(_ item: CompanionItem) -> Bool {
    board.localItems.contains { $0.lastPathComponent == item.name }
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
    Card("On this phone", systemImage: "iphone") {
      if items.isEmpty {
        InfoNote(text: "Received files and captures appear here.", symbol: "tray")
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

private struct FileExport: UIViewControllerRepresentable {
  let url: URL
  func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
    UIDocumentPickerViewController(forExporting: [url], asCopy: true)
  }
  func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
