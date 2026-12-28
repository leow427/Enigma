import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Text for the composer to insert at its caret, like `/` from the composer's
/// command button. A new value inserts it again, even with the same text.
struct SlashCommandInsertion: Equatable {
  let id = UUID()
  let text: String
}

/// The message field, with `/` commands highlighted as they're typed and an
/// inline list of the commands that match. Its colors come from `enigmaPalette`.
struct SlashCommandComposer: View {
  /// Where the inline command list opens: above the text, or below it, as when
  /// the composer sits high on the main page. `gap` is the distance from the
  /// text's edge to the list.
  enum SuggestionPlacement: Equatable {
    case above(gap: CGFloat)
    case below(gap: CGFloat)
  }

  @Binding var text: String
  @Binding var isFocused: Bool
  var isEnabled: Bool
  var fontSize: CGFloat = 15
  var availableCommands: [SlashCommand]
  var placeholder = "Ask anything..."
  var suggestionPlacement: SuggestionPlacement = .above(gap: 18)
  var insertion: SlashCommandInsertion?
  var submit: () -> Void
  @StateObject private var completion = CommandCompletionModel()
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.composerDrops) private var drops

  var body: some View {
    ZStack(alignment: .topLeading) {
      if text.isEmpty {
        placeholderText.allowsHitTesting(false).accessibilityHidden(true)
      }
      CommandTextEditor(text: $text, isFocused: $isFocused, isEnabled: isEnabled,
                        completion: completion, availableCommands: availableCommands,
                        fontSize: fontSize, colors: colors, submit: submit,
                        attach: drops?.attach, canAttach: drops?.canAttach, dropTarget: drops?.targetChanged)
        .frame(height: completion.height)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(alignment: suggestionAlignment) {
      if isFocused && isEnabled && !completion.commands.isEmpty { inlineSuggestions }
    }
    .onChange(of: insertion) { _, insertion in
      if let insertion { completion.insert(insertion.text) }
    }
  }

  private var placeholderText: some View {
    Text(placeholder).font(EnigmaTypography.ui(fontSize)).foregroundStyle(palette.textTertiary.color)
  }

  private var colors: CommandTextEditor.Colors {
    CommandTextEditor.Colors(text: palette.textPrimary.nsColor, command: palette.accentText.nsColor,
                             caret: palette.accent.nsColor)
  }

  private var suggestionAlignment: Alignment {
    switch suggestionPlacement {
    case .above: .bottomLeading
    case .below: .topLeading
    }
  }

  @ViewBuilder private var inlineSuggestions: some View {
    // The list opens in place, under the window's character stage, so the
    // stage hides the character where the list covers it.
    let suggestions = EnigmaSlashSuggestions(completion: completion)
      .enigmaCharacterCover(cornerRadius: EnigmaSlashSuggestions.cornerRadius)
      .background { suggestionsFrame }
    switch suggestionPlacement {
    case .above(let gap): suggestions.padding(.bottom, completion.height + gap)
    case .below(let gap): suggestions.padding(.top, completion.height + gap)
    }
  }

  /// Where the list is, so a container that grows to fit, like the compact
  /// panel, can make room for it.
  private var suggestionsFrame: some View {
    GeometryReader { proxy in
      Color.clear.preference(key: SlashSuggestionsFrame.self,
                             value: proxy.frame(in: .named(SlashSuggestionsFrame.coordinateSpace)))
    }
  }
}

/// The open command list's frame in the `coordinateSpace` of a container
/// that names it, or zero while it's closed.
struct SlashSuggestionsFrame: PreferenceKey {
  static let coordinateSpace = "SlashSuggestionsSpace"
  static let defaultValue: CGRect = .zero
  static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
    let next = nextValue()
    if next != .zero { value = next }
  }
}

/// The command list: an opaque `menu` surface with a
/// `border` edge, each command in monospace `accentText` beside its
/// description, and the one Return picks with the model picker's edge.
private struct EnigmaSlashSuggestions: View {
  static let cornerRadius: CGFloat = 10

  @ObservedObject var completion: CommandCompletionModel
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.enigmaTourDemo) private var isTourDemo

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(completion.commands.enumerated()), id: \.element) { index, command in
        let isSelected = index == completion.selected
        Button { completion.accept(command) } label: {
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(command.token)
              .font(EnigmaTypography.mono(12, weight: .medium))
              .foregroundStyle(palette.accentText.color)
              .frame(width: 92, alignment: .leading)
            Text(command.description)
              .font(EnigmaTypography.ui(12.5))
              .foregroundStyle(palette.textSecondary.color)
              .lineLimit(1)
            Spacer(minLength: 0)
            Text("⇥")
              .font(EnigmaTypography.mono(11))
              .foregroundStyle(palette.textTertiary.color)
              .opacity(isSelected ? 1 : 0)
              .accessibilityHidden(true)
          }
          .padding(.horizontal, 8)
          .padding(.vertical, 6)
          .contentShape(Rectangle())
          .background {
            if isSelected {
              RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(EnigmaEdge.control.color(in: palette, increasedContrast: contrast == .increased).color, lineWidth: 1.5)
            }
          }
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { if $0 { completion.hover(index) } }
        .accessibilityLabel(command.token + ", " + command.description)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .enigmaTestMarker("Slash command \(command.token)")
      }
    }
    .padding(5)
    .background(palette.menu.color, in: shape)
    .enigmaEdge(shape)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Slash commands")
    // The field keeps the focus, so VoiceOver is told which command Return would pick.
    .onChange(of: spokenSelection, initial: true) { _, text in if !isTourDemo { SpokenStatus.announce(text) } }
    .frame(width: 400)
    .fixedSize(horizontal: false, vertical: true)
  }

  private var spokenSelection: String? {
    guard completion.commands.indices.contains(completion.selected) else { return nil }
    let command = completion.commands[completion.selected]
    return SpokenStatus.row(command.token, detail: command.description, index: completion.selected,
                            count: completion.commands.count)
  }
}

@MainActor
final class CommandCompletionModel: ObservableObject {
  enum List {
    case closed
    /// The rows stand for the token `completion` was read from.
    case open(SlashCommand.Completion, ListHighlight<Int>)
  }

  @Published private(set) var list = List.closed
  @Published private(set) var height: CGFloat = 20
  weak var editor: SlashCommandTextView?
  var availableCommands = SlashCommand.allCases

  private var active: SlashCommand.Completion? {
    if case .open(let completion, _) = list { completion } else { nil }
  }
  var commands: [SlashCommand] { active?.commands ?? [] }
  var selected: Int {
    if case .open(_, let highlight) = list { highlight.row ?? 0 } else { 0 }
  }

  func hover(_ index: Int) {
    guard case .open(let completion, var highlight) = list else { return }
    highlight.hover(index)
    if highlight.row != selected { list = .open(completion, highlight) }
  }

  private func select(_ index: Int) {
    if let active { list = .open(active, ListHighlight(index)) }
  }

  func refresh() {
    guard let editor, editor.isEditable, !editor.hasMarkedText() else { dismiss(); return }
    let next = SlashCommand.completion(in: editor.string, selection: editor.selectedRange(),
                                      availableCommands: availableCommands)
    if next != active { list = next.map { .open($0, ListHighlight(0)) } ?? .closed }
    updateHeight()
  }

  func updateHeight() {
    guard let editor, let container = editor.textContainer, let layout = editor.layoutManager else { return }
    layout.ensureLayout(for: container)
    let measured = min(100, max(20, ceil(layout.usedRect(for: container).height)))
    if height != measured { height = measured }
  }

  @discardableResult
  func dismiss() -> Bool {
    guard case .open = list else { return false }
    list = .closed
    return true
  }

  func accept(_ command: SlashCommand) {
    guard let editor, let active, editor.isEditable, active.commands.contains(command),
          SlashCommand.completion(in: editor.string, selection: editor.selectedRange(),
                                  availableCommands: availableCommands) == active else { return }
    let source = editor.string as NSString
    let end = NSMaxRange(active.range)
    let hasSpace = end < source.length && source.substring(with: NSRange(location: end, length: 1)).first?.isWhitespace == true
    let replacement = command.token + (hasSpace ? "" : " ")
    guard editor.shouldChangeText(in: active.range, replacementString: replacement) else { return }
    editor.textStorage?.replaceCharacters(in: active.range, with: replacement)
    editor.setSelectedRange(NSRange(location: active.range.location + (replacement as NSString).length, length: 0))
    editor.didChangeText()
    dismiss()
    editor.window?.makeFirstResponder(editor)
  }

  /// Types `text` at the caret, or at the end when the editor doesn't have
  /// focus, with a space before it after a word, and gives the editor focus.
  /// Inserting `/` opens the command list.
  func insert(_ text: String) {
    guard let editor, editor.isEditable, !editor.hasMarkedText() else { return }
    let source = editor.string as NSString
    let hasFocus = editor.window?.firstResponder === editor
    var range = editor.selectedRange()
    if !hasFocus || range.location == NSNotFound || NSMaxRange(range) > source.length {
      range = NSRange(location: source.length, length: 0)
    }
    let previous = range.location > 0 ? source.substring(with: NSRange(location: range.location - 1, length: 1)) : ""
    let replacement = (previous.isEmpty || previous.first?.isWhitespace == true ? "" : " ") + text
    editor.window?.makeFirstResponder(editor)
    guard editor.shouldChangeText(in: range, replacementString: replacement) else { return }
    editor.textStorage?.replaceCharacters(in: range, with: replacement)
    editor.setSelectedRange(NSRange(location: range.location + (replacement as NSString).length, length: 0))
    editor.didChangeText()
    refresh()
  }

  func handle(_ event: NSEvent) -> Bool {
    guard !commands.isEmpty, editor?.hasMarkedText() == false,
          event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
    switch event.keyCode {
    case 53: return dismiss()
    case 125: select((selected + 1) % commands.count)
    case 126: select((selected + commands.count - 1) % commands.count)
    case 48, 36, 76: accept(commands[selected])
    default: return false
    }
    return true
  }
}

final class SlashCommandTextView: NSTextView {
  var completion: CommandCompletionModel?
  /// Plain text and command tokens, from the palette. The field sets them from
  /// the current theme; until then they're Paper's.
  var plainTextColor: NSColor = EnigmaPalette.paper.textPrimary.nsColor
  var commandTextColor: NSColor = EnigmaPalette.paper.accentText.nsColor
  var submit: (() -> Void)?
  var focusChanged: ((Bool) -> Void)?
  /// Text an input method is still composing, which AppKit doesn't report as a change.
  var compositionChanged: ((String) -> Void)?
  /// Whether `attach` would take anything now: a drag it would refuse isn't offered a drop.
  var canAttach: (@MainActor @Sendable () -> Bool)?
  /// Files and images dropped or pasted on the field (F4). Returns whether
  /// they were attached. Nil keeps AppKit's plain-text behavior.
  var attach: (@MainActor @Sendable (ComposerPasteboard.Item) -> Bool)? {
    didSet { if (attach == nil) != (oldValue == nil) { updateDragTypeRegistration() } }
  }
  /// A drag with files or an image is over the field, for the composer's highlight.
  var dropTargetChanged: (@MainActor @Sendable (Bool) -> Void)?

  override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
    // Keeps Paste enabled for image data and Finder files; `paste(_:)` takes them first.
    super.readablePasteboardTypes + (attach == nil ? [] : [.fileURL, .png, NSPasteboard.PasteboardType(UTType.jpeg.identifier), .tiff])
  }

  /// Hands files or image data on `pasteboard` to `attach`. False leaves the
  /// pasteboard to AppKit, as for text, including text that is a path.
  @discardableResult
  func attachItems(from pasteboard: NSPasteboard) -> Bool {
    guard let attach, let item = ComposerPasteboard.item(in: pasteboard) else { return false }
    _ = attach(item)
    return true
  }

  override func paste(_ sender: Any?) {
    if attachItems(from: .general) { return }
    super.paste(sender)
  }

  override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
    takesDrop(sender) ?? super.draggingEntered(sender)
  }

  override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
    takesDrop(sender) ?? super.draggingUpdated(sender)
  }

  /// What a drop of files or an image would do now, which can change while the drag is over the field.
  /// Nil leaves the drag to AppKit.
  private func takesDrop(_ sender: any NSDraggingInfo) -> NSDragOperation? {
    guard attach != nil, ComposerPasteboard.hasItem(sender.draggingPasteboard) else { return nil }
    let takes = canAttach?() != false
    dropTargetChanged?(takes)
    return takes ? .copy : []
  }

  override func draggingExited(_ sender: (any NSDraggingInfo)?) {
    dropTargetChanged?(false)
    super.draggingExited(sender)
  }

  /// A plain-text view refuses image data here, so take what `attach` handles.
  override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    (attach != nil && ComposerPasteboard.hasItem(sender.draggingPasteboard)) || super.prepareForDragOperation(sender)
  }

  /// A refused drop gets neither `performDragOperation` nor `draggingExited`.
  override func draggingEnded(_ sender: any NSDraggingInfo) {
    dropTargetChanged?(false)
    super.draggingEnded(sender)
  }

  override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    dropTargetChanged?(false)
    guard let attach, let item = ComposerPasteboard.item(in: sender.draggingPasteboard) else {
      return super.performDragOperation(sender)
    }
    return attach(item)
  }

  override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
    super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    suggestion = nil
    let marked = markedRange()
    if let string = string as? NSAttributedString, marked.location != NSNotFound {
      string.enumerateAttribute(Self.suggestionKey, in: NSRange(location: 0, length: string.length)) { value, range, _ in
        if value != nil { suggestion = NSRange(location: marked.location + range.location, length: range.length) }
      }
    }
    compositionChanged?(draft)
  }

  /// How AppKit tags the grey words it suggests, which it shows as marked text.
  static let suggestionKey = NSAttributedString.Key("NSTextCompletion")
  private var suggestion: NSRange?

  /// The text without a suggestion that hasn't been accepted: nobody typed that part.
  var draft: String {
    guard hasMarkedText(), let suggestion, NSMaxRange(suggestion) <= (string as NSString).length else { return string }
    return (string as NSString).replacingCharacters(in: suggestion, with: "")
  }

  /// Whether an input method is composing: AppKit's own suggestion is marked text too, but nobody typed it.
  var isComposing: Bool { hasMarkedText() && suggestion?.length != markedRange().length }

  /// Runs `change` with nothing reported as typed.
  func withoutReporting(_ change: () -> Void) {
    let reported = (delegate, compositionChanged)
    (delegate, compositionChanged) = (nil, nil)
    change()
    (delegate, compositionChanged) = reported
  }

  /// Replaces the draft, dropping text still being composed. The old undo steps describe text that
  /// is gone, so they go too: running one would raise, and leave undo stuck.
  func replaceDraft(with text: String, undo: UndoManager) {
    withoutReporting {
      // Without the delegate, ending a composition would leave its step with the window's undo.
      allowsUndo = false
      if hasMarkedText() {
        inputContext?.discardMarkedText()
        unmarkText()
      }
      string = text
      breakUndoCoalescing()
      allowsUndo = true
      highlightCommands()
    }
    undo.removeAllActions()
  }

  /// Shift-Return adds a line, also when an input method commits on it and passes the key on.
  static func isShiftReturn(_ event: NSEvent?) -> Bool {
    guard let event, event.type == .keyDown else { return false }
    return [36, 76].contains(event.keyCode)
      && event.modifierFlags.intersection([.shift, .option, .control, .command]) == .shift
  }

  override func keyDown(with event: NSEvent) {
    if completion?.handle(event) == true { return }
    if !hasMarkedText(), Self.isShiftReturn(event) {
      insertText("\n", replacementRange: selectedRange())
      return
    }
    if !hasMarkedText(), [36, 76].contains(event.keyCode),
       event.modifierFlags.intersection([.shift, .option, .control, .command]).isEmpty {
      submit?()
      return
    }
    super.keyDown(with: event)
  }

  override func becomeFirstResponder() -> Bool {
    let accepted = super.becomeFirstResponder()
    if accepted { focusChanged?(true) }
    return accepted
  }

  override func resignFirstResponder() -> Bool {
    let accepted = super.resignFirstResponder()
    if accepted {
      focusChanged?(false)
      DispatchQueue.main.async { [weak self] in
        guard let self, self.window?.firstResponder !== self else { return }
        self.completion?.dismiss()
      }
    }
    return accepted
  }

  /// Lets go of the keyboard because the app asked, so without reporting it: a report arrives a moment
  /// later, and could undo a focus the app has asked for since.
  func giveUpFocus() {
    let report = focusChanged
    focusChanged = nil
    window?.makeFirstResponder(nil)
    focusChanged = report
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    // Wrapping can change when the panel resizes without an edit.
    DispatchQueue.main.async { [weak self] in self?.completion?.updateHeight() }
  }

  func highlightCommands() {
    guard !hasMarkedText(), let storage = textStorage else { return }
    let font = NSFont.systemFont(ofSize: font?.pointSize ?? 15)
    // Only runs that look wrong are touched: restyling all of a long draft lays all of it out again.
    var changes: [(range: NSRange, color: NSColor)] = []
    func style(_ range: NSRange, _ color: NSColor) {
      guard range.length > 0 else { return }
      storage.enumerateAttributes(in: range) { attributes, run, _ in
        // By size: AppKit swaps in another font for Korean, Chinese, Japanese and emoji.
        if attributes[.foregroundColor] as? NSColor != color || (attributes[.font] as? NSFont)?.pointSize != font.pointSize {
          changes.append((run, color))
        }
      }
    }
    var end = 0
    for token in SlashCommand.tokens(in: string) {
      style(NSRange(location: end, length: token.range.location - end), plainTextColor)
      style(token.range, commandTextColor)
      end = NSMaxRange(token.range)
    }
    style(NSRange(location: end, length: storage.length - end), plainTextColor)
    if !changes.isEmpty {
      let selection = selectedRanges
      storage.beginEditing()
      for change in changes { storage.addAttributes([.foregroundColor: change.color, .font: font], range: change.range) }
      storage.endEditing()
      selectedRanges = selection
    }
    typingAttributes = [.foregroundColor: plainTextColor, .font: font]
  }
}

private struct CommandTextEditor: NSViewRepresentable {
  /// The text view's colors: text, highlighted commands, and the insertion point.
  struct Colors: Equatable {
    var text: NSColor
    var command: NSColor
    var caret: NSColor
  }

  @Binding var text: String
  @Binding var isFocused: Bool
  var isEnabled: Bool
  var completion: CommandCompletionModel
  var availableCommands: [SlashCommand]
  var fontSize: CGFloat = 15
  var colors: Colors
  var submit: () -> Void
  var attach: (@MainActor @Sendable (ComposerPasteboard.Item) -> Bool)?
  var canAttach: (@MainActor @Sendable () -> Bool)?
  var dropTarget: (@MainActor @Sendable (Bool) -> Void)?

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    let editor = SlashCommandTextView(frame: .zero)
    editor.isRichText = false
    editor.allowsUndo = true
    // Straight quotes and dashes stay as typed: code is pasted and typed here.
    editor.isAutomaticQuoteSubstitutionEnabled = false
    editor.isAutomaticDashSubstitutionEnabled = false
    editor.drawsBackground = false
    editor.textContainerInset = .zero
    editor.textContainer?.lineFragmentPadding = 0
    editor.isHorizontallyResizable = false
    editor.isVerticallyResizable = true
    editor.autoresizingMask = [.width]
    editor.textContainer?.widthTracksTextView = true
    editor.font = .systemFont(ofSize: fontSize)
    editor.plainTextColor = colors.text
    editor.commandTextColor = colors.command
    editor.insertionPointColor = colors.caret
    editor.setAccessibilityLabel("Message")
    editor.setAccessibilityHelp("Type slash for commands. Use arrow keys to choose, Tab or Return to complete, Escape to dismiss, and Shift Return for a new line.")
    editor.delegate = context.coordinator
    editor.completion = completion
    completion.editor = editor
    completion.availableCommands = availableCommands
    scroll.documentView = editor
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    context.coordinator.parent = self
    guard let editor = scroll.documentView as? SlashCommandTextView else { return }
    editor.isEditable = isEnabled
    context.coordinator.rejectsEdits = context.environment.enigmaTourDemo
    editor.submit = submit
    // The tour's read-only demo field takes no drops or pastes either.
    if context.environment.enigmaTourDemo { editor.attach = nil } else { editor.attach = attach }
    editor.canAttach = canAttach
    editor.dropTargetChanged = dropTarget
    if completion.availableCommands != availableCommands {
      completion.availableCommands = availableCommands
      DispatchQueue.main.async { completion.refresh() }
    }
    editor.focusChanged = { focused in
      DispatchQueue.main.async { context.coordinator.parent.isFocused = focused }
    }
    let needsFontUpdate = editor.font?.pointSize != fontSize
    if needsFontUpdate { editor.font = .systemFont(ofSize: fontSize) }
    let needsColorUpdate = editor.plainTextColor != colors.text || editor.commandTextColor != colors.command
    if needsColorUpdate {
      editor.plainTextColor = colors.text
      editor.commandTextColor = colors.command
    }
    if editor.insertionPointColor != colors.caret { editor.insertionPointColor = colors.caret }
    if needsColorUpdate, editor.draft == text, !needsFontUpdate, !editor.hasMarkedText() {
      editor.highlightCommands()
    }
    // Composed text is mirrored to `text`, so a difference is a draft the app replaced.
    editor.compositionChanged = { context.coordinator.parent.text = $0 }
    let isReplaced = editor.draft != text
    if isReplaced || (needsFontUpdate && !editor.hasMarkedText()) {
      if isReplaced {
        editor.replaceDraft(with: text, undo: context.coordinator.undo)
      } else {
        editor.withoutReporting { editor.highlightCommands() }
      }
      DispatchQueue.main.async { completion.refresh() }
    }
    if !isEnabled { DispatchQueue.main.async { completion.dismiss() } }
    if isFocused && isEnabled && editor.window?.firstResponder !== editor {
      DispatchQueue.main.async { [weak editor] in
        guard let editor, context.coordinator.parent.isFocused, editor.isEditable else { return }
        editor.window?.makeFirstResponder(editor)
      }
    } else if !isFocused && editor.window?.firstResponder === editor {
      // A click's focus is reported a turn later, so it may be on its way.
      DispatchQueue.main.async { [weak editor] in
        guard let editor, !context.coordinator.parent.isFocused, editor.window?.firstResponder === editor else { return }
        editor.giveUpFocus()
      }
    }
  }

  @MainActor
  final class Coordinator: NSObject, NSTextViewDelegate {
    var parent: CommandTextEditor
    /// Read-only keeps Return (the tour's next step) but refuses typing and pastes.
    var rejectsEdits = false
    /// The field's own, not the window's: a replaced draft clears it.
    let undo = UndoManager()
    init(_ parent: CommandTextEditor) { self.parent = parent }
    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
      !rejectsEdits
    }
    func undoManager(for view: NSTextView) -> UndoManager? { undo }
    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
      guard commandSelector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText() else { return false }
      if SlashCommandTextView.isShiftReturn(NSApp.currentEvent) {
        textView.insertText("\n", replacementRange: textView.selectedRange())
        return true
      }
      parent.submit()
      return true
    }
    func textDidChange(_ notification: Notification) {
      guard let editor = notification.object as? SlashCommandTextView else { return }
      parent.text = editor.draft
      editor.highlightCommands()
      parent.completion.refresh()
    }
    func textViewDidChangeSelection(_ notification: Notification) {
      parent.completion.refresh()
    }
  }
}

/// Whether typing goes somewhere other than the message field.
@MainActor
enum ComposerFocus {
  /// True while another text field beside the message field in `window` has focus. Anything else that
  /// takes no typing, as after clicking the page or Send, counts as free for the field to take.
  /// False for a window without a message field, such as Settings.
  static func isElsewhere(in window: NSWindow?) -> Bool {
    guard let window, let responder = window.firstResponder, responder is NSText,
          !(responder is SlashCommandTextView) else { return false }
    return window.contentView.map(containsMessageField) ?? false
  }

  /// True when nothing at all in the window with the message field has the keyboard.
  static func isNowhere(in window: NSWindow) -> Bool {
    window.firstResponder === window && window.contentView.map(containsMessageField) == true
  }

  static var isNowhere: Bool { NSApp.windows.contains(where: isNowhere) }

  /// Asks the window with the message field, key or not: the field would take that window's focus
  /// while the person is in Settings or another app, and their next keys once they came back.
  static var isElsewhere: Bool { NSApp.windows.contains { $0.isVisible && isElsewhere(in: $0) } }

  private static func containsMessageField(_ view: NSView) -> Bool {
    view is SlashCommandTextView || view.subviews.contains(where: containsMessageField)
  }
}

/// What a drop or paste on the composer carries (F4).
enum ComposerPasteboard {
  enum Item: Equatable, Sendable {
    /// Finder files or folders, routed by `ComposerDrop`.
    case files([URL])
    /// Image data (PNG, JPEG or TIFF), not yet decoded.
    case image(Data)
  }

  /// Smallest first: a browser image carries its JPEG and a far larger TIFF.
  private static let imageTypes: [NSPasteboard.PasteboardType] = [.png, NSPasteboard.PasteboardType(UTType.jpeg.identifier), .tiff]

  /// File URLs first. Image data with no text, or with a web link, as a
  /// browser's image drag or Copy Image has; a spreadsheet cell or styled
  /// text, which carries text without a link, still pastes as text.
  static func item(in pasteboard: NSPasteboard) -> Item? {
    let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    if !urls.isEmpty { return .files(urls) }
    guard isImage(pasteboard), let data = imageTypes.lazy.compactMap({ pasteboard.data(forType: $0) }).first else { return nil }
    return .image(data)
  }

  /// `item(in:)` without reading the data, for a drag in progress.
  static func hasItem(_ pasteboard: NSPasteboard) -> Bool {
    pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) || isImage(pasteboard)
  }

  private static func isImage(_ pasteboard: NSPasteboard) -> Bool {
    pasteboard.availableType(from: imageTypes) != nil
      && (pasteboard.availableType(from: [.string]) == nil || pasteboard.availableType(from: [.URL]) != nil)
  }
}

/// Where dropped files go (F4): one image file to the image attachment,
/// anything else, images included, to File Mode.
enum ComposerDrop: Equatable {
  case image(URL)
  case files([URL], includesImages: Bool)

  static func route(_ urls: [URL]) -> ComposerDrop? {
    let files = urls.filter(\.isFileURL)
    guard !files.isEmpty else { return nil }
    let images = files.filter(isImage)
    if files.count == 1, let image = images.first { return .image(image) }
    return .files(files, includesImages: !images.isEmpty)
  }

  /// PDFs aren't images here: they go to File Mode.
  static func isImage(_ url: URL) -> Bool {
    let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
      ?? UTType(filenameExtension: url.pathExtension)
    return type.map { $0.conforms(to: .image) && !$0.conforms(to: .pdf) } ?? false
  }
}

/// The composer's drop and paste actions (F4). Always equal: the shell makes
/// new closures on every render, and a changed environment value would update
/// the field each time, which drops its focus while the binding still lags.
struct ComposerDrops: Equatable, Sendable {
  /// Attaches files or an image dropped or pasted on the composer.
  let attach: @MainActor @Sendable (ComposerPasteboard.Item) -> Bool
  /// Whether `attach` would take anything now: not during a reply.
  let canAttach: @MainActor @Sendable () -> Bool
  /// A drag with files or an image entered or left the message field.
  let targetChanged: @MainActor @Sendable (Bool) -> Void
  static func == (_: Self, _: Self) -> Bool { true }
}

extension EnvironmentValues {
  @Entry var composerDrops: ComposerDrops? = nil
  /// A drop over the composer: its edge shows the focus accent.
  @Entry var composerDropTargeted = false

  /// The window shows the tour's demo chat: it scrolls, but its composer takes
  /// no typing and its messages' buttons take no clicks.
  @Entry var enigmaTourDemo = false
}
