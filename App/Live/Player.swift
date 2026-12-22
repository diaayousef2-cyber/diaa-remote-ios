import AVFoundation
import Observation
import UIKit
import VideoToolbox

/// Whatever currently shows the picture. The newest host that is still on screen has the layer.
@MainActor protocol PlayerHost: AnyObject {
  var hostLayer: CALayer { get }
  func layoutPlayer()
}

/// What the views need to know about the picture; main thread only, changes rarely.
@Observable final class Picture {
  fileprivate(set) var aspect: CGFloat = 16 / 9
  fileprivate(set) var showing = false
}

/// Plays Annex B H.264/H.265 with the hardware decoder, always the newest frame.
/// `configure`, `feed` and `clear` come from the link's queue, everything else from the main thread.
final class Player: VideoSink {
  let layer = AVSampleBufferDisplayLayer()
  let picture = Picture()
  /// Asked (at most every 0.7 s, on the main thread) when decoding needs a new key frame.
  var onLost: (() -> Void)?

  private struct WeakHost { weak var host: PlayerHost? }
  private struct Unit {
    let start: Int
    let count: Int
  }

  private let renderer: AVSampleBufferVideoRenderer
  private let lock = NSLock()
  private var hosts = [WeakHost]()
  private var hevc = false
  private var waiting = true
  private var flushed = false
  private var sets = [Int: Data]()
  private var format: CMVideoFormatDescription?
  private var asked = -TimeInterval.infinity
  private var epoch = 0
  private var units = [Unit]()

  init() {
    renderer = layer.sampleBufferRenderer
    layer.videoGravity = .resizeAspect
    layer.preventsDisplaySleepDuringVideoPlayback = false
  }

  // MARK: Hosts (main thread)

  @MainActor func attach(_ host: PlayerHost) {
    hosts.removeAll { $0.host == nil || $0.host === host }
    hosts.append(WeakHost(host: host))
    place()
  }

  @MainActor func detach(_ host: PlayerHost) {
    hosts.removeAll { $0.host == nil || $0.host === host }
    if layer.superlayer === host.hostLayer { layer.removeFromSuperlayer() }
    place()
  }

  @MainActor private func place() {
    guard let host = hosts.last?.host, layer.superlayer !== host.hostLayer else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    host.hostLayer.insertSublayer(layer, at: 0)
    CATransaction.commit()
    host.layoutPlayer()
  }

  /// The frame on screen, when the system can give it back.
  func snapshot() -> UIImage? {
    guard picture.showing else { return nil }
    guard #available(iOS 17.4, *), let buffer = renderer.displayedPixelBuffer() else {
      return nil
    }
    var image: CGImage?
    buffer.withUnsafeBuffer { _ = VTCreateCGImageFromCVPixelBuffer($0, options: nil, imageOut: &image) }
    return image.map { UIImage(cgImage: $0) }
  }

  // MARK: VideoSink (link queue)

  func configure(hevc: Bool) {
    lock.withLock {
      self.hevc = hevc
      reset(hide: false)
    }
  }

  func clear() {
    lock.withLock { reset(hide: true) }
    renderer.flush(removingDisplayedImage: true, completionHandler: nil)
  }

  /// A new format keeps the old picture until its first frame; the end of a stream removes it.
  private func reset(hide: Bool) {
    sets.removeAll()
    format = nil
    waiting = true
    flushed = false
    asked = -.infinity
    epoch += 1
    guard hide else { return }
    let now = epoch
    DispatchQueue.main.async { [weak self] in
      guard let self, self.lock.withLock({ self.epoch }) == now else { return }
      if self.picture.showing { self.picture.showing = false }
    }
  }

  func feed(_ annexB: Data, key: Bool, config: Bool) {
    lock.withLock {
      annexB.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in decode(bytes, key: key) }
    }
  }

  private func decode(_ bytes: UnsafeRawBufferPointer, key flagged: Bool) {
    split(bytes)
    var key = flagged
    var hasSlice = false
    var size = 0
    var kept = 0
    for i in units.indices {
      let unit = units[i]
      let first = bytes[unit.start]
      let kind = hevc ? Int((first >> 1) & 63) : Int(first & 31)
      let isSet = hevc ? (32...34).contains(kind) : (kind == 7 || kind == 8)
      if isSet {
        store(UnsafeRawBufferPointer(rebasing: bytes[unit.start..<(unit.start + unit.count)]), kind)
        continue
      }
      if hevc ? kind <= 31 : (1...5).contains(kind) { hasSlice = true }
      if hevc ? (16...21).contains(kind) : kind == 5 { key = true }
      units[kept] = unit
      kept += 1
      size += unit.count + 4
    }
    guard hasSlice else { return }
    if renderer.status == .failed || renderer.requiresFlushToResumeDecoding { lost(ask: !key) }
    if waiting && !key {
      lost(ask: true)
      return
    }
    if format == nil { format = describe() }
    guard let format, renderer.isReadyForMoreMediaData,
      let sample = sample(bytes, units: units[0..<kept], size: size, format: format)
    else {
      lost(ask: true)
      return
    }
    let first = waiting
    waiting = false
    flushed = false
    renderer.enqueue(sample)
    if first { announce(format) }
  }

  /// Finds the units between the 00 00 01 marks in one pass, without copying.
  private func split(_ bytes: UnsafeRawBufferPointer) {
    units.removeAll(keepingCapacity: true)
    guard bytes.count > 4, let base = bytes.bindMemory(to: UInt8.self).baseAddress else { return }
    let count = bytes.count
    var start = -1
    var i = 0
    func close(_ end: Int) {
      guard start >= 0 else { return }
      var last = end
      while last > start && base[last - 1] == 0 { last -= 1 }
      if last > start { units.append(Unit(start: start, count: last - start)) }
    }
    while i + 2 < count {
      let third = base[i + 2]
      if third > 1 {
        i += 3
      } else if third == 1 {
        if base[i] == 0 && base[i + 1] == 0 {
          close(i)
          start = i + 3
        }
        i += 3
      } else {
        i += 1
      }
    }
    close(count)
  }

  private func store(_ bytes: UnsafeRawBufferPointer, _ kind: Int) {
    guard bytes.count <= 65536 else { return }
    let new = Data(bytes)
    guard sets[kind] != new else { return }
    sets[kind] = new
    format = nil
    waiting = true
  }

  private func sample(
    _ bytes: UnsafeRawBufferPointer, units: ArraySlice<Unit>, size: Int,
    format: CMVideoFormatDescription
  ) -> CMSampleBuffer? {
    var made: CMBlockBuffer?
    let status = CMBlockBufferCreateWithMemoryBlock(
      allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: size,
      blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
      dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &made)
    guard status == noErr, let block = made else { return nil }
    var pointer: UnsafeMutablePointer<CChar>?
    let got = CMBlockBufferGetDataPointer(
      block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: nil, dataPointerOut: &pointer)
    guard got == noErr, let pointer, let source = bytes.baseAddress else { return nil }
    let target = UnsafeMutableRawPointer(pointer)
    var at = 0
    for unit in units {
      var length = UInt32(unit.count).bigEndian
      memcpy(target + at, &length, 4)
      memcpy(target + at + 4, source + unit.start, unit.count)
      at += unit.count + 4
    }
    var timing = CMSampleTimingInfo(
      duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
      decodeTimeStamp: .invalid)
    var length = size
    var out: CMSampleBuffer?
    let ready = CMSampleBufferCreateReady(
      allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: 1,
      sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1,
      sampleSizeArray: &length, sampleBufferOut: &out)
    guard ready == noErr, let buffer = out else { return nil }
    let all = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: true)
    if let entries = all as? [NSMutableDictionary] {
      entries.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
    }
    return buffer
  }

  private func describe() -> CMVideoFormatDescription? {
    let ids = hevc ? [32, 33, 34] : [7, 8]
    let blocks: [NSData] = ids.compactMap { id in sets[id].map { $0 as NSData } }
    guard blocks.count == ids.count else { return nil }
    return withExtendedLifetime(blocks) { () -> CMVideoFormatDescription? in
      let pointers = blocks.map { $0.bytes.assumingMemoryBound(to: UInt8.self) }
      let sizes = blocks.map { $0.length }
      var made: CMFormatDescription?
      let status: OSStatus
      if hevc {
        status = CMVideoFormatDescriptionCreateFromHEVCParameterSets(
          allocator: nil, parameterSetCount: pointers.count, parameterSetPointers: pointers,
          parameterSetSizes: sizes, nalUnitHeaderLength: 4, extensions: nil,
          formatDescriptionOut: &made)
      } else {
        status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
          allocator: nil, parameterSetCount: pointers.count, parameterSetPointers: pointers,
          parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &made)
      }
      return status == noErr ? made : nil
    }
  }

  /// Everything up to the next key frame is useless; the last picture stays on screen.
  private func lost(ask: Bool) {
    if !flushed {
      renderer.flush()
      flushed = true
    }
    waiting = true
    guard ask else { return }
    let now = ProcessInfo.processInfo.systemUptime
    guard now - asked > 0.7 else { return }
    asked = now
    DispatchQueue.main.async { [weak self] in self?.onLost?() }
  }

  private func announce(_ format: CMVideoFormatDescription) {
    let size = CMVideoFormatDescriptionGetPresentationDimensions(
      format, usePixelAspectRatio: true, useCleanAperture: true)
    let aspect: CGFloat = size.width > 0 && size.height > 0 ? size.width / size.height : 16 / 9
    let now = epoch
    DispatchQueue.main.async { [weak self] in
      guard let self, self.lock.withLock({ self.epoch }) == now else { return }
      if self.picture.aspect != aspect {
        self.picture.aspect = aspect
        self.hosts.last?.host?.layoutPlayer()
      }
      if !self.picture.showing { self.picture.showing = true }
    }
  }
}
