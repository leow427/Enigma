import AppKit
import SwiftUI

// Shared controls. Each reads its colors from the environment's
// `enigmaPalette`, so it follows Paper and Ink. Add what a screen needs here
// rather than making a local copy.

// MARK: Shared behavior

enum EnigmaControlStyle {
  /// Disabled controls fade rather than change color.
  static let disabledOpacity = 0.45
  /// The keyboard focus ring, in `accent`.
  static let focusRingWidth: CGFloat = 2
  /// Presses spring without overshoot, so a quick click never wobbles.
  static let press = EnigmaMotion.press

  /// How much a control shrinks while pressed. Reduce Motion keeps it still.
  static func pressScale(isPressed: Bool, reduceMotion: Bool, amount: CGFloat = 0.97) -> CGFloat {
    isPressed && !reduceMotion ? amount : 1
  }
}

extension EnigmaColor {
  /// This color at `opacity`, for drawing a token at another strength.
  func withOpacity(_ opacity: Double) -> EnigmaColor {
    EnigmaColor(red: red, green: green, blue: blue, opacity: min(1, max(0, opacity)))
  }
}

/// The three kinds of line the UI draws around and between things.
enum EnigmaEdge {
  /// Row dividers.
  case hairline
  /// Window, menu and card edges.
  case border
  /// The edge of something to click or type in: outlined buttons, fields, a switch that's off.
  case control

  /// Under Increase Contrast, hairlines and borders both use `border` at
  /// three times its opacity, which is 3:1 on every surface. A control's edge always is, so it
  /// takes `textSecondary` to stay the stronger one.
  func color(in palette: EnigmaPalette, increasedContrast: Bool) -> EnigmaColor {
    if self == .control { return increasedContrast ? palette.textSecondary : palette.controlEdge }
    if increasedContrast { return palette.border.withOpacity(palette.border.opacity * 3) }
    return self == .hairline ? palette.hairline : palette.border
  }
}

extension View {
  /// A rounded `accent` ring drawn `outset` points outside the view while
  /// `isVisible`. The gap keeps it visible around an `accent`-filled button.
  func enigmaFocusRing(_ isVisible: Bool, palette: EnigmaPalette,
                                   cornerRadius: CGFloat, outset: CGFloat = 3) -> some View {
    overlay {
      if isVisible {
        RoundedRectangle(cornerRadius: cornerRadius + outset, style: .continuous)
          .strokeBorder(palette.accent.color, lineWidth: EnigmaControlStyle.focusRingWidth)
          .padding(-outset)
          .allowsHitTesting(false)
      }
    }
  }
}

// MARK: Buttons

enum EnigmaButtonKind: Sendable {
  /// The one `accent`-filled button in a view.
  case primary
  /// The one `accent`-filled button in a card, like Replace text or Send,
  /// sized to sit beside secondary buttons.
  case compactPrimary
  /// Outlined in `controlEdge`.
  case secondary
  /// Outlined in `controlEdge`, with an `accentText` label: a quiet notice that
  /// asks to be read, like What's new? after an update.
  case notice
  /// Plain text, like Back.
  case text
  /// A small outlined key that does what it names, like `↵` beside the
  /// compact panel's input, which sends.
  case keycap

  func fill(in palette: EnigmaPalette, isHovered: Bool) -> EnigmaColor? {
    switch self {
    case .primary, .compactPrimary: palette.accent
    case .secondary, .notice, .text, .keycap: isHovered ? palette.hover : nil
    }
  }

  func label(in palette: EnigmaPalette, isHovered: Bool) -> EnigmaColor {
    switch self {
    case .primary, .compactPrimary: palette.onAccent
    case .secondary: palette.textPrimary
    case .notice: palette.accentText
    case .text, .keycap: isHovered ? palette.textPrimary : palette.textSecondary
    }
  }

  var edge: EnigmaEdge? {
    switch self {
    case .secondary, .notice, .keycap: .control
    default: nil
    }
  }

  var font: Font {
    switch self {
    case .primary: EnigmaTypography.ui(14, weight: .medium)
    case .secondary, .notice, .compactPrimary: EnigmaTypography.ui(12.5, weight: .medium)
    case .text: EnigmaTypography.ui(13, weight: .medium)
    case .keycap: EnigmaTypography.ui(11)
    }
  }

  var padding: EdgeInsets {
    switch self {
    case .primary: EdgeInsets(top: 9, leading: 18, bottom: 9, trailing: 18)
    case .secondary, .notice, .compactPrimary: EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12)
    case .text: EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8)
    case .keycap: EdgeInsets(top: 1, leading: 5, bottom: 1, trailing: 5)
    }
  }

  /// The smallest clickable size, for kinds that draw smaller than a pointer target.
  var minimumTarget: CGFloat? { self == .keycap ? 24 : nil }

  var cornerRadius: CGFloat {
    switch self {
    case .primary: 11
    case .keycap: 5
    default: 8
    }
  }
}

/// Primary, secondary, and text buttons. Apply with `.enigmaButtonStyle(_:)`,
/// which tracks keyboard focus and replaces the system focus ring with the
/// `accent` one.
struct EnigmaButtonStyle: ButtonStyle {
  let kind: EnigmaButtonKind
  /// Whether the button has keyboard focus, from the `@FocusState` that
  /// `.enigmaButtonStyle(_:)` binds to it.
  var isFocused = false

  func makeBody(configuration: Configuration) -> some View {
    EnigmaButtonBody(kind: kind, isFocused: isFocused, configuration: configuration)
  }
}

private struct EnigmaButtonBody: View {
  let kind: EnigmaButtonKind
  let isFocused: Bool
  let configuration: ButtonStyleConfiguration
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: kind.cornerRadius, style: .continuous)
    let hovered = isHovered && isEnabled
    configuration.label
      .font(kind.font)
      .lineLimit(1)
      .foregroundStyle(kind.label(in: palette, isHovered: hovered).color)
      .padding(kind.padding)
      .background {
        if let fill = kind.fill(in: palette, isHovered: hovered) { shape.fill(fill.color) }
      }
      .overlay {
        if let edge = kind.edge { EnigmaEdgeStroke(shape: shape, edge: edge) }
      }
      .contentShape(shape)
      .opacity(isEnabled ? 1 : EnigmaControlStyle.disabledOpacity)
      .scaleEffect(EnigmaControlStyle.pressScale(isPressed: configuration.isPressed, reduceMotion: reduceMotion))
      .enigmaFocusRing(isFocused && isEnabled, palette: palette, cornerRadius: kind.cornerRadius)
      // A small key keeps its look but gets a pointer-sized target.
      .frame(minWidth: kind.minimumTarget, minHeight: kind.minimumTarget)
      .contentShape(kind == .keycap ? AnyShape(Rectangle()) : AnyShape(shape))
      .animation(reduceMotion ? nil : EnigmaControlStyle.press.animation, value: configuration.isPressed)
      .onHover { isHovered = $0 }
  }
}

extension View {
  /// Styles a `Button` or `Link` as one of the shared buttons.
  func enigmaButtonStyle(_ kind: EnigmaButtonKind) -> some View {
    modifier(EnigmaButtonStyleModifier(kind: kind))
  }

  /// A noninteractive native marker named `name` behind this view, which hosted
  /// tests use to find and click real controls. App views supply none.
  func enigmaTestMarker(_ name: String) -> some View {
    modifier(EnigmaTestMarkerModifier(name: name))
  }
}

// MARK: Window dragging

extension Notification.Name {
  /// The user started dragging a window by its background; the object is the window.
  static let enigmaWindowDragBegan = Notification.Name("enigma.windowDragBegan")
  /// The user let go of a window they were dragging; the object is the window.
  static let enigmaWindowDragEnded = Notification.Name("enigma.windowDragEnded")
}

extension View {
  /// Lets the user move the window by dragging this view's background: the
  /// parts with no control, field, or selectable text over them. Put it in
  /// the background, over any fill. Controls and text keep their clicks.
  /// `edgeInset` leaves the window's edges to resizing.
  func enigmaWindowDragArea(edgeInset: CGFloat = 0) -> some View {
    background(EnigmaWindowDragArea().padding(edgeInset))
  }
}

/// A background that moves its window while it's dragged. Borderless windows
/// have no title bar, and SwiftUI content doesn't move a window by its
/// background on its own. The window stays inside the visible part of the
/// screen under the pointer, clear of the menu bar and the Dock. Unlike a
/// title bar drag, it doesn't move the window between Spaces or offer tiling.
struct EnigmaWindowDragArea: NSViewRepresentable {
  func makeNSView(context: Context) -> DragView { DragView() }
  func updateNSView(_ view: DragView, context: Context) {}

  final class DragView: NSView {
    /// Where the pointer is on screen. Tests drive it with their own points.
    var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }
    /// The visible part of the screen under the pointer. Tests set their own.
    var visibleFrame: (NSPoint) -> NSRect? = { pointer in
      (NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main)?.visibleFrame
    }
    private var start: (pointer: NSPoint, origin: NSPoint)?
    private var hasMoved = false

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func isAccessibilityElement() -> Bool { false }

    override func mouseDown(with event: NSEvent) {
      guard let window else { return super.mouseDown(with: event) }
      start = (pointerLocation(), window.frame.origin)
      hasMoved = false
    }

    override func mouseDragged(with event: NSEvent) {
      guard let window, var start else { return }
      let pointer = pointerLocation()
      guard pointer != start.pointer else { return }
      if !hasMoved {
        // Only a real move counts as a drag, so a click on the background
        // changes nothing. A running resize settles first.
        hasMoved = true
        NotificationCenter.default.post(name: .enigmaWindowDragBegan, object: window)
        start.origin = window.frame.origin
        self.start = start
      }
      var origin = NSPoint(x: start.origin.x + pointer.x - start.pointer.x,
                           y: start.origin.y + pointer.y - start.pointer.y)
      if let visible = visibleFrame(pointer) {
        origin = Self.clamped(origin, size: window.frame.size, to: visible)
      }
      window.setFrameOrigin(origin)
    }

    override func mouseUp(with event: NSEvent) {
      guard let window, start != nil else { return }
      start = nil
      if hasMoved { NotificationCenter.default.post(name: .enigmaWindowDragEnded, object: window) }
      hasMoved = false
    }

    /// `origin` moved as little as possible to keep a window of `size` inside
    /// `visible`, its top edge first when it's taller.
    static func clamped(_ origin: NSPoint, size: NSSize, to visible: NSRect) -> NSPoint {
      var result = origin
      result.x = max(visible.minX, min(origin.x, visible.maxX - size.width))
      result.y = min(visible.maxY - size.height, max(origin.y, visible.minY))
      return result
    }
  }
}

extension EnvironmentValues {
  /// Set only by hosted tests, as with Screen's control markers.
  @Entry var enigmaTestMarker: (@MainActor @Sendable (String) -> AnyView)? = nil
}

private struct EnigmaTestMarkerModifier: ViewModifier {
  let name: String
  @Environment(\.enigmaTestMarker) private var marker

  func body(content: Content) -> some View {
    content.background { marker?(name) }
  }
}

/// Focus comes from `@FocusState` bound to the button itself, the documented
/// way to read a control's keyboard focus, rather than from the environment
/// inside the style.
private struct EnigmaButtonStyleModifier: ViewModifier {
  let kind: EnigmaButtonKind
  @FocusState private var isFocused: Bool

  func body(content: Content) -> some View {
    content
      .buttonStyle(EnigmaButtonStyle(kind: kind, isFocused: isFocused))
      .focused($isFocused)
      .focusEffectDisabled()
  }
}

// MARK: Icon button

/// A small square button holding one glyph, like Attach in the composer or
/// the sidebar toggle: `textSecondary`, darker on hover with a `hover` fill,
/// and `accentText` while what it controls is on.
struct EnigmaIconButtonStyle: ButtonStyle {
  var isActive = false
  var size = CGSize(width: 30, height: 28)
  var isFocused = false

  func makeBody(configuration: Configuration) -> some View {
    EnigmaIconButtonBody(isActive: isActive, size: size, isFocused: isFocused, configuration: configuration)
  }

  static func hitPadding(_ size: CGSize) -> EdgeInsets {
    let x = max(0, 24 - size.width) / 2, y = max(0, 24 - size.height) / 2
    return EdgeInsets(top: y, leading: x, bottom: y, trailing: x)
  }

  static func glyphColor(isActive: Bool, isHovered: Bool, in palette: EnigmaPalette) -> EnigmaColor {
    isActive ? palette.accentText : isHovered ? palette.textPrimary : palette.textSecondary
  }
}

private struct EnigmaIconButtonBody: View {
  let isActive: Bool
  let size: CGSize
  let isFocused: Bool
  let configuration: ButtonStyleConfiguration
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    let hovered = isHovered && isEnabled
    configuration.label
      .font(EnigmaTypography.iconButtonSymbol)
      .foregroundStyle(EnigmaIconButtonStyle.glyphColor(isActive: isActive, isHovered: hovered, in: palette).color)
      .frame(width: size.width, height: size.height)
      .background { if hovered || isActive { shape.fill(palette.hover.color) } }
      .opacity(isEnabled ? 1 : EnigmaControlStyle.disabledOpacity)
      .scaleEffect(EnigmaControlStyle.pressScale(isPressed: configuration.isPressed, reduceMotion: reduceMotion))
      .enigmaFocusRing(isFocused && isEnabled, palette: palette, cornerRadius: 8, outset: 1)
      .animation(reduceMotion ? nil : EnigmaControlStyle.press.animation, value: configuration.isPressed)
      .padding(EnigmaIconButtonStyle.hitPadding(size))
      .contentShape(Rectangle())
      .onHover { isHovered = $0 }
  }
}

extension View {
  /// Goes outside a `Button` with `EnigmaIconButtonStyle`: a small icon takes clicks over 24 × 24
  /// without taking more room. A button only takes clicks inside its own frame.
  func enigmaIconHitArea(_ size: CGSize) -> some View {
    let padding = EnigmaIconButtonStyle.hitPadding(size)
    return self.padding(EdgeInsets(top: -padding.top, leading: -padding.leading, bottom: -padding.bottom, trailing: -padding.trailing))
  }

  /// Styles a `Button` as an icon button, with the `accent` focus ring.
  func enigmaIconButtonStyle(isActive: Bool = false, size: CGSize = CGSize(width: 30, height: 28)) -> some View {
    modifier(EnigmaIconButtonStyleModifier(isActive: isActive, size: size))
  }
}

private struct EnigmaIconButtonStyleModifier: ViewModifier {
  let isActive: Bool
  let size: CGSize
  @FocusState private var isFocused: Bool

  func body(content: Content) -> some View {
    content
      .buttonStyle(EnigmaIconButtonStyle(isActive: isActive, size: size, isFocused: isFocused))
      .enigmaIconHitArea(size)
      .focused($isFocused)
      .focusEffectDisabled()
  }
}

// MARK: Navigation row

/// A plain row in a sidebar, like New chat or a recent chat: a leading glyph or
/// dot, a title, and an optional monospace shortcut hint. There's no box: the
/// text darkens on hover, and a selected row is darker and medium weight.
struct EnigmaNavigationRow<Leading: View>: View {
  let title: String
  var hint: String?
  var isSelected = false
  var marker: String?
  let action: () -> Void
  @ViewBuilder let leading: () -> Leading
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.isEnabled) private var isEnabled
  @FocusState private var isFocused: Bool
  @State private var isHovered = false

  init(_ title: String, hint: String? = nil, isSelected: Bool = false, marker: String? = nil,
       action: @escaping () -> Void, @ViewBuilder leading: @escaping () -> Leading) {
    self.title = title
    self.hint = hint
    self.isSelected = isSelected
    self.marker = marker
    self.action = action
    self.leading = leading
  }

  static func titleColor(isSelected: Bool, isHovered: Bool, in palette: EnigmaPalette) -> EnigmaColor {
    isSelected || isHovered ? palette.textPrimary : palette.textSecondary
  }

  var body: some View {
    Button(action: action) {
      HStack(spacing: 9) {
        leading()
          .frame(width: 20)
          .accessibilityHidden(true)
        Text(title)
          .font(EnigmaTypography.ui(13, weight: isSelected ? .medium : .regular))
          .foregroundStyle(Self.titleColor(isSelected: isSelected, isHovered: isHovered && isEnabled,
                                           in: palette).color)
          .lineLimit(1)
          .truncationMode(.tail)
          .frame(maxWidth: .infinity, alignment: .leading)
        if let hint {
          Text(hint)
            .font(EnigmaTypography.mono(11))
            .foregroundStyle(palette.textTertiary.color)
            .accessibilityHidden(true)
        }
      }
      .padding(.vertical, 6)
      .padding(.horizontal, 6)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focused($isFocused)
    .focusEffectDisabled()
    .enigmaFocusRing(isFocused && isEnabled, palette: palette, cornerRadius: 8, outset: 0)
    .opacity(isEnabled ? 1 : EnigmaControlStyle.disabledOpacity)
    .onHover { isHovered = $0 }
    .accessibilityLabel(title)
    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    .enigmaTestMarker(marker ?? title)
  }
}

// MARK: Keycap and hint

/// A key, such as `↵` on a primary button. It takes the color of its context.
struct EnigmaKeycap: View {
  let key: String

  init(_ key: String) { self.key = key }

  var body: some View {
    Text(key)
      .font(EnigmaTypography.mono(12))
      .opacity(0.8)
      .accessibilityHidden(true)
  }
}

/// A monospace hint, like "next: pick a local model".
struct EnigmaHint: View {
  let text: String
  @Environment(\.enigmaPalette) private var palette

  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text)
      .font(EnigmaTypography.mono(11))
      .foregroundStyle(palette.textTertiary.color)
  }
}

// MARK: Command line

/// `› command   description`, set like a terminal line. Modifier and key
/// symbols in the command use the system font, which draws them properly.
struct EnigmaCommandLine: View {
  let command: String
  let description: String
  /// Wide enough for `/screen /search /edit` in SF Mono.
  var commandWidth: CGFloat? = 166
  @Environment(\.enigmaPalette) private var palette

  /// Symbols drawn in the system font rather than the monospace one.
  static let symbols: Set<Character> = ["⌥", "⌃", "⌘", "⇧", "↵", "↑", "↓", "⎋"]

  /// `command` split into runs, each marked as symbols or plain text.
  static func runs(_ command: String) -> [(text: String, isSymbol: Bool)] {
    var runs: [(text: String, isSymbol: Bool)] = []
    for character in command {
      let isSymbol = symbols.contains(character)
      if let last = runs.last, last.isSymbol == isSymbol {
        runs[runs.count - 1].text.append(character)
      } else {
        runs.append((String(character), isSymbol))
      }
    }
    return runs
  }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text("›").foregroundStyle(palette.textTertiary.color).accessibilityHidden(true)
      EnigmaKeyedText(command, size: 12, weight: .medium)
      .foregroundStyle(palette.accentText.color)
      .lineLimit(1)
      .frame(width: commandWidth, alignment: .leading)
      Text(description)
        .foregroundStyle(palette.textSecondary.color)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .font(EnigmaTypography.mono(12))
    .padding(.vertical, 6)
    .accessibilityElement(children: .combine)
  }
}

/// Monospace text whose modifier and key symbols, like `⌃` and `⌘`, are set
/// in the system font, which draws them properly, like the mockup's sans
/// spans. Each run is a separate text, so its font is certain.
struct EnigmaKeyedText: View {
  let text: String
  var size: CGFloat = 12
  var weight: Font.Weight = .regular
  /// Space between symbols, so a pair like `⇧⌘` reads as two keys.
  var symbolTracking: CGFloat = 0

  init(_ text: String, size: CGFloat = 12, weight: Font.Weight = .regular, symbolTracking: CGFloat = 0) {
    self.text = text
    self.size = size
    self.weight = weight
    self.symbolTracking = symbolTracking
  }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 0) {
      ForEach(Array(EnigmaCommandLine.runs(text).enumerated()), id: \.offset) { _, run in
        // Non-breaking spaces, so a space at the edge of a run still takes room.
        Text(run.text.replacingOccurrences(of: " ", with: "\u{00A0}"))
          .font(run.isSymbol ? EnigmaTypography.ui(size + 1, weight: .medium) : EnigmaTypography.mono(size, weight: weight))
          .tracking(run.isSymbol ? symbolTracking : 0)
      }
    }
  }
}

// MARK: Text field

/// A one-line field: an opaque `surface`, a `border` edge, and an `accent`
/// ring while focused.
struct EnigmaTextField: View {
  let placeholder: String
  @Binding var text: String
  var isSecure = false
  /// What VoiceOver calls the field, when the placeholder alone is ambiguous.
  var accessibilityLabel: String?
  /// Set for a text box where Return starts a new line, like a bug report's description:
  /// its height, which grows to twice this before it scrolls.
  var minHeight: CGFloat?
  var onFocusChange: (Bool) -> Void = { _ in }
  var onSubmit: () -> Void = {}
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.isEnabled) private var isEnabled
  @FocusState private var isFocused: Bool

  init(_ placeholder: String, text: Binding<String>, isSecure: Bool = false, accessibilityLabel: String? = nil,
       minHeight: CGFloat? = nil,
       onFocusChange: @escaping (Bool) -> Void = { _ in }, onSubmit: @escaping () -> Void = {}) {
    self.placeholder = placeholder
    _text = text
    self.isSecure = isSecure
    self.accessibilityLabel = accessibilityLabel
    self.minHeight = minHeight
    self.onFocusChange = onFocusChange
    self.onSubmit = onSubmit
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    ZStack(alignment: minHeight == nil ? .leading : .topLeading) {
      if text.isEmpty {
        Text(placeholder)
          // Lined up with where TextEditor puts its first character.
          .padding(.leading, minHeight == nil ? 0 : 5)
          .foregroundStyle(palette.textTertiary.color)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
      field
        .textFieldStyle(.plain)
        .foregroundStyle(palette.textPrimary.color)
        .tint(palette.accent.color)
        .focused($isFocused)
        .onSubmit(onSubmit)
        .accessibilityLabel(accessibilityLabel ?? placeholder)
    }
    .font(EnigmaTypography.ui(13))
    .padding(.horizontal, 10)
    .padding(.vertical, 7)
    .background(palette.surface.color, in: shape)
    .enigmaEdge(shape, .control)
    .enigmaFocusRing(isFocused, palette: palette, cornerRadius: 8, outset: 0)
    .opacity(isEnabled ? 1 : EnigmaControlStyle.disabledOpacity)
    .onChange(of: isFocused) { _, focused in onFocusChange(focused) }
  }

  @ViewBuilder private var field: some View {
    if isSecure {
      SecureField("", text: $text)
    } else if let minHeight {
      // A vertical TextField ends editing on Return; TextEditor inserts a new line.
      TextEditor(text: $text)
        .scrollContentBackground(.hidden)
        .frame(minHeight: minHeight, maxHeight: minHeight * 2)
        .fixedSize(horizontal: false, vertical: true)
    } else {
      TextField("", text: $text)
    }
  }
}

// MARK: Rows

/// A small caption above a group of rows, like "Good fits for this Mac".
struct EnigmaSectionHeader: View {
  let title: String
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.enigmaSettingsStyle) private var strong

  init(_ title: String) { self.title = title }

  var body: some View {
    Text(title)
      .font(EnigmaTypography.ui(strong ? 13.5 : 11.5, weight: strong ? .semibold : .medium))
      .foregroundStyle((strong ? palette.textPrimary : palette.textTertiary).color)
      .padding(.top, strong ? 22 : 20)
      .padding(.bottom, strong ? 12 : 4)
      .accessibilityAddTraits(.isHeader)
      .settingsCardMark(.end, at: .top, if: strong)
      .enigmaTestMarker(title)
  }
}

/// The divider between rows, one pixel tall.
struct EnigmaHairline: View {
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.displayScale) private var displayScale
  @Environment(\.enigmaSettingsStyle) private var strong

  var body: some View {
    // In Settings a group's closing line is the bottom of its card instead.
    Rectangle()
      .fill(strong ? .clear : EnigmaEdge.hairline.color(in: palette, increasedContrast: contrast == .increased).color)
      .frame(height: 1 / displayScale)
      .settingsCardMark(.end, at: .top, if: strong)
      .accessibilityHidden(true)
  }
}

extension EnvironmentValues {
  /// Settings draws bold section headings and puts each group of rows on a card.
  @Entry var enigmaSettingsStyle = false
}

/// The small `accentText` dot that marks the selected row.
struct EnigmaSelectionDot: View {
  let isSelected: Bool
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Circle()
      .fill(palette.accentText.color)
      .frame(width: 6, height: 6)
      .scaleEffect(isSelected || reduceMotion ? 1 : 0.6)
      .opacity(isSelected ? 1 : 0)
      // Settles without a bounce: only switches and the character bounce.
      .animation(reduceMotion ? nil : EnigmaMotion.selectionDot.animation, value: isSelected)
      .accessibilityHidden(true)
  }
}

/// A plain row with a hairline above it: a title, an optional subtitle and
/// details, optional trailing content, and an optional selection dot. With an
/// action, the whole row is a button that Tab can reach. Like `Button(action:)`,
/// the action is passed with its `action:` label; a trailing closure is always
/// the trailing content.
struct EnigmaRow<Detail: View, Trailing: View>: View {
  let title: String
  var badge: String?
  var subtitle: String?
  /// The longer explanation, behind an ⓘ beside the title.
  var info: String?
  /// Nil hides the dot. Otherwise the row is one choice in a list.
  var selection: Bool?
  var action: (() -> Void)?
  @ViewBuilder var detail: () -> Detail
  @ViewBuilder var trailing: () -> Trailing
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.enigmaSettingsStyle) private var strong
  @Environment(\.settingsLanding) private var landing
  @FocusState private var isFocused: Bool

  init(_ title: String, badge: String? = nil, subtitle: String? = nil, info: String? = nil, selection: Bool? = nil,
       action: (() -> Void)? = nil, @ViewBuilder detail: @escaping () -> Detail,
       @ViewBuilder trailing: @escaping () -> Trailing) {
    self.title = title
    self.badge = badge
    self.subtitle = subtitle
    self.info = info
    self.selection = selection
    self.action = action
    self.detail = detail
    self.trailing = trailing
  }

  /// A choice row's title is darker when selected.
  static func titleColor(selection: Bool?, in palette: EnigmaPalette) -> EnigmaColor {
    selection == false ? palette.textSecondary : palette.textPrimary
  }

  var body: some View {
    Group {
      if let action {
        Button(action: action) { content.contentShape(Rectangle()) }
          .buttonStyle(EnigmaRowButtonStyle(isFocused: isFocused))
          .focused($isFocused)
          .focusEffectDisabled()
          .accessibilityAddTraits(selection == true ? [.isSelected] : [])
      } else {
        content
      }
    }
    .background { if let landing, landing.title == title { SettingsLandingFill(landing: landing) } }
    .overlay(alignment: .top) { if !strong { EnigmaHairline() } }
    .settingsCardMark(.row, at: .top, if: strong)
    .enigmaTestMarker(title)
  }

  private var content: some View {
    HStack(alignment: .center, spacing: 14) {
      if let selection {
        EnigmaSelectionDot(isSelected: selection).frame(width: 8)
      }
      VStack(alignment: .leading, spacing: 2) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(title)
            .font(EnigmaTypography.ui(13.5, weight: .medium))
            .foregroundStyle(Self.titleColor(selection: selection, in: palette).color)
          if let badge {
            Text(badge)
              .font(EnigmaTypography.detail(11, settings: strong))
              .foregroundStyle(palette.accentText.color)
          }
          if let info { EnigmaInfoButton(title: title, text: info) }
        }
        if let subtitle {
          Text(subtitle)
            .font(EnigmaTypography.ui(12))
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
        }
        detail()
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      trailing()
    }
    .padding(.vertical, 10)
  }
}

extension EnigmaRow where Detail == EmptyView {
  init(_ title: String, badge: String? = nil, subtitle: String? = nil, info: String? = nil, selection: Bool? = nil,
       action: (() -> Void)? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
    self.init(title, badge: badge, subtitle: subtitle, info: info, selection: selection, action: action,
              detail: { EmptyView() }, trailing: trailing)
  }
}

extension EnigmaRow where Detail == EmptyView, Trailing == EmptyView {
  /// The defaulted `trailing` keeps a trailing closure from ever binding to
  /// `action`: the action always needs its label.
  init(_ title: String, badge: String? = nil, subtitle: String? = nil, info: String? = nil, selection: Bool? = nil,
       action: (() -> Void)? = nil, @ViewBuilder trailing: @escaping () -> EmptyView = { EmptyView() }) {
    self.init(title, badge: badge, subtitle: subtitle, info: info, selection: selection, action: action,
              detail: { EmptyView() }, trailing: trailing)
  }
}

/// ⓘ beside a row's title: its longer explanation in a popover.
struct EnigmaInfoButton: View {
  let title: String
  let text: String
  @State private var isShown = false
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    Button { isShown.toggle() } label: {
      Image(systemName: "info.circle")
        .font(.system(size: 11.5))
        .foregroundStyle(palette.textTertiary.color)
        // Easier to hit than the glyph, without making the row taller.
        .frame(width: 22, height: 22)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.vertical, -4)
    .accessibilityLabel("About \(title)")
    .enigmaTestMarker("About \(title)")
    .popover(isPresented: $isShown, arrowEdge: .bottom) {
      Text(text)
        .font(EnigmaTypography.ui(12.5))
        .foregroundStyle(palette.textPrimary.color)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 280, alignment: .leading)
        .padding(14)
    }
  }
}

/// A clickable row: a hover fill, a slight press, and the focus ring.
private struct EnigmaRowButtonStyle: ButtonStyle {
  let isFocused: Bool

  func makeBody(configuration: Configuration) -> some View {
    EnigmaRowButtonBody(isFocused: isFocused, configuration: configuration)
  }
}

private struct EnigmaRowButtonBody: View {
  let isFocused: Bool
  let configuration: ButtonStyleConfiguration
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    configuration.label
      .background {
        if isHovered && isEnabled { shape.fill(palette.hover.color).padding(.horizontal, -8) }
      }
      .opacity(isEnabled ? 1 : EnigmaControlStyle.disabledOpacity)
      .scaleEffect(EnigmaControlStyle.pressScale(isPressed: configuration.isPressed, reduceMotion: reduceMotion,
                                                 amount: 0.99))
      .overlay {
        if isFocused && isEnabled {
          shape.strokeBorder(palette.accent.color, lineWidth: EnigmaControlStyle.focusRingWidth)
            .padding(.horizontal, -8)
            .allowsHitTesting(false)
        }
      }
      .animation(reduceMotion ? nil : EnigmaControlStyle.press.animation, value: configuration.isPressed)
      .onHover { isHovered = $0 }
  }
}

// MARK: Status line

/// A monospace state, like `● connected` or `○ not connected`.
struct EnigmaStatusLine: View {
  enum Status: Equatable, Sendable {
    /// `attention` is something a rule or a setting stopped, or that waits for the person; `problem` failed.
    case on, off, busy, attention, problem

    var glyph: String {
      switch self {
      case .on: "●"
      case .off: "○"
      case .busy: "◌"
      case .attention, .problem: "!"
      }
    }

    /// The glyph's color, which `on`'s words share.
    func color(in palette: EnigmaPalette) -> EnigmaColor {
      switch self {
      case .on: palette.success
      case .off, .busy: palette.textSecondary
      case .attention: palette.attention
      case .problem: palette.error
      }
    }

    /// A sentence about what went wrong stays black: only its `!` is colored.
    var isSentence: Bool { self == .attention || self == .problem }
  }

  let status: Status
  let text: String
  /// Only the glyph takes the status color; the text is `textSecondary`, or
  /// `textPrimary` for a problem, as a problem's always is. For long lines, like the main page's status.
  var tintsGlyphOnly = false
  @Environment(\.enigmaPalette) private var palette

  init(_ status: Status, _ text: String, tintsGlyphOnly: Bool = false) {
    self.status = status
    self.text = text
    self.tintsGlyphOnly = tintsGlyphOnly
  }

  /// The text's color when only the glyph is tinted.
  static func quietTextColor(for status: Status, in palette: EnigmaPalette) -> EnigmaColor {
    status.isSentence ? palette.textPrimary : palette.textSecondary
  }

  @Environment(\.enigmaSettingsStyle) private var settingsStyle

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Text(status.glyph).fontWeight(status.isSentence ? .bold : .regular)
        .foregroundStyle(status.color(in: palette).color)
      Text(text).fixedSize(horizontal: false, vertical: true)
        .foregroundStyle((tintsGlyphOnly || status.isSentence ? Self.quietTextColor(for: status, in: palette)
                          : status.color(in: palette)).color)
    }
    .font(EnigmaTypography.detail(11.5, settings: settingsStyle))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(text)
    .enigmaTestMarker(text)
  }
}

// MARK: Note and progress

/// Supporting text under a group of rows, in `textSecondary` because people read it.
struct EnigmaNote: View {
  let text: String
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.enigmaSettingsStyle) private var strong

  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text)
      .font(EnigmaTypography.ui(12))
      .foregroundStyle(palette.textSecondary.color)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      // In Settings a note often sits right above a card.
      .padding(.bottom, strong ? 12 : 0)
  }
}

/// A thin progress bar: a `border` track with an `accentText` fill. A nil
/// width fills the space it's given.
struct EnigmaProgressBar: View {
  let fraction: Double
  var width: CGFloat? = 120
  var label = "Download progress"
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    let clamped = min(1, max(0, fraction))
    // Under Increase Contrast the track gets an outline: a darker track would hide the fill.
    Capsule()
      .fill(palette.border.color)
      .overlay(alignment: .leading) {
        GeometryReader { proxy in
          Capsule().fill(palette.accentText.color).frame(width: proxy.size.width * clamped)
        }
      }
      .overlay { if contrast == .increased { EnigmaEdgeStroke(shape: Capsule(style: .circular), edge: .border) } }
      .frame(width: width, height: 4)
      .frame(maxWidth: width == nil ? .infinity : nil)
      .animation(reduceMotion ? nil : EnigmaMotion.pageChange.animation, value: clamped)
      .accessibilityElement()
      .accessibilityLabel(label)
      .accessibilityValue("\(Int(clamped * 100)) percent")
  }
}

// MARK: Choices

/// One choice in a segmented control or a menu.
struct EnigmaOption<Value: Hashable>: Identifiable {
  let value: Value
  let title: String
  var detail: String?
  var isEnabled = true
  /// What VoiceOver reads instead of `title`, where the title abbreviates.
  var accessibilityLabel: String?

  var id: Value { value }

  init(_ value: Value, _ title: String, detail: String? = nil, isEnabled: Bool = true, accessibilityLabel: String? = nil) {
    self.value = value
    self.title = title
    self.detail = detail
    self.isEnabled = isEnabled
    self.accessibilityLabel = accessibilityLabel
  }
}

// MARK: Switch

/// An on/off switch with a spring knob. It has no visible label, since the row
/// beside it shows one, but VoiceOver reads it as a switch with `label` and
/// its value.
struct EnigmaSwitch: View {
  let label: String
  @Binding var isOn: Bool
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorSchemeContrast) private var contrast
  @FocusState private var isFocused: Bool

  init(_ label: String, isOn: Binding<Bool>) {
    self.label = label
    _isOn = isOn
  }

  static let trackSize = CGSize(width: 32, height: 19)
  static let knobDiameter: CGFloat = 15
  static let knobInset: CGFloat = 2
  /// How far the knob travels from off to on.
  static var knobTravel: CGFloat { trackSize.width - knobDiameter - 2 * knobInset }

  /// `accent` when on. Off, the track is the `border` color, stronger
  /// under Increase Contrast.
  static func trackColor(isOn: Bool, in palette: EnigmaPalette, increasedContrast: Bool) -> EnigmaColor {
    isOn ? palette.accent : EnigmaEdge.border.color(in: palette, increasedContrast: increasedContrast)
  }

  /// Off, the knob is the palette's lightest neutral, like the mockup's white
  /// knob. On the filled track it is `onAccent`, like text on the accent.
  static func knobColor(isOn: Bool, in palette: EnigmaPalette) -> EnigmaColor {
    if isOn { return palette.onAccent }
    return palette.menu.relativeLuminance >= palette.textPrimary.relativeLuminance ? palette.menu : palette.textPrimary
  }

  static func knobOffset(isOn: Bool) -> CGFloat { isOn ? knobTravel : 0 }

  /// The knob springs with a small bounce. Reduce Motion moves it instantly.
  static func knobAnimation(reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : EnigmaMotion.switchKnob.animation
  }

  var body: some View {
    let increased = contrast == .increased
    Button { isOn.toggle() } label: {
      // Circular: a hairline around a continuous one draws a stray bar at each end.
      Capsule(style: .circular)
        .fill(Self.trackColor(isOn: isOn, in: palette, increasedContrast: increased).color)
        .overlay { if !isOn { EnigmaEdgeStroke(shape: Capsule(style: .circular), edge: .control) } }
        .frame(width: Self.trackSize.width, height: Self.trackSize.height)
        .overlay(alignment: .leading) {
          Circle()
            .fill(Self.knobColor(isOn: isOn, in: palette).color)
            .enigmaEdge(Circle())
            .frame(width: Self.knobDiameter, height: Self.knobDiameter)
            .padding(Self.knobInset)
            .offset(x: Self.knobOffset(isOn: isOn))
            .animation(Self.knobAnimation(reduceMotion: reduceMotion), value: isOn)
        }
        // The track's color changes without a bounce.
        .animation(reduceMotion ? nil : EnigmaMotion.pageChange.animation, value: isOn)
        .contentShape(Capsule(style: .circular))
    }
    .buttonStyle(.plain)
    .focused($isFocused)
    .focusEffectDisabled()
    .enigmaFocusRing(isFocused && isEnabled, palette: palette, cornerRadius: Self.trackSize.height / 2)
    .opacity(isEnabled ? 1 : EnigmaControlStyle.disabledOpacity)
    .accessibilityRepresentation {
      Toggle(label, isOn: $isOn).toggleStyle(.switch)
    }
    .enigmaTestMarker("\(label) switch")
  }
}

// MARK: Segmented text control

/// A choice between a few options written as words, like System / Light /
/// Dark. The chosen word is darker and underlined in `accentText`.
struct EnigmaSegmentedControl<Value: Hashable>: View {
  let label: String
  @Binding var selection: Value
  let options: [EnigmaOption<Value>]
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var underline

  init(_ label: String, selection: Binding<Value>, options: [EnigmaOption<Value>]) {
    self.label = label
    _selection = selection
    self.options = options
  }

  var body: some View {
    HStack(spacing: 14) {
      ForEach(options) { option in
        EnigmaSegment(title: option.title, isSelected: option.value == selection, namespace: underline) {
          selection = option.value
        }
        .enigmaTestMarker("\(label): \(option.title)")
        .disabled(!option.isEnabled)
      }
    }
    // The underline slides without overshoot; Reduce Motion moves it at once.
    .animation(reduceMotion ? nil : EnigmaMotion.pageChange.animation, value: selection)
    .accessibilityRepresentation {
      Picker(label, selection: $selection) {
        ForEach(options) { option in
          Text(option.title)
            .accessibilityLabel((option.accessibilityLabel ?? option.title) + (option.isEnabled ? "" : ", unavailable"))
            .tag(option.value)
        }
      }
      .pickerStyle(.segmented)
    }
  }
}

enum EnigmaSegmentStyle {
  /// Every option is readable; the chosen one and a hovered one are darker.
  static func titleColor(isSelected: Bool, isHovered: Bool, in palette: EnigmaPalette) -> EnigmaColor {
    isSelected || isHovered ? palette.textPrimary : palette.textSecondary
  }
}

private struct EnigmaSegment: View {
  let title: String
  let isSelected: Bool
  let namespace: Namespace.ID
  let action: () -> Void
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.isEnabled) private var isEnabled
  @FocusState private var isFocused: Bool
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      Text(title)
        .font(EnigmaTypography.ui(13))
        .foregroundStyle(EnigmaSegmentStyle.titleColor(isSelected: isSelected, isHovered: isHovered && isEnabled,
                                                      in: palette).color)
        .padding(.vertical, 2)
        .overlay(alignment: .bottom) {
          if isSelected {
            Rectangle()
              .fill(palette.accentText.color)
              .frame(height: 1.5)
              .matchedGeometryEffect(id: "underline", in: namespace)
          }
        }
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focused($isFocused)
    .focusEffectDisabled()
    .enigmaFocusRing(isFocused && isEnabled, palette: palette, cornerRadius: 3)
    .opacity(isEnabled ? 1 : EnigmaControlStyle.disabledOpacity)
    .onHover { isHovered = $0 }
  }
}

// MARK: Menu

/// One row of an opaque menu.
struct EnigmaMenuItem: Identifiable {
  let id: AnyHashable
  let title: String
  var detail: String?
  var isSelected = false
  var isEnabled = true
  /// Marks before a mode in the model picker: true for this Mac, false for the cloud.
  var glyphs: [Bool] = []
  let action: () -> Void

  /// Everything a row shows, so an open menu can tell when its rows change.
  struct Signature: Hashable {
    let id: AnyHashable
    let title: String
    let detail: String?
    let isSelected: Bool
    let isEnabled: Bool
  }

  var signature: Signature {
    Signature(id: id, title: title, detail: detail, isSelected: isSelected, isEnabled: isEnabled)
  }
}

/// A group of menu rows, with an optional caption above them.
struct EnigmaMenuSection {
  var title: String?
  /// Whether its models run on this Mac, in the model picker.
  var staysHere: Bool?
  var items: [EnigmaMenuItem]

  init(_ title: String? = nil, staysHere: Bool? = nil, items: [EnigmaMenuItem]) {
    self.title = title
    self.staysHere = staysHere
    self.items = items
  }

  /// What the sections show, for noticing changes while the menu is open.
  static func signature(of sections: [EnigmaMenuSection]) -> [[AnyHashable]] {
    sections.map { section in [AnyHashable(section.title)] + section.items.map { AnyHashable($0.signature) } }
  }

  /// Rows that pick one of `options` for `selection`, with a dot on the current one.
  static func choosing<Value: Hashable>(_ options: [EnigmaOption<Value>], selection: Binding<Value>,
                                        title: String? = nil) -> EnigmaMenuSection {
    EnigmaMenuSection(title, items: options.map { option in
      EnigmaMenuItem(id: AnyHashable(option.value), title: option.title, detail: option.detail,
                     isSelected: option.value == selection.wrappedValue, isEnabled: option.isEnabled) {
        selection.wrappedValue = option.value
      }
    })
  }
}

/// Where an open menu sits: below its trigger, or above it when there's more
/// room there, and lined up with whichever edge of the trigger keeps it in the
/// window. Offsets are from the container's matching corner.
struct EnigmaMenuPlacement: Equatable {
  static let gap: CGFloat = 4
  static let margin: CGFloat = 8
  /// Below this much room underneath, a menu opens upward if there's more room above.
  static let preferredRoomBelow: CGFloat = 220

  let opensUpward: Bool
  let alignsTrailing: Bool
  /// Taller menus scroll inside this height.
  let maximumHeight: CGFloat
  let offset: CGSize
  /// The corner the menu grows from, in the container's unit space.
  let scaleAnchor: UnitPoint

  /// `contentHeight`, once the rows are measured, opens a menu upward when
  /// it fits better there, so its last rows don't need scrolling to reach.
  init(anchor: CGRect, container: CGSize, contentHeight: CGFloat? = nil) {
    let below = container.height - anchor.maxY - Self.gap - Self.margin
    let above = anchor.minY - Self.gap - Self.margin
    opensUpward = below < max(Self.preferredRoomBelow, contentHeight ?? 0) && above > below
    alignsTrailing = anchor.midX > container.width / 2
    maximumHeight = max(0, opensUpward ? above : below)
    let x = alignsTrailing ? -(container.width - anchor.maxX) : anchor.minX
    let y = opensUpward ? -(container.height - anchor.minY + Self.gap) : anchor.maxY + Self.gap
    offset = CGSize(width: x, height: y)
    let cornerX = alignsTrailing ? anchor.maxX : anchor.minX
    let cornerY = opensUpward ? anchor.minY - Self.gap : anchor.maxY + Self.gap
    scaleAnchor = UnitPoint(x: container.width > 0 ? cornerX / container.width : 0,
                            y: container.height > 0 ? cornerY / container.height : 0)
  }

  var alignment: Alignment {
    switch (opensUpward, alignsTrailing) {
    case (false, false): .topLeading
    case (false, true): .topTrailing
    case (true, false): .bottomLeading
    case (true, true): .bottomTrailing
    }
  }
}

/// Shows one open menu above everything inside `.enigmaMenuHost()`.
@MainActor
final class EnigmaMenuPresenter: ObservableObject {
  nonisolated static let coordinateSpace = "EnigmaMenuHost"

  struct Presentation {
    let id: UUID
    let label: String
    /// The trigger's frame in the host's coordinate space.
    var anchor: CGRect
    var minimumWidth: CGFloat
    var sections: [EnigmaMenuSection]
    /// Set for the model picker.
    var picker: EnigmaPickerHeader?
    /// Opened from the keyboard, so it is there at once.
    var isInstant = false
    /// Runs whenever the menu closes, however it closes.
    var onDismiss: (() -> Void)?
    /// Hands keyboard focus back to the trigger once the closed list has left
    /// the window. A list still on screen, as during its closing transition,
    /// can take focus back from whatever got it sooner.
    var returnFocus: (() -> Void)?
  }

  @Published private(set) var presentation: Presentation?
  /// Counts the times the open list was asked to take keyboard focus again.
  @Published private(set) var listFocusRequest = 0
  /// Counts the times Escape asked the open picker to clear what was typed.
  @Published private(set) var clearRequest = 0
  /// Something is typed in the open picker.
  private var isFiltering = false
  /// The open menu's rows, measured, for placing it where they fit.
  @Published private(set) var contentHeight: CGFloat?
  /// The window the host is in, so a window's Escape can close its own menu.
  weak var window: NSWindow?
  private static let live = NSHashTable<EnigmaMenuPresenter>.weakObjects()
  /// Menus whose list is in the window, and the focus each hands back when its list leaves.
  private var shownLists: Set<UUID> = []
  private var focusReturns: [UUID: () -> Void] = [:]

  init() { Self.live.add(self) }

  func present(_ presentation: Presentation) {
    contentHeight = nil
    isFiltering = false
    self.presentation = presentation
  }

  func reportFiltering(_ filtering: Bool, for id: UUID) {
    if presentation?.id == id { isFiltering = filtering }
  }

  func reportContentHeight(_ height: CGFloat, for id: UUID) {
    guard presentation?.id == id, contentHeight != height else { return }
    contentHeight = height
  }

  /// Closes the menu open in `window`, handing focus back as any close does. The model picker first
  /// clears what was typed.
  /// Returns false when none is open there. A window that takes Escape as a
  /// key equivalent, like the chat panel, asks this first.
  static func dismissOpenMenu(in window: NSWindow) -> Bool {
    guard let presenter = live.allObjects.first(where: { $0.window === window && $0.presentation != nil })
    else { return false }
    if presenter.isFiltering { presenter.clearRequest += 1 } else { presenter.dismiss() }
    return true
  }

  /// While menu `id` is open, its trigger keeps it in step: where the trigger
  /// is, and what the rows show.
  func update(_ id: UUID, anchor: CGRect? = nil, sections: [EnigmaMenuSection]? = nil, picker: EnigmaPickerHeader? = nil) {
    guard var current = presentation, current.id == id else { return }
    if let anchor {
      current.anchor = anchor
      current.minimumWidth = max(anchor.width, current.minimumWidth)
    }
    if let sections { current.sections = sections }
    if let picker { current.picker = picker }
    presentation = current
  }

  /// Closes the open menu, or only the menu `id` when one is given, and hands
  /// focus back to its trigger. A trigger that has gone away passes
  /// `restoringFocus: false`.
  func dismiss(_ id: UUID? = nil, restoringFocus: Bool = true) {
    guard let current = presentation, id == nil || current.id == id else { return }
    presentation = nil
    guard restoringFocus else { return }
    current.onDismiss?()
    guard let returnFocus = current.returnFocus else { return }
    if shownLists.contains(current.id) { focusReturns[current.id] = returnFocus } else { returnFocus() }
  }

  /// The open menu `id`'s list takes keyboard focus back, as when the click
  /// that opened it focuses the trigger after the list asked for focus.
  func refocusList(_ id: UUID) {
    guard presentation?.id == id else { return }
    listFocusRequest += 1
  }

  func listAppeared(_ id: UUID) { shownLists.insert(id) }

  func listDisappeared(_ id: UUID) {
    shownLists.remove(id)
    focusReturns.removeValue(forKey: id)?()
  }
}

extension EnvironmentValues {
  /// Set by `.enigmaMenuHost()`.
  @Entry var enigmaMenuPresenter: EnigmaMenuPresenter? = nil
}

/// The room the host's open menu needs below its trigger: its measured rows,
/// or a first guess until they're measured, plus the gap and the margin. Zero
/// while no menu is open. A container that grows to fit its content, like the
/// compact panel's window, makes this much room so the menu isn't cut off.
struct EnigmaMenuRoom<Content: View>: View {
  /// Before the rows are measured.
  static var estimatedHeight: CGFloat { 220 }

  @ViewBuilder let content: (CGFloat) -> Content
  @Environment(\.enigmaMenuPresenter) private var presenter

  var body: some View {
    if let presenter {
      Reader(presenter: presenter, content: content)
    } else {
      content(0)
    }
  }

  static func room(isOpen: Bool, contentHeight: CGFloat?) -> CGFloat {
    guard isOpen else { return 0 }
    return (contentHeight ?? estimatedHeight) + EnigmaMenuPlacement.gap + EnigmaMenuPlacement.margin
  }

  private struct Reader: View {
    @ObservedObject var presenter: EnigmaMenuPresenter
    let content: (CGFloat) -> Content

    var body: some View {
      content(EnigmaMenuRoom.room(isOpen: presenter.presentation != nil, contentHeight: presenter.contentHeight))
    }
  }
}

extension View {
  /// Lets the `EnigmaMenu`s inside this view open above all of it, unclipped
  /// by scroll views. Apply it once at a window or sheet root.
  func enigmaMenuHost() -> some View {
    modifier(EnigmaMenuHostModifier())
  }
}

private struct EnigmaMenuHostModifier: ViewModifier {
  @StateObject private var presenter = EnigmaMenuPresenter()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    content
      .environment(\.enigmaMenuPresenter, presenter)
      .coordinateSpace(.named(EnigmaMenuPresenter.coordinateSpace))
      .background(EnigmaMenuWindowReader { [weak presenter] in presenter?.window = $0 })
      .overlay {
        GeometryReader { proxy in
          ZStack {
            if let presentation = presenter.presentation {
              // A click anywhere outside closes the menu, as a native menu does.
              Button { presenter.dismiss() } label: {
                Color.clear.contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .focusable(false)
              .accessibilityHidden(true)
              let placement = EnigmaMenuPlacement(anchor: presentation.anchor, container: proxy.size,
                                                  contentHeight: presenter.contentHeight)
              Group {
                if let picker = presentation.picker {
                  EnigmaPickerList(header: picker, presentation: presentation, maximumHeight: placement.maximumHeight,
                                   focusRequest: presenter.listFocusRequest, clearRequest: presenter.clearRequest,
                                   reportHeight: { presenter.reportContentHeight($0, for: presentation.id) },
                                   reportFiltering: { presenter.reportFiltering($0, for: presentation.id) }) {
                    presenter.dismiss(presentation.id)
                  }
                } else {
                  EnigmaMenuList(presentation: presentation, maximumHeight: placement.maximumHeight,
                                 focusRequest: presenter.listFocusRequest,
                                 reportHeight: { presenter.reportContentHeight($0, for: presentation.id) }) {
                    presenter.dismiss(presentation.id)
                  }
                }
              }
              .onAppear { presenter.listAppeared(presentation.id) }
              .onDisappear { presenter.listDisappeared(presentation.id) }
              .offset(placement.offset)
              .frame(width: proxy.size.width, height: proxy.size.height, alignment: placement.alignment)
              .transition(.asymmetric(
                insertion: presentation.isInstant ? .identity : reduceMotion ? .opacity
                  : .scale(scale: 0.96, anchor: placement.scaleAnchor).combined(with: .opacity),
                removal: .opacity.animation(.easeOut(duration: 0.1))))
              .id(presentation.id)
            }
          }
          // Menus open from their trigger without overshoot, and only fade as they close. Reduce Motion fades.
          .animation(reduceMotion ? .easeOut(duration: 0.12) : EnigmaMotion.menu.animation,
                     value: presenter.presentation?.id)
        }
      }
  }
}

// MARK: Escape

/// Something open in a window that Escape closes before the window does
/// anything else, like the compact panel's details. A window that takes
/// Escape as a key equivalent, like the chat panel, asks this after its menus.
@MainActor
final class EnigmaEscapeDismissal {
  private static let live = NSHashTable<EnigmaEscapeDismissal>.weakObjects()
  private static var opened = 0
  weak var window: NSWindow?
  private var dismiss: (() -> Void)?
  private var isQuestion = false
  private var order = 0

  init() { Self.live.add(self) }

  func open(isQuestion: Bool, dismiss: @escaping () -> Void) {
    Self.opened += 1
    order = Self.opened
    self.isQuestion = isQuestion
    self.dismiss = dismiss
  }

  func close() { dismiss = nil }

  /// Closes the latest open thing in `window`, a question before anything it is shown in. Returns
  /// false when there's none.
  static func dismiss(in window: NSWindow) -> Bool {
    let open = live.allObjects.filter { $0.window === window && $0.dismiss != nil }
    guard let item = open.max(by: { ($0.isQuestion ? 1 : 0, $0.order) < ($1.isQuestion ? 1 : 0, $1.order) }),
          let dismiss = item.dismiss else { return false }
    item.dismiss = nil
    dismiss()
    return true
  }
}

extension View {
  /// While this view is shown, Escape in its window runs `dismiss` first.
  func enigmaDismissesOnEscape(isQuestion: Bool = false, _ dismiss: @escaping () -> Void) -> some View {
    modifier(EnigmaEscapeDismissalModifier(isQuestion: isQuestion, dismiss: dismiss))
  }
}

private struct EnigmaEscapeDismissalModifier: ViewModifier {
  let isQuestion: Bool
  let dismiss: () -> Void
  @State private var dismissal = EnigmaEscapeDismissal()

  func body(content: Content) -> some View {
    content
      .background(EnigmaMenuWindowReader { [dismissal] in dismissal.window = $0 })
      .onAppear { dismissal.open(isQuestion: isQuestion, dismiss: dismiss) }
      .onDisappear { dismissal.close() }
  }
}

/// Tells a menu host which window it's in.
private struct EnigmaMenuWindowReader: NSViewRepresentable {
  let onChange: @MainActor (NSWindow?) -> Void

  func makeNSView(context: Context) -> ReaderView {
    let view = ReaderView()
    view.onChange = onChange
    return view
  }

  func updateNSView(_ view: ReaderView, context: Context) { view.onChange = onChange }

  final class ReaderView: NSView {
    var onChange: (@MainActor (NSWindow?) -> Void)?
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      onChange?(window)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
  }
}

/// The open menu: an opaque `menu` surface with a `border` edge. Arrow keys
/// move, Return or Space picks, and Escape closes.
private struct EnigmaMenuList: View {
  let presentation: EnigmaMenuPresenter.Presentation
  let maximumHeight: CGFloat
  /// Changes when the list should take keyboard focus again.
  var focusRequest = 0
  var reportHeight: (CGFloat) -> Void = { _ in }
  let dismiss: () -> Void
  @Environment(\.enigmaPalette) private var palette
  @State private var highlighted: AnyHashable?
  @State private var contentHeight: CGFloat?
  /// Rows are hidden below the visible part, so the menu says there's more.
  @State private var hasMoreBelow = false
  @FocusState private var isFocused: Bool

  /// A first guess at the rows' height, until they've been measured.
  private var estimatedHeight: CGFloat {
    let items = presentation.sections.reduce(0) { $0 + $1.items.count }
    let captions = presentation.sections.filter { $0.title != nil }.count
    return CGFloat(items) * 31 + CGFloat(captions) * 22 + CGFloat(max(0, presentation.sections.count - 1)) * 9 + 10
  }

  private var enabledItems: [EnigmaMenuItem] {
    presentation.sections.flatMap(\.items).filter(\.isEnabled)
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    // The menu hugs its rows, and scrolls when they're taller than the room it has.
    ScrollViewReader { scroller in
      ScrollView {
        rows.onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
          contentHeight = $0
          reportHeight($0)
        }
      }
      // The highlighted row stays in view as the arrow keys move it.
      .onChange(of: highlighted) { _, row in
        if let row { scroller.scrollTo(row) }
      }
    }
    .scrollBounceBehavior(.basedOnSize)
    // When the rows don't all fit, the scroller stays in view and a strip at
    // the bottom shows there's more, until the last row scrolls into view.
    .scrollIndicators((contentHeight ?? 0) > maximumHeight + 0.5 ? .visible : .automatic)
    .onScrollGeometryChange(for: Bool.self) { geometry in
      // Within the list's own 5 pt padding counts as the end.
      geometry.contentOffset.y + geometry.containerSize.height < geometry.contentSize.height - 6
    } action: { _, more in hasMoreBelow = more }
    .overlay(alignment: .bottom) {
      if hasMoreBelow {
        EnigmaMoreRowsStrip()
      }
    }
    .frame(height: min(contentHeight ?? estimatedHeight, maximumHeight))
    .frame(minWidth: presentation.minimumWidth, maxWidth: 360, alignment: .topLeading)
    .fixedSize(horizontal: true, vertical: false)
    .background(palette.menu.color, in: shape)
    .clipShape(shape)
    .enigmaEdge(shape)
    .focusable()
    .focused($isFocused)
    .focusEffectDisabled()
    .onAppear {
      highlighted = enabledItems.first(where: \.isSelected)?.id ?? enabledItems.first?.id
      isFocused = true
      announceHighlighted()
    }
    .onChange(of: focusRequest) { _, _ in isFocused = true }
    .onKeyPress(.downArrow) { move(by: 1); return .handled }
    .onKeyPress(.upArrow) { move(by: -1); return .handled }
    // Key handlers run inside a view update, so what they change waits a turn.
    .onKeyPress(.return) { Task { activateHighlighted() }; return .handled }
    .onKeyPress(.space) { Task { activateHighlighted() }; return .handled }
    .onKeyPress(.escape) { Task { dismiss() }; return .handled }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(presentation.label)
    .accessibilityAction(.escape) { dismiss() }
    .enigmaTestMarker("Menu \(presentation.label)")
  }

  private var rows: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(presentation.sections.enumerated()), id: \.offset) { index, section in
        if index > 0 { EnigmaHairline().padding(.vertical, 4) }
        if let title = section.title {
          Text(title)
            .font(EnigmaTypography.ui(11.5, weight: .medium))
            .foregroundStyle(palette.textSecondary.color)
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
        }
        ForEach(section.items) { item in row(item).id(item.id) }
      }
    }
    .padding(5)
  }

  private func row(_ item: EnigmaMenuItem) -> some View {
    Button {
      item.action()
      dismiss()
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        EnigmaSelectionDot(isSelected: item.isSelected).frame(width: 8)
        VStack(alignment: .leading, spacing: 1) {
          Text(item.title)
            .font(EnigmaTypography.ui(13))
            .foregroundStyle(palette.textPrimary.color)
            .lineLimit(1)
          if let detail = item.detail {
            Text(detail)
              .font(EnigmaTypography.mono(11))
              .foregroundStyle(palette.textSecondary.color)
              .lineLimit(1)
          }
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 5)
      .background {
        if highlighted == item.id && item.isEnabled {
          RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.hover.color)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!item.isEnabled)
    .opacity(item.isEnabled ? 1 : EnigmaControlStyle.disabledOpacity)
    .onHover { if $0 { highlighted = item.id } }
    .accessibilityAddTraits(item.isSelected ? [.isSelected] : [])
    .enigmaTestMarker("Menu item \(item.title)")
  }

  private func move(by step: Int) {
    let items = enabledItems
    guard !items.isEmpty else { return }
    let current = items.firstIndex { $0.id == highlighted }
    let next = current.map { min(max($0 + step, 0), items.count - 1) } ?? (step > 0 ? 0 : items.count - 1)
    highlighted = items[next].id
    announceHighlighted()
  }

  /// The list keeps the focus while the highlight moves, so VoiceOver is told what Return would pick.
  private func announceHighlighted() {
    let items = enabledItems
    guard let index = items.firstIndex(where: { $0.id == highlighted }) else { return }
    SpokenStatus.announce(SpokenStatus.row(items[index].title, detail: items[index].detail,
                                           isCurrent: items[index].isSelected, index: index, count: items.count))
  }

  private func activateHighlighted() {
    guard let item = enabledItems.first(where: { $0.id == highlighted }) else { return }
    item.action()
    dismiss()
  }
}

/// Along the bottom of a menu whose last rows don't fit.
struct EnigmaMoreRowsStrip: View {
  /// What it stands on.
  var fill: KeyPath<EnigmaPalette, EnigmaColor> = \.menu
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    VStack(spacing: 0) {
      EnigmaHairline()
      Image(systemName: "chevron.down")
        .font(EnigmaTypography.disclosureSymbol)
        .foregroundStyle(palette.textTertiary.color)
        .frame(maxWidth: .infinity)
        .frame(height: 16)
        .background(palette[keyPath: fill].color)
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .enigmaTestMarker("Menu has more rows")
  }
}

/// How a menu's trigger looks: outlined like a secondary button in Settings
/// rows, or plain text for places like the composer.
enum EnigmaMenuTriggerStyle: Equatable, Sendable {
  case field
  case plain
  /// Only the label's symbol, like the small buttons under a reply: dimmed unless `isEmphasized` or focused.
  case icon(isEmphasized: Bool)

  static let iconSize = CGSize(width: 24, height: 18)
  var isIcon: Bool { if case .icon = self { true } else { false } }
}

/// A trigger that opens an opaque menu from itself, springing with
/// `EnigmaMotion.menu`. Inside `.enigmaMenuHost()` the menu draws above the
/// whole window; without a host it opens in place. Build a picker with
/// `init(_:selection:options:)`, or pass sections of items for any other menu.
struct EnigmaMenu<Label: View>: View {
  let title: String
  let sections: [EnigmaMenuSection]
  var style: EnigmaMenuTriggerStyle = .field
  var accessibilityValue: String?
  /// Opens and closes the menu from outside, as a keyboard shortcut does. The
  /// menu sets it back to false however it closes.
  var isPresented: Binding<Bool>?
  /// Where keyboard focus goes once the menu closes. Nil hands it back to the trigger.
  var returnFocus: (() -> Void)?
  /// A frame in the host's space whose top and bottom the menu opens from,
  /// instead of the trigger's, like the box a trigger sits in.
  var anchorBounds: CGRect?
  /// Makes the menu the model picker.
  var picker: EnigmaPickerHeader?
  @ViewBuilder let label: () -> Label
  @Environment(\.enigmaMenuPresenter) private var presenter
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.isEnabled) private var isEnabled
  @State private var id = UUID()
  @State private var anchor: CGRect = .zero
  @State private var isOpenInPlace = false
  /// The in-place list was closed from inside, so it hands focus back once it's gone.
  @State private var returnsFocusWhenListLeaves = false
  /// Counts the times the in-place list was asked to take keyboard focus again.
  @State private var inPlaceListFocusRequest = 0
  /// Counts the times a closed menu asked for focus back.
  @State private var focusReturnRequest = 0
  @FocusState private var isFocused: Bool

  init(_ title: String, sections: [EnigmaMenuSection], style: EnigmaMenuTriggerStyle = .field,
       accessibilityValue: String? = nil, isPresented: Binding<Bool>? = nil, returnFocus: (() -> Void)? = nil,
       anchorBounds: CGRect? = nil, picker: EnigmaPickerHeader? = nil, @ViewBuilder label: @escaping () -> Label) {
    self.title = title
    self.sections = sections
    self.style = style
    self.accessibilityValue = accessibilityValue
    self.isPresented = isPresented
    self.returnFocus = returnFocus
    self.anchorBounds = anchorBounds
    self.picker = picker
    self.label = label
  }

  var body: some View {
    // The Button takes clicks; the focusable container around it holds focus
    // and answers Space and Return. A Button alone can't hold focus while the
    // Mac's keyboard navigation is off, and a closed menu hands focus back
    // here so the next Tab continues from the trigger.
    HStack(spacing: 0) {
      Button(action: toggle) {
        HStack(spacing: 6) {
          label()
          if !style.isIcon {
            Image(systemName: "chevron.up.chevron.down")
              .font(EnigmaTypography.disclosureSymbol)
              .foregroundStyle(palette.textTertiary.color)
              .accessibilityHidden(true)
          }
        }
        .modifier(EnigmaMenuTriggerChrome(style: style, isFocused: isFocused))
      }
      .buttonStyle(.plain)
      .focusable(false)
      .enigmaIconHitArea(style.isIcon ? EnigmaMenuTriggerStyle.iconSize : CGSize(width: 24, height: 24))
    }
    // All interactions, not just activation, which would follow the
    // keyboard navigation setting like a Button.
    .focusable(isEnabled)
    .focused($isFocused)
    .focusEffectDisabled()
    // The click that opens the menu can focus the trigger after the list
    // has asked for focus. While the menu is open, focus belongs to the list.
    .onChange(of: isFocused) { _, focused in
      guard focused, isOpen else { return }
      if let presenter { presenter.refocusList(id) } else { inPlaceListFocusRequest += 1 }
    }
    .onKeyPress(.space) { Task { toggle() }; return .handled }
    .onKeyPress(.return) { Task { toggle() }; return .handled }
    .accessibilityElement(children: .ignore)
    .accessibilityAddTraits(.isButton)
    .accessibilityAction { toggle() }
    .onGeometryChange(for: CGRect.self) { proxy in
      proxy.frame(in: .named(EnigmaMenuPresenter.coordinateSpace))
    } action: { anchor = $0 }
    .overlay(alignment: .topLeading) {
      if isOpenInPlace {
        EnigmaMenuList(presentation: presentation, maximumHeight: 320, focusRequest: inPlaceListFocusRequest) {
          returnsFocusWhenListLeaves = true
          isOpenInPlace = false
          closeAction()
        }
        .onDisappear {
          guard returnsFocusWhenListLeaves else { return }
          returnsFocusWhenListLeaves = false
          focusReturnAction()
        }
        .offset(y: anchor.height + EnigmaMenuPlacement.gap)
      }
    }
    .zIndex(isOpenInPlace ? 1 : 0)
    // An open menu follows its trigger and shows its current rows.
    .onChange(of: anchor) { _, _ in presenter?.update(id, anchor: menuAnchor) }
    .onChange(of: anchorBounds) { _, _ in presenter?.update(id, anchor: menuAnchor) }
    .onChange(of: EnigmaMenuSection.signature(of: sections)) { _, _ in presenter?.update(id, sections: sections) }
    .onChange(of: picker) { _, _ in presenter?.update(id, picker: picker) }
    // A shortcut can open or close it from outside.
    .onChange(of: isPresented?.wrappedValue ?? false) { _, open in setOpen(open) }
    .onAppear { if isPresented?.wrappedValue == true { setOpen(true) } }
    // The host draws the list outside the trigger's views, so a trigger that
    // turns disabled, as when the welcome covers the window, closes its menu.
    // A list open in place is disabled with its trigger.
    .onChange(of: isEnabled) { _, enabled in
      guard !enabled, let presenter, presenter.presentation?.id == id else { return }
      presenter.dismiss(id, restoringFocus: false)
      if isPresented?.wrappedValue == true { isPresented?.wrappedValue = false }
    }
    .onDisappear {
      presenter?.dismiss(id, restoringFocus: false)
      if isPresented?.wrappedValue == true { isPresented?.wrappedValue = false }
    }
    // Once the closed list has left the window, focus goes to `returnFocus`
    // or comes back here. Handed on while the list is still there, the list
    // can take it back, as on macOS 26 when Escape closes the menu.
    .task(id: focusReturnRequest) {
      guard focusReturnRequest > 0 else { return }
      await Task.yield()
      if let returnFocus { returnFocus() } else { isFocused = true }
    }
    .accessibilityLabel(title)
    .accessibilityValue(accessibilityValue ?? "")
    .accessibilityHint("Opens a menu")
    .enigmaTestMarker(title)
  }

  private var presentation: EnigmaMenuPresenter.Presentation {
    EnigmaMenuPresenter.Presentation(id: id, label: title, anchor: menuAnchor,
                                     minimumWidth: max(anchor.width, 160), sections: sections, picker: picker,
                                     onDismiss: closeAction, returnFocus: focusReturnAction)
  }

  /// The trigger's frame, or its span across `anchorBounds`.
  private var menuAnchor: CGRect {
    guard let bounds = anchorBounds else { return anchor }
    return CGRect(x: anchor.minX, y: bounds.minY, width: anchor.width, height: bounds.height)
  }

  /// Runs once the menu has closed: it clears `isPresented`.
  private var closeAction: () -> Void {
    let isPresented = isPresented
    return {
      if isPresented?.wrappedValue == true { isPresented?.wrappedValue = false }
    }
  }

  /// Runs once the closed list has left the window: it asks for focus to be handed on.
  private var focusReturnAction: () -> Void {
    let request = $focusReturnRequest
    return { request.wrappedValue += 1 }
  }

  private var isOpen: Bool {
    guard let presenter else { return isOpenInPlace }
    return presenter.presentation?.id == id
  }

  private func setOpen(_ open: Bool) {
    guard open != isOpen else { return }
    guard isEnabled || !open else {
      isPresented?.wrappedValue = false
      return
    }
    toggle(isInstant: true)
  }

  private func toggle() { toggle(isInstant: false) }

  private func toggle(isInstant: Bool) {
    guard isEnabled else { return }
    guard let presenter else {
      isOpenInPlace.toggle()
      if isPresented?.wrappedValue != isOpenInPlace { isPresented?.wrappedValue = isOpenInPlace }
      return
    }
    if presenter.presentation?.id == id {
      presenter.dismiss(id)
    } else {
      var opened = presentation
      opened.isInstant = isInstant
      presenter.present(opened)
      if isPresented?.wrappedValue == false { isPresented?.wrappedValue = true }
    }
  }
}

/// The current choice's title, as a picker trigger shows it.
struct EnigmaMenuValueLabel: View {
  let text: String

  var body: some View {
    Text(text).lineLimit(1).truncationMode(.middle)
  }
}

extension EnigmaMenu where Label == EnigmaMenuValueLabel {
  /// A picker: the trigger shows the current choice, and the menu marks it
  /// with a dot. `placeholder` shows when nothing matches `selection`.
  init<Value: Hashable>(_ title: String, selection: Binding<Value>, options: [EnigmaOption<Value>],
                        placeholder: String = "Choose", style: EnigmaMenuTriggerStyle = .field) {
    self.init(title, selection: selection, sections: [(nil, options)], placeholder: placeholder, style: style)
  }

  /// A picker whose choices are grouped under captions, like local and cloud models.
  init<Value: Hashable>(_ title: String, selection: Binding<Value>,
                        sections: [(title: String?, options: [EnigmaOption<Value>])],
                        placeholder: String = "Choose", style: EnigmaMenuTriggerStyle = .field) {
    let selected = sections.lazy.flatMap(\.options).first { $0.value == selection.wrappedValue }?.title
    self.init(title, sections: sections.map { EnigmaMenuSection.choosing($0.options, selection: selection, title: $0.title) },
              style: style, accessibilityValue: selected) {
      EnigmaMenuValueLabel(text: selected ?? placeholder)
    }
  }
}

/// The trigger's look: outlined or plain, with a hover fill, the disabled
/// fade, and the `accent` focus ring.
private struct EnigmaMenuTriggerChrome: ViewModifier {
  let style: EnigmaMenuTriggerStyle
  let isFocused: Bool
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.isEnabled) private var isEnabled
  @State private var isHovered = false

  @ViewBuilder func body(content: Content) -> some View {
    if case .icon(let isEmphasized) = style { icon(content, isEmphasized: isEmphasized) } else { text(content) }
  }

  private func icon(_ content: Content, isEmphasized: Bool) -> some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    let size = EnigmaMenuTriggerStyle.iconSize
    return content
      .font(EnigmaTypography.symbol(11.5))
      .foregroundStyle(EnigmaIconButtonStyle.glyphColor(isActive: false, isHovered: isHovered && isEnabled, in: palette).color)
      .frame(width: size.width, height: size.height)
      .background { if isHovered && isEnabled { shape.fill(palette.hover.color) } }
      .opacity(isEnabled ? ChatCopyButton.opacity(isEmphasized: isEmphasized, isFocused: isFocused, copied: false)
               : EnigmaControlStyle.disabledOpacity)
      .enigmaFocusRing(isFocused && isEnabled, palette: palette, cornerRadius: 8, outset: 1)
      .padding(EnigmaIconButtonStyle.hitPadding(size))
      .contentShape(Rectangle())
      .onHover { isHovered = $0 }
  }

  private func text(_ content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    return content
      .font(EnigmaTypography.ui(12.5, weight: .medium))
      .foregroundStyle(palette.textPrimary.color)
      .padding(.vertical, style == .field ? 5 : 3)
      .padding(.leading, style == .field ? 10 : 6)
      .padding(.trailing, style == .field ? 8 : 6)
      .background {
        if isHovered && isEnabled { shape.fill(palette.hover.color) }
      }
      .overlay {
        if style == .field { EnigmaEdgeStroke(shape: shape, edge: .control) }
      }
      .contentShape(shape)
      .opacity(isEnabled ? 1 : EnigmaControlStyle.disabledOpacity)
      .enigmaFocusRing(isFocused && isEnabled, palette: palette, cornerRadius: 8)
      .onHover { isHovered = $0 }
  }
}

// MARK: Disclosure

/// A text button that shows or hides more content, with a chevron that turns.
struct EnigmaDisclosure<Content: View>: View {
  let title: String
  @ViewBuilder let content: () -> Content
  @State private var isExpanded: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  /// Opens itself when this turns true, as when something inside went wrong.
  var opensWhen = false

  init(_ title: String, isExpanded: Bool = false, opensWhen: Bool = false, @ViewBuilder content: @escaping () -> Content) {
    self.title = title
    self.content = content
    self.opensWhen = opensWhen
    _isExpanded = State(initialValue: isExpanded || opensWhen)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Button {
        withAnimation(reduceMotion ? nil : EnigmaMotion.pageChange.animation) { isExpanded.toggle() }
      } label: {
        HStack(spacing: 5) {
          Image(systemName: "chevron.right")
            .font(EnigmaTypography.disclosureSymbol)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
            .accessibilityHidden(true)
          Text(title)
        }
      }
      .enigmaButtonStyle(.text)
      .padding(.leading, -8)
      .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
      .enigmaTestMarker(title)
      if isExpanded {
        content().transition(.opacity)
      }
    }
    .onChange(of: opensWhen) { _, opens in if opens { isExpanded = true } }
  }
}

// MARK: Edge and card

extension View {
  /// A one-pixel `edge` line just inside `shape`, like a field's or a card's
  /// border. Under Increase Contrast it uses `border` at three times its opacity.
  func enigmaEdge<S: InsettableShape>(_ shape: S, _ edge: EnigmaEdge = .border) -> some View {
    overlay { EnigmaEdgeStroke(shape: shape, edge: edge) }
  }

  /// An opaque card in a chat or over the composer, like the Messages send
  /// approval: `surface` with a `border` edge. Opaque, so it stays readable
  /// with Reduce Transparency on.
  func enigmaCard(padding: CGFloat = 14) -> some View {
    modifier(EnigmaCardModifier(padding: padding))
  }
}

private struct EnigmaCardModifier: ViewModifier {
  let padding: CGFloat
  @Environment(\.enigmaPalette) private var palette

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: EnigmaCardTitle.cornerRadius, style: .continuous)
    content
      .padding(padding)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(palette.surface.color, in: shape)
      .enigmaEdge(shape)
  }
}

/// The line `.enigmaEdge(_:_:)` draws, for an overlay that shows it only sometimes.
struct EnigmaEdgeStroke<S: InsettableShape>: View {
  let shape: S
  var edge: EnigmaEdge = .border
  /// Dashed, for something not yet done, like a queued message. A full point
  /// wide, since dashes at a hairline's width would barely show.
  var isDashed = false
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.displayScale) private var displayScale

  static var dash: [CGFloat] { [4, 3] }

  var body: some View {
    shape.strokeBorder(edge.color(in: palette, increasedContrast: contrast == .increased).color,
                       style: isDashed ? StrokeStyle(lineWidth: 1, dash: Self.dash) : StrokeStyle(lineWidth: 1 / displayScale))
      .allowsHitTesting(false)
  }
}

/// A card's heading: an optional glyph in `textSecondary` and a semibold title.
struct EnigmaCardTitle: View {
  static let cornerRadius: CGFloat = 12

  let title: String
  var systemImage: String?
  /// An image from the asset catalog, drawn as a template, like the Messages glyph.
  var assetImage: String?
  @Environment(\.enigmaPalette) private var palette

  init(_ title: String, systemImage: String? = nil, assetImage: String? = nil) {
    self.title = title
    self.systemImage = systemImage
    self.assetImage = assetImage
  }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 7) {
      Group {
        if let systemImage {
          Image(systemName: systemImage)
        } else if let assetImage {
          Image(assetImage).renderingMode(.template).resizable().scaledToFit().frame(width: 14, height: 14)
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
        }
      }
      .font(EnigmaTypography.symbol(12.5))
      .foregroundStyle(palette.textSecondary.color)
      .accessibilityHidden(true)
      Text(title)
        .font(EnigmaTypography.ui(13.5, weight: .semibold))
        .foregroundStyle(palette.textPrimary.color)
        .fixedSize(horizontal: false, vertical: true)
    }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
  }
}

// MARK: Previews

#if DEBUG
private struct EnigmaControlsPreview: View {
  @Environment(\.enigmaPalette) private var palette
  @State private var key = ""
  @State private var selected = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(spacing: 12) {
        Button {} label: { HStack(spacing: 10) { Text("Get started"); EnigmaKeycap("↵") } }
          .enigmaButtonStyle(.primary)
        Button("Sign in") {}.enigmaButtonStyle(.secondary)
        Button("Back") {}.enigmaButtonStyle(.text)
        Button("Disabled") {}.enigmaButtonStyle(.secondary).disabled(true)
      }
      EnigmaHint("next: pick a local model, about a minute")
      VStack(alignment: .leading, spacing: 0) {
        EnigmaCommandLine(command: "⌥⌃ in any app", description: "opens over what you're doing")
        EnigmaCommandLine(command: "/screen /search /edit", description: "do things, not just chat")
      }
      EnigmaTextField("API key", text: $key, isSecure: true).frame(width: 260)
      VStack(spacing: 0) {
        ForEach(0..<3) { index in
          EnigmaRow("Choice \(index + 1)", badge: index == 0 ? "recommended" : nil,
                    subtitle: "A short description", selection: selected == index, action: { selected = index })
        }
        EnigmaRow("Claude", subtitle: "Through your Claude plan") {
          EnigmaStatusLine(.on, "connected")
        }
        EnigmaRow("ChatGPT", subtitle: "Through your ChatGPT plan") {
          EnigmaStatusLine(.off, "not connected")
        }
        EnigmaHairline()
      }
      EnigmaStatusLine(.busy, "finish signing in in your browser")
      EnigmaStatusLine(.problem, "The download couldn't be verified.")
    }
    .padding(28)
    .frame(width: 520)
    .background(palette.background.color)
  }
}

/// The settings controls: a switch, the text segmented control, a menu, a
/// secure field, a disclosure, a note, and progress.
private struct EnigmaSettingsControlsPreview: View {
  @Environment(\.enigmaPalette) private var palette
  @State private var isOn = true
  @State private var isOff = false
  @State private var appearance = EnigmaAppearance.system
  @State private var provider = "Claude"
  @State private var key = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      EnigmaSectionHeader("Look")
      EnigmaRow("Appearance") {
        EnigmaSegmentedControl("Appearance", selection: $appearance,
                               options: EnigmaAppearance.allCases.map { EnigmaOption($0, $0.title) })
      }
      EnigmaRow("Search automatically", subtitle: "When fresh information is needed") {
        EnigmaSwitch("Search automatically", isOn: $isOn)
      }
      EnigmaRow("Use location", subtitle: "Only for nearby questions") {
        EnigmaSwitch("Use location", isOn: $isOff)
      }
      EnigmaRow("Preferred provider") {
        EnigmaMenu("Preferred provider", selection: $provider,
                   options: ["ChatGPT", "Claude", "OpenAI"].map { EnigmaOption($0, $0) })
      }
      EnigmaRow("Disabled switch") { EnigmaSwitch("Disabled switch", isOn: $isOn).disabled(true) }
      EnigmaHairline()
      EnigmaTextField("API key", text: $key, isSecure: true).padding(.top, 14)
      EnigmaProgressBar(fraction: 0.4, width: nil).padding(.top, 14)
      EnigmaDisclosure("Model details", isExpanded: true) {
        EnigmaNote("Q4_K_M · 8192 token context")
      }
      .padding(.top, 10)
    }
    .padding(28)
    .frame(width: 520, height: 520, alignment: .top)
    .background(palette.background.color)
    .enigmaMenuHost()
  }
}

#Preview("Controls, Paper") { EnigmaControlsPreview().enigmaTheme(.paper) }
#Preview("Controls, Ink") { EnigmaControlsPreview().enigmaTheme(.ink) }
#Preview("Settings controls, Paper") { EnigmaSettingsControlsPreview().enigmaTheme(.paper) }
#Preview("Settings controls, Ink") { EnigmaSettingsControlsPreview().enigmaTheme(.ink) }
#endif
