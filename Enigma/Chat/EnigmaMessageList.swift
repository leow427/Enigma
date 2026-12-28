import AppKit
import SwiftUI

// The conversation: the person's messages as right-aligned
// bubbles, and replies in the serif with the character, or the mark, in a
// 30 pt slot beside them and a monospace meta line under them. AppShellView
// owns the chat and every action; these views only lay it out, so the compact
// panel can reuse them at its narrower width.

/// The chat's scrolling list. It opens at the bottom, follows new content only
/// while the reader stays at the end, and AppShellView gives it a new identity
/// for each chat.
struct EnigmaMessageList<Revision: View>: View {
  let transcript: ConversationTranscript
  /// Changes with anything that should keep a reader at the bottom following it.
  let scrollRevision: String
  /// Changes when the person sends a message, which brings the end back into view.
  var sendRevision = ""
  let activityExpansion: (UUID) -> Binding<Bool>
  /// Messages typed while a reply ran, drawn after the chat with a dashed
  /// outline. They're never part of the transcript.
  var queued: [QueuedMessage] = []
  var sendQueuedNow: (UUID) -> Void = { _ in }
  var cancelQueued: (UUID) -> Void = { _ in }
  /// A quiet monospace line under the messages, in the replies' meta style,
  /// like the note that a chat kept from the panel is now saved. It's never
  /// part of the transcript.
  var footnote: String? = nil
  /// Regenerates a reply from its question's id (F3), dropping what came after; nil draws no button.
  var regenerate: ((UUID) -> Void)? = nil
  /// Whether Regenerate can run now: not while a reply runs or messages wait. Edit waits for the same.
  var canRegenerate = false
  /// Sends a message again with new text (F9), dropping what came after; nil draws no pencil.
  var edit: ((UUID, String) -> Void)? = nil
  /// Where the running request goes, for its reply's status line.
  var runsIn: ChatMode? = nil
  /// The reply copied from the keyboard last.
  var copied: CopiedReply? = nil
  /// The message open in its editor, and any message's text there: nil while it's shown as sent.
  var messageEdit: MessageEdit? = nil
  var editText: (UUID) -> Binding<String?> = { _ in .constant(nil) }
  /// Why the last request failed, for the card in its reply, where the character stands on it, and
  /// whether it can be answered now.
  var failure: ReplyFailure? = nil
  var failureSlot: EnigmaCharacterSlotID? = nil
  var canAnswerFailure = false
  var answerFailure: (ReplyFailure.Answer) -> Void = { _ in }
  /// The Save buttons and the saved-file cards (F39); nil draws no buttons.
  var saving: ChatSaving? = nil
  /// File Mode is changing files, so a saved file can't be undone yet.
  var isUndoDisabled = false
  /// What that card shows, so its row is drawn again when it changes.
  var revisionState: (ChatMessage) -> SelectionRevisionState? = { _ in nil }
  /// The /edit revision card under a reply, if it has one.
  @ViewBuilder let revision: (ChatMessage) -> Revision
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @StateObject private var end = ChatEnd()

  /// Between one exchange and the next, and between a message and its reply.
  static var exchangeSpacing: CGFloat { 22 }
  static var replySpacing: CGFloat { 16 }

  @Environment(\.enigmaTourDemo) private var isTourDemo

  var body: some View {
    GeometryReader { proxy in
      ScrollView {
        // Not lazy: a LazyVStack sizes rows it hasn't drawn from an estimate,
        // so after a tall reply a new message can grow the chat by hundreds of
        // points of empty space, and following the end scrolls into it. A plain
        // stack keeps exact heights but lays out every row on each update:
        // fine for the short chats Enigma intends, slower in very long ones.
        VStack(alignment: .leading, spacing: 0) {
          ForEach(Array(transcript.rows.enumerated()), id: \.element.id) { index, row in
            rowView(row)
              .padding(.top, index == 0 ? 0 : spacing(before: row))
          }
          ForEach(Array(queued.enumerated()), id: \.element.id) { index, message in
            EnigmaQueuedMessage(message: message, sendNow: { sendQueuedNow(message.id) },
                                cancel: { cancelQueued(message.id) })
              .padding(.top, index == 0 && transcript.rows.isEmpty ? 0 : Self.replySpacing)
              .transition(.opacity)
          }
          if let footnote {
            EnigmaFootnote(text: footnote)
              .padding(.top, transcript.rows.isEmpty && queued.isEmpty ? 0 : Self.replySpacing)
          }
        }
        .frame(maxWidth: MainPageLayout.columnMaximumWidth)
        .allowsHitTesting(!isTourDemo)
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 14)
        // Messages gather by the composer, as in the mockups.
        .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .bottom)
        .background(ConversationScrollObserver(contentRevision: scrollRevision, sendRevision: sendRevision, end: end)
          .allowsHitTesting(false))
        .animation(reduceMotion ? .easeOut(duration: 0.2) : EnigmaMotion.rowEnter.animation,
                   value: transcript.rows.map(\.id))
        .animation(reduceMotion ? .easeOut(duration: 0.2) : EnigmaMotion.rowEnter.animation, value: queued.map(\.id))
      }
      .defaultScrollAnchor(.bottom, for: .initialOffset)
      .defaultScrollAnchor(.top, for: .alignment)
      .overlay(alignment: .bottom) {
        if end.isAway && !isTourDemo {
          ChatEndButton(action: end.goBack)
            .padding(.bottom, 12)
            .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.12)),
                                    removal: .opacity.animation(.easeOut(duration: 0.08))))
        }
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .chatEndRequested)) { _ in if !isTourDemo { end.goBack() } }
  }

  private func spacing(before row: ConversationTranscript.Row) -> CGFloat {
    if case .reply = row { return Self.replySpacing }
    return Self.exchangeSpacing
  }

  private func rowView(_ row: ConversationTranscript.Row) -> some View {
    var key = EnigmaMessageRowKey(row: row, canRegenerate: canRegenerate, regenerates: regenerate != nil)
    var expansion: Binding<Bool>?
    switch row {
    case .message(let message):
      key.edits = edit != nil && transcript.editableMessageIDs.contains(message.id)
      key.editKeepsActions = transcript.editsKeepActions.contains(message.id)
      key.editedText = messageEdit?.messageID == message.id ? messageEdit?.text : nil
    case .reply(let reply):
      let binding = activityExpansion(reply.activity?.id ?? reply.id)
      key.isActivityExpanded = binding.wrappedValue
      key.revision = reply.message.flatMap(revisionState)
      if let failure, failure.replyID == reply.message?.id, !reply.isInProgress {
        key.failure = failure
        key.failureSlot = failureSlot
        key.canAnswerFailure = canAnswerFailure
      }
      key.isUndoDisabled = isUndoDisabled && reply.message?.saveCards != nil
      key.saves = saving != nil
      key.runsIn = reply.isInProgress ? runsIn : nil
      key.keyboardCopies = copied.flatMap { $0.messageID == reply.message?.id ? $0.count : nil } ?? 0
      expansion = binding
    case .summaryMarker: break
    }
    return EnigmaMessageRow(key: key, expandedActivity: expansion, regenerate: regenerate, edit: edit,
                            editText: editText, answerFailure: answerFailure, saving: saving, revision: revision)
      .equatable()
      .transition(transition(for: row))
  }

  private func transition(for row: ConversationTranscript.Row) -> AnyTransition {
    guard !reduceMotion else { return .opacity }
    switch row {
    case .message, .reply: return .opacity.combined(with: .offset(y: 8))
    case .summaryMarker: return .opacity
    }
  }
}

/// Everything a row shows. A field missing here leaves a row out of date.
struct EnigmaMessageRowKey: Equatable, Sendable {
  let row: ConversationTranscript.Row
  var canRegenerate = false
  var regenerates = false
  var edits = false
  var editKeepsActions = false
  var editedText: String?
  var isActivityExpanded = false
  var runsIn: ChatMode?
  var keyboardCopies = 0
  var revision: SelectionRevisionState?
  var failure: ReplyFailure?
  var failureSlot: EnigmaCharacterSlotID?
  var canAnswerFailure = false
  var saves = false
  var isUndoDisabled = false
}

/// What the /edit card under a reply shows.
struct SelectionRevisionState: Equatable, Sendable {
  let revision: SelectionRevision
  let isDisabled: Bool
  var canReplace = true
  var appName: String?
  var original: String?
  /// Whether ⌘↩ replaces the text.
  var takesKey = false
}

/// One row of the chat, drawn again only when its key changes, so typing in the composer or a reply
/// streaming below leaves it alone. Its closures aren't compared: they read the chat when called.
struct EnigmaMessageRow<Revision: View>: View, Equatable {
  let key: EnigmaMessageRowKey
  let expandedActivity: Binding<Bool>?
  let regenerate: ((UUID) -> Void)?
  let edit: ((UUID, String) -> Void)?
  let editText: (UUID) -> Binding<String?>
  let answerFailure: (ReplyFailure.Answer) -> Void
  let saving: ChatSaving?
  let revision: (ChatMessage) -> Revision

  nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.key == rhs.key }

  var body: some View {
    switch key.row {
    case .message(let message):
      EnigmaUserMessage(message: message,
                        edit: key.edits ? edit.map { edit in { edit(message.id, $0) } } : nil,
                        canEdit: key.canRegenerate,
                        editedText: editText(message.id),
                        editNote: key.editKeepsActions ? ConversationTranscript.editKeepsActionsNote : nil)
    case .summaryMarker:
      EnigmaFootnote(text: ConversationTranscript.summaryMarkerText)
    case .reply(let reply):
      EnigmaReplyView(reply: reply, expandedActivity: expandedActivity,
                      regenerate: regenerate, canRegenerate: key.canRegenerate,
                      runsIn: key.runsIn, keyboardCopies: key.keyboardCopies,
                      failure: key.failure.map { failure in
                        EnigmaFailureCard(failure: failure, slot: key.failureSlot, isEnabled: key.canAnswerFailure,
                                          answer: answerFailure)
                      }, saving: saving, isUndoDisabled: key.isUndoDisabled) {
        if let message = reply.message { revision(message) }
      }
    }
  }
}

/// A quiet monospace line under the messages, in the meta line's style.
struct EnigmaFootnote: View {
  let text: String
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    Text(text)
      .font(EnigmaTypography.mono(11))
      .foregroundStyle(palette.textTertiary.color)
      .frame(maxWidth: .infinity, alignment: .leading)
      .enigmaTestMarker("Chat footnote \(text)")
  }
}

// MARK: The person's message

/// Something the person sent: a `userBubble` on the right, with any attached
/// files, sent image and the selection it carried above it.
struct EnigmaUserMessage: View {
  static let editLabel = "Edit message"
  let message: ChatMessage
  /// Sends the message again with the edited text (F9); nil draws no pencil.
  var edit: ((String) -> Void)? = nil
  var canEdit = false
  /// The text being edited in place; nil while the message is shown as sent. The chat keeps it, so it
  /// outlives this row, and always reads as typed now.
  @Binding var editedText: String?
  /// Under the editor: what editing this message won't undo.
  var editNote: String? = nil
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.chatTextSize) private var size
  @State private var isHovered = false
  @FocusState private var isEditorFocused: Bool
  /// Only the pencil takes focus: an edit handed back mustn't take the keys from the composer.
  @State private var focusesEditor = false

  /// The mockup's 78% of the chat column.
  static let maximumWidth: CGFloat = 530

  init(message: ChatMessage, edit: ((String) -> Void)? = nil, canEdit: Bool = false,
       editedText: Binding<String?> = .constant(nil), editNote: String? = nil) {
    self.message = message
    self.edit = edit
    self.canEdit = canEdit
    _editedText = editedText
    self.editNote = editNote
  }

  var body: some View {
    VStack(alignment: .trailing, spacing: 6) {
      if let attachments = message.attachments {
        ForEach(attachments.indices, id: \.self) { index in
          HStack(spacing: 5) {
            Image(systemName: attachments[index].isDirectory ? "folder" : "doc")
              .font(EnigmaTypography.symbol(10.5))
              .accessibilityHidden(true)
            Text(attachments[index].name).lineLimit(2)
          }
          .font(EnigmaTypography.mono(11.5))
          .foregroundStyle(palette.textSecondary.color)
          .accessibilityElement(children: .combine)
          .accessibilityLabel("Attached \(attachments[index].isDirectory ? "folder" : "file") \(attachments[index].name)")
        }
      }
      if let data = message.imagePreview, let image = NSImage(data: data) {
        SentImagePreview(image: image)
      }
      // The selection is its own bubble over the message it went with (B22).
      ForEach(message.contexts ?? [], id: \.id) { context in
        VStack(alignment: .leading, spacing: 3) {
          Text(context.title)
            .font(EnigmaTypography.mono(11.5, weight: .medium))
            .foregroundStyle(palette.accentText.color)
          Text(context.preview)
            .font(EnigmaTypography.ui(12))
            .foregroundStyle(palette.textSecondary.color)
            .lineLimit(3)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .background(palette.userBubble.color, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Sent with your message: \(context.title). \(context.preview)")
        .enigmaTestMarker("Sent selection")
      }
      if let editedText, edit != nil {
        editor(editedText)
      } else if !message.content.isEmpty {
        Text(verbatim: message.content)
          .font(size.message)
          .lineSpacing(size.tightLineSpacing)
          .foregroundStyle(palette.textPrimary.color)
          .textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 13)
          .padding(.vertical, 8)
          .background(palette.userBubble.color, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
          .selectableTextLabel("You: " + message.content)
          .enigmaTestMarker("Your message")
          // In the bubble's left margin, as a queued message's x is, so a message is no taller for it.
          .overlay(alignment: .leading) {
            if edit != nil {
              ChatIconButton(symbol: "pencil", label: Self.editLabel, isEmphasized: isHovered && canEdit,
                             size: 13, weight: .bold, height: 24, isHiddenAtRest: true) {
                focusesEditor = true
                editedText = message.content
              }
              .disabled(!canEdit)
              .offset(x: -30)
            }
          }
      }
    }
    .frame(maxWidth: Self.maximumWidth, alignment: .trailing)
    .padding(.leading, 48)
    .frame(maxWidth: .infinity, alignment: .trailing)
    .contentShape(Rectangle())
    .onHover { isHovered = $0 }
    // An edit that failed, or was stopped, before its reply started comes back to be sent again.
    .onChange(of: editedText == nil) { _, isClosed in if isClosed { focusesEditor = false } }
  }

  /// Asked again until it holds: the first ask is lost while the message field gives the keyboard up.
  /// Typing then goes on from the message's end.
  private func takeKeyboard() async {
    for _ in 0..<25 where !isEditorFocused && !Task.isCancelled {
      isEditorFocused = true
      try? await Task.sleep(for: .milliseconds(20))
    }
    if isEditorFocused, let field = NSApp.keyWindow?.firstResponder as? NSTextView, field.isFieldEditor {
      field.moveToEndOfDocument(nil)
    }
  }

  /// The message's text in its bubble, editable, with Cancel and Send under it. Return sends,
  /// Escape cancels, and nothing changes until Send.
  @ViewBuilder private func editor(_ text: String) -> some View {
    let prompt = Self.editedPrompt(text)
    TextField("", text: Binding(get: { editedText ?? "" }, set: { text in
      // The field writes back as it ends editing; once sent or cancelled, that mustn't reopen it.
      if editedText != nil { editedText = text }
    }), axis: .vertical)
      .textFieldStyle(.plain)
      .font(size.message)
      .lineSpacing(size.tightLineSpacing)
      .foregroundStyle(palette.textPrimary.color)
      .tint(palette.accent.color)
      .focused($isEditorFocused)
      .onSubmit(send)
      // As in the composer, Shift-Return starts a new line; Return alone sends.
      .onKeyPress(.return, phases: .down) { press in
        guard press.modifiers.contains(.shift), let field = NSApp.keyWindow?.firstResponder as? NSTextView else { return .ignored }
        field.insertNewlineIgnoringFieldEditor(nil)
        return .handled
      }
      .onExitCommand { editedText = nil }
      .padding(.horizontal, 13)
      .padding(.vertical, 8)
      .frame(minWidth: 220, alignment: .leading)
      .background(palette.userBubble.color, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .enigmaFocusRing(isEditorFocused, palette: palette, cornerRadius: 16, outset: 0)
      .accessibilityLabel("Edit your message")
      .enigmaTestMarker("Message editor")
      .task { if focusesEditor { await takeKeyboard() } }
    if let editNote {
      Text(editNote)
        .font(EnigmaTypography.mono(11))
        .foregroundStyle(palette.textSecondary.color)
        .fixedSize(horizontal: false, vertical: true)
        .enigmaTestMarker("Edit note")
    }
    HStack(spacing: 8) {
      Button("Cancel") { editedText = nil }
        .enigmaButtonStyle(.secondary)
        .enigmaTestMarker("Cancel edit")
      Button("Send", action: send)
        .enigmaButtonStyle(.compactPrimary)
        .disabled(prompt.isEmpty || !canEdit)
        .enigmaTestMarker("Send edit")
    }
  }

  /// Reads the text as typed now, which may be newer than the last render.
  private func send() {
    let prompt = Self.editedPrompt(editedText ?? "")
    guard !prompt.isEmpty, canEdit, let edit else { return }
    editedText = nil
    edit(prompt)
  }

  /// An edit is a plain chat turn, as Regenerate replays: typed commands are dropped, not run.
  static func editedPrompt(_ text: String) -> String {
    ComposerCommands(text).prompt.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// A message waiting to send: the person's bubble with a dashed outline in
/// place of its fill, an x that cancels it, and under it "Send now" with a
/// clock, so it reads as waiting rather than sent. It turns into an ordinary,
/// solid bubble once it's sent.
struct EnigmaQueuedMessage: View {
  let message: QueuedMessage
  let sendNow: () -> Void
  let cancel: () -> Void
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.chatTextSize) private var size

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    VStack(alignment: .trailing, spacing: 4) {
      Text(verbatim: message.text)
        .font(size.message)
        .lineSpacing(size.tightLineSpacing)
        .foregroundStyle(palette.textSecondary.color)
        // Selectable, as a sent message is: editing one means copying it before cancelling.
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .overlay { EnigmaEdgeStroke(shape: shape, isDashed: true) }
        .selectableTextLabel("Queued: " + message.text)
        .enigmaTestMarker("Queued message")
        // In the bubble's left margin, so the bubble is as wide as it will be once sent.
        .overlay(alignment: .leading) {
          Button(action: cancel) {
            Image(systemName: "xmark").font(EnigmaTypography.symbol(10))
          }
          .enigmaIconButtonStyle(size: CGSize(width: 22, height: 22))
          .accessibilityLabel("Cancel queued message: " + message.text)
          .help("Cancel this message")
          .enigmaTestMarker("Cancel queued message")
          .offset(x: -26)
        }
      Button(action: sendNow) {
        HStack(spacing: 4) {
          Image(systemName: "clock").font(EnigmaTypography.symbol(10)).accessibilityHidden(true)
          Text("Send now")
        }
        .font(EnigmaTypography.mono(11))
      }
      .enigmaButtonStyle(.text)
      .accessibilityLabel("Send now: " + message.text)
      .help("Send this message now, stopping any reply")
      .enigmaTestMarker("Send queued message now")
    }
    .frame(maxWidth: EnigmaUserMessage.maximumWidth, alignment: .trailing)
    .padding(.leading, 48)
    .frame(maxWidth: .infinity, alignment: .trailing)
  }
}

/// An image sent with a message, kept small and in proportion, with a `border` edge.
struct SentImagePreview: View {
  let image: NSImage
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    let scale = min(1, 120 / max(1, image.size.width), 96 / max(1, image.size.height))
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    Image(nsImage: image)
      .resizable()
      .scaledToFit()
      .frame(width: image.size.width * scale, height: image.size.height * scale)
      .clipShape(shape)
      .enigmaEdge(shape)
      .accessibilityLabel("Image attached to your message")
  }
}

// MARK: Replies

/// One of Enigma's replies: the character's slot, or the mark, on the left;
/// then the activity, the serif text, any revision card, and the meta line.
struct EnigmaReplyView<Revision: View>: View {
  let reply: ConversationTranscript.Reply
  var expandedActivity: Binding<Bool>?
  var regenerate: ((UUID) -> Void)?
  var canRegenerate = false
  var runsIn: ChatMode?
  var keyboardCopies = 0
  /// The card for a reply that failed, in place of its status line.
  var failure: EnigmaFailureCard?
  var saving: ChatSaving?
  var isUndoDisabled = false
  @ViewBuilder var revision: () -> Revision
  @Environment(\.enigmaPalette) private var palette
  /// Whether the pointer is over the reply, which brightens its copy and regenerate buttons.
  @State private var isHovered = false
  @State private var sourcesExpanded = false

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      // The slot's column; the slot itself rides in the overlay, which spans the reply's height.
      Color.clear.frame(width: ConversationTranscript.slotSize, height: 1)
      VStack(alignment: .leading, spacing: 8) {
        if let notice = reply.activity?.notice {
          Text(notice)
            .font(EnigmaTypography.mono(11))
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
        }
        // Above the text, from the moment the forecast arrives; the description streams in under it.
        ForEach(reply.weatherCards) { card in
          WeatherCardView(model: card)
        }
        ForEach(reply.message?.messageReceipts ?? []) { MessagesReceiptCard(receipt: $0) }
        if !reply.content.isEmpty {
          ChatMarkdownView(content: reply.content)
            .environment(\.saveCode, saveCode)
            .asksBeforeOpeningLinks()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Enigma's reply")
            .enigmaTestMarker("Reply")
        }
        revision()
        if let pins = reply.mapPins {
          MapCardView(pins: pins)
        }
        ForEach(reply.message?.saveCards ?? []) { card in
          SavedFileCard(card: card, isUndoDisabled: isUndoDisabled) { saving?.card($0, card.id) }
        }
        // Under the text, where the meta line goes once the reply is done, so nothing above it moves.
        // A failure's card says how it ended; the line stays only for the steps and sources it opens.
        if let activity = reply.activity, activity.showsStatus, failure == nil || activity.ranMoreThanTheModel {
          AssistantActivityView(activity: activity, runsIn: runsIn, expanded: expandedActivity)
        } else if reply.showsThinking {
          EnigmaThinkingLine()
        }
        failure
        if !reply.isInProgress, let message = reply.message {
          HStack(spacing: 8) {
            // Right under the reply, at the start of its meta line (owner, 2026-11-04): a row of its
            // own made every reply taller.
            if !reply.content.allSatisfy(\.isWhitespace) {
              ChatCopyButton(label: "Copy reply", isEmphasized: isHovered, size: CGSize(width: 24, height: 18),
                             keyboardCopies: keyboardCopies) {
                .reply(reply.content)
              }
              if let saving {
                SaveReplyButton(isEmphasized: isHovered) { saving.reply(message.id, $0) }
              }
            }
            if let regenerate, let question = reply.regeneratesFrom {
              ChatRegenerateButton(removesLaterMessages: !reply.isLatest, isEmphasized: isHovered) { regenerate(question) }
                .disabled(!canRegenerate)
            }
            let meta = ReplyMetaLine.styled(origin: message.origin, searched: reply.searched, date: message.createdAt, palette: palette)
            HStack(spacing: 0) {
              if let name = meta.name { Text(name).truncationMode(.middle) }
              Text(meta.rest).layoutPriority(1)
            }
              .font(EnigmaTypography.mono(11))
              .foregroundStyle(palette.textTertiary.color)
              .lineLimit(1)
              .accessibilityElement(children: .ignore)
              .accessibilityLabel(ReplyMetaLine.text(origin: message.origin, searched: reply.searched, date: message.createdAt))
              .enigmaTestMarker("Reply meta")
            if let activity = reply.activity, !activity.sources.isEmpty {
              ReplySourcesButton(activity: activity, isExpanded: $sourcesExpanded)
            }
            Spacer(minLength: 0)
          }
          .padding(.top, 2)
          if sourcesExpanded, let activity = reply.activity, !activity.sources.isEmpty {
            ReplySourceList(activity: activity).asksBeforeOpeningLinks().transition(.opacity)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
      .onHover { isHovered = $0 }
    }
    .overlay(alignment: .topLeading) {
      EnigmaReplySlot(reply: reply)
    }
  }

  private var saveCode: ((String, String?, String?) async -> Bool)? {
    guard !reply.isInProgress, let saving, let id = reply.message?.id else { return nil }
    return { await saving.code($0, $1, $2, id) }
  }
}

/// Regenerate reply (F3), beside Copy reply and styled like it: dimmed until hover or focus.
struct ChatRegenerateButton: View {
  static let label = "Regenerate reply"
  static let earlierLabel = "Regenerate reply and remove later messages"
  var removesLaterMessages = false
  var isEmphasized = true
  let action: () -> Void

  var body: some View {
    ChatIconButton(symbol: "arrow.clockwise", label: removesLaterMessages ? Self.earlierLabel : Self.label, isEmphasized: isEmphasized, action: action)
  }
}

/// A small icon under a message or reply, brighter while the pointer is over it.
struct ChatIconButton: View {
  let symbol: String
  let label: String
  var isEmphasized = true
  var size: CGFloat = 11.5
  var weight: Font.Weight = .regular
  var width: CGFloat = 24
  var height: CGFloat = 18
  /// Drawn in `accentText`, as a check mark is.
  var isActive = false
  /// Shown only while emphasized or focused, rather than dimmed.
  var isHiddenAtRest = false
  let action: () -> Void
  private var frame: CGSize { CGSize(width: width, height: height) }
  /// Too faint to see. At zero it couldn't be clicked and would leave the accessibility tree.
  private static let hidden = 0.01
  @FocusState private var isFocused: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(EnigmaTypography.symbol(size))
        .fontWeight(weight)
    }
    .buttonStyle(EnigmaIconButtonStyle(isActive: isActive, size: frame, isFocused: isFocused))
    .enigmaIconHitArea(frame)
    .focused($isFocused)
    .focusEffectDisabled()
    .opacity(isHiddenAtRest && !isEmphasized && !isFocused ? Self.hidden
             : ChatCopyButton.opacity(isEmphasized: isEmphasized, isFocused: isFocused, copied: isActive))
    .animation(reduceMotion ? nil : EnigmaMotion.menu.animation, value: isEmphasized)
    .help(label)
    .accessibilityLabel(label)
    .enigmaTestMarker(label)
  }
}

extension EnigmaReplyView where Revision == EmptyView {
  init(reply: ConversationTranscript.Reply, expandedActivity: Binding<Bool>? = nil) {
    self.init(reply: reply, expandedActivity: expandedActivity) { EmptyView() }
  }
}

/// The 30 pt square beside a reply, in a track as tall as the reply. Earlier
/// replies keep the outline mark at its top; the latest reply's track holds
/// the character's slot.
private struct EnigmaReplySlot: View {
  let reply: ConversationTranscript.Reply

  var body: some View {
    let size = ConversationTranscript.slotSize
    Color.clear
      .frame(width: size)
      .frame(maxHeight: .infinity)
      .overlay(alignment: .top) {
        if reply.isLatest {
          EnigmaLatestReplySlot(slot: reply.slot)
        } else {
          EnigmaReplyMark()
            .frame(width: size, height: size)
            .offset(y: ReplySlotPlacement.restingOffset)
            .enigmaTestMarker("Earlier reply mark")
        }
      }
      .allowsHitTesting(false)
  }
}

/// The outline that stands in for the character beside a reply it isn't at.
private struct EnigmaReplyMark: View {
  var body: some View {
    EnigmaMark(style: .outline)
      .frame(width: ConversationTranscript.markSize, height: ConversationTranscript.markSize)
      .opacity(0.55)
  }
}

extension EnvironmentValues {
  /// Whether the character has left the latest reply for a card that asks.
  @Entry var characterIsAsking = false
}

/// The character's slot beside the latest reply. It scrolls with the reply,
/// stays in view at the top of the chat while a long reply's start is
/// scrolled away, and is reported only while it's inside the visible chat, so
/// the character never floats over the window's edge. It waits for its first
/// measurement before it's reported. Only this one slot watches the scroll.
private struct EnigmaLatestReplySlot: View {
  let slot: EnigmaCharacterSlotID
  @State private var placement = ReplySlotPlacement.waiting
  @Environment(\.characterIsAsking) private var characterIsAsking

  var body: some View {
    let size = ConversationTranscript.slotSize
    Color.clear
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .overlay(alignment: .top) {
        Group {
          if placement.isVisible {
            Color.clear.enigmaCharacterSlot(id: slot, size: size, movesWithContent: true)
              .overlay { if characterIsAsking { EnigmaReplyMark().enigmaTestMarker("Asking reply mark") } }
          } else {
            Color.clear.frame(width: size, height: size)
          }
        }
        .offset(y: placement.offset)
      }
      .onGeometryChange(for: ReplySlotPlacement.self) { proxy in
        // The visible chat, in this track's own space.
        ReplySlotPlacement(trackHeight: proxy.size.height, viewport: proxy.bounds(of: .scrollView), slot: size)
      } action: { placement in
        self.placement = placement
      }
  }
}

/// Waiting for the first words when there's no activity to show. VoiceOver
/// reads "Thinking"; the character in the slot beside it thinks too.
private struct EnigmaThinkingLine: View {
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Text(EnigmaStatusLine.Status.busy.glyph)
      Text("thinking…")
    }
    .font(EnigmaTypography.mono(11.5))
    .foregroundStyle(palette.textSecondary.color)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Thinking")
  }
}
