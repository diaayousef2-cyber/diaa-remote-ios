import Foundation

/// Raw deflate (RFC 1951) undone, for messages whose size is known: small, bounded, no library.
enum Inflate {
  /// The size (varint) then raw deflate, as the car sends long messages.
  static func message(_ body: UnsafeRawBufferPointer, limit: Int) throws -> Row {
    var size = 0, at = 0, shift = 0
    while true {
      guard at < body.count, shift <= 21 else { throw WireError.invalid }
      let byte = Int(body[at])
      at += 1
      size |= (byte & 0x7F) << shift
      if byte & 0x80 == 0 { break }
      shift += 7
    }
    guard size <= limit else { throw WireError.tooLong }
    let packed = try expand(UnsafeRawBufferPointer(rebasing: body[at...]), size: size)
    return try packed.withUnsafeBytes { try Pack.decode($0) }
  }

  /// Exactly `size` bytes, or an error. The caller bounds the size.
  static func expand(_ input: UnsafeRawBufferPointer, size: Int) throws -> [UInt8] {
    try [UInt8](unsafeUninitializedCapacity: size) { output, count in
      var bits = Bits(input: input)
      var at = 0
      while true {
        let last = try bits.take(1) == 1
        switch try bits.take(2) {
        case 0: try stored(&bits, output, &at)
        case 1: try block(&bits, Table.fixedText, Table.fixedDistance, output, &at)
        case 2:
          let (text, distance) = try tables(&bits)
          try block(&bits, text, distance, output, &at)
        default: throw WireError.invalid
        }
        if last { break }
      }
      guard at == size else { throw WireError.invalid }
      count = at
    }
  }

  private struct Bits {
    let input: UnsafeRawBufferPointer
    var at = 0
    var hold: UInt64 = 0
    var count = 0

    @inline(__always) mutating func fill() {
      while count <= 48, at < input.count {
        hold |= UInt64(input[at]) << UInt64(count)
        at += 1
        count += 8
      }
    }

    @inline(__always) mutating func take(_ wanted: Int) throws -> Int {
      if count < wanted {
        fill()
        guard count >= wanted else { throw WireError.invalid }
      }
      let value = Int(hold & ((1 << UInt64(wanted)) - 1))
      hold >>= UInt64(wanted)
      count -= wanted
      return value
    }

    @inline(__always) mutating func symbol(_ table: Table) throws -> Int {
      if count < 15 { fill() }
      let entry = table.fast[Int(hold & 0x1FF)]
      if entry != 0 {
        let length = Int(entry >> 12)
        guard length <= count else { throw WireError.invalid }
        hold >>= UInt64(length)
        count -= length
        return Int(entry & 0xFFF)
      }
      // Longer than nine bits: canonical decoding, bit by bit.
      var code = 0, first = 0, index = 0
      for length in 1...15 {
        guard length <= count else { throw WireError.invalid }
        code |= Int(hold >> UInt64(length - 1)) & 1
        let here = Int(table.counts[length])
        if code - first < here {
          hold >>= UInt64(length)
          count -= length
          return Int(table.symbols[index + code - first])
        }
        index += here
        first = (first + here) << 1
        code <<= 1
      }
      throw WireError.invalid
    }

    /// The whole bytes left after the current one.
    mutating func align() {
      let rest = count & 7
      hold >>= UInt64(rest)
      count -= rest
    }
  }

  private struct Table {
    var counts = [UInt16](repeating: 0, count: 16)
    var symbols: [UInt16]
    /// By the next nine bits: length << 12 | symbol; 0 for longer or unused codes.
    var fast = [UInt16](repeating: 0, count: 512)

    static let fixedText = try! Table(
      (0..<288).map { $0 < 144 ? 8 : $0 < 256 ? 9 : $0 < 280 ? 7 : 8 })
    static let fixedDistance = try! Table([UInt8](repeating: 5, count: 30))

    init(_ lengths: [UInt8]) throws {
      symbols = [UInt16](repeating: 0, count: lengths.count)
      for length in lengths { counts[Int(length)] += 1 }
      counts[0] = 0
      var left = 1
      var starts = [Int](repeating: 0, count: 16), codes = [Int](repeating: 0, count: 16)
      for length in 1...15 {
        left = left << 1 - Int(counts[length])
        guard left >= 0 else { throw WireError.invalid }
        starts[length] = starts[length - 1] + Int(counts[length - 1])
        codes[length] = (codes[length - 1] + Int(counts[length - 1])) << 1
      }
      for (symbol, size) in lengths.enumerated() where size > 0 {
        let length = Int(size)
        symbols[starts[length]] = UInt16(symbol)
        starts[length] += 1
        let code = codes[length]
        codes[length] += 1
        if length <= 9 {
          var reversed = 0
          for bit in 0..<length where code >> bit & 1 == 1 { reversed |= 1 << (length - 1 - bit) }
          let entry = UInt16(length << 12 | symbol)
          for slot in stride(from: reversed, to: 512, by: 1 << length) { fast[slot] = entry }
        }
      }
    }
  }

  private static let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
  private static let lengthBase = [
    3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
  ]
  private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
  private static let distanceBase = [
    1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
    8193, 12289, 16385, 24577,
  ]
  private static let distanceExtra = [
    0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
  ]

  private static func tables(_ bits: inout Bits) throws -> (Table, Table) {
    let texts = try bits.take(5) + 257, distances = try bits.take(5) + 1, codes = try bits.take(4) + 4
    guard texts <= 286, distances <= 30 else { throw WireError.invalid }
    var small = [UInt8](repeating: 0, count: 19)
    for i in 0..<codes { small[order[i]] = UInt8(try bits.take(3)) }
    let table = try Table(small)
    var lengths = [UInt8]()
    lengths.reserveCapacity(texts + distances)
    while lengths.count < texts + distances {
      let symbol = try bits.symbol(table)
      if symbol < 16 {
        lengths.append(UInt8(symbol))
        continue
      }
      var value: UInt8 = 0
      let times: Int
      switch symbol {
      case 16:
        guard let previous = lengths.last else { throw WireError.invalid }
        value = previous
        times = try bits.take(2) + 3
      case 17: times = try bits.take(3) + 3
      default: times = try bits.take(7) + 11
      }
      guard lengths.count + times <= texts + distances else { throw WireError.invalid }
      for _ in 0..<times { lengths.append(value) }
    }
    guard lengths[256] > 0 else { throw WireError.invalid }
    return (try Table(Array(lengths[..<texts])), try Table(Array(lengths[texts...])))
  }

  private static func stored(_ bits: inout Bits, _ output: UnsafeMutableBufferPointer<UInt8>, _ at: inout Int) throws {
    bits.align()
    let count = try bits.take(16), check = try bits.take(16)
    guard count == ~check & 0xFFFF, at + count <= output.count else { throw WireError.invalid }
    for _ in 0..<count {
      output[at] = UInt8(try bits.take(8))
      at += 1
    }
  }

  private static func block(
    _ bits: inout Bits, _ text: Table, _ distance: Table, _ output: UnsafeMutableBufferPointer<UInt8>, _ at: inout Int
  ) throws {
    while true {
      let symbol = try bits.symbol(text)
      if symbol < 256 {
        guard at < output.count else { throw WireError.tooLong }
        output[at] = UInt8(symbol)
        at += 1
      } else if symbol == 256 {
        return
      } else {
        guard symbol <= 285 else { throw WireError.invalid }
        let count = lengthBase[symbol - 257] + (try bits.take(lengthExtra[symbol - 257]))
        let slot = try bits.symbol(distance)
        guard slot < 30 else { throw WireError.invalid }
        let back = distanceBase[slot] + (try bits.take(distanceExtra[slot]))
        guard back <= at, at + count <= output.count else { throw WireError.invalid }
        for _ in 0..<count {
          output[at] = output[at - back]
          at += 1
        }
      }
    }
  }
}
