import Foundation

/// Enigma's own copies of Codex on disk. Only the pinned one, whole, is the one Enigma means to run.
enum BuiltInCodex: Equatable {
  case missing
  /// Only a version from before the pin works.
  case older
  /// The pinned folder has a `codex` but not all of the package.
  case damaged
  /// Another build's newer copy works, so this pin isn't needed.
  case newer
  /// The pinned version is whole. Folders of older versions may still be there.
  case whole(olderFolders: [String])

  init(in directory: URL) {
    if CodexRuntime.installedExecutable(in: directory) != nil {
      self = .whole(olderFolders: CodexRuntime.olderVersionFolders(in: directory))
    } else if CodexRuntime.hasUsableNewerVersion(in: directory) { self = .newer }
    else if CodexRuntime.isPinnedDamaged(in: directory) { self = .damaged }
    else { self = CodexRuntime.fallbackExecutables(in: directory).isEmpty ? .missing : .older }
  }
}
