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

  /// How many people a large group's card names before "and 3 more".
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

  /// The recipients a card lists, and how many more there are. One left over is named too.
  static func listed(_ approval: MessagesSendApproval, everyone: Bool) -> (shown: [MessagesSendApproval.Recipient], more: Int) {
    let all = approval.recipients
    guard approval.isGroup || all.count > 1 else { return ([], 0) }
    guard !everyone, all.count > namedPeople + 1 else { return (all, 0) }
    return (Array(all.prefix(namedPeople)), all.count - namedPeople)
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
      lines.append(visible(line))
    }
    endBlankLines()
    return lines.joined(separator: "\n")
  }

  private static func visible(_ line: Substring) -> String {
    line.reduce(into: "") { result, character in
      let scalars = character.unicodeScalars
      var previous: Unicode.Scalar?
      for scalar in scalars {
        let isHidden = scalar != "\t" && (CharacterSet.controlCharacters.contains(scalar)
          || scalar.properties.isDefaultIgnorableCodePoint)
        result.unicodeScalars.append(isHidden && !shapes(scalar, after: previous, in: character) ? "\u{FFFD}" : scalar)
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
        Button("and \(people.more) more") { showsEveryone = true }
          .enigmaButtonStyle(.text)
          .padding(.leading, -EnigmaButtonKind.text.padding.leading)
          .enigmaTestMarker("Show everyone")
      }
    }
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
