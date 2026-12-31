import Foundation

/// One piece of voice: 20 ms, 16 kHz mono, IMA ADPCM. It carries the decoder's state before its first
/// sample, so each decodes alone: predictor:i16 index:u8 flags:u8 data (160 bytes, low half first).
enum VoicePiece {
  static let rate = 16_000, samples = 320, header = 4, size = 164
  static let last: UInt8 = 1

  static func valid(_ piece: [UInt8]) -> Bool { piece.count == size && piece[2] <= 88 }
  static func isLast(_ piece: [UInt8]) -> Bool { piece[3] & last != 0 }

  /// 320 samples; nil when it is no piece.
  static func decode(_ piece: [UInt8]) -> [Int16]? {
    guard valid(piece) else { return nil }
    var state = State(predictor: Int(Int16(bitPattern: UInt16(piece[0]) << 8 | UInt16(piece[1]))), index: Int(piece[2]))
    var out = [Int16](repeating: 0, count: samples)
    for i in 0..<samples {
      let both = piece[header + i / 2]
      state.follow(i & 1 == 0 ? both & 15 : both >> 4)
      out[i] = Int16(state.predictor)
    }
    return out
  }

  /// What sender and receiver both keep: the last sample and how large the steps are.
  struct State {
    var predictor = 0, index = 0

    mutating func follow(_ code: UInt8) {
      let step = steps[index]
      var change = step >> 3
      if code & 4 != 0 { change += step }
      if code & 2 != 0 { change += step >> 1 }
      if code & 1 != 0 { change += step >> 2 }
      predictor = max(-32768, min(32767, code & 8 != 0 ? predictor - change : predictor + change))
      index = max(0, min(88, index + moves[Int(code & 7)]))
    }
  }

  fileprivate static let moves = [-1, -1, -1, -1, 2, 4, 6, 8]
  fileprivate static let steps = [
    7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107, 118,
    130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060,
    1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132,
    7845, 8630, 9493, 10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767,
  ]
}

/// Encodes piece after piece; its state goes on from one to the next.
struct VoiceEncoder {
  private var state = VoicePiece.State()

  mutating func encode(_ pcm: ArraySlice<Int16>, flags: UInt8 = 0) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: VoicePiece.size)
    let start = UInt16(bitPattern: Int16(state.predictor))
    out[0] = UInt8(start >> 8)
    out[1] = UInt8(start & 255)
    out[2] = UInt8(state.index)
    out[3] = flags
    for (i, sample) in pcm.prefix(VoicePiece.samples).enumerated() {
      let step = VoicePiece.steps[state.index]
      var difference = Int(sample) - state.predictor
      var code: UInt8 = 0
      if difference < 0 {
        code = 8
        difference = -difference
      }
      if difference >= step {
        code |= 4
        difference -= step
      }
      if difference >= step >> 1 {
        code |= 2
        difference -= step >> 1
      }
      if difference >= step >> 2 { code |= 1 }
      state.follow(code)
      out[VoicePiece.header + i / 2] |= i & 1 == 0 ? code : code << 4
    }
    return out
  }
}

/// The receiver's jitter buffer: pieces come in as the network brings them, one goes out every 20 ms.
/// It starts, and starts again after running dry, with 60 ms; never holds more than 200 ms (the oldest
/// goes); and lets go of a piece when more than 60 ms stayed unused for a second. Missing pieces are
/// silence. Not locked: `VoiceEar` is.
struct VoiceBuffer {
  static let start = 3, most = 10
  private static let window = 50

  /// By the low bits of their number; all of them within `most` from `next`.
  private var slots = [[UInt8]?](repeating: nil, count: 16)
  private var next = 0, newest = 0
  private(set) var count = 0
  private var known = false, playing = false, taken = false, lastHeld = false
  private(set) var finished = false
  private var waited = 0, least = most, taken50 = 0

  /// False when it was dropped.
  mutating func add(_ number: Int, _ piece: [UInt8]) -> Bool {
    guard VoicePiece.valid(piece), !finished else { return false }
    let number = number & 0xffff
    if !known {
      known = true
      next = number
      newest = number
    } else if count == 0, !playing, Self.ahead(number, next) >= 0 {
      // What was lost while it ran dry needs no silence of its own.
      next = number
      newest = number
    }
    var distance = Self.ahead(number, next)
    if distance < 0 {
      // Before the first piece was played an earlier one may still come first.
      guard !taken, !playing, count > 0, Self.ahead(newest, number) < Self.most else { return false }
      next = number
      distance = 0
    }
    if distance >= Self.most {
      for gone in 0..<min(slots.count, distance - Self.most + 1) { drop(next + gone) }
      next = (number - (Self.most - 1)) & 0xffff
      if Self.ahead(newest, next) < 0 { newest = next }
    }
    guard slots[number & 15] == nil else { return false }
    slots[number & 15] = piece
    count += 1
    if count == 1 || Self.ahead(number, newest) > 0 { newest = number }
    if VoicePiece.isLast(piece) { lastHeld = true }
    return true
  }

  /// The next 20 ms; nil is silence.
  mutating func take() -> [Int16]? {
    if !playing {
      guard count > 0 else { return nil }
      if Self.ahead(newest, next) < Self.start - 1, !lastHeld {
        waited += 1
        guard waited >= Self.start else { return nil }
      }
      playing = true
      waited = 0
      taken50 = 0
      least = Self.most
    }
    guard count > 0 else {
      playing = false
      return nil
    }
    let piece = slots[next & 15]
    advance()
    taken = true
    if let piece, VoicePiece.isLast(piece) { finished = true }
    least = min(least, count)
    taken50 += 1
    if taken50 >= Self.window {
      if least > Self.start { advance() }
      taken50 = 0
      least = Self.most
    }
    return piece.flatMap(VoicePiece.decode)
  }

  private mutating func advance() {
    drop(next)
    next = (next + 1) & 0xffff
  }

  private mutating func drop(_ number: Int) {
    guard slots[number & 15] != nil else { return }
    slots[number & 15] = nil
    count -= 1
  }

  /// How far `a` is ahead of `b`; the numbers wrap.
  private static func ahead(_ a: Int, _ b: Int) -> Int { Int(Int16(truncatingIfNeeded: a - b)) }
}
