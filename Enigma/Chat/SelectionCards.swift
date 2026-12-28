import SwiftUI

// Selection Context cards: the /edit revision card in a chat, the
// selected-text card over the composer, and the Accessibility card.

/// The text an /edit reply proposes: read it, compare it with the original, edit it, copy it, or put it
/// back. The text is the card, with no title: the character is already beside the reply.
struct SelectionRevisionCard: View {
  let revision: SelectionRevision
  /// A reply is running, so nothing can be edited or put back yet.
  let disabled: Bool
  /// The app the text came from, when its name is known.
  var appName: String?
  /// The text as it was, to compare.
  var original: String?
  /// Whether the app the text came from can still take it.
  var canReplace = true
  /// Whether ⌘↩ replaces the text: the card is the newest thing in the chat, and nothing is typed.
  var takesKey = false
  let update: (String) -> Void
  let replace: () -> Void
  private enum Shown {
    case proposal, original, editor
  }
  @State private var chosen = Shown.proposal
  @State private var marks = SelectionChangeMarks()
  @State private var copied = 0
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.chatTextSize) private var size
  @Environment(\.enigmaPasteboard) private var pasteboard

  /// What the marks compare. Typing changes nothing until it's done.
  private struct Comparison: Equatable {
    let original: String?
    let text: String
    let isEditing: Bool
  }

  /// The original is gone once its selection is removed from the chat.
  private var shown: Shown { chosen == .original && original == nil ? .proposal : chosen }
  private var editing: Bool { shown == .editor }
  private var showsOriginal: Bool { shown == .original }
  private var place: String { appName ?? "the app you came from" }
  /// What to do about a replacement that wasn't sent.
  private var problem: String {
    revision.problem ?? "Check that \(place) is open and Enigma has Accessibility. Password fields can't be replaced."
  }
  private var isDone: Bool { revision.isSent }
  private var replaces: Bool { canReplace && !disabled && !revision.text.isEmpty && !isDone && !revision.isApplying }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if editing { editor } else { text }
      status
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 0) {
          quietButtons
          Spacer(minLength: 12)
          if !isDone { replaceButton }
        }
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 0) { quietButtons }
          if !isDone { replaceButton.frame(maxWidth: .infinity, alignment: .trailing) }
        }
      }
    }
    .enigmaCard()
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Revised text")
    .preference(key: EditsRevision.self, value: editing ? [revision.id] : [])
    .onChange(of: revision.status) { _, status in
      if case .sent = status, editing { chosen = .proposal }
      // ⌘↩ works from anywhere in the window, so VoiceOver may not be on the card.
      switch status {
      case .sent: SpokenStatus.announce("Replaced in \(place).")
      case .failed: SpokenStatus.announce("Not replaced. \(problem)")
      case .pastesByItself, .ready, .applying: break
      }
    }
    .task(id: Comparison(original: original, text: revision.text, isEditing: editing)) {
      guard !editing, let original, marks.text != revision.text else { return }
      let text = revision.text
      let found = await Task.detached(priority: .userInitiated) { SelectionChangeMarks(from: original, to: text) }.value
      if !Task.isCancelled { marks = found }
    }
    .task(id: copied) {
      guard copied > 0 else { return }
      try? await Task.sleep(for: ChatCopyButton.confirmationDuration)
      if !Task.isCancelled { copied = 0 }
    }
  }

  private var text: some View {
    ScrollView {
      Text(showsOriginal ? AttributedString(original ?? "") : marks.marked(revision.text, with: palette.userBubble.color))
        .font(size.reply)
        .lineSpacing(size.lineSpacing)
        .foregroundStyle((showsOriginal ? palette.textSecondary : palette.textPrimary).color)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
        .enigmaTestMarker(showsOriginal ? "Original text" : "Proposed text")
    }
    .frame(maxHeight: 240)
    .fixedSize(horizontal: false, vertical: true)
  }

  private var editor: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    return TextEditor(text: Binding(get: { revision.text }, set: { update($0) }))
      .font(size.reply)
      .foregroundStyle(palette.textPrimary.color)
      .scrollContentBackground(.hidden)
      .padding(6)
      .frame(minHeight: 120, maxHeight: 240)
      .background(palette.background.color, in: shape)
      .overlay { shape.strokeBorder(palette.accent.color, lineWidth: 1.5) }
      .tint(palette.accent.color)
      .disabled(disabled)
      .accessibilityLabel("Edit revised text")
  }

  /// Where the text goes, or whether it got there.
  @ViewBuilder private var status: some View {
    switch revision.status {
    case .sent: EnigmaPlaceLine(staysHere: true, text: "Replaced in \(place).")
    case .failed:
      VStack(alignment: .leading, spacing: 3) {
        EnigmaStatusLine(.problem, "Not replaced.")
        EnigmaNote(problem)
      }
    case .pastesByItself, .ready, .applying:
      if canReplace || revision.isApplying {
        EnigmaPlaceLine(staysHere: true, text: "Goes back into \(place), on this Mac.")
      } else {
        EnigmaNote("Select the text again to replace it, or copy this.")
      }
    }
  }

  @ViewBuilder private var quietButtons: some View {
    if !isDone {
      Button(editing ? "Done" : "Edit") { chosen = editing ? .proposal : .editor }
        .enigmaButtonStyle(.text)
        .disabled(disabled || revision.isApplying)
        .accessibilityLabel(editing ? "Done editing" : "Edit revised text")
        .enigmaTestMarker(editing ? "Done editing" : "Edit revised text")
        // The words line up with the text above.
        .padding(.leading, -8)
    }
    Button(copied > 0 ? "Copied" : "Copy") {
      if ChatCopy.write(ChatCopyPayload(plain: revision.text), to: pasteboard) { copied += 1 }
    }
    .enigmaButtonStyle(.text)
    .disabled(revision.text.isEmpty)
    .accessibilityLabel(copied > 0 ? "Copied" : "Copy revised text")
    .enigmaTestMarker(copied > 0 ? "Copied revised text" : "Copy revised text")
    .padding(.leading, isDone ? -8 : 0)
    if original != nil, !editing {
      Button(showsOriginal ? "Show edit" : "Show original") { chosen = showsOriginal ? .proposal : .original }
        .enigmaButtonStyle(.text)
        .enigmaTestMarker(showsOriginal ? "Show edit" : "Show original")
    }
  }

  private var replaceButton: some View {
    Button { chosen = .proposal; replace() } label: {
      HStack(spacing: 6) {
        Text(revision.status == .failed ? "Try again" : "Replace text")
        if takesKey { Text("⌘↩").font(EnigmaTypography.mono(11)) }
      }
    }
    .enigmaButtonStyle(.compactPrimary)
    .keyboardShortcut(takesKey && replaces ? KeyboardShortcut(.return, modifiers: .command) : nil)
    .disabled(!replaces)
    .accessibilityLabel(revision.status == .failed ? "Try again" : "Replace text")
    .enigmaTestMarker("Replace text")
  }
}

/// The revised texts open for editing: ⌘↩ belongs to them, not to a newer card.
struct EditsRevision: PreferenceKey {
  static let defaultValue: Set<UUID> = []
  static func reduce(value: inout Set<UUID>, nextValue: () -> Set<UUID>) { value.formUnion(nextValue()) }
}

/// The words of a revised text that aren't in the original, to mark. Nothing is marked when more than
/// half are new: a rewrite would be all marks.
struct SelectionChangeMarks: Equatable, Sendable {
  private(set) var text = ""
  private(set) var ranges: [Range<String.Index>] = []

  /// Past this many words a comparison would take too long to be worth it.
  static let wordLimit = 2_000

  init() {}

  init(from original: String, to text: String) {
    self.text = text
    let old = original.split(whereSeparator: \.isWhitespace)
    let new = text.split(whereSeparator: \.isWhitespace)
    guard !new.isEmpty, old.count <= Self.wordLimit, new.count <= Self.wordLimit else { return }
    let added = new.difference(from: old).insertions.compactMap { change in
      if case .insert(let offset, _, _) = change { offset } else { nil }
    }
    guard added.count * 2 <= new.count else { return }
    for (index, word) in added.enumerated() {
      // Words that changed together share one mark.
      if index > 0, added[index - 1] == word - 1, let last = ranges.indices.last {
        ranges[last] = ranges[last].lowerBound..<new[word].endIndex
      } else {
        ranges.append(new[word].startIndex..<new[word].endIndex)
      }
    }
  }

  /// `shown` with its marks, or plain while they are of another text.
  func marked(_ shown: String, with color: Color) -> AttributedString {
    var marked = AttributedString(shown)
    guard shown == text else { return marked }
    for range in ranges {
      if let range = Range(range, in: marked) { marked[range].backgroundColor = color }
    }
    return marked
  }
}

/// Selection Context needs Accessibility, and it isn't allowed yet.
struct AccessibilityNeededCard: View {
  let appName: String
  let openSettings: () -> Void
  @SelectionShortcutPhrase private var selectionShortcut

  var body: some View {
    EnigmaPlainCard(title: "Turn on Accessibility?", place: MacPermission.placeLine,
                    note: "Enigma can't read or replace selected text without it. Turn on \(appName) in System Settings, then \(selectionShortcut) with text selected.") {
      Button("Open Accessibility Settings…", action: openSettings)
        .enigmaButtonStyle(.compactPrimary)
        .enigmaTestMarker("Open Accessibility Settings…")
    }
  }
}
