import Foundation
import zlib

/// Just enough of the zip format to take named files out of a Word document and to pack a few into a new
/// one (F44). The file comes from anywhere, so no number in it is trusted.
struct ZipFile {
  enum Problem: Error, Equatable { case damaged, encrypted, tooLarge }

  private struct Entry {
    let flags: Int, method: Int, checksum: UInt32, packedSize: Int, offset: Int
  }

  private let bytes: [UInt8]
  /// By name in small letters, as Office compares them. More than one entry with a name is a trick or damage.
  private let entries: [String: [Entry]]
  private let directoryStart: Int

  init(_ data: Data) throws {
    let bytes = [UInt8](data)
    // The directory's own record is last, before a comment of up to 65,535 bytes.
    let earliest = max(0, bytes.count - 22 - 65_535)
    guard bytes.count >= 22,
          let end = stride(from: bytes.count - 22, through: earliest, by: -1).first(where: { Self.number(bytes, $0, 4) == 0x0605_4B50 }) else {
      throw Problem.damaged
    }
    let count = Self.number(bytes, end + 10, 2), size = Self.number(bytes, end + 12, 4), start = Self.number(bytes, end + 16, 4)
    guard start <= end, size <= end - start else { throw Problem.damaged }
    var found: [String: [Entry]] = [:]
    var spans: [Range<Int>] = []
    var place = start
    for _ in 0..<count {
      guard start + size - place >= 46, Self.number(bytes, place, 4) == 0x0201_4B50 else { throw Problem.damaged }
      let nameLength = Self.number(bytes, place + 28, 2)
      let next = place + 46 + nameLength + Self.number(bytes, place + 30, 2) + Self.number(bytes, place + 32, 2)
      let entry = Entry(flags: Self.number(bytes, place + 8, 2), method: Self.number(bytes, place + 10, 2),
                        checksum: UInt32(Self.number(bytes, place + 16, 4)), packedSize: Self.number(bytes, place + 20, 4),
                        offset: Self.number(bytes, place + 42, 4))
      let last = entry.offset + 30 + nameLength + entry.packedSize
      guard next <= start + size, last <= start else { throw Problem.damaged }
      let name = String(decoding: bytes[(place + 46)..<(place + 46 + nameLength)], as: UTF8.self)
      found[name.lowercased(), default: []].append(entry)
      spans.append(entry.offset..<last)
      place = next
    }
    // Entries that share bytes are how a small file unpacks to a huge one.
    spans.sort { $0.lowerBound < $1.lowerBound }
    guard zip(spans, spans.dropFirst()).allSatisfy({ $0.upperBound <= $1.lowerBound }) else { throw Problem.damaged }
    self.bytes = bytes
    entries = found
    directoryStart = start
  }

  /// Every name in it, in small letters.
  var names: [String] { entries.keys.sorted() }

  /// The unpacked file with this name, or nil without one. What it takes comes off `allowance`.
  func contents(_ name: String, allowance: inout Int) throws -> Data? {
    guard let named = entries[name.lowercased()] else { return nil }
    guard named.count == 1 else { throw Problem.damaged }
    let entry = named[0]
    // Its data starts after a second header, whose name and extra field have their own lengths.
    guard Self.number(bytes, entry.offset, 4) == 0x0403_4B50 else { throw Problem.damaged }
    guard entry.flags & 1 == 0 else { throw Problem.encrypted }
    let start = entry.offset + 30 + Self.number(bytes, entry.offset + 26, 2) + Self.number(bytes, entry.offset + 28, 2)
    guard start + entry.packedSize <= directoryStart else { throw Problem.damaged }
    let packed = bytes[start..<(start + entry.packedSize)]
    let data: Data
    switch entry.method {
    case 0:
      guard packed.count <= allowance else { throw Problem.tooLarge }
      data = Data(packed)
    case 8: data = try Self.inflated(packed, limit: allowance)
    default: throw Problem.damaged
    }
    guard Self.checksum(data) == entry.checksum else { throw Problem.damaged }
    allowance -= data.count
    return data
  }

  /// Unpacks in pieces and stops at the limit, whatever size the file says it has.
  private static func inflated(_ packed: ArraySlice<UInt8>, limit: Int) throws -> Data {
    var stream = z_stream()
    guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw Problem.damaged }
    defer { inflateEnd(&stream) }
    var result = Data()
    var piece = [UInt8](repeating: 0, count: 65_536)
    try packed.withUnsafeBufferPointer { input in
      // zlib only reads from it, but its field isn't const.
      stream.next_in = UnsafeMutablePointer(mutating: input.baseAddress)
      stream.avail_in = UInt32(input.count)
      while true {
        let (status, written) = piece.withUnsafeMutableBufferPointer { output in
          stream.next_out = output.baseAddress
          stream.avail_out = UInt32(output.count)
          let status = inflate(&stream, Z_NO_FLUSH)
          return (status, output.count - Int(stream.avail_out))
        }
        guard written <= limit - result.count else { throw Problem.tooLarge }
        result.append(contentsOf: piece[..<written])
        if status == Z_STREAM_END { return }
        // Data that ends early leaves zlib with nothing to do, which is an error too.
        guard status == Z_OK else { throw Problem.damaged }
      }
    }
    return result
  }

  /// A new zip of these files, uncompressed: it only passes from here to AppKit.
  static func packed(_ files: [(name: String, data: Data)]) -> Data {
    var file = Data(), directory = Data()
    for (name, data) in files {
      let name = Data(name.utf8)
      let shared = field(20, 2) + field(0x0800, 2) + field(0, 2) + field(0, 2) + field(0x0021, 2) + field(Int(checksum(data)), 4)
        + field(data.count, 4) + field(data.count, 4) + field(name.count, 2) + field(0, 2)
      directory += field(0x0201_4B50, 4) + field(20, 2) + shared + field(0, 2) + field(0, 2) + field(0, 2) + field(0, 4)
        + field(file.count, 4) + name
      file += field(0x0403_4B50, 4) + shared + name + data
    }
    let start = file.count
    return file + directory + field(0x0605_4B50, 4) + field(0, 2) + field(0, 2) + field(files.count, 2) + field(files.count, 2)
      + field(directory.count, 4) + field(start, 4) + field(0, 2)
  }

  private static func checksum(_ data: Data) -> UInt32 {
    data.withUnsafeBytes { UInt32(crc32_z(0, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)) }
  }

  /// At most four bytes, so every sum of these fits in an `Int`. The caller checks that they are there.
  private static func number(_ bytes: [UInt8], _ place: Int, _ count: Int) -> Int {
    (0..<count).reduce(0) { $0 | Int(bytes[place + $1]) << (8 * $1) }
  }

  private static func field(_ value: Int, _ count: Int) -> Data {
    Data((0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) })
  }
}
