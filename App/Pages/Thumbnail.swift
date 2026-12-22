import QuickLookThumbnailing
import SwiftUI
import UIKit

/// Small pictures of files, made once and kept in Caches (the system may empty that at any time).
enum Thumbnails {
  private static let memory: NSCache<NSURL, UIImage> = {
    let cache = NSCache<NSURL, UIImage>()
    cache.countLimit = 200
    return cache
  }()

  static var folder: URL {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Thumbnails", isDirectory: true)
  }

  static func known(_ file: URL) -> UIImage? { memory.object(forKey: file as NSURL) }

  static func image(_ file: URL) async -> UIImage? {
    if let known = known(file) { return known }
    // The library keeps every file in a folder of its own, named by an id.
    let id = file.deletingLastPathComponent().lastPathComponent
    let saved = folder.appendingPathComponent(id + ".jpg")
    let old = await Task.detached(priority: .utility) { () -> UIImage? in
      UIImage(contentsOfFile: saved.path)?.preparingForDisplay()
    }.value
    if let old {
      memory.setObject(old, forKey: file as NSURL)
      return old
    }
    let request = QLThumbnailGenerator.Request(
      fileAt: file, size: CGSize(width: 110, height: 110), scale: 2, representationTypes: .thumbnail)
    guard let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
    else { return nil }
    let image = made.uiImage
    memory.setObject(image, forKey: file as NSURL)
    let target = folder
    Task.detached(priority: .utility) {
      try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
      try? image.jpegData(compressionQuality: 0.8)?.write(to: saved, options: .atomic)
    }
    return image
  }

  static func size() async -> Int {
    let folder = folder
    return await Task.detached(priority: .utility) { () -> Int in
      let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
      var total = 0
      while let file = files?.nextObject() as? URL {
        total += (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
      }
      return total
    }.value
  }

  static func clear() {
    memory.removeAllObjects()
    try? FileManager.default.removeItem(at: folder)
  }
}

struct Thumbnail: View {
  let file: URL
  @State private var image: UIImage?

  init(file: URL) {
    self.file = file
    _image = State(initialValue: Thumbnails.known(file))
  }

  private var isVideo: Bool { PhotoSaver.kind(of: file) == .video }

  var body: some View {
    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.dSurfaceAlt)
      .aspectRatio(1, contentMode: .fit)
      .overlay {
        if let image {
          Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
        } else {
          FileMark(name: file.lastPathComponent)
        }
      }
      .overlay {
        if isVideo && image != nil {
          Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.white).shadow(radius: 4)
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      .task(id: file) {
        guard image == nil else { return }
        let made = await Thumbnails.image(file)
        withAnimation(.dSmooth) { image = made }
      }
      .accessibilityHidden(true)
  }
}
