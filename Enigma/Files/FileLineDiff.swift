import Foundation

/// What changed between two texts, by line, for Review.
struct FileLineDiff: Equatable, Sendable {
  struct Line: Equatable, Sendable, Identifiable {
    enum Kind: Equatable, Sendable { case same, removed, added }
    let id: Int
    let kind: Kind
    /// Line numbers, from 1: in the old text for a removed line, and in the new one otherwise.
    let number: Int
    let text: String
  }
  /// Runs of changed lines with a few unchanged ones around them.
  var hunks: [[Line]] = []
  /// Lines, or the ends of long ones, were left out of `hunks`.
  var isShortened = false

  static let context = 3
  static let lineLimit = 400
  static let characterLimit = 2_000
  /// Longer stretches are first split at the lines found once on each side, since comparing takes the
  /// square of what differs. One with no such line is shown as replaced whole.
  private static let comparedLimit = 1_000

  private typealias Entry = (kind: Line.Kind, number: Int, text: Substring)

  /// No hunks means the lines are the same.
  init(from old: String, to new: String) {
    let old = old.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    let new = new.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    var removed = IndexSet(), added = IndexSet()
    Self.compare(old, new, old.indices, new.indices, &removed, &added)
    guard !removed.isEmpty || !added.isEmpty else { return }

    var lines: [Entry] = []
    var oldIndex = 0, newIndex = 0
    while oldIndex < old.count || newIndex < new.count {
      if removed.contains(oldIndex) {
        lines.append((.removed, oldIndex + 1, old[oldIndex]))
        oldIndex += 1
      } else if added.contains(newIndex) {
        lines.append((.added, newIndex + 1, new[newIndex]))
        newIndex += 1
      } else {
        lines.append((.same, newIndex + 1, new[newIndex]))
        oldIndex += 1
        newIndex += 1
      }
    }
    show(lines)
  }

  private static func compare(_ old: [Substring], _ new: [Substring], _ oldRange: Range<Int>, _ newRange: Range<Int>,
                              _ removed: inout IndexSet, _ added: inout IndexSet) {
    var oldRange = oldRange, newRange = newRange
    while let first = oldRange.first, let other = newRange.first, old[first] == new[other] {
      oldRange.removeFirst()
      newRange.removeFirst()
    }
    while let last = oldRange.last, let other = newRange.last, old[last] == new[other] {
      oldRange.removeLast()
      newRange.removeLast()
    }
    if !oldRange.isEmpty, !newRange.isEmpty {
      if max(oldRange.count, newRange.count) <= comparedLimit {
        for change in new[newRange].difference(from: old[oldRange]) {
          switch change {
          case .remove(let offset, _, _): removed.insert(oldRange.lowerBound + offset)
          case .insert(let offset, _, _): added.insert(newRange.lowerBound + offset)
          }
        }
        return
      }
      let anchors = anchors(old, new, oldRange, newRange)
      if !anchors.isEmpty {
        var from = (oldRange.lowerBound, newRange.lowerBound)
        for anchor in anchors + [(oldRange.upperBound, newRange.upperBound)] {
          compare(old, new, from.0..<anchor.0, from.1..<anchor.1, &removed, &added)
          from = (anchor.0 + 1, anchor.1 + 1)
        }
        return
      }
    }
    removed.insert(integersIn: oldRange)
    added.insert(integersIn: newRange)
  }

  /// The longest run of lines, in order on both sides, that are each found exactly once on each side.
  private static func anchors(_ old: [Substring], _ new: [Substring], _ oldRange: Range<Int>,
                              _ newRange: Range<Int>) -> [(Int, Int)] {
    /// Where each line is, or nil for one found more than once.
    func places(_ lines: [Substring], _ range: Range<Int>) -> [Substring: Int?] {
      range.reduce(into: [:]) { $0.updateValue($0[lines[$1]] == nil ? $1 : nil, forKey: lines[$1]) }
    }
    let oldPlaces = places(old, oldRange), newPlaces = places(new, newRange)
    let pairs: [(Int, Int)] = oldRange.compactMap { index in
      guard oldPlaces[old[index]] == .some(.some(index)), let place = newPlaces[old[index]], let place else { return nil }
      return (index, place)
    }
    // The longest rising run of the new side's places.
    var ends: [Int] = [], previous = [Int?](repeating: nil, count: pairs.count)
    for index in pairs.indices {
      var low = 0, high = ends.count
      while low < high {
        let middle = (low + high) / 2
        if pairs[ends[middle]].1 < pairs[index].1 { low = middle + 1 } else { high = middle }
      }
      if low > 0 { previous[index] = ends[low - 1] }
      if low == ends.count { ends.append(index) } else { ends[low] = index }
    }
    var run: [(Int, Int)] = [], next = ends.last
    while let index = next {
      run.append(pairs[index])
      next = previous[index]
    }
    return run.reversed()
  }

  /// Fills `hunks`. Where there is too much, each change shows some of what went and some of what came.
  private mutating func show(_ lines: [Entry]) {
    var remaining = Self.lineLimit, index = 0, hunkEnd = 0
    while let start = lines[index...].firstIndex(where: { $0.kind != .same }) {
      let added = lines[start...].firstIndex { $0.kind != .removed } ?? lines.count
      let end = lines[added...].firstIndex { $0.kind != .added } ?? lines.count
      index = end
      // Unchanged lines before this change: all since the last one, or the nearest few.
      let from = max(hunkEnd, start - Self.context)
      if hunks.isEmpty || start - hunkEnd > Self.context { hunks.append([]) }
      let space = remaining - (start - from)
      guard space >= 2 else {
        isShortened = true
        break
      }
      let removedShown = min(added - start, max(space / 2, space - (end - added)))
      let addedShown = min(end - added, space - removedShown)
      if removedShown < added - start || addedShown < end - added { isShortened = true }
      for line in from..<start { append(line, lines) }
      // Long lines changed far along, one for one: start each pair near its change.
      let isPaired = added - start == end - added
      func skip(_ index: Int) -> Int {
        isPaired ? Self.commonStart(lines[start + index].text, lines[added + index].text) : 0
      }
      for index in 0..<removedShown { append(start + index, lines, skipping: skip(index)) }
      for index in 0..<addedShown { append(added + index, lines, skipping: skip(index)) }
      let next = lines[end...].firstIndex { $0.kind != .same } ?? lines.count
      hunkEnd = min(end + Self.context, next)
      remaining = space - removedShown - addedShown
      let after = min(hunkEnd - end, remaining)
      for line in end..<end + after { append(line, lines) }
      remaining -= after
    }
    hunks.removeAll(where: \.isEmpty)
  }

  private mutating func append(_ index: Int, _ lines: [Entry], skipping: Int = 0) {
    let line = lines[index]
    let rest = line.text.dropFirst(skipping), text = rest.prefix(Self.characterLimit)
    if text.endIndex != rest.endIndex || skipping > 0 { isShortened = true }
    hunks[hunks.count - 1].append(Line(id: index, kind: line.kind, number: line.number, text: (skipping > 0 ? "…" : "") + text))
  }

  /// How much of two long lines to leave out before what differs; nothing when it would show anyway.
  private static func commonStart(_ old: Substring, _ new: Substring) -> Int {
    let same = zip(old, new).prefix { $0 == $1 }.count
    return same > characterLimit / 2 ? same - 100 : 0
  }
}
