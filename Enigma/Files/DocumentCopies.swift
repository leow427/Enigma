import Foundation

/// A Word file or PDF can't be edited, so a change to one makes a new file: Enigma copies every word and
/// puts the change in. A model asked to write the document again would leave words out.
struct DocumentCopy: Sendable {
  /// The new file's words, without Markdown.
  let text: String
  /// The document's own name.
  let original: String
  /// What the new file doesn't have, such as "layout, tables, pictures or comments".
  let missing: String
  /// Whether each line is a paragraph, as in a Word file. A PDF's lines end where the page made them.
  let hasParagraphs: Bool

  var content: SaveContent { .words(text, hasParagraphs: hasParagraphs) }

  /// What the person reads above the reply, whatever the model says.
  func note(newName: String) -> String {
    "Made a new file, \(newName), with this change. It has the words of \(original), but not its \(missing). \(original) wasn't changed."
  }

  /// "Plan edited.docx" for a change to `Plan.docx`, and to `Plan edited 2.docx`.
  static func name(for original: String) -> String {
    let stem = (original as NSString).deletingPathExtension.replacing(/\ edited( \d+)?$/, with: "")
    return stem + " edited." + (original as NSString).pathExtension.lowercased()
  }

  /// The name the person asked for, with the document's own type if they gave none, as in "Plan v2.1".
  static func name(asked: String, for path: String) -> String? {
    guard asked.contains(where: { !$0.isWhitespace }) else { return nil }
    let name = SaveName.cleaned(asked)
    return SaveFileType.endsInKnownType(name) ? name : name + "." + (path as NSString).pathExtension.lowercased()
  }

  /// The new file's text where the change is, to check it.
  func excerpt(around change: String) -> String {
    let place = change.isEmpty ? nil : text.range(of: change)
    let start = place.map { text.index($0.lowerBound, offsetBy: -150, limitedBy: text.startIndex) ?? text.startIndex } ?? text.startIndex
    return String(text[start...].prefix(500))
  }

  /// The text with `old` replaced. Models often write a line break in the document as a space, so any
  /// white space between the words matches any other.
  static func replacing(_ old: String, with new: String, everywhere: Bool, in text: String) throws -> String {
    guard !old.allSatisfy(\.isWhitespace), old != new else { throw FileModeError.invalidArguments }
    var found = text.ranges(of: old)
    if found.isEmpty {
      let words = old.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
      let pattern = try NSRegularExpression(pattern: words.joined(separator: #"\s+"#))
      found = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
    }
    guard !found.isEmpty else { throw FileModeError.patchNotFound }
    guard found.count == 1 || everywhere else {
      throw FileModeError.notEditable("No file was made. The old_text occurs \(found.count) times. Include enough surrounding text for one match, or set replace_all to true to change them all.")
    }
    var result = text
    for range in found.reversed() { result.replaceSubrange(range, with: new) }
    return result
  }
}

/// New files of a File Mode task with nowhere of its own to put them: attaching one file doesn't give Enigma the
/// folder it is in. They go where a reply's saved files go (F39), each with the same card and Undo.
@MainActor
final class FileTaskOutput {
  private struct Made {
    let place: SaveService.Place
    var file: SavedFile
  }

  private let saves: SaveService
  private let destination: SaveDestination
  private let conversationID: UUID
  private let isTemporary: Bool
  private var made: [Made] = []
  /// A save that macOS or the disk refused, whose card offers another folder.
  private var refused: SaveCard?
  private var isFinished = false
  /// What to say about each changed copy, by its document.
  private var copyNotes: [(document: String, text: String)] = []

  init(saves: SaveService, destination: SaveDestination, conversationID: UUID, isTemporary: Bool) {
    self.saves = saves
    self.destination = destination
    self.conversationID = conversationID
    self.isTemporary = isTemporary
  }

  var isEmpty: Bool { made.isEmpty }

  /// What the person reads above the reply about the changed copies, whichever model made them. Nil if there are none.
  var note: String? { copyNotes.isEmpty ? nil : copyNotes.map(\.text).joined(separator: "\n\n") }

  /// The last change of a document says it for all of them.
  func noteCopy(_ text: String, of document: String) {
    copyNotes.removeAll { $0.document == document }
    copyNotes.append((document, text))
  }

  /// Saves a new file under a free name. `earlier` names one this task made before, which this replaces.
  func save(name: String, content: SaveContent, replacing earlier: String? = nil) async throws -> SavedFile {
    guard !isFinished else { throw FileModeError.inactive }
    let index = earlier.flatMap { earlier in made.firstIndex { $0.file.name == earlier } }
    let request = SaveRequest(name: index.map { made[$0].file.name } ?? name, content: content, folder: nil,
                              destination: destination, conversationID: conversationID)
    do {
      let plan = try SavePlan(name: request.name, folder: nil, destination: destination)
      guard await saves.mayCreate(plan, in: destination) else {
        throw FileModeError.declined("\(plan.name) wasn’t created.")
      }
      let place = if let index { made[index].place } else {
        try await saves.open(destination, conversationID: conversationID, isTemporary: isTemporary)
      }
      // ChatGPT's calls run on their own, so Stop or a lost connection can end the task during one.
      guard !isFinished || index != nil else { throw FileModeError.inactive }
      let file: SavedFile
      do { file = try await saves.write(content, plan, to: place, replacingSaved: index != nil) } catch {
        if index == nil { await saves.files.finish(workspace: place.workspace) }
        throw error
      }
      if isFinished, index == nil {
        // No card will show this file.
        await saves.files.finish(workspace: place.workspace)
        await undo(file)
        throw FileModeError.inactive
      }
      if let index, made[index].file.name == file.name { made[index].file = file } else { made.append(Made(place: place, file: file)) }
      refused = nil
      return file
    } catch {
      if error is SaveFolderDenied { refused = SaveCard(request, error) }
      throw error
    }
  }

  /// Ends the task's hold on the folders, and gives a card for each file. After Stop took the reply away,
  /// nothing would show them, so they go too.
  func finish(keeping: Bool) async -> [SaveCard] {
    isFinished = true
    var cards: [SaveCard] = []
    var workspaces: Set<ObjectIdentifier> = []
    for item in made {
      if workspaces.insert(ObjectIdentifier(item.place.workspace)).inserted { await saves.files.finish(workspace: item.place.workspace) }
      if keeping { cards.append(SaveCard(item.file)) }
      else { await undo(item.file) }
    }
    return cards + (keeping ? [refused].compactMap(\.self) : [])
  }

  private func undo(_ file: SavedFile) async {
    if let change = saves.files.changes.first(where: { $0.id == file.changeSetID }) { await saves.files.undo(change) }
  }
}
