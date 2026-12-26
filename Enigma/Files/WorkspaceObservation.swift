import Foundation

/// What a task has seen of one file. It is about the contents with this hash alone: other contents need
/// a new one, so nothing seen of the old text counts for the new.
struct WorkspaceObservation: Equatable, Sendable {
  let hash: Data
  /// The last pieces shown, which a local model's patch may quote.
  private(set) var excerpts: [String] = []
  /// Which characters were shown.
  private var ranges = IndexSet()

  init(hash: Data) { self.hash = hash }

  /// The file as this task wrote it. A patch may still quote text shown before the edit, since it must
  /// also match what the file holds now.
  init(hash: Data, writtenOver earlier: WorkspaceObservation?, length: Int, isFullyKnown: Bool) {
    self.hash = hash
    excerpts = earlier?.excerpts ?? []
    if isFullyKnown, length > 0 { ranges = IndexSet(integersIn: 0..<length) }
  }

  mutating func show(_ excerpt: String) { excerpts = (excerpts + [excerpt]).suffix(8) }

  mutating func show(_ excerpt: String, at start: Int) {
    show(excerpt)
    if !excerpt.isEmpty { ranges.insert(integersIn: start..<start + excerpt.count) }
  }

  func covers(length: Int) -> Bool { ranges.contains(integersIn: 0..<length) }

  func shows(_ text: String) -> Bool {
    excerpts.contains { $0.range(of: text, options: .literal) != nil || $0.range(of: text) != nil }
  }
}
