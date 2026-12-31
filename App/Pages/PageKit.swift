import CoreTransferable
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// What the pages share: load states, skeletons, notes, confirmations, numbers, exports.

/// What this app runs on, in its words and pictures.
@MainActor enum Own {
  static let pad = UIDevice.current.userInterfaceIdiom == .pad
  static let name = pad ? "iPad" : "phone"
  static let symbol = pad ? "ipad" : "iphone"
}

enum LoadState: Equatable {
  case idle, loading, ready
  case failed(String)
}

/// Small answers of the car, so a page shows them at once when it is opened again.
@MainActor enum PageCache {
  private static var rows = [String: Row]()
  private static func key(_ name: String, _ session: Session) -> String {
    (session.car?.id ?? "") + "|" + name
  }
  static func get(_ name: String, _ session: Session) -> Row? { rows[key(name, session)] }
  static func put(_ name: String, _ row: Row, _ session: Session) { rows[key(name, session)] = row }
}

struct Question: Identifiable {
  let id = UUID()
  let title: String
  let message: String
  let button: String
  let action: () -> Void
}

extension View {
  /// One destructive choice, said in full before it happens.
  func asks(_ question: Binding<Question?>) -> some View {
    alert(
      question.wrappedValue?.title ?? "",
      isPresented: Binding(
        get: { question.wrappedValue != nil }, set: { if !$0 { question.wrappedValue = nil } }),
      presenting: question.wrappedValue
    ) { asked in
      Button(asked.button, role: .destructive) { asked.action() }
      Button("Cancel", role: .cancel) {}
    } message: { asked in
      Text(asked.message)
    }
  }

  /// The column every page puts its cards in.
  func pageColumn(_ width: CGFloat = 860) -> some View {
    frame(maxWidth: width).padding(Metrics.margin).frame(maxWidth: .infinity)
  }

  func fieldSurface(radius: CGFloat = 14) -> some View {
    padding(.horizontal, 14).padding(.vertical, 11).cardSurface(radius: radius)
  }
}

/// A page's answer, first on it: a badge that lights up, one to four words, one line that explains them, and
/// the page's one control. What it is about may follow below.
struct PageHead<End: View, Below: View>: View {
  let title: String
  var note = ""
  let symbol: String
  var tint: Color = .dAccent
  /// Lit while what the page is about is on; grey while it is off or not known.
  var lit = true
  /// Something is going on now.
  var live = false
  private let end: End
  private let below: Below
  @Environment(\.dynamicTypeSize) private var type

  init(
    _ title: String, note: String = "", symbol: String, tint: Color = .dAccent, lit: Bool = true, live: Bool = false,
    @ViewBuilder end: () -> End = { EmptyView() }, @ViewBuilder below: () -> Below = { EmptyView() }
  ) {
    self.title = title
    self.note = note
    self.symbol = symbol
    self.tint = tint
    self.lit = lit
    self.live = live
    self.end = end()
    self.below = below()
  }

  var body: some View {
    let large: Bool = type.isAccessibilitySize
    let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 14))
    VStack(alignment: .leading, spacing: 14) {
      layout {
        IconBadge(symbol: symbol, tint: lit ? tint : .dMuted, size: 56).symbolEffect(.bounce, value: symbol)
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 8) {
            if live { StatusDot(color: tint, pulsing: true) }
            Text(title).font(.title2.weight(.bold)).foregroundStyle(Color.dText).contentTransition(.numericText())
              .fixedSize(horizontal: false, vertical: true)
              .accessibilityAddTraits(.isHeader)
          }
          if !note.isEmpty {
            Text(note).font(.subheadline).foregroundStyle(Color.dMuted).contentTransition(.opacity)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        end
      }
      below
    }
    .padding(16)
    .cardSurface(tint: lit ? tint : nil)
    .animation(.dSmooth, value: title)
    .animation(.dSmooth, value: note)
    .animation(.dSmooth, value: lit)
  }
}

/// Without the car: that what is shown is old, or, when nothing is known yet, where it will come from.
struct AwayNote: View {
  /// Whether the page has something to show.
  let known: Bool
  let symbol: String
  let message: String
  @Environment(Session.self) private var session

  var body: some View {
    if !session.online {
      if known {
        Banner(text: "Not connected. These are the last known values.", symbol: "wifi.slash", tint: .dMuted).transition(.dArrive)
      } else {
        EmptyNote(session.connection.busy ? "Looking for the car" : "Not connected", systemImage: symbol, message: message)
      }
    }
  }
}

struct RetryNote: View {
  let message: String
  let retry: () -> Void
  @Environment(\.dynamicTypeSize) private var type
  var body: some View {
    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
    layout {
      Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.dWarning)
        .accessibilityHidden(true)
      Text(message).font(.subheadline).foregroundStyle(Color.dText)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
      Button("Retry", systemImage: "arrow.clockwise", action: retry).buttonStyle(PillButtonStyle())
    }
    .padding(14)
    .cardSurface(tint: .dWarning)
    .transition(.dArrive)
  }
}

struct InfoNote: View {
  let text: String
  var symbol = "info.circle"
  var body: some View {
    Label(text, systemImage: symbol).font(.footnote).foregroundStyle(Color.dMuted)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// Grey shapes of the rows to come, with the design system's light over them.
struct SkeletonRows: View {
  var count = 5
  var height: CGFloat = 76
  var body: some View {
    VStack(spacing: 10) {
      ForEach(0..<count, id: \.self) { i in
        HStack(spacing: 12) {
          RoundedRectangle(cornerRadius: 12).fill(Color.dSurfaceAlt).frame(width: 46, height: 46)
          VStack(alignment: .leading, spacing: 9) {
            Capsule().fill(Color.dSurfaceAlt).frame(width: i.isMultiple(of: 2) ? 170 : 130, height: 12)
            Capsule().fill(Color.dSurfaceAlt).frame(width: i.isMultiple(of: 2) ? 100 : 140, height: 10)
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(height: height)
        .cardSurface()
      }
    }
    .shimmer(true)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Loading")
  }
}

struct SkeletonGrid: View {
  var count = 6
  var height: CGFloat = 150
  var body: some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
      ForEach(0..<count, id: \.self) { _ in
        RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).fill(Color.dSurfaceAlt)
          .frame(height: height)
      }
    }
    .shimmer(true)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Loading")
  }
}

/// Loads the next page when it scrolls into view.
struct MoreRows: View {
  let state: LoadState
  let load: () -> Void
  var body: some View {
    Group {
      if case .failed(let why) = state {
        RetryNote(message: why, retry: load)
      } else {
        SkeletonRows(count: 1).onAppear(perform: load)
      }
    }
  }
}

struct SearchField: View {
  let prompt: String
  @Binding var text: String
  @FocusState private var focused: Bool

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass").foregroundStyle(Color.dMuted).accessibilityHidden(true)
      TextField(prompt, text: $text).focused($focused).autocorrectionDisabled()
        .textInputAutocapitalization(.never).submitLabel(.search)
      if !text.isEmpty {
        Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
          .labelStyle(.iconOnly).foregroundStyle(Color.dMuted).transition(.dMorph)
      }
    }
    .fieldSurface(radius: 22)
    .animation(.dSnappy, value: text.isEmpty)
    .contentShape(Rectangle())
    .onTapGesture { focused = true }
  }
}

/// Chips of which one is chosen.
struct ChipPicker<Value: Hashable>: View {
  let options: [(value: Value, title: String)]
  @Binding var selection: Value

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(options, id: \.value) { option in
          Chip(title: option.title, on: option.value == selection) {
            withAnimation(.dSnappy) { selection = option.value }
          }
        }
      }
    }
    .scrollClipDisabled()
  }
}

// MARK: - Words and numbers

enum Words {
  static func time(_ ms: Int) -> String {
    guard ms > 0 else { return "—" }
    return date(ms).formatted(date: .abbreviated, time: .shortened)
  }

  static func date(_ ms: Int) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

  static func duration(_ ms: Int) -> String {
    let minutes = max(0, ms / 60000)
    if minutes < 60 { return "\(minutes) min" }
    return "\(minutes / 60) h" + (minutes % 60 == 0 ? "" : " \(minutes % 60) min")
  }

  static func number(_ value: Double?, _ digits: Int = 1) -> String {
    guard let value, value.isFinite else { return "—" }
    return value.formatted(.number.precision(.fractionLength(0...digits)))
  }

  static func money(_ value: Double?, _ currency: String) -> String {
    guard value != nil else { return "—" }
    let amount = number(value, 2)
    return currency.isEmpty ? amount : amount + " " + currency
  }

  static func bytes(_ count: Int) -> String {
    count == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
  }

  /// "log_failed_holds" → "Log failed holds"
  static func title(_ key: String) -> String {
    let words = key.replacingOccurrences(of: "_", with: " ").lowercased()
    return words.prefix(1).uppercased() + words.dropFirst()
  }

  /// Dates on the wire: always Gregorian, always Latin digits.
  static func wire(_ date: Date, _ format: String) -> String { formatter(format).string(from: date) }
  static func date(_ text: String, _ format: String) -> Date? { formatter(format).date(from: text) }

  private static var formatters: [String: DateFormatter] = [:]
  private static let lock = NSLock()  // logs are read off the main thread
  private static func formatter(_ format: String) -> DateFormatter {
    lock.lock()
    defer { lock.unlock() }
    if let known = formatters[format] { return known }
    let made = DateFormatter()
    made.locale = Locale(identifier: "en_US_POSIX")
    made.calendar = Calendar(identifier: .gregorian)
    made.dateFormat = format
    formatters[format] = made
    return made
  }
}

// MARK: - Export

/// Text that is only put together when it is really shared.
struct ExportText: Transferable {
  let name: String
  let csv: Bool
  let text: () -> String

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(exportedContentType: .plainText) { item in SentTransferredFile(try item.file()) }
  }

  private func file() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
      "Export", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent(name + (csv ? ".csv" : ".txt"))
    try Data(((csv ? "\u{FEFF}" : "") + text()).utf8).write(to: url, options: .atomic)
    return url
  }
}

struct ExportLink: View {
  let title: String
  let item: ExportText
  var body: some View {
    ShareLink(item: item, preview: SharePreview(item.name)) {
      Label(title, systemImage: "square.and.arrow.up")
    }
  }
}

enum PhotoSaver {
  struct Denied: LocalizedError {
    var errorDescription: String? { "Allow Photos access in Settings to save pictures" }
  }

  private static func allowed() async throws {
    let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
    guard access == .authorized || access == .limited else { throw Denied() }
  }

  static func save(_ image: UIImage) async throws {
    try await allowed()
    try await PHPhotoLibrary.shared().performChanges {
      PHAssetChangeRequest.creationRequestForAsset(from: image)
    }
  }

  static func kind(of file: URL) -> PHAssetResourceType? {
    guard let type = UTType(filenameExtension: file.pathExtension) else { return nil }
    if type.conforms(to: .image) { return .photo }
    if type.conforms(to: .movie) { return .video }
    return nil
  }

  static func save(_ file: URL) async throws {
    guard let kind = kind(of: file) else { return }
    try await allowed()
    try await PHPhotoLibrary.shared().performChanges {
      PHAssetCreationRequest.forAsset().addResource(with: kind, fileURL: file, options: nil)
    }
  }
}
