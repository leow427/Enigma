import SwiftUI

// Messages cards: the send approval and the problem card.

/// Shows exactly who will receive what, and sends only on an explicit choice.
/// Send has no keyboard shortcut; Escape is Don't Send.
struct MessagesSendApprovalCard: View {
  let approval: MessagesSendApproval
  var slot: EnigmaCharacterSlotID?
  let answer: (Bool) -> Void
  /// Everyone in a large group is listed, rather than the first few.
  @State private var showsEveryone = false
  @Environment(\.enigmaPalette) private var palette

  /// How many people a large group's card names before "and 3 more from your contacts".
  static let namedPeople = 4

  static func ask(_ approval: MessagesSendApproval) -> EnigmaAsk {
    let isOne = !approval.isGroup && approval.recipients.count == 1
    let people = approval.recipients.count == 1 ? "1 person" : "\(approval.recipients.count) people"
    let only = approval.recipients.first
    let to = isOne ? ToolPermissionRequest.oneLine(only?.name ?? only?.handle ?? "") : people
    return EnigmaAsk(question: "Should I send this to \(to)?",
                     subject: isOne ? (only?.name == nil ? nil : only.map { ToolPermissionRequest.oneLine($0.handle) })
                       : approval.conversationName.map(ToolPermissionRequest.oneLine),
                     box: .init(label: "The message", text: displayText(approval.text)), staysHere: false,
                     place: "I'd be sending it as you, by \(approval.service).")
  }

  /// The recipients a card lists, and how many more there are. One left over is named too. People who
  /// aren't in Contacts come first and are all named, so the button never hides one.
  static func listed(_ approval: MessagesSendApproval, everyone: Bool) -> (shown: [MessagesSendApproval.Recipient], more: Int) {
    let strangers = approval.recipients.filter { $0.name == nil }
    let all = strangers + approval.recipients.filter { $0.name != nil }
    guard approval.isGroup || all.count > 1 else { return ([], 0) }
    let named = max(namedPeople, strangers.count)
    guard !everyone, all.count > named + 1 else { return (all, 0) }
    return (Array(all.prefix(named)), all.count - named)
  }

  /// The message as the card shows it; what is sent stays exact. Characters that draw nothing or
  /// turn text around show as �, and a run of blank lines as its length, so neither can hide a
  /// part of the message.
  static func displayText(_ text: String) -> String {
    var lines: [String] = []
    var blank: [String] = []
    func endBlankLines() {
      lines += blank.count < 3 ? blank : ["(\(blank.count) blank lines)"]
      blank = []
    }
    for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      if line.allSatisfy(\.isWhitespace) { blank.append(String(line)); continue }
      endBlankLines()
      lines.append(VisibleText.visible(line))
    }
    endBlankLines()
    return lines.joined(separator: "\n")
  }

  var body: some View {
    let people = Self.listed(approval, everyone: showsEveryone)
    EnigmaAskCard(ask: Self.ask(approval), answers: [
      EnigmaAnswer(title: "Don't Send", kind: .safe) { answer(false) },
      EnigmaAnswer(title: "Send") { answer(true) },
    ], slot: slot, boxNote: "scroll to read all · \(approval.text.count.formatted()) characters") {
      ForEach(Array(people.shown.enumerated()), id: \.offset) { _, recipient in
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(ToolPermissionRequest.oneLine(recipient.name ?? recipient.handle))
            .font(EnigmaTypography.ui(12.5, weight: .medium))
            .foregroundStyle(palette.textPrimary.color)
          if recipient.name != nil {
            Text(ToolPermissionRequest.oneLine(recipient.handle))
              .font(EnigmaTypography.mono(11))
              .foregroundStyle(palette.textSecondary.color)
          }
        }
        .accessibilityElement(children: .combine)
      }
      if people.more > 0 {
        Button("and \(people.more) more from your contacts") { showsEveryone = true }
          .enigmaButtonStyle(.text)
          .padding(.leading, -EnigmaButtonKind.text.padding.leading)
          .enigmaTestMarker("Show everyone")
      }
    }
  }
}

/// Text with nothing hidden in it: characters that draw nothing or turn text around show as �. Kept out
/// of the cards' views, which belong to the main thread, since tools clean their text on others.
enum VisibleText {
  /// The braille pattern with no dots and the stand-in for an attachment: Unicode calls both visible.
  private static let blanks: Set<Unicode.Scalar> = ["\u{2800}", "\u{FFFC}"]

  static func visible(_ line: some StringProtocol) -> String {
    line.reduce(into: "") { result, character in
      let scalars = character.unicodeScalars
      var previous: Unicode.Scalar?
      for scalar in scalars {
        let isHidden = scalar != "\t" && (CharacterSet.controlCharacters.contains(scalar)
          || scalar.properties.isDefaultIgnorableCodePoint || blanks.contains(scalar))
        result.unicodeScalars.append(isHidden && !shapes(scalar, after: previous, in: character) ? "\u{FFFD}" : scalar)
        previous = scalar
      }
    }
  }

  /// A web page's text without the characters that draw nothing, which can spell words a person never sees.
  static func drawn(_ text: String) -> String {
    guard text.unicodeScalars.contains(where: \.properties.isDefaultIgnorableCodePoint) else { return text }
    return text.reduce(into: "") { result, character in
      var previous: Unicode.Scalar?
      for scalar in character.unicodeScalars {
        if !scalar.properties.isDefaultIgnorableCodePoint || shapes(scalar, after: previous, in: character) {
          result.unicodeScalars.append(scalar)
        }
        previous = scalar
      }
    }
  }

  /// Whether a character that draws nothing itself shapes the one it's in: an emoji such as
  /// 👨‍👩‍👧, 1️⃣ or a flag, or Arabic and Indic letters that do or don't connect. A run of them shapes
  /// nothing, and could spell out hidden text.
  private static func shapes(_ scalar: Unicode.Scalar, after previous: Unicode.Scalar?, in character: Character) -> Bool {
    let scalars = character.unicodeScalars
    guard scalars.count > 1, let first = scalars.first, let previous else { return false }
    let isJoiner = (0x200C...0x200D).contains(previous.value), isSelector = (0xFE0E...0xFE0F).contains(previous.value)
    let isEmoji = scalars.contains { ($0.properties.isEmoji && !$0.isASCII) || $0 == "\u{20E3}" }
    return switch scalar.value {
    case 0xFE0E, 0xFE0F: isEmoji && !isJoiner && !isSelector
    case 0x200C, 0x200D: !isJoiner && (isEmoji || (0x0600...0x0DFF).contains(first.value))
    // England, Scotland and Wales, the only flags spelled this way.
    case 0xE0020...0xE007F: ["🏴󠁧󠁢󠁥󠁮󠁧󠁿", "🏴󠁧󠁢󠁳󠁣󠁴󠁿", "🏴󠁧󠁢󠁷󠁬󠁳󠁿"].contains(character)
    default: false
    }
  }
}

/// Asks whom a name means. Picking sends nothing, since the send card follows, so here the arrow keys
/// and Return answer too.
struct MessagesRecipientCard: View {
  let choice: MessagesRecipientChoice
  var slot: EnigmaCharacterSlotID?
  /// Takes the keys from the message field, unless something is being typed there.
  var takesFocus = true
  /// The picked option's ID, or nil for none of them.
  let answer: (Int?) -> Void
  @State private var highlighted = 0
  /// Where the pointer was when the card opened or a key moved the highlight. Rows moving under a
  /// pointer that rests there don't change what Return picks.
  @State private var restingPointer = CGPoint.zero
  @State private var hasMoreBelow = false
  @FocusState private var isFocused: Bool
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.enigmaAccessoriesRoom) private var room

  static let rowHeight: CGFloat = 34
  /// More than this scroll.
  static let visibleRows = 6
  /// The card without its rows: the question, where it stays, the answer and the padding.
  static let frameHeight: CGFloat = 130

  /// How many rows show at once: fewer where the card would scroll, so the highlighted one is in sight.
  static func rows(for count: Int, room: CGFloat) -> Int {
    // Clamped before it becomes an Int: the room is infinite outside the main page.
    min(count, Int(min(CGFloat(visibleRows), max(2, (room - frameHeight) / rowHeight))))
  }

  static func ask(_ choice: MessagesRecipientChoice) -> EnigmaAsk {
    EnigmaAsk(question: choice.question, staysHere: true, place: "Choosing sends nothing. You see the message first.",
              note: choice.more > 0 ? "\(choice.more) more aren't listed. Give a full name, a number or an address to reach them." : nil)
  }

  var body: some View {
    EnigmaAskCard(ask: Self.ask(choice), answers: [EnigmaAnswer(title: "None of these", kind: .safe) { answer(nil) }],
                  slot: slot, list: AnyView(rows)) { EmptyView() }
  }

  private var rows: some View {
    let shown = Self.rows(for: choice.options.count, room: room)
    return VStack(spacing: 0) {
      list(shown)
      // Under the rows, not over them: the last one in sight may be the highlighted one.
      if choice.options.count > shown { EnigmaMoreRowsStrip(fill: \.surface).opacity(hasMoreBelow ? 1 : 0) }
    }
  }

  private func list(_ shown: Int) -> some View {
    ScrollViewReader { scroller in
      ScrollView {
        VStack(spacing: 0) {
          ForEach(Array(choice.options.enumerated()), id: \.element.id) { index, option in row(option, at: index).id(index) }
        }
      }
      .scrollBounceBehavior(.basedOnSize)
      .scrollIndicators(choice.options.count > shown ? .visible : .automatic)
      .onScrollGeometryChange(for: Bool.self) { geometry in
        geometry.contentOffset.y + geometry.containerSize.height < geometry.contentSize.height - 6
      } action: { _, more in hasMoreBelow = more }
      .frame(height: CGFloat(shown) * Self.rowHeight)
      .focusable()
      .focused($isFocused)
      .focusEffectDisabled()
      .onAppear {
        restingPointer = NSEvent.mouseLocation
        isFocused = takesFocus
        announce()
      }
      // Key handlers run inside a view update, so what they change waits a turn.
      .onKeyPress(.downArrow) { move(by: 1, scroller); return .handled }
      .onKeyPress(.upArrow) { move(by: -1, scroller); return .handled }
      .onKeyPress(.return) { Task { answer(choice.options[highlighted].id) }; return .handled }
      .onKeyPress(.escape) { Task { answer(nil) }; return .handled }
    }
  }

  private func move(by step: Int, _ scroller: ScrollViewProxy) {
    restingPointer = NSEvent.mouseLocation
    highlighted = min(max(highlighted + step, 0), choice.options.count - 1)
    scroller.scrollTo(highlighted)
    announce()
  }

  /// The highlighted row, which Return picks.
  private func announce() {
    guard choice.options.indices.contains(highlighted) else { return }
    let option = choice.options[highlighted]
    SpokenStatus.announce(SpokenStatus.row(ToolPermissionRequest.oneLine(option.name), detail: detail(option), index: highlighted,
                                           count: choice.options.count))
  }

  private func detail(_ option: MessagesRecipientChoice.Option) -> String {
    [ToolPermissionRequest.oneLine(option.detail), option.lastContact.map(Self.lastContact) ?? ""].filter { !$0.isEmpty }
      .joined(separator: ", ")
  }

  static func lastContact(_ date: Date) -> String { date.formatted(.relative(presentation: .named)) }

  private func row(_ option: MessagesRecipientChoice.Option, at index: Int) -> some View {
    let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
    let edge = EnigmaEdge.control.color(in: palette, increasedContrast: contrast == .increased).color
    return Button { answer(option.id) } label: {
      // What tells two people apart is the number, so where it's narrow the date goes, then the
      // end of the name.
      ViewThatFits(in: .horizontal) {
        line(option, showsDate: true)
        line(option, showsDate: false)
      }
      .lineLimit(1)
      .padding(.horizontal, 9)
      .frame(height: Self.rowHeight)
      .overlay { if index == highlighted { shape.strokeBorder(edge, lineWidth: 1.5) } }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { if $0, NSEvent.mouseLocation != restingPointer { highlighted = index } }
    .accessibilityLabel(ToolPermissionRequest.oneLine(option.name))
    .accessibilityValue(detail(option))
    .enigmaTestMarker("Recipient \(option.name) \(option.detail)")
  }

  private func line(_ option: MessagesRecipientChoice.Option, showsDate: Bool) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 7) {
      Text(ToolPermissionRequest.oneLine(option.name))
        .font(EnigmaTypography.ui(13, weight: .medium))
        .foregroundStyle(palette.textPrimary.color)
        .frame(minWidth: showsDate ? nil : 60, alignment: .leading)
      Text(ToolPermissionRequest.oneLine(option.detail))
        .font(EnigmaTypography.mono(11))
        .foregroundStyle(palette.textSecondary.color)
        .truncationMode(.middle)
        .layoutPriority(1)
      Spacer(minLength: 8)
      if showsDate, let date = option.lastContact {
        Text(Self.lastContact(date))
          .font(EnigmaTypography.ui(12))
          .foregroundStyle(palette.textSecondary.color)
      }
    }
  }
}

/// What became of a send, in Enigma's own words from the tool's result: a model can tell it wrong.
struct MessagesReceiptCard: View {
  let receipt: MessagesReceipt
  @Environment(\.enigmaPalette) private var palette

  /// The line in bold, and the rest of the sentence.
  static func words(_ receipt: MessagesReceipt) -> (bold: String, rest: String) {
    let service = receipt.service == "Messages" ? "" : " by \(receipt.service)"
    return switch receipt.outcome {
    case .sending: ("Sending\(service)…", "")
    case .sent(let date): ("Sent", "\(service), \(date.formatted(date: .omitted, time: .shortened))")
    case .handedOver: ("Handed to Messages.", " It hasn't confirmed the send yet.")
    case .uncertain: ("This may or may not have been sent.", " Messages didn't answer in time. Check Messages before sending it again.")
    case .failed(isUnreachable: true): ("Not sent.", " Messages couldn't reach \(receipt.name) over iMessage.")
    case .failed(isUnreachable: false): ("Not sent.", " Messages couldn't send it.")
    case .declined: ("", "You chose not to send this.")
    case .unanswered: ("Not sent.", " You didn't answer in time.")
    case .duplicate: ("", "Already tried in this request, so it wasn't sent again.")
    }
  }

  /// What VoiceOver says when the outcome changes.
  static func spoken(_ receipt: MessagesReceipt) -> String {
    let words = words(receipt)
    return words.bold + words.rest
  }

  private var way: EnigmaRouteLine.Way? {
    switch receipt.outcome {
    case .sending, .handedOver: .underWay
    case .sent: .arrived
    case .uncertain: .stopped(.brokeOff)
    case .failed: .stopped(.notReached)
    case .declined, .unanswered, .duplicate: nil
    }
  }

  private var offersMessages: Bool {
    switch receipt.outcome {
    case .handedOver, .uncertain, .failed: true
    default: false
    }
  }

  var body: some View {
    let words = Self.words(receipt)
    VStack(alignment: .leading, spacing: 9) {
      if let way {
        EnigmaRouteLine(way: way, source: "Messages", destination: receipt.name, isProblem: receipt.outcome != .uncertain)
      }
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        if receipt.outcome == .declined {
          Text("●").font(EnigmaTypography.mono(11)).foregroundStyle(palette.statusLocal.color).accessibilityHidden(true)
        } else if receipt.outcome == .duplicate {
          Text("›").font(EnigmaTypography.mono(12)).foregroundStyle(palette.textSecondary.color).accessibilityHidden(true)
        }
        (Text(words.bold).fontWeight(.semibold) + Text(words.rest))
          .font(EnigmaTypography.ui(13))
          .foregroundStyle(palette.textPrimary.color)
          .fixedSize(horizontal: false, vertical: true)
          .enigmaTestMarker("Receipt \(words.bold)\(words.rest)")
      }
      if offersMessages {
        Button("Open Messages") {
          guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: MacPermission.messagesBundleID) else { return }
          NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
        .enigmaButtonStyle(.secondary)
        .enigmaTestMarker("Open Messages")
      }
    }
    .frame(maxWidth: 420, alignment: .leading)
    .enigmaCard(padding: 12)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("What happened to the message to \(receipt.name)")
  }
}

/// Why /messages couldn't run, or the macOS permission it needs.
struct MessagesIssueCard: View {
  let issue: MessagesIssue
  let openSettings: (MessagesPrivacyPane) -> Void
  let dismiss: () -> Void

  var body: some View {
    if let pane = issue.pane {
      EnigmaPlainCard(title: pane.question, place: MacPermission.placeLine, note: pane.explanation) {
        Button(pane.settingsButtonTitle) { openSettings(pane) }
          .enigmaButtonStyle(.compactPrimary)
          .enigmaTestMarker(pane.settingsButtonTitle)
        dismissButton
      }
    } else {
      VStack(alignment: .leading, spacing: 8) {
        EnigmaStatusLine(.problem, issue.message)
        dismissButton
      }
      .enigmaCard(padding: 12)
    }
  }

  private var dismissButton: some View {
    Button("Dismiss", action: dismiss)
      .enigmaButtonStyle(.secondary)
      .enigmaTestMarker("Dismiss")
  }
}
