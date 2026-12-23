import Foundation

/// The card under a reply for one saved file, or a save that failed (spec §6). A declaration only:
/// see `SaveFileType`.
struct SaveCard: Equatable, Sendable, Identifiable {
  enum Action: Equatable, Sendable { case open, showInFinder, undo, chooseFolder }

  var id = UUID()
  /// "Saved random_numbers.py".
  var title: String
  /// "In Documents › Enigma", then any note, each on its own line.
  var details: [String]
  var actions: [Action]
}

/// The reply Save menu's choices.
enum SaveReplyFormat: CaseIterable, Sendable { case word, pdf, markdown, plainText }

/// A protected new file waiting for the person's answer (spec §3.3).
struct SaveApproval: Equatable, Sendable, Identifiable {
  let id: UUID
  /// "Create config.json in MyProject?"
  let title: String
  /// The path inside the attached folder.
  let detail: String
}
