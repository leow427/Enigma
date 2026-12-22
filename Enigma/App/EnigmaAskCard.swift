import SwiftUI

// Cards that ask before something leaves this Mac or happens in the person's name. The character
// steps onto a ledge in the card's corner and asks; the answers are bubbles, all the same weight.

/// What a card asks, in the words it shows. `question` and `place` are Enigma's own words: anything a
/// model or another person wrote goes in `box`, so it can't pass for part of the question.
struct EnigmaAsk: Equatable, Sendable {
  struct Box: Equatable, Sendable {
    let label: String
    let text: String
  }

  var question: String
  /// Who is behind a name in the question, such as a number.
  var subject: String?
  var box: Box?
  /// Whether nothing leaves this Mac.
  var staysHere: Bool
  /// Where the words would go, naming who gets them.
  var place: String
  /// What else to know, and what an answer covers.
  var note: String?

  /// What VoiceOver says when the card opens. A box can quote someone's message, so it is only read
  /// when the person moves to it.
  var spoken: String { "Enigma asks: \(question) \(place)" }
}

/// One answer on a card. The safe one comes first, and Escape gives it.
struct EnigmaAnswer: Identifiable {
  /// `destructive` is drawn in `error`.
  enum Kind { case safe, allow, destructive }
  let title: String
  var kind = Kind.allow
  let action: () -> Void
  var id: String { title }
}

struct EnigmaAskCard<Details: View>: View {
  let ask: EnigmaAsk
  let answers: [EnigmaAnswer]
  /// Where the character stands, or nil for a card without a ledge, as in the panel, whose character
  /// is beside the field.
  var slot: EnigmaCharacterSlotID?
  /// Whether the question is a plain heading, for a card the character doesn't ask from.
  var isPlain = false
  /// The box's text once it is taller than its room.
  var boxNote: String?
  /// What there is to pick from, over the answers.
  var list: AnyView?
  /// More about the question, under its subject.
  @ViewBuilder var details: Details
  @State private var isNarrow = false
  @AccessibilityFocusState private var isRead: Bool
  @Environment(\.enigmaPalette) private var palette

  /// Under this width the lower half moves out under the character.
  static var narrowWidth: CGFloat { 372 }
  static var padding: CGFloat { 14 }

  var body: some View {
    let shape = EnigmaLedgeShape(hasLedge: slot != nil)
    let edge = slot == nil ? Self.padding : EnigmaLedgeShape.ledge + Self.padding
    VStack(alignment: .leading, spacing: 10) {
      VStack(alignment: .leading, spacing: 5) {
        Text(ask.question)
          .font(isPlain ? EnigmaTypography.ui(14, weight: .semibold) : EnigmaTypography.reply(size: 16.5, weight: .medium))
          .foregroundStyle(palette.textPrimary.color)
          .accessibilityAddTraits(.isHeader)
          .accessibilityFocused($isRead)
          .enigmaTestMarker("Asks \(ask.question)")
        if let subject = ask.subject {
          Text(subject)
            .font(EnigmaTypography.mono(11))
            .foregroundStyle(palette.textSecondary.color)
        }
        details
        EnigmaPlaceLine(staysHere: ask.staysHere, text: ask.place)
      }
      .padding(.leading, edge)
      VStack(alignment: .leading, spacing: 10) {
        if let box = ask.box { EnigmaAskBox(box: box, cutNote: boxNote) }
        list
        if let note = ask.note {
          Text(note)
            .font(EnigmaTypography.ui(12.5))
            .foregroundStyle(palette.textSecondary.color)
            .frame(maxWidth: 420, alignment: .leading)
        }
        EnigmaAnswerRow(answers: answers).frame(maxWidth: .infinity, alignment: .trailing)
      }
      .padding(.leading, isNarrow ? Self.padding : edge)
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding([.vertical, .trailing], Self.padding)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.surface.color, in: shape)
    .enigmaEdge(shape)
    .overlay(alignment: .topLeading) {
      if let slot { EnigmaLedgeSlot(slot: slot) }
    }
    .onGeometryChange(for: Bool.self) { $0.size.width < Self.narrowWidth } action: { isNarrow = $0 }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Enigma asks")
    // The panel takes Escape before a button's own shortcut could.
    .enigmaDismissesOnEscape(isQuestion: true) { answers.first { $0.kind == .safe }?.action() }
    .task { isRead = true }
  }
}

/// A card's answers in one row, or with the last under the others where they don't fit. Allowing wakes
/// after half a second, and none is the button Return presses.
struct EnigmaAnswerRow: View {
  let answers: [EnigmaAnswer]
  /// Whether allowing counts yet: the second half of a double-click must not answer.
  @State private var isAwake = CardOpening.standardDelay == .zero
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 7) { ForEach(answers) { button($0) } }
      VStack(alignment: .trailing, spacing: 7) {
        HStack(spacing: 7) { ForEach(answers.dropLast()) { button($0) } }
        if let last = answers.last { button(last) }
      }
      VStack(alignment: .trailing, spacing: 7) { ForEach(answers) { button($0) } }
    }
    .task {
      guard !isAwake else { return }
      try? await Task.sleep(for: CardOpening.standardDelay)
      withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { isAwake = true }
    }
  }

  @ViewBuilder private func button(_ answer: EnigmaAnswer) -> some View {
    let isSafe = answer.kind == .safe
    let button = Button(role: isSafe ? .cancel : nil, action: answer.action) {
      HStack(spacing: 7) {
        Text(answer.title).foregroundStyle((answer.kind == .destructive ? palette.error : palette.textPrimary).color)
        if isSafe {
          Text("esc").font(EnigmaTypography.mono(11)).foregroundStyle(palette.textSecondary.color).accessibilityHidden(true)
        }
      }
    }
    .enigmaAnswerStyle()
    .disabled(!isSafe && !isAwake)
    .accessibilityLabel(answer.title)
    .enigmaTestMarker(answer.title)
    if isSafe { button.keyboardShortcut(.cancelAction) } else { button }
  }
}

extension EnigmaAskCard where Details == EmptyView {
  init(ask: EnigmaAsk, answers: [EnigmaAnswer], slot: EnigmaCharacterSlotID? = nil, isPlain: Bool = false) {
    self.init(ask: ask, answers: answers, slot: slot, isPlain: isPlain) { EmptyView() }
  }
}

/// ● or ○, and where the words would go.
struct EnigmaPlaceLine: View {
  let staysHere: Bool
  let text: String
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    let route: ComposerRouteIndicator = staysHere ? .local : .cloud
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Text(route.glyph)
        .font(EnigmaTypography.mono(12, weight: .semibold))
        .foregroundStyle(route.color(in: palette).color)
        .accessibilityHidden(true)
      Text(text)
        .font(EnigmaTypography.ui(13, weight: .medium))
        .foregroundStyle(palette.textPrimary.color)
    }
  }
}

/// `EnigmaPlaceLine` in a row, beside what it is about.
struct EnigmaSmallPlace: View {
  let staysHere: Bool
  let text: String
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    let route: ComposerRouteIndicator = staysHere ? .local : .cloud
    HStack(alignment: .firstTextBaseline, spacing: 5) {
      Text(route.glyph)
        .font(EnigmaTypography.mono(11, weight: .semibold))
        .foregroundStyle(route.color(in: palette).color)
        .accessibilityHidden(true)
      Text(text)
        .font(EnigmaTypography.ui(12))
        .foregroundStyle(palette.textSecondary.color)
        .fixedSize(horizontal: false, vertical: true)
    }
    .enigmaTestMarker("Place \(text)")
  }
}

/// A card about something macOS or a setting decides: it says what that sends, and the character
/// isn't on it.
struct EnigmaPlainCard<Buttons: View>: View {
  let title: String
  var staysHere = true
  let place: String
  var note: String?
  @ViewBuilder let buttons: Buttons
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      VStack(alignment: .leading, spacing: 5) {
        Text(title)
          .font(EnigmaTypography.ui(14, weight: .semibold))
          .foregroundStyle(palette.textPrimary.color)
          .accessibilityAddTraits(.isHeader)
          .enigmaTestMarker(title)
        EnigmaPlaceLine(staysHere: staysHere, text: place)
      }
      if let note {
        Text(note)
          .font(EnigmaTypography.ui(12.5))
          .foregroundStyle(palette.textSecondary.color)
          .frame(maxWidth: 480, alignment: .leading)
      }
      HStack(spacing: 8) { buttons }
    }
    .fixedSize(horizontal: false, vertical: true)
    .enigmaCard()
    .accessibilityElement(children: .contain)
  }
}

/// An offer on the empty page, with two answers of equal weight. The character is already on the page.
struct EnigmaOfferCard: View {
  let title: String
  var text: String?
  /// What accepting sends, on this Mac's line.
  var place: String?
  let answers: [EnigmaAnswer]
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .center, spacing: 14) {
        words
        Spacer(minLength: 0)
        EnigmaAnswerRow(answers: answers).fixedSize()
      }
      VStack(alignment: .leading, spacing: 10) {
        words
        EnigmaAnswerRow(answers: answers).frame(maxWidth: .infinity, alignment: .trailing)
      }
    }
    .enigmaCard()
    .frame(maxWidth: 560)
    .accessibilityElement(children: .contain)
  }

  private var words: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title)
        .font(EnigmaTypography.ui(14, weight: .semibold))
        .foregroundStyle(palette.textPrimary.color)
        .accessibilityAddTraits(.isHeader)
      if let text {
        Text(text).font(EnigmaTypography.ui(12.5)).foregroundStyle(palette.textSecondary.color)
      }
      if let place { EnigmaSmallPlace(staysHere: true, text: place) }
    }
    .fixedSize(horizontal: false, vertical: true)
  }
}

/// Words a model or a person wrote, apart from Enigma's own. It scrolls past `height`.
private struct EnigmaAskBox: View {
  let box: EnigmaAsk.Box
  let cutNote: String?
  @State private var isCut = false
  @Environment(\.enigmaPalette) private var palette

  private static let height: CGFloat = 128

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 8) {
        Text(box.label)
        Spacer(minLength: 0)
        if isCut { Text(cutNote ?? "scroll to read all").enigmaTestMarker("Scroll to read all") }
      }
      .font(EnigmaTypography.mono(11))
      .foregroundStyle(palette.textSecondary.color)
      ScrollView {
        Text(box.text)
          .font(EnigmaTypography.ui(13))
          .foregroundStyle(palette.textPrimary.color)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .onGeometryChange(for: Bool.self) { $0.size.height > Self.height } action: { isCut = $0 }
      }
      .scrollBounceBehavior(.basedOnSize)
      .frame(maxHeight: Self.height)
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityLabel(box.label)
      .accessibilityValue(box.text)
    }
    .padding(.vertical, 7)
    .padding(.horizontal, 10)
    .background(palette.background.color, in: shape)
    .enigmaEdge(shape)
  }
}

/// The character's place on a card, in the step cut from its corner. It counts only while it can be
/// seen, as when a tall card scrolls, so the character never stands over something else.
struct EnigmaLedgeSlot: View {
  let slot: EnigmaCharacterSlotID
  @State private var isVisible = true

  var body: some View {
    let size = EnigmaLedgeShape.slotSize
    Group {
      if isVisible {
        Color.clear.enigmaCharacterSlot(id: slot, size: size, movesWithContent: true)
      } else {
        Color.clear.frame(width: size, height: size)
      }
    }
    .onGeometryChange(for: Bool.self) { proxy in
      proxy.bounds(of: .scrollView).map { $0.minY <= size / 2 && $0.maxY >= size / 2 } ?? true
    } action: { isVisible = $0 }
    .offset(x: 5, y: 12)
    .allowsHitTesting(false)
  }
}

/// A card with a step cut from its top leading corner, tall enough for the character to stand on
/// inside the card's height.
struct EnigmaLedgeShape: InsettableShape {
  static let ledge: CGFloat = 40
  static let slotSize: CGFloat = 30
  static let cornerRadius: CGFloat = 12
  var hasLedge = true
  private var inset: CGFloat = 0

  init(hasLedge: Bool = true) { self.hasLedge = hasLedge }

  func inset(by amount: CGFloat) -> Self {
    var shape = self
    shape.inset += amount
    return shape
  }

  func path(in rect: CGRect) -> Path {
    let edge = rect.insetBy(dx: inset, dy: inset)
    let radius = Self.cornerRadius - inset
    guard hasLedge, rect.width > 2 * Self.ledge, rect.height > 1.5 * Self.ledge else {
      return Path(roundedRect: edge, cornerRadius: radius, style: .continuous)
    }
    let step = CGPoint(x: rect.minX + Self.ledge + inset, y: rect.minY + Self.ledge + inset)
    var path = Path()
    path.move(to: CGPoint(x: edge.midX, y: edge.minY))
    func corner(_ x: CGFloat, _ y: CGFloat, toward next: CGPoint, _ radius: CGFloat) {
      path.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: next, radius: max(0, radius))
    }
    corner(edge.maxX, edge.minY, toward: CGPoint(x: edge.maxX, y: edge.maxY), radius)
    corner(edge.maxX, edge.maxY, toward: CGPoint(x: edge.minX, y: edge.maxY), radius)
    corner(edge.minX, edge.maxY, toward: CGPoint(x: edge.minX, y: step.y), radius)
    corner(edge.minX, step.y, toward: step, 8 - inset)
    corner(step.x, step.y, toward: CGPoint(x: step.x, y: edge.minY), 6 + inset)
    corner(step.x, edge.minY, toward: CGPoint(x: edge.maxX, y: edge.minY), 10 - inset)
    path.closeSubpath()
    return path
  }
}

// MARK: Answers

/// A bubble, like the person's own messages: every answer looks the same, and none is filled.
private struct EnigmaAnswerStyle: ButtonStyle {
  let isFocused: Bool

  func makeBody(configuration: Configuration) -> some View {
    AnswerBody(isFocused: isFocused, configuration: configuration)
  }

  private struct AnswerBody: View {
    let isFocused: Bool
    let configuration: ButtonStyleConfiguration
    @State private var isHovered = false
    @Environment(\.enigmaPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      // Circular: a line around a continuous shape this round draws stray bars at its ends.
      let shape = RoundedRectangle(cornerRadius: 15, style: .circular)
      let mix = configuration.isPressed ? 0.16 : isHovered && isEnabled ? 0.08 : 0
      configuration.label
        .font(EnigmaTypography.ui(13, weight: .medium))
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(palette.textPrimary.color)
        .padding(.vertical, 6)
        .padding(.horizontal, 13)
        .background { shape.fill(palette.userBubble.color).overlay(shape.fill(palette.textPrimary.color.opacity(mix))) }
        .overlay {
          shape.strokeBorder((contrast == .increased ? palette.textSecondary : palette.controlEdge).color, lineWidth: 1)
        }
        .contentShape(shape)
        .opacity(isEnabled ? 1 : EnigmaControlStyle.disabledOpacity)
        .scaleEffect(EnigmaControlStyle.pressScale(isPressed: configuration.isPressed, reduceMotion: reduceMotion))
        .enigmaFocusRing(isFocused && isEnabled, palette: palette, cornerRadius: 15)
        .animation(reduceMotion ? nil : EnigmaControlStyle.press.animation, value: configuration.isPressed)
        .onHover { isHovered = $0 }
    }
  }
}

private struct EnigmaAnswerStyleModifier: ViewModifier {
  @FocusState private var isFocused: Bool

  func body(content: Content) -> some View {
    content.buttonStyle(EnigmaAnswerStyle(isFocused: isFocused)).focused($isFocused).focusEffectDisabled()
  }
}

extension View {
  /// Styles a `Button` as an answer to a card that asks.
  func enigmaAnswerStyle() -> some View { modifier(EnigmaAnswerStyleModifier()) }
}
