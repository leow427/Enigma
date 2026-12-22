import CoreGraphics
import Foundation
import Vision

struct ScreenOCRLine: Sendable, Equatable {
  let text: String
  let confidence: Float
  /// Vision coordinates: origin at the bottom left, normalized to the image.
  let bounds: CGRect
}

struct ScreenOCRResult: Sendable, Equatable {
  let text: String
  let confidence: Float
  static let empty = ScreenOCRResult(text: "", confidence: 0)
  /// The " | " between items is Enigma's, not text that was read.
  var nonWhitespaceCharacterCount: Int { text.filter { !$0.isWhitespace && $0 != "|" }.count }
  var isUsable: Bool { nonWhitespaceCharacterCount >= 40 && confidence.isFinite && confidence >= 0.55 }

  /// One line of text per row. What is side by side on a row, like two windows, is split by " | ";
  /// pieces of one line are only a space apart. Boxes are normalized per axis, so gaps and heights
  /// compare only in `imageSize`'s pixels.
  static func assemble(_ observations: [ScreenOCRLine], imageSize: CGSize = CGSize(width: 1, height: 1)) -> ScreenOCRResult {
    let lines = observations.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
      .sorted { $0.bounds.midY > $1.bounds.midY }
    guard !lines.isEmpty else { return .empty }
    // Group against a fixed row anchor; a pairwise tolerance comparator is not transitive.
    var rows: [[ScreenOCRLine]] = []
    for line in lines {
      if let anchor = rows.last?.first,
         abs(anchor.bounds.midY - line.bounds.midY) <= min(anchor.bounds.height, line.bounds.height) * 0.5 {
        rows[rows.count - 1].append(line)
      } else { rows.append([line]) }
    }
    let text = rows.map { row in
      let items = row.sorted { $0.bounds.minX < $1.bounds.minX }
      return zip(items.dropFirst(), items).reduce(items[0].text) { joined, pair in
        let (item, previous) = pair
        let gap = (item.bounds.minX - previous.bounds.maxX) * imageSize.width
        let lineHeight = min(item.bounds.height, previous.bounds.height) * imageSize.height
        return joined + (gap < lineHeight * 1.5 ? " " : " | ") + item.text
      }
    }
    let average = lines.reduce(Float(0)) {
      $0 + ($1.confidence.isFinite ? min(1, max(0, $1.confidence)) : 0)
    } / Float(lines.count)
    return ScreenOCRResult(text: text.joined(separator: "\n"), confidence: average)
  }
}

protocol ScreenOCRReading: Sendable {
  func recognize(_ image: CGImage) async throws -> ScreenOCRResult
}

struct ScreenOCRService: ScreenOCRReading {
  func recognize(_ image: CGImage) async throws -> ScreenOCRResult {
    let worker = Task.detached(priority: .userInitiated) {
      var lines: [ScreenOCRLine] = []
      for tile in ScreenOCRTile.tiles(width: image.width, height: image.height) {
        try Task.checkCancellation()
        lines += try tile.read(image)
      }
      try Task.checkCancellation()
      return ScreenOCRResult.assemble(lines, imageSize: CGSize(width: image.width, height: image.height))
    }
    return try await withTaskCancellationHandler {
      try await worker.value
    } onCancel: { worker.cancel() }
  }
}

/// A part of the image read on its own. Above about 3,500 px on the long side Vision drops text of an
/// ordinary size without an error, so a 4K, 5K or several-display capture is read in parts.
struct ScreenOCRTile: Equatable, Sendable {
  static let longestWholeImage = 3_456
  static let size = (width: 2_560, height: 1_600)
  static let overlap = (x: 240, y: 120)

  /// What is read, in pixels from the image's top left. Neighbours overlap.
  let frame: CGRect
  /// What is kept: up to the middle of each overlap, so every word belongs to one tile.
  let area: CGRect

  static func tiles(width: Int, height: Int) -> [ScreenOCRTile] {
    guard max(width, height) > longestWholeImage else {
      let whole = CGRect(x: 0, y: 0, width: width, height: height)
      return [ScreenOCRTile(frame: whole, area: whole)]
    }
    let columns = spans(width, size: size.width, overlap: overlap.x)
    return spans(height, size: size.height, overlap: overlap.y).flatMap { row in
      columns.map { column in
        ScreenOCRTile(
          frame: CGRect(x: column.start, y: row.start, width: min(size.width, width), height: min(size.height, height)),
          area: CGRect(x: column.from, y: row.from, width: column.to - column.from, height: row.to - row.from))
      }
    }
  }

  /// Evenly spread starts that cover `length`, and the part each one keeps.
  private static func spans(_ length: Int, size: Int, overlap: Int) -> [(start: Int, from: Int, to: Int)] {
    guard length > size else { return [(0, 0, length)] }
    let count = Int((Double(length - overlap) / Double(size - overlap)).rounded(.up))
    let starts = (0..<count).map { $0 * (length - size) / (count - 1) }
    return starts.indices.map { index in
      (starts[index],
       index == 0 ? 0 : (starts[index] + starts[index - 1] + size) / 2,
       index == count - 1 ? length : (starts[index + 1] + starts[index] + size) / 2)
    }
  }

  func read(_ image: CGImage) throws -> [ScreenOCRLine] {
    let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    guard let pixels = frame == whole ? image : image.cropping(to: frame) else { return [] }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    request.automaticallyDetectsLanguage = true
    try VNImageRequestHandler(cgImage: pixels, options: [:]).perform([request])
    let observations: [VNRecognizedTextObservation] = request.results ?? []
    return observations.compactMap { observation -> ScreenOCRLine? in
      guard let candidate = observation.topCandidates(1).first else { return nil }
      let box = pixelBox(observation.boundingBox)
      guard frame != whole else { return line(candidate.string, candidate.confidence, box, in: whole) }
      guard (area.minY..<area.maxY).contains(box.midY) else { return nil }
      if box.minX >= area.minX, box.maxX <= area.maxX { return line(candidate.string, candidate.confidence, box, in: whole) }
      // It crosses into a neighbour, which reads it too: each keeps the words on its own side.
      var words: [Substring] = []
      var kept = CGRect.null
      for word in candidate.string.split(separator: " ") {
        guard let found = try? candidate.boundingBox(for: word.startIndex..<word.endIndex)?.boundingBox else { continue }
        let wordBox = pixelBox(found)
        if spansOverlap(wordBox) {
          let (part, partBox) = half(of: word, in: candidate, box: wordBox)
          if !part.isEmpty { words.append(part); kept = kept.union(partBox) }
          continue
        }
        guard (area.minX..<area.maxX).contains(wordBox.midX) else { continue }
        words.append(word)
        kept = kept.union(wordBox)
      }
      return words.isEmpty ? nil : line(words.joined(separator: " "), candidate.confidence, kept, in: whole)
    }
  }

  /// Whether a word reaches across a whole overlap: a long path, or a sentence without spaces. Both
  /// tiles then see it cut off, so neither can keep all of it.
  private func spansOverlap(_ box: CGRect) -> Bool {
    func spans(_ middle: CGFloat, _ half: CGFloat) -> Bool {
      half > 0 && box.minX <= middle - half + box.height && box.maxX >= middle + half - box.height
    }
    return spans(area.minX, area.minX - frame.minX) || spans(area.maxX, frame.maxX - area.maxX)
  }

  /// The characters of `word` on this tile's side. Vision places each Chinese character but only the
  /// whole of a path, whose characters are then taken as equally wide.
  private func half(of word: Substring, in candidate: VNRecognizedText, box: CGRect) -> (Substring, CGRect) {
    let count = CGFloat(word.count)
    var kept = CGRect.null
    let indices = word.indices.enumerated().filter { offset, index in
      var place = CGRect(x: box.minX + box.width * CGFloat(offset) / count, y: box.minY, width: box.width / count, height: box.height)
      if let found = try? candidate.boundingBox(for: index..<word.index(after: index))?.boundingBox {
        let own = pixelBox(found)
        if own.width < box.width / 2 { place = own }
      }
      guard (area.minX..<area.maxX).contains(place.midX) else { return false }
      kept = kept.union(place)
      return true
    }.map(\.element)
    guard let first = indices.first, let last = indices.last else { return ("", .null) }
    return (word[first...last], kept)
  }

  /// A box Vision found in this tile, in the image's pixels from the top left.
  private func pixelBox(_ box: CGRect) -> CGRect {
    CGRect(x: frame.minX + box.minX * frame.width, y: frame.minY + (1 - box.maxY) * frame.height,
           width: box.width * frame.width, height: box.height * frame.height)
  }

  private func line(_ text: String, _ confidence: Float, _ box: CGRect, in whole: CGRect) -> ScreenOCRLine {
    ScreenOCRLine(text: text, confidence: confidence,
                  bounds: CGRect(x: box.minX / whole.width, y: 1 - box.maxY / whole.height,
                                 width: box.width / whole.width, height: box.height / whole.height))
  }
}
