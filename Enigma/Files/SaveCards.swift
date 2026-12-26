import SwiftUI

/// The card under a reply for one saved file, or a save that failed (spec §6).
struct SaveCard: Equatable, Sendable, Identifiable {
  enum Action: String, Equatable, Sendable, Identifiable {
    case open = "Open", showInFinder = "Show in Finder", undo = "Undo", chooseFolder = "Choose Folder…"
    var id: Self { self }
  }

  var id = UUID()
  /// "Saved random_numbers.py".
  var title: String
  /// "In Documents › Enigma", then any note, each on its own line.
  var details: [String]
  var actions: [Action]
  /// The file, for as long as it's there.
  var file: SavedFile?
  /// The save that failed.
  var failed: SaveRequest?

  init(_ file: SavedFile) {
    title = "Saved \(file.name)"
    details = ["In \(file.folderName)"] + [file.typeNote, file.folderNote].compactMap(\.self)
    actions = [.open, .showInFinder, .undo]
    self.file = file
  }

  /// This card once its save was undone, with no file for the reply to name.
  var undone: SaveCard {
    guard let file else { return self }
    var card = SaveCard(file)
    card.id = id
    card.title = file.isReplacement ? "Restored the earlier \(file.name)" : "Removed \(file.name)"
    card.actions = []
    card.file = nil
    return card
  }

  init(_ request: SaveRequest, _ error: any Error) {
    let isDenied = error is SaveFolderDenied
    title = isDenied ? error.localizedDescription : "Couldn't save \(SaveName.cleaned(request.name))"
    details = [isDenied ? SaveFolderDenied.advice : error.localizedDescription]
    actions = isDenied ? [.chooseFolder] : []
    failed = request
  }
}

/// The reply Save menu's choices.
enum SaveReplyFormat: CaseIterable, Sendable {
  case word, pdf, markdown, plainText

  var title: String {
    switch self {
    case .word: "Word Document"
    case .pdf: "PDF"
    case .markdown: "Markdown"
    case .plainText: "Plain Text"
    }
  }

  var suffix: String {
    switch self {
    case .word: "docx"
    case .pdf: "pdf"
    case .markdown: "md"
    case .plainText: "txt"
    }
  }
}

/// A protected new file waiting for the person's answer (spec §3.3).
struct SaveApproval: Equatable, Sendable, Identifiable {
  let id: UUID
  /// "Create config.json in MyProject?"
  let title: String
  /// The path inside the attached folder.
  let detail: String
}

/// What the Save buttons in a chat do.
struct ChatSaving {
  let reply: (UUID, SaveReplyFormat) -> Void
  /// True once the file is saved.
  let code: (_ code: String, _ language: String?, _ textAbove: String?, _ reply: UUID) async -> Bool
  let card: (SaveCard.Action, UUID) -> Void
}

extension EnvironmentValues {
  /// Saves a code block of the reply around it. Nil draws no button, as while the reply is written.
  @Entry var saveCode: ((_ code: String, _ language: String?, _ textAbove: String?) async -> Bool)? = nil
}

/// Save code, left of Copy code: saves at once, then shows a check mark for a moment.
struct SaveCodeButton: View {
  let save: () async -> Bool
  @State private var isSaving = false
  @State private var saved = false
  @State private var reset: Task<Void, Never>?

  var body: some View {
    ChatIconButton(symbol: saved ? "checkmark" : "square.and.arrow.down", label: saved ? "Saved" : "Save code",
                   width: 26, height: 22, isActive: saved) {
      guard !isSaving else { return }
      isSaving = true
      Task {
        let worked = await save()
        isSaving = false
        guard worked else { return }
        saved = true
        reset?.cancel()
        reset = Task {
          try? await Task.sleep(for: ChatCopyButton.confirmationDuration)
          if !Task.isCancelled { saved = false }
        }
      }
    }
    .onDisappear {
      reset?.cancel()
      saved = false
    }
  }
}

/// Save reply, beside Copy reply: a menu of file types.
struct SaveReplyButton: View {
  static let label = "Save reply"
  let isEmphasized: Bool
  let save: (SaveReplyFormat) -> Void

  var body: some View {
    EnigmaMenu(Self.label, sections: Self.sections(save), style: .icon(isEmphasized: isEmphasized)) {
      Image(systemName: "square.and.arrow.down")
    }
    .help(Self.label)
  }

  static func sections(_ save: @escaping (SaveReplyFormat) -> Void) -> [EnigmaMenuSection] {
    [EnigmaMenuSection(items: SaveReplyFormat.allCases.map { format in
      EnigmaMenuItem(id: format, title: format.title) { save(format) }
    })]
  }
}

struct SavedFileCard: View {
  let card: SaveCard
  /// File Mode is changing files, so nothing can be undone yet.
  var isUndoDisabled = false
  let perform: (SaveCard.Action) -> Void
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      VStack(alignment: .leading, spacing: 4) {
        EnigmaCardTitle(card.title, systemImage: card.failed == nil ? "doc" : "exclamationmark.triangle")
        ForEach(Array(card.details.enumerated()), id: \.offset) { _, detail in
          Text(detail)
            .font(EnigmaTypography.ui(12.5))
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      if !card.actions.isEmpty {
        HStack(spacing: 7) {
          ForEach(card.actions) { action in
            Button(action.rawValue) { perform(action) }
              .enigmaButtonStyle(.secondary)
              .disabled(action == .undo && isUndoDisabled)
              .enigmaTestMarker(action.rawValue)
          }
        }
      }
    }
    .enigmaCard(padding: 12)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(card.title)
    .enigmaTestMarker("Card \(card.title)")
  }
}

/// Asks before a model creates a file whose name could change how other software behaves. Don't
/// Create is Escape, and Create has no key.
struct SaveApprovalCard: View {
  let approval: SaveApproval
  var slot: EnigmaCharacterSlotID?
  let answer: (Bool) -> Void

  static func ask(_ approval: SaveApproval) -> EnigmaAsk {
    EnigmaAsk(question: approval.title, subject: approval.detail, staysHere: true, place: "It would be a new file on this Mac.",
              note: "Other apps may read their settings from a file with this name.")
  }

  var body: some View {
    EnigmaAskCard(ask: Self.ask(approval), answers: [
      EnigmaAnswer(title: "Don't Create", kind: .safe) { answer(false) },
      EnigmaAnswer(title: "Create") { answer(true) },
    ], slot: slot)
  }
}
