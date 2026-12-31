import Foundation
import Observation

/// What this phone plays on the car's speakers: outside, or inside as a preview. The car says when it is over.
@Observable final class SoundModel {
  /// The sound playing now; "" for none.
  private(set) var playing = ""
  /// In the cabin, where nobody outside hears it.
  private(set) var inside = false
  /// 0 to 100; nil until it was told or chosen: then each sound has the volume set for its kind.
  private(set) var volume: Int?
  /// Why the last one did not play.
  private(set) var problem = ""

  @ObservationIgnored private weak var session: Session?
  /// Tells the answer to this tap from the answer to an earlier one.
  @ObservationIgnored private var turn = 0
  @ObservationIgnored private var chosen = false

  func attach(_ session: Session) { self.session = session }

  func play(_ sound: String, inside: Bool) {
    guard let session, !sound.isEmpty else { return }
    turn += 1
    let mine = turn
    playing = sound
    self.inside = inside
    if !problem.isEmpty { problem = "" }
    var body: Row = ["sound": sound, "place": inside ? "inside" : "outside"]
    if chosen, let volume { body["volume"] = volume }
    session.ask("sounds.play", body) { [weak self] result in
      guard let self, self.turn == mine else { return }
      switch result {
      case .success(let row):
        if let told = row.whole("volume"), (0...100).contains(told) { self.volume = told }
      case .failure(let error):
        self.playing = ""
        self.problem = error.message
      }
    }
  }

  func stop() {
    guard !playing.isEmpty else { return }
    turn += 1
    playing = ""
    session?.ask("sounds.stop") { _ in }
  }

  /// The slider was let go: what plays starts again at this volume.
  func set(volume now: Int) {
    let now = min(100, max(0, now))
    chosen = true
    guard volume != now else { return }
    volume = now
    if !playing.isEmpty { session?.ask("sounds.volume", ["volume": now]) { _ in } }
  }

  func event(_ row: Row) {
    turn += 1
    if !playing.isEmpty { playing = "" }
  }

  func allowedChanged() { if session?.can("sounds") != true { end() } }

  /// The car stops them with the link.
  func end() {
    turn += 1
    if !playing.isEmpty { playing = "" }
  }

  func forgive() { if !problem.isEmpty { problem = "" } }
}
