import CoreTransferable
import Photos
import QuickLook
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct CompanionView: View {
  @EnvironmentObject private var session: Session
  @ObservedObject var board: CompanionClient
  @State private var car = ""
  @State private var draft = ""
  @State private var downloads = false
  @State private var dvr = false
  @State private var camera = ""
  @State private var importer = false
  @State private var apk = false
  @State private var export: Export?
  @State private var removing: URL?
  @State private var preview: URL?

  private struct Export: Identifiable {
    let url: URL
    var id: URL { url }
  }

  private var wifi: Bool { session.access.permits("files.read") }
  private var busy: Bool { board.progress != nil || board.capturing }
  private var pairedCar: String {
    if session.cars.contains(where: { $0.id == car }) { return car }
    return session.active?.id ?? session.cars.first?.id ?? ""
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        if !board.message.isEmpty || board.progress != nil {
          VStack(alignment: .leading, spacing: 8) {
            Text(board.message).font(.subheadline).accessibilityAddTraits(.updatesFrequently)
            if let progress = board.progress {
              ProgressView(value: progress).accessibilityLabel("File transfer")
              Button("Cancel transfer", role: .cancel) { board.cancelFile() }.font(.subheadline)
            }
          }.frame(maxWidth: .infinity, alignment: .leading).card()
        }
        clipboard
        if wifi {
          transfer
          capture
          carFiles
        } else {
          Label("Connect over Wi-Fi to transfer files, install APKs, or capture media.", systemImage: "wifi")
            .font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).card()
        }
        library
      }.frame(maxWidth: 740).padding()
      .frame(maxWidth: .infinity)
    }
    .task(id: wifi) {
      board.refreshLibrary()
      if wifi {
        board.settings()
        board.list(dvr: dvr)
      }
    }
    .onDisappear { if wifi { board.releaseList() } }
    .quickLookPreview($preview)
    .fileImporter(isPresented: $importer, allowedContentTypes: apk ? [UTType(filenameExtension: "apk") ?? .item] : [.item]) {
      switch $0 {
      case .success(let url): board.upload(url, apk: apk, downloads: downloads)
      case .failure(let error): board.message = error.localizedDescription
      }
    }
    .sheet(item: $export) { FileExport(url: $0.url) }
    .confirmationDialog("Delete this file from Diaa Remote?", isPresented: Binding(
      get: { removing != nil }, set: { if !$0 { removing = nil } }
    ), titleVisibility: .visible) {
      Button("Delete file", role: .destructive) {
        if let removing { board.delete(removing) }
        removing = nil
      }
    }
  }

  private var clipboard: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("Clipboard", systemImage: "clipboard").font(.headline)
      if session.cars.isEmpty {
        Text("Pair with a car to send clipboard text.").foregroundStyle(.secondary)
      } else {
        Picker("Send to", selection: Binding(get: { pairedCar }, set: { car = $0 })) {
          ForEach(session.cars) { Text($0.name).tag($0.id) }
        }
        PasteButton(payloadType: ClipboardPaste.self) { items in
          guard let paste = items.first else { return }
          board.sendClipboard(paste.text, car: pairedCar)
        }.accessibilityLabel("Paste and send to car")
        TextField("Or enter text", text: $draft, axis: .vertical)
          .lineLimit(1...4).textFieldStyle(.roundedBorder)
        ViewThatFits(in: .horizontal) {
          HStack { sendClipboard; sendTextFile }
          VStack(alignment: .leading) { sendClipboard; sendTextFile }
        }.buttonStyle(.bordered).disabled(draft.isEmpty)
        if board.queued.contains(pairedCar) {
          Label("Waiting to send to this car", systemImage: "clock").font(.caption)
          if session.active?.id == pairedCar { Button("Retry pending sends") { board.flush() }.font(.caption) }
        }
      }
      if board.textFileNeedsRetry {
        Button("Retry saving text file") { board.importTextFile() }.font(.subheadline)
      }
      if !board.inbox.isEmpty {
        Divider()
        Text("Received").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        Text(board.inbox).lineLimit(4).textSelection(.enabled)
        Button("Copy received text") { board.writeClipboard?(board.inbox) }.font(.subheadline)
      }
    }.frame(maxWidth: .infinity, alignment: .leading).card()
  }

  private var sendClipboard: some View {
    Button("Send clipboard", systemImage: "arrow.up") {
      board.sendClipboard(draft, car: pairedCar)
      if (1...8192).contains(draft.utf8.count) { draft = "" }
    }
  }

  private var sendTextFile: some View {
    Button("Send as .txt", systemImage: "doc.text") {
      if board.sendTextFile(draft, car: pairedCar) { draft = "" }
    }
  }

  private var transfer: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("Transfer and install", systemImage: "folder").font(.headline)
      if board.customFolder {
        Picker("Car destination", selection: $downloads) {
          Text("Selected folder").tag(false)
          Text("Downloads").tag(true)
        }.pickerStyle(.segmented)
      } else {
        Text("Files go to Downloads. Choose another folder in Remote on the car.")
          .font(.subheadline).foregroundStyle(.secondary)
      }
      Button("Send file", systemImage: "arrow.up.doc") { apk = false; importer = true }
        .buttonStyle(.borderedProminent).disabled(busy)
      Button("Install or update APK", systemImage: "shippingbox") { apk = true; importer = true }
        .buttonStyle(.bordered).disabled(busy)
      if !board.installMessage.isEmpty {
        Text(board.installMessage).font(.subheadline).foregroundStyle(.secondary)
      }
      if !board.offers.isEmpty {
        Divider()
        ForEach(board.offers) { offer in
          HStack {
            fileRow(offer, action: "Receive file")
            Button("Dismiss file", systemImage: "xmark") { board.dismiss(offer) }
              .labelStyle(.iconOnly).disabled(busy)
          }
        }
      }
    }.frame(maxWidth: .infinity, alignment: .leading).card()
  }

  private var capture: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("Capture", systemImage: "viewfinder").font(.headline)
      if board.capturing {
        Button("Stop capture", systemImage: "stop.circle") { board.stopCapture() }.buttonStyle(.borderedProminent)
      } else {
        Button("Take screenshot", systemImage: "camera.viewfinder") { board.capture("screen", photo: true) }
        Button("Record screen", systemImage: "record.circle") { board.capture("screen", photo: false) }
        if !session.cameraList.isEmpty {
          Divider()
          Picker("Camera", selection: $camera) {
            Text("Select a camera").tag("")
            ForEach(session.cameraList, id: \.selfCamera) { row in
              Text(row.str("name")).tag(row.str("id"))
            }
          }
          Button("Take camera photo", systemImage: "camera") { board.capture(camera, photo: true) }
            .disabled(camera.isEmpty)
          Button("Record camera", systemImage: "video") { board.capture(camera, photo: false) }
            .disabled(camera.isEmpty)
        } else {
          Button("Load cameras", systemImage: "arrow.clockwise") { session.send("camera.list") { _ in } }
        }
      }
    }.buttonStyle(.bordered).disabled(board.progress != nil)
      .frame(maxWidth: .infinity, alignment: .leading).card()
  }

  private var carFiles: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label("On the car", systemImage: "car").font(.headline)
        Spacer()
        Button("Refresh", systemImage: "arrow.clockwise") { board.list(dvr: dvr) }.labelStyle(.iconOnly)
          .disabled(board.loading)
      }
      Picker("Car files", selection: $dvr) {
        Text("Captures").tag(false)
        Text("DVR").tag(true)
      }.pickerStyle(.segmented).onChange(of: dvr) { _, value in board.list(dvr: value) }
      if board.loading {
        ProgressView()
      } else if dvr && !board.dvrConfigured {
        Text("Choose your recording folder in Remote on the car.").foregroundStyle(.secondary)
      } else if board.remoteItems.isEmpty {
        Text(dvr ? "No videos in this folder." : "No saved captures.").foregroundStyle(.secondary)
      } else {
        LazyVStack(spacing: 8) {
          ForEach(board.remoteItems) { fileRow($0, action: "Import file") }
        }
      }
      if dvr && !board.loading && (board.currentPage > 0 || board.nextPage > 0) {
        HStack {
          if board.currentPage > 0 { Button("Newest") { board.list(dvr: true) } }
          Spacer()
          if board.nextPage > 0 { Button("Older") { board.list(dvr: true, offset: board.nextPage) } }
        }
      }
    }.frame(maxWidth: .infinity, alignment: .leading).card()
  }

  private var library: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("Saved in Diaa Remote", systemImage: "tray.full").font(.headline)
      if board.localItems.isEmpty {
        Text("Received files and captures appear here.").foregroundStyle(.secondary)
      }
      LazyVStack(spacing: 8) {
        ForEach(board.localItems, id: \.self) { file in
          HStack {
            Button { preview = file } label: {
              Text(file.lastPathComponent).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain)
            Menu("File actions", systemImage: "ellipsis.circle") {
              Button("Save to Files", systemImage: "folder") { export = Export(url: file) }
              if let media = mediaType(file) {
                Button("Save to Photos", systemImage: "photo") { savePhoto(file, media: media) }
              }
              ShareLink(item: file)
              Button("Delete", systemImage: "trash", role: .destructive) { removing = file }
            }.labelStyle(.iconOnly)
          }
        }
      }
    }.frame(maxWidth: .infinity, alignment: .leading).card()
  }

  private func fileRow(_ item: CompanionItem, action: String) -> some View {
    HStack {
      VStack(alignment: .leading, spacing: 3) {
        Text(item.name).lineLimit(2)
        Text(ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))
          .font(.caption).foregroundStyle(.secondary)
      }.frame(maxWidth: .infinity, alignment: .leading)
      Button(action, systemImage: "arrow.down.to.line") { board.download(item) }
        .labelStyle(.iconOnly).buttonStyle(.bordered).disabled(busy)
    }
  }

  private func mediaType(_ file: URL) -> PHAssetResourceType? {
    guard let type = UTType(filenameExtension: file.pathExtension) else { return nil }
    if type.conforms(to: .image) { return .photo }
    if type.conforms(to: .movie) { return .video }
    return nil
  }

  private func savePhoto(_ file: URL, media: PHAssetResourceType) {
    Task { @MainActor in
      let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
      guard access == .authorized || access == .limited else {
        board.message = "Allow Photos access to save this capture."
        return
      }
      do {
        try await PHPhotoLibrary.shared().performChanges {
          PHAssetCreationRequest.forAsset().addResource(with: media, fileURL: file, options: nil)
        }
        board.message = "Saved to Photos"
      } catch {
        board.message = error.localizedDescription
      }
    }
  }
}

private struct ClipboardPaste: Transferable {
  let text: String

  static var transferRepresentation: some TransferRepresentation {
    ProxyRepresentation(importing: { (url: URL) in ClipboardPaste(text: url.absoluteString) })
    ProxyRepresentation(importing: { (text: String) in ClipboardPaste(text: text) })
  }
}

private extension Dictionary where Key == String, Value == Any {
  var selfCamera: String { str("id") }
}

private struct FileExport: UIViewControllerRepresentable {
  @Environment(\.dismiss) private var dismiss
  let url: URL

  func makeCoordinator() -> Coordinator { Coordinator { dismiss() } }

  func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
    let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

  final class Coordinator: NSObject, UIDocumentPickerDelegate {
    let done: () -> Void
    init(_ done: @escaping () -> Void) { self.done = done }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { done() }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done() }
  }
}
