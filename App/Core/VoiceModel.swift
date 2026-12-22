import Foundation
import Observation

/// The phone's microphone and speaker, as talking and listening need them. Called on the main thread.
protocol VoiceAudio: AnyObject {
  /// Nil: never asked yet.
  var mayRecord: Bool? { get }
  func ask(_ answer: @escaping (Bool) -> Void)
  /// Takes what is wanted now; both nil lets go of the microphone, the speaker and the audio session.
  func run(microphone: (([Int16]) -> Void)?, speaker: ((UnsafeMutableBufferPointer<Float>) -> Void)?)
  /// How loud the car is on this phone, 0 to 1.
  var volume: Double { get set }
  /// The system took the sound away, or it did not start: why, in words.
  var stopped: ((String) -> Void)? { get set }
}

/// Talking through the car's speakers and listening to its cabin. Nothing is recorded: voice goes
/// straight from the microphone to the link and from the link to the speaker.
@Observable final class VoiceModel {
  enum Target: String, CaseIterable { case outside, inside }
  enum Phase: Equatable {
    case idle, opening
    case live(Date)
    var isLive: Bool { if case .live = self { return true } else { return false } }
  }

  private(set) var talk = Phase.idle
  private(set) var listen = Phase.idle
  var busy: Bool { talk != .idle || listen != .idle }
  /// The talk goes on without a finger on the button.
  private(set) var handsFree = false
  /// The voice as it is sent and as it is heard, 0 to 1.
  private(set) var level = 0.0
  private(set) var heard = 0.0
  /// What went wrong last, with what to do about it.
  private(set) var talkProblem = ""
  private(set) var listenProblem = ""
  var target = Target.outside

  /// The car's speaker, 0 to 100.
  var volume = 70 {
    didSet { if volume != oldValue, talk.isLive { tellVolume() } }
  }
  /// This phone's speaker, 0 to 1.
  var listenVolume = 0.8 {
    didSet { audio?.volume = listenVolume }
  }

  /// The page in front; only it ends what goes on when it goes.
  @ObservationIgnored var page = ""
  @ObservationIgnored let ear = VoiceEar()
  @ObservationIgnored private weak var session: Session?
  @ObservationIgnored private var audio: VoiceAudio?
  @ObservationIgnored private var sender: VoiceSender?
  @ObservationIgnored private var player: VoicePlayer?
  /// Tells the answer to this press from the answer to an earlier one.
  @ObservationIgnored private var talkTurn = 0
  @ObservationIgnored private var listenTurn = 0
  @ObservationIgnored private var talkStream = 0
  @ObservationIgnored private var listenStream = 0
  @ObservationIgnored private var ticket: Ticket?
  @ObservationIgnored private var closedAt = -Double.infinity

  func attach(_ session: Session) { self.session = session }

  private func sound() -> VoiceAudio? {
    if audio == nil {
      audio = session?.services.voice()
      audio?.volume = listenVolume
      audio?.stopped = { [weak self] why in self?.stop(because: why) }
    }
    return audio
  }

  // MARK: talking

  /// The button goes down, or the lock is tapped.
  func press(handsFree free: Bool = false) {
    guard talk == .idle, let session, session.can("talk") else { return }
    talkProblem = ""
    guard let audio = sound() else { return }
    switch audio.mayRecord {
    case true?: start(free)
    case false?: talkProblem = VoiceWords.noMicrophone
    case nil:
      let mine = talkTurn
      audio.ask { [weak self] may in
        // Gone meanwhile: the page, the link or the permission in the car.
        guard let self, self.talkTurn == mine, self.session?.can("talk") == true else { return }
        // The question took the finger off the button: only a talk without one begins now.
        if !may { self.talkProblem = VoiceWords.noMicrophone } else if free { self.start(true) }
      }
    }
  }

  private func start(_ free: Bool) {
    guard talk == .idle, let session else { return }
    handsFree = free
    talk = .opening
    talkTurn += 1
    let mine = talkTurn
    session.ask("talk.start", ["target": target.rawValue, "volume": volume]) { [weak self] result in
      guard let self, self.talkTurn == mine, self.talk == .opening else {
        // Let go meanwhile: a speaker opened for nobody is closed again.
        if case .success = result { self?.session?.send("talk.stop") }
        return
      }
      switch result {
      case .success(let row): self.speak(row.int("stream"))
      case .failure(let error):
        self.talk = .idle
        self.handsFree = false
        let closing = error.code == "busy" && session.now - self.closedAt < 8
        self.talkProblem = closing ? VoiceWords.closing : VoiceWords.refused(error, talking: true)
      }
    }
  }

  private func speak(_ stream: Int) {
    talkStream = stream
    let link = session?.voiceLink
    let sender = VoiceSender(
      send: { [weak link] number, piece in link?.sendVoice(stream, number, piece) },
      level: { [weak self] now in MainThread.run { if self?.talk.isLive == true { self?.level = now } } })
    self.sender = sender
    talk = .live(Date())
    run()
    hold(sender)
  }

  /// The car ends a talk after a second without a piece; the microphone may need as long to start.
  private func hold(_ sender: VoiceSender) {
    guard self.sender === sender, sender.silence() else { return }
    ticket = session?.services.timers.after(0.25) { [weak self] in self?.hold(sender) }
  }

  /// Keeps talking after the finger leaves.
  func lock() { if talk != .idle { handsFree = true } }

  /// The finger left the button.
  func release() { if !handsFree { finish() } }

  /// The talk is over; what was said last is still sent.
  func finish() {
    switch talk {
    case .idle: return
    case .opening: session?.send("talk.stop")
    case .live: sender?.finish()
    }
    closeTalk()
  }

  private func closeTalk() {
    guard talk != .idle else { return }
    talkTurn += 1
    talk = .idle
    talkStream = 0
    handsFree = false
    level = 0
    closedAt = session?.now ?? 0
    ticket?.cancel()
    ticket = nil
    sender = nil
    run()
  }

  private func tellVolume() {
    // A slider moves many times a second; the car is told where it is now and then, and where it ends.
    guard ticketVolume == nil else { return }
    ticketVolume = session?.services.timers.after(0.15) { [weak self] in
      guard let self else { return }
      self.ticketVolume = nil
      if self.talk.isLive { self.session?.send("talk.set", ["volume": self.volume]) }
    }
  }
  @ObservationIgnored private var ticketVolume: Ticket?

  // MARK: listening

  func listen(_ on: Bool) {
    guard on else {
      if listen != .idle { session?.send("listen.stop") }
      return closeListen()
    }
    guard listen == .idle, let session, session.can("listen"), sound() != nil else { return }
    listenProblem = ""
    listen = .opening
    listenTurn += 1
    let mine = listenTurn
    ear.open()
    session.ask("listen.start") { [weak self] result in
      guard let self, self.listenTurn == mine, self.listen == .opening else {
        if case .success = result { self?.session?.send("listen.stop") }
        return
      }
      switch result {
      case .success(let row):
        self.listenStream = row.int("stream")
        self.ear.expect(self.listenStream)
        self.player = VoicePlayer(
          self.ear, level: { [weak self] now in MainThread.run { if self?.listen.isLive == true { self?.heard = now } } })
        self.listen = .live(Date())
        self.run()
      case .failure(let error):
        // It may open all the same, for nobody.
        if error.code == "timeout" { self.session?.send("listen.stop") }
        self.closeListen()
        self.listenProblem = VoiceWords.refused(error, talking: false)
      }
    }
  }

  private func closeListen() {
    guard listen != .idle else { return }
    listenTurn += 1
    listen = .idle
    listenStream = 0
    heard = 0
    player = nil
    ear.close()
    run()
  }

  private func run() {
    let sender = sender, player = player
    audio?.run(microphone: sender.map { s in { s.feed($0) } }, speaker: player.map { p in { p.render($0) } })
  }

  // MARK: ends that nobody here asked for

  /// Everything off, now: the page was left, a call came, the sound was taken.
  func stop(because why: String = "") {
    let (talked, listened, live) = (talk != .idle, listen != .idle, talk.isLive)
    talkTurn += 1
    finish()
    if live { session?.send("talk.stop") }
    if listened { listen(false) }
    if talked { talkProblem = why } else if listened { listenProblem = why }
  }

  func forgive() {
    if !talkProblem.isEmpty { talkProblem = "" }
    if !listenProblem.isEmpty { listenProblem = "" }
  }

  /// `talk.ended` and `listen.ended`.
  func event(_ row: Row) {
    let reason = row.str("reason"), stream = row.int("stream")
    if row.str("type") == "talk.ended", talk.isLive, stream == talkStream {
      closeTalk()
      talkProblem = VoiceWords.ended(reason, talking: true, unknown: VoiceWords.other)
    } else if row.str("type") == "listen.ended", listen.isLive, stream == listenStream {
      closeListen()
      listenProblem = VoiceWords.ended(reason, talking: false, unknown: VoiceWords.other)
    }
  }

  /// The owner moved a switch in the car.
  func allowedChanged() {
    guard let session else { return }
    if !session.can("talk"), talk != .idle {
      closeTalk()
      talkProblem = VoiceWords.ended("off", talking: true)
    }
    if !session.can("listen"), listen != .idle {
      closeListen()
      listenProblem = VoiceWords.ended("off", talking: false)
    }
  }

  /// The link is gone.
  func end() {
    let (talked, listened) = (talk != .idle, listen != .idle)
    talkTurn += 1
    closeTalk()
    closeListen()
    if talked { talkProblem = VoiceWords.lost } else if listened { listenProblem = VoiceWords.lost }
  }
}

/// Every refusal and every end in a plain sentence, with what to do.
enum VoiceWords {
  static let noMicrophone = "This app may not use the microphone. Allow it in the system's Settings, under Diaa Remote."
  static let closing = "The car's speaker is still closing. Try again in a few seconds."
  static let lost = "The connection to the car ended. It starts again when the car is back on Wi-Fi."
  static let other = "The car ended it. Try again."
  static let taken = "A call or another app took the sound. Start again when it is over."
  static let noSound = "This phone's sound did not start. Close other apps that use it, then try again."

  static func refused(_ error: RemoteError, talking: Bool) -> String {
    switch error.code {
    case "busy":
      return talking
        ? "Somebody else is talking through the car. Try again when they are done."
        : "Somebody else is listening already. Try again when they are done."
    case "unavailable": return "This works over Wi-Fi only. Join the car's network."
    case "invalid_request", "bad_request", "unknown_type":
      return "The car did not understand this. Update DiaaTool in the car and this app."
    case "rate_limited": return "That was too often in a short time. Wait a few seconds."
    case "no_stream": return "The talk had already ended. Hold the button again."
    case "timeout": return "The car did not answer in time. Try again."
    case Session.gone: return lost
    default: return ended(error.code, talking: talking, unknown: error.message.isEmpty ? other : error.message)
    }
  }

  /// Nothing to say when it ended as the person here wanted.
  static func ended(_ reason: String, talking: Bool, unknown: String = "") -> String {
    switch reason {
    case "stopped", "finished": return ""
    case "silence": return "No voice reached the car for a second, so it closed the speaker. Go closer to its Wi-Fi."
    case "limit": return talking ? "A talk lasts 5 minutes at most. Hold the button to go on." : "Listening lasts 10 minutes at most. Switch it on again to go on."
    case "off": return (talking ? "Talk" : "Listen") + " is switched off in the car. Turn it on in DiaaTool's Remote tab."
    case "call": return "The car is in a phone call. Try again after it."
    case "sleep_mode": return "The car is in sleep mode. End sleep mode in the car first."
    case "not_parked": return "Outside works only in P. Park the car, or choose Inside."
    case "helper":
      return "The car's " + (talking ? "speaker" : "microphone") + " did not open. Check on DiaaTool's Overview that its service runs."
    case "no_sign": return "The car could not show its sign, and nobody is listened to without it. Let DiaaTool show over other apps."
    case "car": return "Somebody in the car pressed Stop."
    default: return unknown
    }
  }
}
