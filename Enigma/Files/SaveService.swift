import AppKit
import Combine
import Foundation

// F39 declarations only: see `SaveFileType`. Nothing here writes a file, reads a setting or asks macOS
// for a folder.

struct SaveNotBuilt: LocalizedError {
  var errorDescription: String? { "Saving isn't built yet." }
}

enum SaveContent: Equatable, Sendable {
  /// Written as given, or converted for .docx, .pdf and .rtf. `language` is a code block's tag.
  case text(String, language: String? = nil)
  /// A reply's Markdown.
  case markdown(String)
}

struct SavedFile: Equatable, Sendable {
  let name: String
  /// "Documents › Enigma", "MyProject" or "MyProject › scripts".
  let folderName: String
  let url: URL
  let changeSetID: UUID
  /// Why it was saved as Markdown, or in Enigma's folder instead of the attached one.
  let note: String?
}

/// Where a reply's files go (spec §2).
enum SaveDestination: Equatable, Sendable {
  case enigmaFolder(note: String? = nil)
  case attached(WorkspaceAttachment)

  /// `reply` may be the reply still being written, which the chat doesn't hold yet.
  static func resolve(for reply: UUID, in session: ChatSession) -> SaveDestination { .enigmaFolder(note: "Not built yet.") }
}

/// Enigma's own save folder, and the Settings row that changes it (spec §1).
@MainActor
final class SaveFolder: ObservableObject {
  static let bookmarkKey = "saveFolder.bookmark"
  /// A test host never gets the person's own Documents.
  static let shared = SaveFolder(defaults: EnigmaStorage.defaults,
    standard: (TestHost.isActive ? EnigmaStorage.applicationSupport : URL.homeDirectory)
      .appending(path: "Documents/Enigma", directoryHint: .isDirectory))

  init(defaults: UserDefaults, standard: URL, picker: (any WorkspacePicking)? = nil) {}

  /// The folder files go to, shortened with `~`.
  var path: String { "" }
  /// "The chosen folder is missing…", while it is.
  var notice: String? { nil }
  var isCustom: Bool { false }

  /// Change…: asks for a folder. False if none was chosen.
  func change() async -> Bool { false }
  func useDefault() {}
}

/// Opens saved files and shows them in Finder.
struct SavedFileOpener: Sendable {
  var open: @MainActor @Sendable (URL) -> Void = { _ in }
  var showInFinder: @MainActor @Sendable (URL) -> Void = { _ in }
}

@MainActor
final class SaveService: ObservableObject {
  /// The protected new file waiting for an answer.
  @Published private(set) var approval: SaveApproval?

  init(folder: SaveFolder, files: FileModeCoordinator, renderer: SaveDocumentRenderer = SaveDocumentRenderer(),
       opener: SavedFileOpener = SavedFileOpener()) {}

  /// `replacingSaved` lets a save replace this chat's own earlier, unchanged save of the same name.
  func save(name: String, content: SaveContent, folder: String? = nil, destination: SaveDestination,
            conversationID: UUID, replacingSaved: Bool = false) async throws -> SavedFile { throw SaveNotBuilt() }

  func answer(_ create: Bool, to approval: UUID) {}
}

extension LocalChatViewModel {
  /// A reply's Save menu.
  func saveReply(_ reply: UUID, as format: SaveReplyFormat) async {}

  /// A code block's Save button.
  func saveCode(_ code: String, language: String?, textAbove: String?, in reply: UUID) async {}

  /// A button on a saved-file card.
  func perform(_ action: SaveCard.Action, onSaveCard card: UUID) async {}
}
