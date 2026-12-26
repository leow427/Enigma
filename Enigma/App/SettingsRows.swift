import SwiftUI

// How Settings draws its lines. A setting is a plain `EnigmaRow` with a hairline under it. A line with
// more behind it is a `SettingsOpenRow`, which opens in place into a card.

extension EnvironmentValues {
  /// Settings' own sizes and hairlines for the shared rows.
  @Entry var enigmaSettingsStyle = false
  /// The page's open row. Rows shown outside Settings can't open.
  @Entry var settingsOpenRow: Binding<SettingsRowID?> = .constant(nil)
  /// Inside an opened row's card, where each line has its hairline above it.
  @Entry var settingsIsInCard = false
  /// Closer rows, for a list of shortcuts.
  @Entry var settingsHasTightRows = false
  /// The line Settings' search or a link landed on.
  @Entry var settingsLanding: SettingsLanding? = nil
}

enum SettingsMetrics {
  /// How far a hover fill reaches past a line on each side.
  static let hoverOutset: CGFloat = 14
  /// How far an opened card reaches past a line on each side.
  static let cardOutset: CGFloat = 15
  static let cardRadius: CGFloat = 12
  /// The column commands and shortcuts stand in, before a line's title.
  static let leadWidth: CGFloat = 78

  static func rowHeight(inCard: Bool, isTight: Bool) -> CGFloat { isTight ? 44 : inCard ? 50 : 58 }
}

// MARK: Landing

/// One landing on a line. A new one each time, so choosing the same line lights it again.
struct SettingsLanding: Equatable {
  let title: String
  let id = UUID()
  static func == (one: Self, other: Self) -> Bool { one.id == other.id }
}

/// Where a landing is. None is under way once it has shown, or once its line hasn't turned up.
enum SettingsLandingPhase: Equatable {
  /// The page has opened, and the line isn't on it yet.
  case looking(SettingsLanding)
  /// The line is on the page and lit.
  case lit(SettingsLanding)

  var landing: SettingsLanding {
    switch self { case .looking(let landing), .lit(let landing): landing }
  }

  /// After this it's over, so opening a row by hand later doesn't go back to it.
  var lasts: Duration {
    switch self {
    case .looking: .seconds(1)
    case .lit: SettingsLandingFill.hold + .seconds(SettingsLandingFill.fade * 2)
    }
  }
}

extension Notification.Name {
  /// The line a search landed on is on the page now; the object is its `SettingsLanding.id`.
  static let settingsRowLanded = Notification.Name("settingsRowLanded")
}

/// Shows which line a search landed on: the `hover` fill, then a short fade.
struct SettingsLandingFill: View {
  let landing: SettingsLanding
  static let hold = Duration.seconds(0.8)
  static let fade = 0.2
  @State private var isShown = true
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    RoundedRectangle(cornerRadius: 10, style: .continuous)
      .fill(palette.hover.color)
      .padding(.horizontal, -SettingsMetrics.hoverOutset)
      .opacity(isShown ? 1 : 0)
      .accessibilityHidden(true)
      .background { if isShown { Color.clear.enigmaTestMarker("Landed on \(landing.title)") } }
      .id(landing.id)
      .onAppear { NotificationCenter.default.post(name: .settingsRowLanded, object: landing.id) }
      .task(id: landing.id) {
        isShown = true
        try? await Task.sleep(for: Self.hold)
        withAnimation(reduceMotion ? nil : .easeOut(duration: Self.fade)) { isShown = false }
      }
  }
}

extension View {
  /// Lights up when a search or a link lands on `title`.
  func settingsLandingTarget(_ title: String) -> some View { modifier(SettingsLandingTarget(title: title)) }
}

private struct SettingsLandingTarget: ViewModifier {
  let title: String
  @Environment(\.settingsLanding) private var landing

  func body(content: Content) -> some View {
    content.background { if let landing, landing.title == title { SettingsLandingFill(landing: landing) } }
  }
}

// MARK: Headings and notes

/// A page's name.
struct SettingsTitle: View {
  let title: String
  @Environment(\.enigmaPalette) private var palette

  init(_ title: String) { self.title = title }

  var body: some View {
    Text(title)
      .font(EnigmaTypography.ui(26, weight: .semibold))
      .tracking(-0.5)
      .foregroundStyle(palette.textPrimary.color)
      .accessibilityAddTraits(.isHeader)
      .padding(.bottom, 20)
  }
}

/// A heading over a group of lines, with `●` or `○` before it where the group stays on this Mac or doesn't.
struct SettingsHeading: View {
  let title: String
  /// The name search knows it by, where its title changes.
  var target: String
  var staysHere: Bool?
  var isFirst = false
  @Environment(\.enigmaPalette) private var palette

  init(_ title: String, target: String? = nil, staysHere: Bool? = nil, isFirst: Bool = false) {
    self.title = title
    self.target = target ?? title
    self.staysHere = staysHere
    self.isFirst = isFirst
  }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      if let staysHere { SettingsPlaceGlyph(staysHere: staysHere) }
      Text(title)
        .font(EnigmaTypography.ui(15, weight: .semibold))
        .foregroundStyle(palette.textPrimary.color)
        .accessibilityAddTraits(.isHeader)
    }
    .frame(minHeight: 20)
    .frame(maxWidth: .infinity, alignment: .leading)
    .settingsLandingTarget(target)
    .enigmaTestMarker(target)
    .padding(.top, isFirst ? 0 : 32)
    .padding(.bottom, 6)
  }
}

/// `●` for this Mac, `○` for the cloud, as everywhere in Enigma.
struct SettingsPlaceGlyph: View {
  let staysHere: Bool
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    Text(staysHere ? "●" : "○")
      .font(EnigmaTypography.mono(12, weight: .semibold))
      .foregroundStyle((staysHere ? palette.statusLocal : palette.statusCloud).color)
      .accessibilityHidden(true)
  }
}

/// A sentence in an opened card, under its own hairline.
struct SettingsNote: View {
  let text: String
  @Environment(\.enigmaPalette) private var palette

  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text)
      .font(EnigmaTypography.ui(13))
      .lineSpacing(2)
      .foregroundStyle(palette.textSecondary.color)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: 520, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 10)
      .settingsCardLine()
  }
}

/// A few notes and buttons that belong together in an opened card, under one hairline.
struct SettingsCardLines<Content: View>: View {
  @ViewBuilder var content: () -> Content

  var body: some View {
    Group(subviews: content()) { parts in
      if !parts.isEmpty {
        VStack(alignment: .leading, spacing: 8) { parts }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.vertical, 12)
          .settingsCardLine()
      }
    }
  }
}

extension View {
  /// Lines a text button's words up with the end of its line.
  func settingsTrailingText() -> some View { padding(.trailing, -8) }

  /// The hairline over each part of an opened card.
  func settingsCardLine() -> some View { modifier(SettingsCardLine()) }
}

private struct SettingsCardLine: ViewModifier {
  @Environment(\.settingsIsInCard) private var isInCard

  func body(content: Content) -> some View {
    content.overlay(alignment: .top) { if isInCard { EnigmaHairline() } }
  }
}

/// `✓ in use`, on the model and the account that answer.
struct SettingsInUse: View {
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    HStack(spacing: 6) {
      Text("✓").font(EnigmaTypography.ui(13, weight: .semibold)).foregroundStyle(palette.accentText.color)
      Text("in use").font(EnigmaTypography.ui(13)).foregroundStyle(palette.textSecondary.color)
    }
    .fixedSize()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("In use")
  }
}

/// What starts something, in its own column: `/search` in monospace, or a shortcut's symbols.
struct SettingsLead: View {
  let text: String
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    let isCommand = text.hasPrefix("/")
    Text(text)
      .font(isCommand ? EnigmaTypography.mono(13, weight: .medium) : EnigmaTypography.ui(15, weight: .medium))
      .tracking(isCommand ? 0 : 1)
      .foregroundStyle(palette.accentText.color)
      .lineLimit(1)
      .minimumScaleFactor(0.7)
      .frame(width: SettingsMetrics.leadWidth, alignment: .leading)
  }
}

/// A line's title and what it means, in Settings' sizes.
struct SettingsRowText: View {
  let title: String
  var tag: String?
  var subtitle: String?
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        // A command reads as you'd type it.
        let isCommand = title.hasPrefix("/")
        Text(title)
          .font(isCommand ? EnigmaTypography.mono(13, weight: .medium) : EnigmaTypography.ui(14, weight: .medium))
          .foregroundStyle((isCommand ? palette.accentText : palette.textPrimary).color)
        if let tag {
          Text(tag).font(EnigmaTypography.ui(13)).foregroundStyle(palette.accentText.color)
        }
      }
      if let subtitle {
        Text(subtitle)
          .font(EnigmaTypography.ui(13))
          .foregroundStyle(palette.textSecondary.color)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .multilineTextAlignment(.leading)
  }
}

/// A shortcut's keys, each on its own cap.
struct SettingsKeycaps: View {
  let keys: [String]
  /// For the two that work in any app: wide caps with each modifier's name.
  var isBig = false
  var isHovered = false
  @Environment(\.enigmaPalette) private var palette

  private static let names = ["⌃": "control", "⌥": "option", "⇧": "shift", "⌘": "command"]

  var body: some View {
    HStack(spacing: 5) {
      ForEach(Array(keys.enumerated()), id: \.offset) { _, key in cap(key) }
    }
    .fixedSize()
    .foregroundStyle(palette.textPrimary.color)
  }

  @ViewBuilder private func cap(_ key: String) -> some View {
    let shape = RoundedRectangle(cornerRadius: isBig ? 9 : 7, style: .continuous)
    Group {
      if isBig, let name = Self.names[key] {
        VStack(spacing: 0) {
          Text(key).font(EnigmaTypography.ui(14, weight: .medium)).frame(maxWidth: .infinity, alignment: .trailing)
          Spacer(minLength: 0)
          Text(name).font(EnigmaTypography.ui(11.5)).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(EdgeInsets(top: 5, leading: 8, bottom: 4, trailing: 8))
        .frame(width: 66, height: 44)
      } else {
        Text(key)
          .font(EnigmaTypography.ui(isBig ? 15 : 13.5, weight: .medium))
          .padding(.horizontal, 7)
          .frame(minWidth: isBig ? 44 : 27, minHeight: isBig ? 44 : 27)
      }
    }
    .background((isHovered ? palette.userBubble : palette.surface).color, in: shape)
    .enigmaEdge(shape, .control)
  }
}

/// A field for a secret, opened by its own button. Return saves too, and what was typed stays when saving fails.
struct SettingsKeyField: View {
  /// What VoiceOver and the save button call it, as "OpenAI API key".
  let label: String
  var placeholder = "Paste the key"
  /// Saves and clears the text, or returns what went wrong.
  let save: (inout String) -> String?
  let done: () -> Void
  @State private var key = ""
  @State private var error: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        EnigmaTextField(placeholder, text: $key, isSecure: true, accessibilityLabel: label, focusesOnAppear: true, onSubmit: submit)
        Button("Save", action: submit)
          .enigmaButtonStyle(.secondary)
          .disabled(!CloudSettingsForm.canSave(key))
          .accessibilityLabel("Save \(label)")
          .enigmaTestMarker("Save \(label)")
        Button("Cancel", action: done)
          .enigmaButtonStyle(.text)
          .accessibilityLabel("Cancel \(label)")
          .enigmaTestMarker("Cancel \(label)")
      }
      if let error { EnigmaStatusLine(.problem, error) }
    }
    .padding(.top, 2)
    .padding(.bottom, 14)
  }

  private func submit() {
    guard CloudSettingsForm.canSave(key) else { return }
    error = save(&key)
    if error == nil { done() }
  }
}

// MARK: A line that opens

/// A line that opens in place into a card with everything else about it. One is open at a time.
/// `status` stays clickable on its own while the line is closed.
struct SettingsOpenRow<Status: View, Content: View>: View {
  let id: SettingsRowID
  let title: String
  var tag: String?
  var subtitle: String?
  var lead: String?
  /// What's wrong, which shows whether the line is open or not.
  var problem: (status: EnigmaStatusLine.Status, text: String)?
  @ViewBuilder var status: () -> Status
  @ViewBuilder var content: () -> Content
  @Environment(\.settingsOpenRow) private var openRow
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @FocusState private var isFocused: Bool
  @State private var isHovered = false

  init(_ title: String, id: SettingsRowID, tag: String? = nil, subtitle: String? = nil, lead: String? = nil,
       problem: (status: EnigmaStatusLine.Status, text: String)? = nil,
       @ViewBuilder status: @escaping () -> Status, @ViewBuilder content: @escaping () -> Content) {
    self.id = id
    self.title = title
    self.tag = tag
    self.subtitle = subtitle
    self.lead = lead
    self.problem = problem
    self.status = status
    self.content = content
  }

  private var isOpen: Bool { openRow.wrappedValue == id }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      line
      if isOpen {
        VStack(alignment: .leading, spacing: 0) { content() }
          .environment(\.settingsIsInCard, true)
          .transition(.opacity)
      }
    }
    .background {
      // It covers the hairlines above and below, so it stands in the list and not between two lines.
      if isOpen {
        shape.fill(palette.surface.color)
          .enigmaEdge(shape)
          .padding(.horizontal, -SettingsMetrics.cardOutset)
          .padding(.vertical, -1)
          .transition(.opacity)
      }
    }
    .overlay(alignment: .bottom) { if !isOpen { EnigmaHairline() } }
    .zIndex(isOpen ? 1 : 0)
    .id(id)
  }

  private var line: some View {
    HStack(spacing: 16) {
      Button(action: toggle) {
        HStack(alignment: .center, spacing: 0) {
          if let lead { SettingsLead(text: lead).padding(.trailing, 14) }
          VStack(alignment: .leading, spacing: 4) {
            SettingsRowText(title: title, tag: tag, subtitle: subtitle)
            if let problem { EnigmaStatusLine(problem.status, problem.text) }
          }
          Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .focused($isFocused)
      .focusEffectDisabled()
      .accessibilityLabel([title, tag].compactMap(\.self).joined(separator: ", "))
      .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
      .accessibilityHint([subtitle, problem?.text].compactMap(\.self).joined(separator: ". "))
      .enigmaTestMarker(title)
      status()
      Image(systemName: "chevron.right")
        .font(EnigmaTypography.disclosureSymbol)
        .foregroundStyle(palette.textSecondary.color)
        .rotationEffect(.degrees(isOpen ? 90 : 0))
        .frame(width: 10)
        .accessibilityHidden(true)
    }
    .padding(.vertical, 10)
    .frame(minHeight: SettingsMetrics.rowHeight(inCard: false, isTight: false))
    .settingsLandingTarget(title)
    .background {
      if isHovered && !isOpen {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(palette.hover.color)
          .padding(.horizontal, -SettingsMetrics.hoverOutset)
      }
    }
    .overlay {
      if isFocused {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .strokeBorder(palette.accent.color, lineWidth: EnigmaControlStyle.focusRingWidth)
          .padding(.horizontal, -SettingsMetrics.hoverOutset)
          .allowsHitTesting(false)
      }
    }
    .contentShape(Rectangle())
    // The chevron and the gaps open it too.
    .onTapGesture(perform: toggle)
    .onHover { isHovered = $0 }
  }

  private func toggle() {
    withAnimation(reduceMotion ? nil : EnigmaMotion.pageChange.animation) {
      openRow.wrappedValue = isOpen ? nil : id
    }
  }
}

extension SettingsOpenRow where Status == EmptyView {
  init(_ title: String, id: SettingsRowID, tag: String? = nil, subtitle: String? = nil, lead: String? = nil,
       problem: (status: EnigmaStatusLine.Status, text: String)? = nil, @ViewBuilder content: @escaping () -> Content) {
    self.init(title, id: id, tag: tag, subtitle: subtitle, lead: lead, problem: problem, status: { EmptyView() }, content: content)
  }
}
