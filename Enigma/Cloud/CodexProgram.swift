import Foundation

/// The Codex behind a path. An upgrade by npm or Homebrew leaves the path as it was, so this is the
/// program it leads to, with its size and date.
struct CodexProgram: Equatable, Sendable {
  private let path: String
  private let size: Int?
  private let modified: Date?

  init(at url: URL) {
    path = CodexRuntime.nativeExecutable(for: url).path
    let attributes = try? FileManager.default.attributesOfItem(atPath: path)
    size = attributes?[.size] as? Int
    modified = attributes?[.modificationDate] as? Date
  }
}
