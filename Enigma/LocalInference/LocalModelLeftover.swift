import Foundation

/// The hidden names Enigma gives files while a model is installed or deleted, and when what a quit, a
/// crash or an update left of them may go. Only names it made itself are recognized.
enum LocalModelLeftover: Equatable {
  /// A model file while it downloads, by the checksum it must have.
  case partial(checksum: String)
  /// The folder a download is put together in, locked while its owner runs.
  case staging(UUID)
  /// The same from older versions, which locked nothing.
  case olderStaging(UUID)
  /// A file being copied for an import.
  case copy(UUID, isProjector: Bool)
  /// A file set aside by a delete. It keeps its own name, so a delete that never finished can be undone.
  case deleting(UUID, String)
  /// The engine for imported models while it's installed, beside the Models folder and not in it.
  case fileTools(UUID)

  var name: String {
    switch self {
    case .partial(let checksum): ".partial-\(checksum)"
    case .staging(let id): ".download-\(id)"
    case .olderStaging(let id): ".vision-download-\(id)"
    case .copy(let id, let isProjector): ".installing-\(isProjector ? "mmproj-" : "")\(id).gguf"
    case .deleting(let id, let original): ".deleting-\(id)-\(original)"
    case .fileTools(let id): ".file-tools-\(id)"
    }
  }

  init?(name: String) {
    func id(after prefix: String, before suffix: String = "") -> UUID? {
      guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { return nil }
      return UUID(uuidString: String(name.dropFirst(prefix.count).dropLast(suffix.count)))
    }
    if let found = name.wholeMatch(of: /\.partial-([0-9a-f]{64})/) {
      self = .partial(checksum: String(found.1))
    } else if let id = id(after: ".download-") {
      self = .staging(id)
    } else if let id = id(after: ".vision-download-") {
      self = .olderStaging(id)
    } else if let id = id(after: ".installing-", before: ".gguf") {
      self = .copy(id, isProjector: false)
    } else if let id = id(after: ".installing-mmproj-", before: ".gguf") {
      self = .copy(id, isProjector: true)
    } else if let id = id(after: ".file-tools-") {
      self = .fileTools(id)
    } else if let found = name.wholeMatch(of: /\.deleting-(.{36})-(.*)/), let id = UUID(uuidString: String(found.1)) {
      self = .deleting(id, String(found.2))
    } else {
      return nil
    }
  }

  /// How long it must have been left alone before it may go.
  var lifetime: TimeInterval {
    let day: TimeInterval = 24 * 60 * 60
    return switch self {
    // Its owner may be about to lock it.
    case .staging: 60
    // Installing the same model again goes on from there.
    case .partial: 7 * day
    case .olderStaging, .copy, .deleting, .fileTools: day
    }
  }

  /// Whether its owner holds a lock on it, which tells one in use from one left behind.
  var isLocked: Bool {
    switch self {
    case .partial, .staging: true
    case .olderStaging, .copy, .deleting, .fileTools: false
    }
  }

  var isInModelsFolder: Bool {
    if case .fileTools = self { false } else { true }
  }
}
