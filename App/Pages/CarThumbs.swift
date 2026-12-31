import CryptoKit
import SwiftUI
import UIKit

struct CarThumb {
  let image: UIImage
  /// Milliseconds, for videos.
  let duration: Int?
}

/// Small pictures of files on the car: asked for only while their row is on screen, two at a time,
/// then kept in Caches, so that the next visit asks for nothing.
@MainActor final class CarThumbs {
  static let shared = CarThumbs()

  private final class Box {
    let thumb: CarThumb
    init(_ thumb: CarThumb) { self.thumb = thumb }
  }

  private let memory = NSCache<NSString, Box>()
  private var running = 0
  private var refused = Set<String>()
  private var unknown = Set<String>()  // cars that have no such request
  private var tidied = false

  private init() { memory.countLimit = 150 }

  nonisolated static var folder: URL { Thumbnails.folder.appendingPathComponent("Car", isDirectory: true) }

  private static func key(_ item: CompanionItem, _ car: String) -> String {
    let whole = Data("\(car)|\(item.name)|\(item.size)|\(item.modified)".utf8)
    return SHA256.hash(data: whole).prefix(16).map { String(format: "%02x", $0) }.joined()
  }

  func known(_ item: CompanionItem, _ session: Session) -> CarThumb? {
    memory.object(forKey: Self.key(item, session.car?.id ?? "") as NSString)?.thumb
  }

  func load(_ item: CompanionItem, _ session: Session) async -> CarThumb? {
    let car = session.car?.id ?? ""
    let key = Self.key(item, car)
    if let known = memory.object(forKey: key as NSString) { return known.thumb }
    let file = Self.folder.appendingPathComponent(key + ".thumb")
    let saved = await Task.detached(priority: .utility) { () -> CarThumb? in
      guard let data = try? Data(contentsOf: file) else { return nil }
      return Self.unpack(data)
    }.value
    if let saved {
      memory.setObject(Box(saved), forKey: key as NSString)
      return saved
    }
    guard !refused.contains(key), !unknown.contains(car), session.can("files") else { return nil }
    while running >= 2 {
      try? await Task.sleep(for: .milliseconds(80))
      if Task.isCancelled { return nil }
    }
    running += 1
    defer { running -= 1 }
    for _ in 0..<3 {
      if Task.isCancelled { return nil }
      do {
        let result = try await session.request("files.thumb", ["item": item.id]).obj("result")
        guard let jpeg = Data(base64Encoded: result.str("jpeg")), !jpeg.isEmpty else { break }
        let packed = Self.pack(jpeg, duration: result.whole("duration"))
        guard let thumb = Self.unpack(packed) else { break }
        memory.setObject(Box(thumb), forKey: key as NSString)
        keep(packed, file)
        return thumb
      } catch {
        let code = (error as? RemoteError)?.code ?? Session.gone
        if code == Session.gone { return nil }
        if code == "unknown_type" {
          unknown.insert(car)
          return nil
        }
        guard code == "rate_limited" else { break }
        try? await Task.sleep(for: .seconds(1))
      }
    }
    refused.insert(key)
    return nil
  }

  // Four bytes of duration (0 = none), then the JPEG.
  private nonisolated static func pack(_ jpeg: Data, duration: Int?) -> Data {
    let ms = UInt32(clamping: duration ?? 0)
    var data = withUnsafeBytes(of: ms.bigEndian) { Data($0) }
    data.append(jpeg)
    return data
  }

  private nonisolated static func unpack(_ data: Data) -> CarThumb? {
    guard data.count > 4 else { return nil }
    let ms = data.prefix(4).reduce(0) { $0 << 8 | Int($1) }
    guard let image = UIImage(data: Data(data.dropFirst(4)))?.preparingForDisplay() else { return nil }
    return CarThumb(image: image, duration: ms > 0 ? ms : nil)
  }

  private func keep(_ data: Data, _ file: URL) {
    let tidy = !tidied
    tidied = true
    let folder = Self.folder
    Task.detached(priority: .utility) {
      let fm = FileManager.default
      try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
      try? data.write(to: file, options: .atomic)
      if tidy { Self.tidy(folder) }
    }
  }

  /// Once per run: the oldest leave when there are many.
  private nonisolated static func tidy(_ folder: URL) {
    let fm = FileManager.default
    let dated: [URLResourceKey] = [.contentModificationDateKey]
    let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: dated)) ?? []
    guard files.count > 400 else { return }
    let old: [(URL, Date)] = files.map { file in
      let values = try? file.resourceValues(forKeys: Set(dated))
      return (file, values?.contentModificationDate ?? .distantPast)
    }
    for entry in old.sorted(by: { $0.1 < $1.1 }).prefix(files.count - 300) {
      try? fm.removeItem(at: entry.0)
    }
  }
}

/// The picture of a file on the car, or the mark of its kind.
struct CarThumbView: View {
  @Environment(Session.self) private var session
  let item: CompanionItem
  var ratio: CGFloat = 4 / 3
  @State private var thumb: CarThumb?
  @State private var asked = false

  var body: some View {
    Color.dSurfaceAlt
      .aspectRatio(ratio, contentMode: .fit)
      .overlay {
        if let thumb {
          Image(uiImage: thumb.image).resizable().scaledToFill().transition(.opacity)
        } else {
          FileMark(name: item.name)
        }
      }
      .clipped()
      .overlay(alignment: .bottomTrailing) {
        if let ms = thumb?.duration { length(ms) }
      }
      .shimmer(!asked && thumb == nil)
      .task(id: item.id) {
        if let known = CarThumbs.shared.known(item, session) {
          thumb = known
          asked = true
          return
        }
        let loaded = await CarThumbs.shared.load(item, session)
        guard !Task.isCancelled else { return }
        withAnimation(.dSmooth) {
          thumb = loaded
          asked = true
        }
      }
      .accessibilityHidden(true)
  }

  private func length(_ ms: Int) -> some View {
    HStack(spacing: 4) {
      Image(systemName: "play.fill").imageScale(.small)
      Text(Self.clock(ms)).monospacedDigit()
    }
    .font(.caption2.weight(.bold)).foregroundStyle(.white)
    .padding(.horizontal, 8).padding(.vertical, 4)
    .background(Capsule().fill(.black.opacity(0.65)))
    .padding(7)
  }

  static func clock(_ ms: Int) -> String {
    let s = ms / 1000
    return s >= 3600
      ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
      : String(format: "%d:%02d", s / 60, s % 60)
  }
}

enum FileDates {
  static func date(of item: CompanionItem) -> Date? {
    item.modified > 0 ? Words.date(item.modified) : date(in: item.name)
  }

  /// Cameras and captures write the time into the name: 20260412_183005 or 2026-04-12-18-30-05.
  static func date(in name: String) -> Date? {
    let digits = name.filter { $0.isASCII && $0.isNumber }
    let pattern = #"20\d{2}[01]\d[0-3]\d[0-2]\d[0-5]\d[0-5]\d"#
    guard let at = digits.range(of: pattern, options: .regularExpression) else { return nil }
    return Words.date(String(digits[at]), "yyyyMMddHHmmss")
  }
}
