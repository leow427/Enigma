import SwiftUI

/// A request's activity: one monospace status line that discloses the steps
/// as plain rows (the web sources open from the reply's meta line instead).
/// Nothing is boxed; a hairline runs down the left of the open list.
struct AssistantActivityView: View {
  let activity: AssistantActivity
  /// Where a running request goes, which its line says too.
  var runsIn: ChatMode? = nil
  var expanded: Binding<Bool>? = nil
  @State private var locallyExpanded = false
  @State private var isHovered = false
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var isExpanded: Binding<Bool> { expanded ?? $locallyExpanded }

  /// The status line's glyph: busy while the request runs, then how it ended.
  static func status(of phase: AssistantActivity.Phase) -> EnigmaStatusLine.Status {
    switch phase {
    case .completed, .cancelled: .on
    case .failed: .problem
    default: .busy
    }
  }

  /// "Thinking… · in the cloud" while the model works; how it ended, or what it used, afterwards.
  static func text(_ activity: AssistantActivity, runsIn mode: ChatMode?) -> String {
    guard activity.phase.isModelStep, let mode, mode != .auto else { return activity.status }
    return activity.status + (mode == .cloud ? " · in the cloud" : " · on this Mac")
  }

  /// The open list's rows. How the request ended isn't a step: the status line
  /// says it, and the step it ended in shows it. The current step is busy and
  /// the others are done.
  static func steps(_ activity: AssistantActivity) -> [(phase: AssistantActivity.Phase, glyph: String)] {
    activity.phases.filter { !$0.isTerminal }.map { phase in
      guard phase == activity.currentStep else { return (phase, "✓") }
      return switch activity.phase {
      case .completed: (phase, "✓")
      case .failed: (phase, "✕")
      case .cancelled: (phase, "■")
      default: (phase, "◌")
      }
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      toggle
      if isExpanded.wrappedValue {
        panel.transition(.opacity)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var toggle: some View {
    let status = Self.status(of: activity.phase)
    let text = Self.text(activity, runsIn: runsIn)
    return Button {
      withAnimation(reduceMotion ? nil : EnigmaMotion.pageChange.animation) {
        isExpanded.wrappedValue.toggle()
      }
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(status.glyph).fontWeight(status.isSentence ? .bold : .regular)
          .foregroundStyle(status.color(in: palette).color)
        Text(text)
          .foregroundStyle((isHovered ? palette.textPrimary : palette.textSecondary).color)
        Image(systemName: "chevron.right")
          .font(EnigmaTypography.disclosureSymbol)
          .foregroundStyle(palette.textTertiary.color)
          .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
      }
      .font(EnigmaTypography.mono(11.5))
      .padding(.vertical, 2)
      .contentShape(Rectangle())
    }
    .enigmaPlainButtonStyle(cornerRadius: 4, ringsWhileDisabled: true)
    .onHover { isHovered = $0 }
    .accessibilityLabel(text)
    .accessibilityValue(isExpanded.wrappedValue ? "Expanded" : "Collapsed")
    .accessibilityHint("Show or hide request activity")
    .accessibilityIdentifier("assistant-activity-toggle")
    .enigmaTestMarker("Activity")
  }

  private var panel: some View {
    VStack(alignment: .leading, spacing: 6) {
      ForEach(Self.steps(activity), id: \.phase) { phase, glyph in
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(glyph)
            .foregroundStyle(palette.textTertiary.color)
            .accessibilityHidden(true)
          Text(phase == .readingSources && !activity.sources.isEmpty ? "Selected \(activity.sourceSummary)" : phase.label)
            .foregroundStyle(palette.textSecondary.color)
        }
        .font(EnigmaTypography.mono(11))
      }
      // With sources, the searches are at the top of their list instead.
      if activity.sources.isEmpty {
        ForEach(activity.searches, id: \.self) { SentSearchRow(search: $0) }
      }
      if activity.sources.isEmpty && activity.phase.isSearching {
        Text("Waiting for search results…")
          .font(EnigmaTypography.mono(11))
          .foregroundStyle(palette.textSecondary.color)
      }
    }
    .padding(.leading, 12)
    .overlay(alignment: .leading) {
      EnigmaVerticalHairline()
    }
    .padding(.leading, 3)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("assistant-activity-panel")
  }
}

/// A reply's web sources, collapsed: a "Sources" bubble on its meta line, led by
/// the first sites' letter badges, that opens `ReplySourceList` under it.
struct ReplySourcesButton: View {
  static let badgeCount = 3

  let activity: AssistantActivity
  @Binding var isExpanded: Bool
  @State private var isHovered = false
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let isLit = isHovered || isExpanded
    Button {
      withAnimation(reduceMotion ? nil : EnigmaMotion.pageChange.animation) { isExpanded.toggle() }
    } label: {
      HStack(spacing: 5) {
        HStack(spacing: -4) {
          ForEach(SourceBadge.leading(activity.sources, count: Self.badgeCount)) { source in
            SourceBadgeView(source: source, size: 14)
              .overlay { Circle().stroke(palette.userBubble.color, lineWidth: 1.5) }
          }
        }
        Text("Sources")
      }
      .font(EnigmaTypography.mono(11))
      .foregroundStyle((isLit ? palette.textPrimary : palette.textSecondary).color)
      .padding(.leading, 3)
      .padding(.trailing, 8)
      .padding(.vertical, 2)
      .background {
        Capsule().fill(palette.userBubble.color)
        if isLit { Capsule().fill(palette.hover.color) }
      }
      .overlay { Capsule(style: .circular).strokeBorder(palette.hairline.color, lineWidth: 1) }
      .contentShape(Capsule())
    }
    .enigmaPlainButtonStyle(cornerRadius: 9, outset: 2, ringsWhileDisabled: true)
    .onHover { isHovered = $0 }
    .help(activity.sourceSummary)
    .accessibilityLabel(activity.sourceSummary)
    .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
    .accessibilityHint("Show or hide web sources")
    .enigmaTestMarker("Sources")
  }
}

/// A source's letter badge (owner, 2026-11-06): the site's initial, like W for
/// Wikipedia, on a theme colour picked from the site's name, so a site keeps its
/// colour from reply to reply.
enum SourceBadge {
  /// The site's own name from its host: "en.wikipedia.org" and "www.bbc.co.uk" give "wikipedia" and "bbc".
  static func name(for source: WebSearchSource) -> String {
    var labels = source.siteName.lowercased().split(separator: ".").map(String.init)
    if labels.count > 1 { labels.removeLast() }
    if labels.count > 1, let last = labels.last, ["co", "com", "org", "net", "gov", "ac", "edu"].contains(last) {
      labels.removeLast()
    }
    return labels.last ?? source.siteName.lowercased()
  }

  static func letter(for source: WebSearchSource) -> String {
    name(for: source).first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "?"
  }

  /// The badge colours: the theme's code colours and its red, each dark on Paper
  /// and light on Ink, so `letterColor` reads on all of them.
  static func colors(in palette: EnigmaPalette) -> [EnigmaColor] {
    [palette.codeVariable, palette.codeString, palette.codeNumber, palette.codeKeyword, palette.codeType, palette.contextFull]
  }

  static func letterColor(in palette: EnigmaPalette) -> EnigmaColor { palette.background }

  static func color(for source: WebSearchSource, in palette: EnigmaPalette) -> EnigmaColor {
    // FNV-1a, since `hashValue` changes from launch to launch.
    var hash: UInt32 = 2_166_136_261
    for byte in name(for: source).utf8 { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
    let colors = colors(in: palette)
    return colors[Int(hash % UInt32(colors.count))]
  }

  /// The first `count` sources from different sites, for the collapsed bubble.
  static func leading(_ sources: [WebSearchSource], count: Int) -> [WebSearchSource] {
    var seen = Set<String>()
    return Array(sources.filter { seen.insert(name(for: $0)).inserted }.prefix(count))
  }
}

/// A source's letter on its colour, in a circle.
struct SourceBadgeView: View {
  let source: WebSearchSource
  let size: CGFloat
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    Text(SourceBadge.letter(for: source))
      .font(EnigmaTypography.ui(size * 0.6, weight: .semibold))
      .foregroundStyle(SourceBadge.letterColor(in: palette).color)
      .frame(width: size, height: size)
      .background { Circle().fill(SourceBadge.color(for: source, in: palette).color) }
      .accessibilityHidden(true)
  }
}

/// One search a reply sent: the whole text, however long, and who got it.
struct SentSearchRow: View {
  let search: SentSearch
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    Text(search.title)
      .font(EnigmaTypography.mono(11))
      .foregroundStyle(palette.textSecondary.color)
      .fixedSize(horizontal: false, vertical: true)
      .textSelection(.enabled)
      .accessibilityLabel(search.spoken)
      .enigmaTestMarker(search.title)
  }
}

/// What a reply searched for, over its open web sources: rows the activity panel used to show.
struct ReplySourceList: View {
  let activity: AssistantActivity

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if !activity.searches.isEmpty {
          VStack(alignment: .leading, spacing: 4) {
            ForEach(activity.searches, id: \.self) { SentSearchRow(search: $0) }
          }
          .padding(.horizontal, 6)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .overlay(alignment: .bottom) { EnigmaHairline() }
        }
        ForEach(activity.sources) { source in
          ActivitySourceRow(source: source, detail: sourceDetail(source))
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .scrollBounceBehavior(.basedOnSize)
    .frame(maxHeight: 260)
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Web sources")
    .enigmaTestMarker("Activity sources")
  }

  /// Said only of a source the answer was written without.
  private func sourceDetail(_ source: WebSearchSource) -> String? {
    guard let selected = activity.selectedSourceIDs, !selected.contains(source.id) else { return nil }
    return "not used in the answer"
  }
}

extension EnvironmentValues {
  /// "Never use this site" for source rows (spec §8); nil offers no action.
  @Entry var sourceBlocking: SourceBlocking? = nil
}

/// A web source as a plain row that opens the page, with "Never use this site" where that's offered.
private struct ActivitySourceRow: View {
  let source: WebSearchSource
  let detail: String?
  @Environment(\.sourceBlocking) private var blocking

  var body: some View {
    Group {
      // None for Apple Maps, Open-Meteo, or without the environment.
      if source.allowsBlocking, let blocking {
        BlockableSourceRow(source: source, detail: detail, blocking: blocking, settings: blocking.settings)
      } else {
        SourceLink(source: source, detail: detail)
      }
    }
    .overlay(alignment: .bottom) { EnigmaHairline() }
  }
}

/// Says "blocked" while Settings does, whoever blocked the site.
private struct BlockableSourceRow: View {
  let source: WebSearchSource
  let detail: String?
  let blocking: SourceBlocking
  @ObservedObject var settings: WebSearchSettings
  /// The domain this row blocked, which its Undo takes back. A block from elsewhere is Settings' to remove.
  @State private var ownBlock: String?

  var body: some View {
    let isBlocked = settings.isBlocked(source.url)
    HStack(alignment: .center, spacing: 6) {
      SourceLink(source: source, detail: isBlocked ? "blocked" : detail)
        .contextMenu { if !isBlocked { neverUse } }
        .accessibilityActions { if !isBlocked { neverUse } }
      if isBlocked, let ownBlock {
        Button("Undo") { blocking.unblock(ownBlock) }
          .enigmaButtonStyle(.text)
          .accessibilityLabel("Undo blocking \(ownBlock)")
      }
    }
    .onChange(of: isBlocked) { if !isBlocked { ownBlock = nil } }
  }

  private var neverUse: some View {
    Button(blocking.neverUseLabel(for: source.url)) { ownBlock = blocking.block(source.url) }
  }
}

/// A source's title, then its site and `detail` in monospace. The address is its tooltip.
private struct SourceLink: View {
  static let height: CGFloat = 44

  let source: WebSearchSource
  let detail: String?
  @Environment(\.enigmaPalette) private var palette
  @State private var isHovered = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    let line = [source.siteName, detail].compactMap { $0 }.joined(separator: " · ")
    Link(destination: source.url) {
      HStack(alignment: .center, spacing: 8) {
        SourceBadgeView(source: source, size: 18)
        VStack(alignment: .leading, spacing: 2) {
          Text(source.title.isEmpty ? source.siteName : source.title)
            .font(EnigmaTypography.ui(12.5, weight: .medium))
            .foregroundStyle(palette.textPrimary.color)
            .lineLimit(1)
          Text(line)
            .font(EnigmaTypography.mono(10.5))
            .foregroundStyle(palette.textSecondary.color)
            .lineLimit(1)
        }
        Spacer(minLength: 0)
        Text("↗")
          .font(EnigmaTypography.mono(11))
          .foregroundStyle((isHovered ? palette.accentText : palette.textTertiary).color)
          .accessibilityHidden(true)
      }
      .padding(.horizontal, 6)
      .frame(height: Self.height)
      .background { if isHovered { shape.fill(palette.hover.color) } }
      .contentShape(shape)
    }
    .enigmaPlainButtonStyle(cornerRadius: 6, outset: 0, ringsWhileDisabled: true)
    .onHover { isHovered = $0 }
    .help(source.url.absoluteString)
    .accessibilityLabel("\(source.title), \(line)")
  }
}
