import SwiftUI

// Messages cards: the send approval and the problem card.

/// Shows exactly who will receive what, and sends only on an explicit choice.
/// Send is the one `accent` button and has no keyboard shortcut; Escape is
/// Don't Send.
struct MessagesSendApprovalCard: View {
  let approval: MessagesSendApproval
  let answer: (Bool) -> Void
  /// The text is taller than its box, so part of it is out of sight.
  @State private var isCut = false
  @Environment(\.enigmaPalette) private var palette

  private static let textHeight: CGFloat = 160

  static func groupLabel(_ approval: MessagesSendApproval) -> String? {
    guard approval.isGroup else { return nil }
    return approval.conversationName.map { "Group: \(ToolPermissionRequest.oneLine($0))" }
      ?? "Group of \(approval.recipients.count) people"
  }

  static func accessibilityLabel(_ approval: MessagesSendApproval) -> String {
    let people = approval.recipients.map { recipient in
      [recipient.name, recipient.handle].compactMap { $0.map(ToolPermissionRequest.oneLine) }.joined(separator: ", ")
    }.joined(separator: "; ")
    return "To \(groupLabel(approval).map { "\($0): " } ?? "")\(people). Via \(approval.service)"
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
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    VStack(alignment: .leading, spacing: 10) {
      EnigmaCardTitle("Send this message?", assetImage: "MessagesTool")
      VStack(alignment: .leading, spacing: 3) {
        if let group = Self.groupLabel(approval) {
          Text(group)
            .font(EnigmaTypography.ui(12.5, weight: .semibold))
            .foregroundStyle(palette.textPrimary.color)
        }
        ForEach(Array(approval.recipients.enumerated()), id: \.offset) { _, recipient in
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(ToolPermissionRequest.oneLine(recipient.name ?? recipient.handle))
              .font(EnigmaTypography.ui(12.5, weight: .semibold))
              .foregroundStyle(palette.textPrimary.color)
            if recipient.name != nil {
              Text(ToolPermissionRequest.oneLine(recipient.handle))
                .font(EnigmaTypography.mono(11))
                .foregroundStyle(palette.textSecondary.color)
            }
          }
        }
        Text("Via \(approval.service)")
          .font(EnigmaTypography.mono(11))
          .foregroundStyle(palette.textSecondary.color)
      }
      .accessibilityElement(children: .combine)
      .accessibilityLabel(Self.accessibilityLabel(approval))
      ScrollView {
        Text(Self.displayText(approval.text))
          .font(EnigmaTypography.ui(13.5))
          .foregroundStyle(palette.textPrimary.color)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(10)
          .onGeometryChange(for: Bool.self) { $0.size.height > Self.textHeight } action: { isCut = $0 }
      }
      .frame(maxHeight: Self.textHeight)
      .fixedSize(horizontal: false, vertical: true)
      .background(palette.background.color, in: shape)
      .enigmaEdge(shape)
      .accessibilityLabel("Message text")
      .accessibilityValue(Self.displayText(approval.text))
      if isCut {
        Text("Scroll to read all · \(approval.text.count.formatted()) characters")
          .font(EnigmaTypography.mono(11))
          .foregroundStyle(palette.textSecondary.color)
          .enigmaTestMarker("Scroll to read all")
      }
      HStack(spacing: 8) {
        Text("Enigma sends only if you choose Send.")
          .font(EnigmaTypography.ui(12))
          .foregroundStyle(palette.textSecondary.color)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 8)
        Button("Don't Send", role: .cancel) { answer(false) }
          .enigmaButtonStyle(.secondary)
          .keyboardShortcut(.cancelAction)
          .enigmaTestMarker("Don't Send")
        Button("Send") { answer(true) }
          .enigmaButtonStyle(.compactPrimary)
          .enigmaTestMarker("Send")
      }
    }
    .enigmaCard()
  }
}

/// Why /messages couldn't run, with the settings pane that fixes it.
struct MessagesIssueCard: View {
  let issue: MessagesIssue
  let openSettings: (MessagesPrivacyPane) -> Void
  let dismiss: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      EnigmaStatusLine(issue.pane == nil ? .problem : .attention, issue.message)
      HStack(spacing: 8) {
        if let pane = issue.pane {
          Button(pane.settingsButtonTitle) { openSettings(pane) }
            .enigmaButtonStyle(.compactPrimary)
            .enigmaTestMarker(pane.settingsButtonTitle)
        }
        Button("Dismiss", action: dismiss)
          .enigmaButtonStyle(.secondary)
          .enigmaTestMarker("Dismiss")
      }
    }
    .enigmaCard(padding: 12)
  }
}
