import Observation
import SwiftUI
import UIKit

struct CameraInfo: Identifiable, Hashable {
  let id: String
  let name: String
  let group: String
  let note: String
  let width: Int
  let height: Int

  init?(_ row: Row) {
    id = row.str("id")
    guard !id.isEmpty else { return nil }
    name = row.str("name").isEmpty ? id : row.str("name")
    group = row.str("group")
    note = row.str("note")
    width = row.int("width")
    height = row.int("height")
  }

  var symbol: String {
    switch group {
    case "360": return id == "avm:0" || id == "avm:5" ? "square.grid.2x2" : "car.top.radiowaves.front"
    case "cabin": return "person.crop.rectangle"
    case "adas": return "road.lanes"
    default: return "video"
    }
  }

  var ratio: CGFloat {
    guard width > 0, height > 0 else { return 1.5 }
    return min(2.4, max(1.2, CGFloat(width) / CGFloat(height)))
  }
}

/// Owns the one picture of the app. Views say what they show; the stream follows the topmost of
/// them and ends as soon as none is left.
@MainActor @Observable final class LiveModel {
  static let shared = LiveModel()

  @ObservationIgnored let player = Player()
  private(set) var cameras = [CameraInfo]()
  private(set) var camerasState = LoadState.idle
  /// The last frame seen of each camera, for its card; memory only.
  private(set) var stills = [String: UIImage]()
  private(set) var recordingSince: Date?

  private struct Viewer {
    let name: String
    let source: VideoSession.Source
    let size: Int
  }
  @ObservationIgnored private var viewers = [Viewer]()
  @ObservationIgnored private weak var session: Session?
  @ObservationIgnored private var carID = ""
  @ObservationIgnored private var askedSize = 0
  @ObservationIgnored private var asked = false

  private init() {}

  func use(_ session: Session) {
    if self.session !== session {
      self.session = session
      session.video.sink = player
      player.onLost = { [weak session] in session?.video.needKeyframe() }
    }
    let id = session.car?.id ?? ""
    if id != carID {
      carID = id
      cameras = []
      stills = [:]
      camerasState = .idle
      recordingSince = nil
    }
  }

  // MARK: Who watches

  func show(_ name: String, _ source: VideoSession.Source, size: Int) {
    let viewer = Viewer(name: name, source: source, size: size)
    if let i = viewers.firstIndex(where: { $0.name == name }) {
      viewers[i] = viewer
    } else {
      viewers.append(viewer)
    }
    apply()
  }

  func hide(_ name: String) {
    viewers.removeAll { $0.name == name }
    // Full screen and the page behind it change places within one animation: one stream for both.
    Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(150))
      self?.apply()
    }
  }

  /// Also after a reconnect: core forgets the stream with the link.
  func apply() {
    guard let session else { return }
    let video = session.video
    guard let top = viewers.last else {
      if asked || video.source != nil { video.close() }
      asked = false
      return
    }
    guard session.online, session.canStream else {
      asked = false
      return
    }
    if video.source != top.source || video.phase == .idle || !asked {
      video.open(top.source, maxSize: top.size)
      askedSize = top.size
      asked = true
    } else if askedSize != top.size {
      video.quality(top.size)
      askedSize = top.size
    }
  }

  func retry() {
    session?.video.close()
    asked = false
    apply()
  }

  // MARK: Cameras

  func loadCameras(force: Bool = false) async {
    guard let session, session.online, session.can("cameras") else { return }
    guard force || (cameras.isEmpty && camerasState != .loading) else { return }
    let car = carID
    camerasState = .loading
    do {
      let answer = try await session.request("camera.list")
      guard car == carID else { return }
      withAnimation(.dSmooth) {
        cameras = answer.rows("cameras").compactMap(CameraInfo.init)
        camerasState = .ready
      }
    } catch {
      if car == carID { camerasState = .failed(error.localizedDescription) }
    }
  }

  var groups: [(name: String, cameras: [CameraInfo])] {
    var order = [String]()
    var sorted = [String: [CameraInfo]]()
    for camera in cameras {
      if sorted[camera.group] == nil { order.append(camera.group) }
      sorted[camera.group, default: []].append(camera)
    }
    return order.map { (Self.title(of: $0), sorted[$0] ?? []) }
  }

  private static func title(of group: String) -> String {
    switch group {
    case "360": return "Around the car"
    case "cabin": return "Cabin"
    case "adas": return "Driver assistance"
    default: return "Other cameras"
    }
  }

  func keepStill(of camera: String) {
    guard let frame = player.snapshot() else { return }
    let width: CGFloat = 480
    let size = CGSize(width: width, height: width * frame.size.height / max(1, frame.size.width))
    frame.prepareThumbnail(of: size) { [weak self] small in
      guard let small else { return }
      Task { @MainActor [weak self] in self?.stills[camera] = small }
    }
  }

  // MARK: Photo and recording

  /// The frame on screen goes to Photos; without one the car takes the picture itself.
  func photo(_ source: String) {
    guard let session else { return }
    if let frame = player.snapshot() {
      Task { @MainActor in
        do {
          try await PhotoSaver.save(frame)
          Haptic.success()
          session.toast("Saved to Photos", .success)
        } catch {
          session.toast(error.localizedDescription, .error)
        }
      }
    } else {
      session.companion.capture(source, photo: true)
      session.toast("The car is taking the picture. It arrives in Share.")
    }
  }

  func record(_ source: String) {
    guard let session else { return }
    if session.companion.capturing {
      session.companion.stopCapture()
      recordingSince = nil
      session.toast("Recording stopped. It arrives in Share.")
    } else {
      session.companion.capture(source, photo: false)
      recordingSince = Date()
      Haptic.success()
    }
  }
}

extension VideoSession.Source {
  /// The name capture requests use.
  var capture: String {
    switch self {
    case .screen: return "screen"
    case .camera(let id): return id
    }
  }
}
