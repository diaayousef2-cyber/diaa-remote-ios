import AVFoundation
import Foundation

/// This phone's microphone and speaker, open only while somebody talks or listens. The engine is made
/// anew for each and thrown away with the audio session; nothing is written anywhere.
final class PhoneVoice: VoiceAudio {
  var stopped: ((String) -> Void)?
  var volume = 0.8 {
    didSet {
      let now = Float(volume)
      queue.async { [weak self] in self?.engine?.mainMixerNode.outputVolume = now }
    }
  }

  private let queue = DispatchQueue(label: "com.diaa.remote.voice", qos: .userInteractive)
  // On the queue.
  private var engine: AVAudioEngine?
  private var microphone: (([Int16]) -> Void)?
  private var speaker: ((UnsafeMutableBufferPointer<Float>) -> Void)?
  private var converter: AVAudioConverter?
  private var restarts = 0
  private var active = false
  private var observers = [NSObjectProtocol]()

  private static let voice = AVAudioFormat(
    commonFormat: .pcmFormatInt16, sampleRate: Double(VoicePiece.rate), channels: 1, interleaved: true)!
  private static let heard = AVAudioFormat(
    commonFormat: .pcmFormatFloat32, sampleRate: Double(VoicePiece.rate), channels: 1, interleaved: false)!

  init() {
    let center = NotificationCenter.default
    observers = [
      center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] note in
        let kind = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        if kind == AVAudioSession.InterruptionType.began.rawValue { self?.lose(VoiceWords.taken) }
      },
      center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil) { [weak self] _ in
        self?.lose(VoiceWords.taken)
      },
      // Another route (a headset came or went): once more with what is there now.
      center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil) { [weak self] note in
        let changed = note.object as? AVAudioEngine
        self?.queue.async { [weak self] in
          guard let self, let engine = self.engine, changed === engine, !engine.isRunning else { return }
          self.restarts += 1
          guard self.restarts <= 4 else { return self.fail(VoiceWords.noSound) }
          self.start()
        }
      },
    ]
  }

  deinit { observers.forEach(NotificationCenter.default.removeObserver) }

  var mayRecord: Bool? {
    switch AVAudioApplication.shared.recordPermission {
    case .granted: return true
    case .denied: return false
    default: return nil
    }
  }

  func ask(_ answer: @escaping (Bool) -> Void) {
    AVAudioApplication.requestRecordPermission { may in MainThread.run { answer(may) } }
  }

  func run(microphone: (([Int16]) -> Void)?, speaker: ((UnsafeMutableBufferPointer<Float>) -> Void)?) {
    queue.async { [weak self] in
      guard let self else { return }
      self.microphone = microphone
      self.speaker = speaker
      self.restarts = 0
      self.start()
    }
  }

  private func lose(_ why: String) {
    queue.async { [weak self] in
      guard let self, self.engine != nil else { return }
      self.fail(why)
    }
  }

  private func fail(_ why: String) {
    microphone = nil
    speaker = nil
    close()
    MainThread.run { [weak self] in self?.stopped?(why) }
  }

  private func close() {
    engine?.stop()
    engine = nil
    converter = nil
    guard active, microphone == nil, speaker == nil else { return }
    active = false
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }

  private func start() {
    close()
    guard microphone != nil || speaker != nil else { return }
    do { try open() } catch { fail(VoiceWords.noSound) }
  }

  private func open() throws {
    let session = AVAudioSession.sharedInstance()
    if microphone != nil {
      // The system's own voice processing takes the car's sound out of what the microphone hears.
      try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
      try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
    } else {
      try session.setCategory(.playback, mode: .spokenAudio)
    }
    try? session.setPreferredIOBufferDuration(0.01)
    try session.setActive(true)
    active = true

    let engine = AVAudioEngine()
    if microphone != nil {
      let input = engine.inputNode
      try input.setVoiceProcessingEnabled(true)
      let format = input.outputFormat(forBus: 0)
      guard format.sampleRate > 0, format.channelCount > 0,
        let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false)
      else { throw CocoaError(.featureUnsupported) }
      converter = AVAudioConverter(from: mono, to: Self.voice)
      let sink = AVAudioSinkNode { [weak self] _, frames, list in
        // The first channel is the processed voice, whatever else the hardware adds.
        guard let data = list.pointee.mBuffers.mData, frames > 0 else { return noErr }
        let sound = [Float](UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: Int(frames)))
        self?.queue.async { [weak self] in self?.heard(sound, mono) }
        return noErr
      }
      engine.attach(sink)
      engine.connect(input, to: sink, format: format)
    }
    if let speaker {
      let source = AVAudioSourceNode(format: Self.heard) { _, _, frames, list in
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        guard let data = buffers.first?.mData else { return noErr }
        speaker(UnsafeMutableBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: Int(frames)))
        return noErr
      }
      engine.attach(source)
      engine.connect(source, to: engine.mainMixerNode, format: Self.heard)
    }
    engine.mainMixerNode.outputVolume = Float(volume)
    self.engine = engine
    engine.prepare()
    try engine.start()
  }

  private func heard(_ sound: [Float], _ format: AVAudioFormat) {
    guard let converter, let microphone, converter.inputFormat == format,
      let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.count)),
      let output = AVAudioPCMBuffer(
        pcmFormat: Self.voice, frameCapacity: AVAudioFrameCount(Double(sound.count) * Self.voice.sampleRate / format.sampleRate) + 32)
    else { return }
    input.frameLength = AVAudioFrameCount(sound.count)
    sound.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: sound.count) }
    var given = false
    var problem: NSError?
    converter.convert(to: output, error: &problem) { _, status in
      status.pointee = given ? .noDataNow : .haveData
      defer { given = true }
      return given ? nil : input
    }
    guard problem == nil, output.frameLength > 0, let samples = output.int16ChannelData else { return }
    microphone([Int16](UnsafeBufferPointer(start: samples[0], count: Int(output.frameLength))))
  }
}
