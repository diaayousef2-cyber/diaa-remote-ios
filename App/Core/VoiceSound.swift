import Foundation

/// Voice from the car: what the link's queue hears and the speaker's thread takes. Nothing is kept
/// longer than the jitter buffer holds it.
final class VoiceEar: @unchecked Sendable {
  private let lock = NSLock()
  private var buffer: VoiceBuffer?
  /// Whose pieces are in the buffer. The first ones may come before the car's answer names the stream.
  private var stream: Int?

  func open() { locked { (buffer, stream) = (VoiceBuffer(), nil) } }
  func close() { locked { (buffer, stream) = (nil, nil) } }

  func expect(_ wanted: Int) {
    locked {
      if stream != wanted, buffer != nil { buffer = VoiceBuffer() }
      stream = wanted
    }
  }

  func hear(_ from: Int, _ number: Int, _ piece: [UInt8]) {
    locked {
      if stream == nil { stream = from }
      if stream == from { _ = buffer?.add(number, piece) }
    }
  }

  func take() -> [Int16]? { locked { buffer?.take() } }

  private func locked<T>(_ work: () -> T) -> T {
    lock.lock()
    defer { lock.unlock() }
    return work()
  }
}

enum VoiceLevel {
  /// How loud it is to an ear, 0 to 1: from a quiet room (−50 dB) to a raised voice (−10 dB).
  static func of(_ pcm: ArraySlice<Int16>) -> Double {
    guard !pcm.isEmpty else { return 0 }
    let power = pcm.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(pcm.count) / (32768 * 32768)
    return power <= 0 ? 0 : min(1, max(0, (10 * log10(power) + 50) / 40))
  }
}

/// The microphone's samples, cut into pieces and sent as they come. Used from the audio's queue and
/// ended from the main thread.
final class VoiceSender: @unchecked Sendable {
  private let lock = NSLock()
  private var encoder = VoiceEncoder()
  private var waiting = [Int16]()
  private var number = 0
  private var ended = false
  private var fed = false
  private let send: (Int, [UInt8]) -> Void
  private let level: (Double) -> Void

  init(send: @escaping (Int, [UInt8]) -> Void, level: @escaping (Double) -> Void) {
    self.send = send
    self.level = level
  }

  func feed(_ pcm: [Int16]) {
    lock.lock()
    defer { lock.unlock() }
    guard !ended else { return }
    fed = true
    waiting += pcm
    var from = 0
    while waiting.count - from >= VoicePiece.samples {
      let piece = waiting[from..<(from + VoicePiece.samples)]
      post(encoder.encode(piece))
      if number % 3 == 0 { level(VoiceLevel.of(piece)) }
      from += VoicePiece.samples
    }
    waiting.removeFirst(from)
  }

  /// Keeps the talk alive while the microphone still starts. False once it speaks for itself.
  func silence() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard !ended, !fed else { return false }
    post([UInt8](repeating: 0, count: VoicePiece.size))
    return true
  }

  /// The rest of what was said, marked as the end; the car plays it and closes the speaker by itself.
  func finish() {
    lock.lock()
    defer { lock.unlock() }
    guard !ended else { return }
    ended = true
    post(encoder.encode(waiting[...], flags: VoicePiece.last))
    waiting = []
  }

  private func post(_ piece: [UInt8]) {
    send(number, piece)
    number = (number + 1) & 0xffff
  }
}

/// Pieces of 20 ms as the speaker wants them: any number of samples at a time. Only its thread uses it.
final class VoicePlayer: @unchecked Sendable {
  private let ear: VoiceEar
  private let level: (Double) -> Void
  private var rest: ArraySlice<Int16> = []
  private var turn = 0

  init(_ ear: VoiceEar, level: @escaping (Double) -> Void) {
    self.ear = ear
    self.level = level
  }

  func render(_ out: UnsafeMutableBufferPointer<Float>) {
    var at = 0
    while at < out.count {
      if rest.isEmpty {
        let piece = ear.take() ?? [Int16](repeating: 0, count: VoicePiece.samples)
        rest = piece[...]
        turn += 1
        if turn % 4 == 0 { level(VoiceLevel.of(rest)) }
      }
      let some = min(rest.count, out.count - at)
      for sample in rest.prefix(some) {
        out[at] = Float(sample) / 32768
        at += 1
      }
      rest = rest.dropFirst(some)
    }
  }
}
