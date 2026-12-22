import Foundation
import Observation

/// Shows a stream. Called on the link's own queue, never on the main thread.
protocol VideoSink: AnyObject {
  /// A new format: what follows starts with its configuration and a key frame.
  func configure(hevc: Bool)
  func feed(_ annexB: Data, key: Bool, config: Bool)
  func clear()
}

/// Takes the shown stream's frames from the link's queue straight to the sink, so video never
/// passes the main thread, and in order with the messages that belong to it.
final class VideoRouter: @unchecked Sendable {
  private let lock = NSLock()
  private weak var sink: VideoSink?
  private var queue: DispatchQueue?
  private var request = 0
  private var stream = 0
  private var hevc: Bool?
  private var told = false
  /// The first key frame of a format went to the sink (called on the main thread).
  var onPicture: ((Int) -> Void)?

  func attach(_ queue: DispatchQueue) { locked { self.queue = queue } }

  func use(_ sink: VideoSink?) {
    let (queue, hevc) = locked { () -> (DispatchQueue?, Bool?) in
      self.sink = sink
      return (self.queue, self.stream > 0 ? self.hevc : nil)
    }
    if let sink, let hevc { queue?.async { sink.configure(hevc: hevc) } }
  }

  /// The stream this request opens is the one to show.
  func expect(_ request: Int) {
    locked {
      self.request = request
      self.stream = 0
      self.hevc = nil
      self.told = false
    }
  }

  func stop() {
    let (queue, sink) = locked { () -> (DispatchQueue?, VideoSink?) in
      request = 0
      stream = 0
      hevc = nil
      return (self.queue, self.sink)
    }
    if let sink { queue?.async { sink.clear() } }
  }

  func message(_ row: Row) {
    switch row.str("type") {
    case "stream.opened":
      locked { if request > 0, row.int("re") == request { stream = row.int("stream") } }
    case "stream.format":
      let sink = locked { () -> VideoSink? in
        guard stream > 0, row.int("stream") == stream else { return nil }
        hevc = row.str("codec") == "h265"
        told = false
        return self.sink
      }
      sink?.configure(hevc: row.str("codec") == "h265")
    default: break
    }
  }

  func frame(_ id: Int, flags: Int, _ data: Data) {
    var first = false
    let sink = locked { () -> VideoSink? in
      guard stream > 0, id == stream, let sink = self.sink else { return nil }
      if flags & 2 != 0, !told {
        told = true
        first = true
      }
      return sink
    }
    sink?.feed(data, key: flags & 2 != 0, config: flags & 1 != 0)
    if first { MainThread.run { [weak self] in self?.onPicture?(id) } }
  }

  @discardableResult private func locked<T>(_ work: () -> T) -> T {
    lock.lock()
    defer { lock.unlock() }
    return work()
  }
}

/// The one picture on screen: the car's screen or a camera. It opens again by itself when a link
/// that carries video comes back.
@Observable final class VideoSession {
  enum Source: Equatable { case screen, camera(String) }
  enum Phase: Equatable { case idle, opening, waiting, playing, paused(String), failed(String) }

  private(set) var source: Source?
  private(set) var phase = Phase.idle
  private(set) var width = 0
  private(set) var height = 0
  private(set) var codec = ""
  private(set) var fps = 0.0
  private(set) var kbps = 0

  @ObservationIgnored var sink: VideoSink? {
    didSet {
      guard sink !== oldValue else { return }
      router.use(sink)
      if sink != nil, stream > 0 { needKeyframe() }
    }
  }
  @ObservationIgnored let router = VideoRouter()
  @ObservationIgnored private weak var session: Session?
  @ObservationIgnored private var stream = 0
  @ObservationIgnored private var size = 0
  /// Tells an answer for what is shown now from one for a picture left meanwhile.
  @ObservationIgnored private var epoch = 0
  @ObservationIgnored private var keyframeAsked = -1.0

  init() {
    router.onPicture = { [weak self] id in
      guard let self, self.stream == id || self.stream == 0 && self.phase == .opening else { return }
      if self.phase == .waiting || self.phase == .opening { self.phase = .playing }
    }
  }

  func attach(_ session: Session) { self.session = session }

  func open(_ source: Source, maxSize: Int = 0) {
    if self.source == source, size == maxSize, stream > 0 || phase == .opening { return }
    stop()
    self.source = source
    size = maxSize
    start()
  }

  func close() {
    stop()
    source = nil
    set(.idle)
  }

  func quality(_ maxSize: Int) {
    guard size != maxSize else { return }
    size = maxSize
    if stream > 0 {
      session?.send("stream.quality", maxSize > 0 ? ["stream": stream, "maxSize": maxSize] : ["stream": stream, "quality": "auto"])
    }
  }

  /// The decoder needs a fresh start. May be called from any thread.
  func needKeyframe() {
    guard Thread.isMainThread else { return MainThread.run { [weak self] in self?.needKeyframe() } }
    guard stream > 0, let session, keyframeAsked < 0 || session.now - keyframeAsked > 0.3 else { return }
    keyframeAsked = session.now
    session.send("stream.keyframe", ["stream": stream])
  }

  // MARK: the session's side

  func connected() { if source != nil { start() } }

  func disconnected() {
    forget()
    if source != nil { set(.paused("Reconnecting")) }
  }

  func event(_ row: Row) {
    guard stream > 0, row["stream"] == nil || row.int("stream") == stream else { return }
    switch row.str("type") {
    case "stream.format":
      width = max(1, row.int("width"))
      height = max(1, row.int("height"))
      codec = row.str("codec") == "h265" ? "HEVC" : "H.264"
      if phase == .opening { set(.waiting) }
    case "stream.stats":
      fps = row.num("fps") ?? 0
      kbps = row.int("kbps")
    case "video.paused": set(.paused(row.str("reason").isEmpty ? "Slow connection" : row.str("reason")))
    case "video.resumed": set(.playing)
    case "stream.ended":
      forget()
      set(.failed(row.str("reason").isEmpty ? "The picture ended." : row.str("reason")))
    default: break
    }
  }

  private func start() {
    guard let source, let session else { return }
    guard session.online else { return set(.paused("Waiting for the car")) }
    guard session.canStream else { return set(.paused("Waiting for Wi-Fi")) }
    let capability = source == .screen ? "screen" : "cameras"
    guard session.can(capability) else { return set(.failed("The car does not share this picture.")) }
    set(.opening)
    epoch += 1
    let mine = epoch
    var body: Row = ["codecs": session.services.preference(Pref.avc) ? ["h264"] : ["h265", "h264"]]
    if case .camera(let id) = source { body["camera"] = id }
    if size > 0 { body["maxSize"] = size }
    session.ask(source == .screen ? "screen.start" : "camera.start", body, starting: router.expect) { [weak self, weak session] result in
      guard let self else { return }
      switch result {
      case .success(let row):
        let opened = row.int("stream")
        guard self.epoch == mine else {
          session?.send("stream.stop", ["stream": opened])
          return
        }
        self.stream = opened
        if self.phase == .opening { self.set(.waiting) }
      case .failure(let error):
        guard self.epoch == mine, error.code != Session.gone else { return }
        self.router.stop()
        self.set(.failed(error.message))
      }
    }
  }

  private func stop() {
    if stream > 0 { session?.send("stream.stop", ["stream": stream]) }
    forget()
  }

  private func forget() {
    epoch += 1
    stream = 0
    keyframeAsked = -1
    router.stop()
    if fps != 0 { fps = 0 }
    if kbps != 0 { kbps = 0 }
  }

  private func set(_ next: Phase) { if phase != next { phase = next } }
}
