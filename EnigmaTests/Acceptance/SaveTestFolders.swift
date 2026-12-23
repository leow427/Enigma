import XCTest
@testable import Enigma

// F39's acceptance tests. Approved by the owner before the feature was built: don't change one to make
// it pass. Spec: docs/superpowers/specs/2026-11-04-f39-save-files-design.md

/// Temporary folders laid out like a Mac's, and a save service that knows only them.
///
///     Documents/           Enigma's folder, Documents/Enigma, isn't there until something is saved
///     MyProject/main.py    a folder to attach
///     Outside/keep.txt     nothing may ever be written here
///     Support/             recovery copies and chats; not part of `everything()`
@MainActor
final class SaveTestFolders {
  let root: URL
  let documents: URL
  let enigma: URL
  let project: URL
  let outside: URL
  let support: URL
  let defaults: UserDefaults
  let picker = MainWindowTestPicker(nil)
  let files: FileModeCoordinator
  let folder: SaveFolder
  private(set) var saves: SaveService!
  private(set) var opened: [URL] = []
  private(set) var shownInFinder: [URL] = []
  static let chat = UUID()

  init(_ test: XCTestCase, files: FileModeCoordinator? = nil, renderer: SaveDocumentRenderer = SaveDocumentRenderer()) throws {
    let name = "SaveAcceptance-\(UUID())"
    let manager = FileManager.default
    let temporary = manager.temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
    try manager.createDirectory(at: temporary, withIntermediateDirectories: true)
    root = try WorkspaceAttachment.canonicalURL(temporary, isDirectory: true)
    documents = root.appending(path: "Documents", directoryHint: .isDirectory)
    enigma = documents.appending(path: "Enigma", directoryHint: .isDirectory)
    project = root.appending(path: "MyProject", directoryHint: .isDirectory)
    outside = root.appending(path: "Outside", directoryHint: .isDirectory)
    support = root.appending(path: "Support", directoryHint: .isDirectory)
    for url in [documents, project, outside, support] { try manager.createDirectory(at: url, withIntermediateDirectories: true) }
    try Data("print('theirs')\n".utf8).write(to: project.appending(path: "main.py"))
    try Data("theirs".utf8).write(to: outside.appending(path: "keep.txt"))
    defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    self.files = files ?? FileModeCoordinator(picker: picker, journalDirectory: support.appending(path: "Recovery"), grantDelay: .zero)
    folder = SaveFolder(defaults: defaults, standard: enigma, picker: picker)
    saves = SaveService(folder: folder, files: self.files, renderer: renderer,
      opener: SavedFileOpener(open: { [weak self] in self?.opened.append($0) },
                              showInFinder: { [weak self] in self?.shownInFinder.append($0) }))
    let (root, defaults) = (root, defaults)
    test.addTeardownBlock {
      // A test may have locked a folder.
      for path in ["Documents", "Documents/Enigma", "MyProject"] {
        try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.appending(path: path).path)
      }
      try? manager.removeItem(at: root)
      defaults.removePersistentDomain(forName: name)
    }
  }

  /// Saves into Enigma's folder unless told otherwise, as chat `Self.chat`.
  @discardableResult
  func save(_ name: String, _ content: SaveContent = .text("mine"), in subfolder: String? = nil,
            to destination: SaveDestination = .enigmaFolder(), chat: UUID = SaveTestFolders.chat,
            replacing: Bool = false) async throws -> SavedFile {
    try await saves.save(name: name, content: content, folder: subfolder, destination: destination,
                         conversationID: chat, replacingSaved: replacing)
  }

  /// The error message a save ends with, or nil if it saved.
  func refusal(_ name: String, _ content: SaveContent = .text("mine"), in subfolder: String? = nil,
               to destination: SaveDestination = .enigmaFolder()) async -> String? {
    do { try await save(name, content, in: subfolder, to: destination); return nil } catch { return error.localizedDescription }
  }

  /// A new service over the same folders, as after Enigma restarts.
  func restarted() -> SaveService {
    SaveService(folder: SaveFolder(defaults: defaults, standard: enigma, picker: picker),
                files: FileModeCoordinator(picker: picker, journalDirectory: files.journalDirectory))
  }

  func attachedProject() throws -> SaveDestination { .attached(try .select(project)) }

  func makeEnigmaFolder() throws { try FileManager.default.createDirectory(at: enigma, withIntermediateDirectories: true) }

  static func text(_ url: URL) -> String? { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }
  static func exists(_ url: URL) -> Bool { (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil }
  static func names(in folder: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
  static func mode(_ url: URL) throws -> Int {
    try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
  }

  /// Every file, folder and link outside Support, by path, with what it holds. Two of these are equal
  /// only if nothing was added, changed or removed.
  func everything() throws -> [String: String] {
    var found: [String: String] = [:]
    func walk(_ folder: URL, _ prefix: String) throws {
      for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
        let url = folder.appending(path: name), path = prefix + name
        if path == "Support" { continue }
        let type = try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
        switch type {
        case .typeDirectory?:
          found[path] = "folder"
          try walk(url, path + "/")
        case .typeSymbolicLink?: found[path] = "link to " + (try FileManager.default.destinationOfSymbolicLink(atPath: url.path))
        default: found[path] = try Data(contentsOf: url).base64EncodedString()
        }
      }
    }
    try walk(root, "")
    return found
  }
}
