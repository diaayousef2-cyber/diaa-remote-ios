import Foundation

private func bytes(_ text: String) -> [UInt8] { [UInt8](Data(base64Encoded: text)!) }
private func samples(_ text: String) -> [Int16] {
  let raw = bytes(text)
  return stride(from: 0, to: raw.count, by: 2).map { Int16(bitPattern: UInt16(raw[$0]) | UInt16(raw[$0 + 1]) << 8) }
}

func voiceTests() {
  codecVectors()
  bufferFuzz()
  sending()
  talking()
  listening()
}

/// The car's own vectors: the same bits on both sides.
private func codecVectors() {
  let file = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "Tests/Vectors/voice.json"))) as! [String: Any]
  for one in file["cases"] as! [[String: Any]] {
    let pcm = samples(one["pcm"] as! String), pieces = (one["pieces"] as! [String]).map(bytes)
    var encoder = VoiceEncoder()
    for (i, piece) in pieces.enumerated() {
      let part = pcm[(i * VoicePiece.samples)..<((i + 1) * VoicePiece.samples)]
      equal(encoder.encode(part, flags: i == pieces.count - 1 ? VoicePiece.last : 0), piece)
      equal(VoicePiece.decode(piece), samples((one["decoded"] as! [String])[i]))
    }
    if let whole = one["frame"] as? String {
      let frame = Frame.voice(513, 65535, pieces[0])
      check([UInt8](frame) == bytes(whole) || [UInt8](frame.dropFirst(4)) == bytes(whole), one["name"] as! String)
      var framer = Framer(), heard = 0
      // In whatever parts it arrives.
      for byte in frame {
        try! framer.read(Data([byte])) {
          guard case .voice(513, 65535, pieces[0]) = $0 else { return check(false) }
          heard += 1
        }
      }
      equal(heard, 1)
    }
  }
  for one in file["buffer"] as! [[String: Any]] {
    var buffer = VoiceBuffer()
    for step in (one["steps"] as! String).split(separator: " ").map(String.init) {
      let what = "\(one["name"]!): \(step)"
      if step == "=-" { check(buffer.take() == nil, what); continue }
      let number = Int(step.dropFirst().trimmingCharacters(in: CharacterSet(charactersIn: "!L")))!
      // The number is in the sound, to know the piece again.
      var piece = [UInt8](repeating: 0, count: VoicePiece.size)
      piece[0] = UInt8(number >> 8)
      piece[1] = UInt8(number & 255)
      if step.hasSuffix("L") { piece[3] = VoicePiece.last }
      if step.hasPrefix("+") { check(buffer.add(number, piece) != step.hasSuffix("!"), what) } else {
        check(buffer.take() == VoicePiece.decode(piece), what)
      }
    }
  }
  check(VoicePiece.decode([]) == nil && VoicePiece.decode([UInt8](repeating: 89, count: 164)) == nil)
}

/// Whatever the network does: never more than 200 ms held, never backwards, never a crash.
private func bufferFuzz() {
  var dice = Dice(state: 41)
  for round in 0..<300 {
    var buffer = VoiceBuffer(), at = Int.random(in: 0...65535, using: &dice)
    for _ in 0..<400 {
      if Int.random(in: 0..<10, using: &dice) < 5 {
        let jump = round % 3 == 0 ? Int.random(in: -40...40, using: &dice) : Int.random(in: -3...3, using: &dice)
        if Int.random(in: 0..<200, using: &dice) == 0 { at = Int.random(in: 0...65535, using: &dice) }
        var piece = [UInt8](repeating: 0, count: Int.random(in: 0..<40, using: &dice) == 0 ? 7 : VoicePiece.size)
        for i in piece.indices { piece[i] = UInt8.random(in: 0...255, using: &dice) }
        if piece.count > 3 { piece[3] = Int.random(in: 0..<600, using: &dice) == 0 ? 1 : 0 }
        _ = buffer.add(at + jump, piece)
        at += 1
      } else {
        _ = buffer.take()
      }
      check((0...VoiceBuffer.most).contains(buffer.count))
    }
  }
  // A steady stream comes out whole and in order, 60 ms behind.
  var buffer = VoiceBuffer(), out = [Int]()
  for number in 65_500..<65_700 {
    var piece = [UInt8](repeating: 0, count: VoicePiece.size)
    piece[0] = UInt8((number >> 8) & 255)
    piece[1] = UInt8(number & 255)
    check(buffer.add(number, piece))
    if let sound = buffer.take() { out.append(Int(UInt16(bitPattern: sound[0]))) }
  }
  equal(out.count, 198)
  // Every predictor reads itself back, to within the smallest step.
  check(zip(out, 65_500...).allSatisfy { abs(Int(Int16(truncatingIfNeeded: $0 - $1))) <= 1 })
}

private func sending() {
  var pieces = [(Int, [UInt8])]()
  let sender = VoiceSender(send: { pieces.append(($0, $1)) }, level: { check((0...1).contains($0)) })
  check(sender.silence())
  equal(pieces[0].1, [UInt8](repeating: 0, count: VoicePiece.size))
  sender.feed([Int16](repeating: 900, count: 100))
  check(!sender.silence())
  equal(pieces.count, 1)
  sender.feed([Int16](repeating: 900, count: 700))
  equal(pieces.map(\.0), [0, 1, 2])
  sender.finish()
  sender.finish()
  sender.feed([Int16](repeating: 900, count: 700))
  equal(pieces.map(\.0), [0, 1, 2, 3])
  check(VoicePiece.isLast(pieces[3].1) && !VoicePiece.isLast(pieces[2].1))
  equal(VoiceLevel.of([0, 0, 0]), 0)
  equal(VoiceLevel.of([Int16](repeating: 32767, count: 9)[...]), 1)
  // The speaker takes any number of samples at a time.
  let ear = VoiceEar()
  ear.open()
  for number in 0..<6 { ear.hear(4, number, pieces[1].1) }
  let player = VoicePlayer(ear, level: { _ in })
  var loud = 0
  for count in [1, 319, 512, 7, 1000] {
    var out = [Float](repeating: 9, count: count)
    out.withUnsafeMutableBufferPointer { player.render($0) }
    check(out.allSatisfy { abs($0) <= 1 })
    loud += out.filter { $0 != 0 }.count
  }
  check(loud > 1000)
}

private func talking() {
  let (world, session, link) = connected(.wifi)
  let voice = session.voice, sound = world.sound
  func pass(_ seconds: Double = 0.05) { world.timers.pass(seconds) }
  func answer(_ type: String, _ row: Row) { link.say(row.merging(["type": "result", "re": link.last(type)["id"]!]) { $1 }) }
  world.hold = ["talk.start", "listen.start"]
  // Nothing is captured before the car's speaker is open.
  voice.press()
  equal(voice.talk, .opening)
  equal(link.last("talk.start").str("target"), "outside")
  check(sound.microphone == nil)
  pass(5)
  answer("talk.start", ["stream": 3])
  check(voice.talk.isLive && sound.microphone != nil)
  equal(link.voice.count, 1)
  pass(0.6)
  check(link.voice.count > 1)
  sound.microphone?([Int16](repeating: 500, count: 640))
  let sent = link.voice.count
  pass(2)
  equal(link.voice.count, sent)
  voice.volume = 20
  voice.volume = 30
  pass(0.3)
  equal(link.all("talk.set").map { $0.int("volume") }, [30])
  voice.release()
  equal(voice.talk, .idle)
  check(sound.microphone == nil && VoicePiece.isLast(link.voice.last!.piece))
  check(link.voice.allSatisfy { $0.stream == 3 } && link.voice.enumerated().allSatisfy { $0.offset == $0.element.number })
  equal(link.all("talk.stop").count, 0)
  // The end of that talk comes later and is nobody's problem.
  link.say(["type": "talk.ended", "stream": 3, "reason": "finished"])
  equal(voice.talkProblem, "")
  // Let go before the answer: cancelled, and a speaker that opens all the same is closed.
  voice.press()
  voice.release()
  equal(voice.talk, .idle)
  equal(link.all("talk.stop").count, 1)
  answer("talk.start", ["stream": 4])
  equal(link.all("talk.stop").count, 2)
  check(voice.talk == .idle && sound.microphone == nil)
  // Again at once: the speaker is still closing.
  voice.press()
  link.say(["type": "error", "re": link.last("talk.start")["id"]!, "code": "busy", "message": "busy"])
  equal(voice.talkProblem, VoiceWords.closing)
  // Hands-free outlasts the finger; the car ends it.
  voice.press()
  voice.lock()
  voice.release()
  answer("talk.start", ["stream": 5])
  voice.release()
  check(voice.talk.isLive && voice.handsFree)
  link.say(["type": "talk.ended", "stream": 4, "reason": "limit"])
  check(voice.talk.isLive)
  link.say(["type": "talk.ended", "stream": 5, "reason": "not_parked"])
  check(voice.talk == .idle && sound.microphone == nil && voice.talkProblem.contains("only in P"))
  // The owner turns it off while somebody talks.
  voice.press()
  answer("talk.start", ["stream": 6])
  link.say(["type": "allows.changed", "allows": ["controls", "listen"]])
  check(voice.talk == .idle && !session.can("talk") && session.can("listen") && sound.microphone == nil)
  voice.press()
  equal(voice.talk, .idle)
  link.say(["type": "allows.changed", "allows": ["controls", "listen", "talk"]])
  // The microphone is asked for at the first use; the question took the finger away.
  sound.mayRecord = nil
  voice.press()
  equal(voice.talk, .idle)
  sound.mayRecord = true
  sound.asked?(true)
  equal(voice.talk, .idle)
  // Allowed only after the page was left: nothing opens for nobody.
  sound.mayRecord = nil
  voice.press(handsFree: true)
  voice.stop()
  let starts = link.all("talk.start").count
  sound.asked?(true)
  check(voice.talk == .idle && link.all("talk.start").count == starts)
  sound.mayRecord = false
  voice.press()
  equal(voice.talkProblem, VoiceWords.noMicrophone)
  sound.mayRecord = true
  // A call takes the sound; then the link goes.
  voice.press(handsFree: true)
  answer("talk.start", ["stream": 7])
  let stops = link.all("talk.stop").count
  sound.stopped?(VoiceWords.taken)
  check(voice.talk == .idle && voice.talkProblem == VoiceWords.taken && link.all("talk.stop").count == stops + 1)
  voice.press()
  answer("talk.start", ["stream": 8])
  session.foreground(false)
  check(voice.talk == .idle && sound.microphone == nil && link.closed)
  for reason in ["stopped", "finished"] { equal(VoiceWords.ended(reason, talking: true), "") }
  for reason in ["silence", "limit", "off", "call", "sleep_mode", "not_parked", "helper", "no_sign", "car"] {
    check(!VoiceWords.ended(reason, talking: true).isEmpty && !VoiceWords.ended(reason, talking: false).isEmpty, reason)
  }
}

private func listening() {
  let (world, session, link) = connected(.wifi)
  let voice = session.voice, sound = world.sound
  world.hold = ["talk.start", "listen.start"]
  let piece = VoiceEncoder.of([Int16](repeating: 4000, count: 320))
  voice.listen(true)
  equal(voice.listen, .opening)
  // The first pieces come before the answer.
  for number in 0..<4 { link.ear?.hear(2, number, piece) }
  link.say(["type": "result", "re": link.last("listen.start")["id"]!, "stream": 2])
  check(voice.listen.isLive && sound.speaker != nil && sound.microphone == nil)
  var out = [Float](repeating: 0, count: 640)
  out.withUnsafeMutableBufferPointer { sound.speaker?($0) }
  check(out.contains { $0 != 0 })
  voice.listen(false)
  check(voice.listen == .idle && sound.speaker == nil && link.all("listen.stop").count == 1)
  // Pieces still on their way are not heard any more.
  link.ear?.hear(2, 5, piece)
  check(voice.ear.take() == nil)
  voice.listen(true)
  link.say(["type": "error", "re": link.last("listen.start")["id"]!, "code": "no_sign", "message": "x"])
  check(voice.listen == .idle && voice.listenProblem.contains("sign"))
  // No answer: the car may open its microphone all the same, and is told not to.
  let quiet = link.all("listen.stop").count
  voice.listen(true)
  world.timers.pass(5)
  link.say(["type": "values", "values": [Row]()])
  world.timers.pass(11)
  check(voice.listen == .idle && link.all("listen.stop").count == quiet + 1)
  voice.listen(true)
  link.say(["type": "result", "re": link.last("listen.start")["id"]!, "stream": 3])
  link.say(["type": "listen.ended", "stream": 3, "reason": "car"])
  check(voice.listen == .idle && sound.speaker == nil && !voice.listenProblem.isEmpty)
  voice.listen(true)
  link.say(["type": "result", "re": link.last("listen.start")["id"]!, "stream": 4])
  link.fail()
  check(voice.listen == .idle && sound.speaker == nil)
  equal(voice.listenProblem, VoiceWords.lost)
  session.disconnect()
}

private extension VoiceEncoder {
  static func of(_ pcm: [Int16]) -> [UInt8] {
    var encoder = VoiceEncoder()
    return encoder.encode(pcm[...])
  }
}
