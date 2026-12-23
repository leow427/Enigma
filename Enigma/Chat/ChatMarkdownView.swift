import SwiftUI

// The styling layer for replies. Parsing stays in `ChatMarkdown`;
// this file only decides how each parsed block looks: serif text with roomy
// lines, links in `accentText`, and code in monospace on an opaque `surface`
// with a `border` edge, under a header with its language, and Save and Copy buttons.
// Code in a language `CodeHighlighter` knows is coloured with the syntax tokens.

/// How a parsed block's inline text is styled.
enum ChatMarkdownStyle {
  /// Between lines of a reply, for the mockup's 1.62 line height at 15 pt.
  static let lineSpacing: CGFloat = 6.5
  static let blockSpacing: CGFloat = 12
  static let codeFont = EnigmaTypography.mono(12.5)
  static let inlineCodeFont = EnigmaTypography.mono(13)
  static let tableFont = EnigmaTypography.reply(size: 14)

  /// The heading font for a level, or nil for body text. Headings in a reply
  /// stay in the reply's serif, semibold.
  static func headingFont(level: Int) -> Font {
    let size: CGFloat = switch level {
    case 1: 19
    case 2: 17
    default: 15.5
    }
    return EnigmaTypography.reply(size: size, weight: .semibold)
  }

  /// The block's text with the palette applied: inline code in monospace on
  /// `surface`, and links in `accentText`. Bold and italics keep the parser's
  /// intents, which the reply's font draws.
  static func styled(_ text: AttributedString, palette: EnigmaPalette) -> AttributedString {
    var styled = text
    for run in styled.runs {
      if run.inlinePresentationIntent?.contains(.code) == true {
        styled[run.range].font = inlineCodeFont
        styled[run.range].backgroundColor = palette.surface.color
      }
      if run.link != nil {
        styled[run.range].foregroundColor = palette.accentText.color
      }
    }
    return styled
  }

  static func isCode(_ block: ChatMarkdownBlock) -> Bool {
    block.components.contains { if case .codeBlock = $0.kind { return true }; return false }
  }

  /// A code block's text as drawn and copied: without the newlines around it.
  static func displayedCode(_ block: ChatMarkdownBlock) -> String {
    String(block.text.characters).trimmingCharacters(in: .newlines)
  }

  /// The language after a code fence, such as `swift`: the first word of the
  /// info string, or nil if there is none.
  static func languageHint(_ block: ChatMarkdownBlock) -> String? {
    for component in block.components {
      if case .codeBlock(let hint) = component.kind {
        return hint?.split(whereSeparator: \.isWhitespace).first.map(String.init)
      }
    }
    return nil
  }

  static func isTable(_ group: [ChatMarkdownBlock]) -> Bool {
    group.first?.components.contains { if case .table = $0.kind { return true }; return false } == true
  }

  static func isThematicBreak(_ block: ChatMarkdownBlock) -> Bool {
    block.components.contains { $0.kind == .thematicBreak }
  }

  static func headingLevel(_ block: ChatMarkdownBlock) -> Int? {
    for component in block.components {
      if case .header(let level) = component.kind { return level }
    }
    return nil
  }

  /// The innermost list item a block is in, if any.
  static func listItem(_ block: ChatMarkdownBlock) -> PresentationIntent.IntentType? {
    block.components.first { if case .listItem = $0.kind { return true }; return false }
  }

  /// The list marker for a block inside a list item: `•`, or `3.` in an ordered list.
  static func listMarker(_ block: ChatMarkdownBlock) -> String? {
    guard let item = listItem(block), case .listItem(let ordinal) = item.kind else { return nil }
    let ordered = block.components.drop(while: { $0.identity != item.identity }).dropFirst().first?.kind == .orderedList
    return ordered ? "\(ordinal)." : "•"
  }

  /// One thing a reply shows, in order.
  enum Part {
    case table([ChatMarkdown.TableRow])
    /// `marker` is the list item's, if the block is in one. `continuesItem` is a
    /// later block of an item an earlier one began: its text lines up with the
    /// item's, without the marker again.
    case block(ChatMarkdownBlock, marker: String?, continuesItem: Bool)
  }

  /// A reply's parts, for both drawing and copying. A task's `[ ]` or `[x]`
  /// becomes its marker, ☐ or ☑.
  static func parts(_ blocks: [ChatMarkdownBlock]) -> [Part] {
    var begun: [Int: String] = [:]
    return ChatMarkdown.groups(blocks).flatMap { group -> [Part] in
      if isTable(group) { return [.table(ChatMarkdown.tableRows(group))] }
      return group.map { block in
        guard let item = listItem(block)?.identity, let marker = listMarker(block) else {
          return .block(block, marker: nil, continuesItem: false)
        }
        if let marker = begun[item] { return .block(block, marker: marker, continuesItem: true) }
        let task: String? = switch isCode(block) ? "" : String(block.text.characters.prefix(4)) {
        case "[ ] ": "☐"
        case "[x] ", "[X] ": "☑"
        default: nil
        }
        begun[item] = task ?? marker
        return .block(task == nil ? block : block.droppingFirst(4), marker: task ?? marker, continuesItem: false)
      }
    }
  }

  static func listDepth(_ block: ChatMarkdownBlock) -> Int {
    block.components.filter { if case .listItem = $0.kind { return true }; return false }.count
  }
}

/// A reply's Markdown.
struct ChatMarkdownView: View {
  let content: String
  @Environment(\.enigmaPalette) private var palette
  /// Keeps the settled part of a streaming reply parsed between updates.
  @State private var stream = ChatMarkdownStream()

  var body: some View {
    let parts = ChatMarkdownStyle.parts(stream.blocks(content))
    VStack(alignment: .leading, spacing: ChatMarkdownStyle.blockSpacing) {
      // By position: every HTML block has the ID 0, and a streaming reply only gains parts at the end.
      ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
        switch part {
        case .table(let rows): ChatMarkdownTable(rows: rows)
        case .block(let block, let marker, let continuesItem):
          ChatMarkdownBlockView(block: block, marker: marker, continuesItem: continuesItem,
                                textAbove: ChatMarkdownStyle.isCode(block) && index > 0 ? Self.text(of: parts[index - 1]) : nil)
        }
      }
    }
    .font(EnigmaTypography.reply)
    .lineSpacing(ChatMarkdownStyle.lineSpacing)
    .foregroundStyle(palette.textPrimary.color)
    .tint(palette.accentText.color)
    .textSelection(.enabled)
  }

  /// A paragraph's text, which may name the file in the code block under it.
  private static func text(of part: ChatMarkdownStyle.Part) -> String? {
    guard case .block(let block, _, _) = part, !ChatMarkdownStyle.isCode(block) else { return nil }
    return SaveName.marked(block.text)
  }
}

private struct ChatMarkdownBlockView: View {
  let block: ChatMarkdownBlock
  let marker: String?
  let continuesItem: Bool
  /// The text just above a code block.
  let textAbove: String?
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.saveCode) private var saveCode
  @Environment(\.colorSchemeContrast) private var contrast
  /// Keeps a streamed code block's finished lines highlighted between updates.
  @State private var highlights = CodeHighlightCache()

  var body: some View {
    let quote = block.components.contains { $0.kind == .blockQuote }
    let depth = ChatMarkdownStyle.listDepth(block)
    HStack(alignment: .top, spacing: 8) {
      if quote {
        Rectangle()
          .fill(EnigmaEdge.border.color(in: palette, increasedContrast: contrast == .increased).color)
          .frame(width: 2)
      }
      if let marker {
        let text = Text(marker).foregroundStyle(palette.textSecondary.color)
        // Hidden, not left out, so a later paragraph lines up with the first. VoiceOver reads the
        // marker with the item's text, or on its own before code.
        if continuesItem { text.hidden() } else { text.accessibilityHidden(!ChatMarkdownStyle.isCode(block)) }
      }
      content(quote: quote)
    }
    .padding(.leading, CGFloat(max(0, depth - 1)) * 18)
    .fixedSize(horizontal: false, vertical: true)
  }

  @ViewBuilder private func content(quote: Bool) -> some View {
    if ChatMarkdownStyle.isCode(block) {
      let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
      let code = ChatMarkdownStyle.displayedCode(block)
      let language = ChatMarkdownStyle.languageHint(block)
      let known = CodeLanguage(hint: language)
      let buttons = HStack(spacing: 2) {
        if let saveCode {
          SaveCodeButton { await saveCode(code, language, textAbove) }
        }
        ChatCopyButton(label: "Copy code") {
          ChatCopyPayload(plain: ChatCopy.copyableCode(code, language: language))
        }
      }
      VStack(spacing: 0) {
        if let language {
          HStack(spacing: 8) {
            if known == .shell {
              Image(systemName: "terminal")
                .font(EnigmaTypography.symbol(11))
                .foregroundStyle(palette.textSecondary.color)
                .accessibilityHidden(true)
            }
            Text(verbatim: language)
              .font(EnigmaTypography.mono(11))
              .foregroundStyle(palette.textSecondary.color)
              .lineLimit(1)
            Spacer(minLength: 0)
            buttons
          }
          .padding(.leading, 12)
          .padding(.trailing, 4)
          .padding(.vertical, 3)
          EnigmaHairline()
        }
        ScrollView(.horizontal) {
          Group {
            if let known {
              Text(highlights.highlighted(code, language: known, palette: palette))
            } else {
              Text(verbatim: code)
            }
          }
          .font(ChatMarkdownStyle.codeFont)
          .lineSpacing(3)
          .foregroundStyle(palette.textPrimary.color)
          .fixedSize(horizontal: true, vertical: true)
          .padding(12)
          // Clear of the buttons once a long line is scrolled to its end.
          .padding(.trailing, language == nil ? (saveCode == nil ? 28 : 56) : 0)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .accessibilityLabel("Code")
        .accessibilityValue(String(block.text.characters))
      }
      // Without a language there's no header, only the button over the code's corner.
      .overlay(alignment: .topTrailing) {
        if language == nil {
          buttons.background(palette.surface.color, in: RoundedRectangle(cornerRadius: 6, style: .continuous)).padding(6)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(palette.surface.color, in: shape)
      .enigmaEdge(shape)
    } else if ChatMarkdownStyle.isThematicBreak(block) {
      EnigmaHairline().padding(.vertical, 4)
    } else {
      let level = ChatMarkdownStyle.headingLevel(block)
      let text = Text(ChatMarkdownStyle.styled(block.text, palette: palette))
        .font(level.map(ChatMarkdownStyle.headingFont) ?? EnigmaTypography.reply)
        .foregroundStyle((quote ? palette.textSecondary : palette.textPrimary).color)
        .frame(maxWidth: .infinity, alignment: .leading)
      // Selectable text ignores accessibility labels and heading levels, so these are given to
      // VoiceOver as text of their own. A heading's links lose their names, so each follows it.
      if let level {
        text.accessibilityRepresentation {
          Text(String(spoken.characters)).textSelection(.disabled).accessibilityAddTraits(.isHeader)
            .accessibilityHeading(AccessibilityHeadingLevel(rawValue: UInt(level)) ?? .unspecified)
          ForEach(Array(links.enumerated()), id: \.offset) { Link($1.name, destination: $1.url) }
        }
      } else if marker != nil, !continuesItem {
        text.accessibilityRepresentation { Text(spoken) }
      } else {
        text
      }
    }
  }

  private var links: [(name: String, url: URL)] {
    block.text.runs[\.link].compactMap { url, range in url.map { (String(block.text[range].characters), $0) } }
  }

  /// The text after its marker, as VoiceOver reads it.
  private var spoken: AttributedString {
    continuesItem ? block.text : AttributedString(marker.map { $0 + " " } ?? "") + block.text
  }
}

/// A table on an opaque `surface` with a `border` edge and hairlines between
/// rows, as wide as its content. A table too wide for the reply scrolls sideways rather than squeezing it.
private struct ChatMarkdownTable: View {
  let rows: [ChatMarkdown.TableRow]
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    ViewThatFits(in: .horizontal) {
      grid
      ScrollView(.horizontal) { grid }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }
    .background(palette.surface.color, in: shape)
    .enigmaEdge(shape)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var grid: some View {
    Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 7) {
      ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
        if index > 0 {
          EnigmaHairline().gridCellUnsizedAxes(.horizontal)
        }
        GridRow {
          ForEach(Array(row.cells.enumerated()), id: \.offset) { _, cell in
            Text(ChatMarkdownStyle.styled(cell, palette: palette))
              .font(ChatMarkdownStyle.tableFont)
              .fontWeight(row.isHeader ? .semibold : .regular)
              .foregroundStyle(palette.textPrimary.color)
          }
        }
      }
    }
    .lineSpacing(3)
    .padding(12)
  }
}
