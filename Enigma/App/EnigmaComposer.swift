import SwiftUI

/// What the window's composer and the compact panel's share: the message field, Attach, the mode and
/// model menu, Send and Stop. `AppShellView` builds it for both, in one place.
/// A `DynamicProperty`, so its bindings behave as they would in the composer itself.
struct ComposerControls: DynamicProperty {
  @Binding var text: String
  @Binding var isFocused: Bool
  var isEnabled: Bool
  var availableCommands: [SlashCommand]
  var insertion: SlashCommandInsertion?
  /// Return in the field, and the Send buttons.
  var submit: () -> Void

  var isAttachDisabled: Bool
  var attach: () -> Void

  /// Where the next request runs.
  var route: ComposerRouteIndicator?
  var menu: ModeAndModelMenu
  var menuActions: ModeAndModelMenu.Actions
  @Binding var isMenuPresented: Bool
  var menuClosed: () -> Void

  var isResponding: Bool
  var canSend: Bool
  var stop: () -> Void

  /// Commands recognized from the draft's wording, shown as chips.
  var inferredCommands: [SlashCommand]
  var dismissInferred: (SlashCommand) -> Void
}

/// The composer: one rounded, opaque `surface` box holding
/// the message field, Attach and `/` on the left, the `● local` or `○ cloud`
/// indicator, chips for commands recognized from the draft, the mode and model menu, and the `accent` Send button, which
/// becomes Stop while a reply runs. Then, once the field has text, a second Send beside Stop queues it.
/// `AppShellView` owns every action.
struct EnigmaComposer: View {
  var controls: ComposerControls
  @ObservedObject var files: FileModeCoordinator
  /// The command list opens below the field while the composer sits high on
  /// the main page, and above it once the composer is docked.
  var opensSuggestionsBelow: Bool
  var beginCommand: () -> Void
  /// While a reply runs: the field has text, so Send appears beside Stop to queue it.
  var showsQueueButton = false
  /// Off at the queue's cap, and for a draft that can't be queued.
  var canQueue = false
  /// The chat's share of its context, for the ring; nil hides it.
  var contextUsage: ContextUsage?

  @Environment(\.enigmaPalette) private var palette
  @ShortcutKeys(.panel(.fileMode)) private var attachKeys
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.displayScale) private var displayScale
  @Environment(\.composerDropTargeted) private var isDropTargeted
  /// The box's frame in the menu host's space, so the menu opens 8 pt clear of it.
  @State private var boxFrame: CGRect?

  static let cornerRadius: CGFloat = 18
  /// Between the box and its open menu, as in the mockup.
  static let menuGap: CGFloat = 8
  /// From the field's bottom edge to below the box, for a list that opens downward.
  private static let belowGap: CGFloat = 10 + 30 + 9 + 8
  /// From the field's top edge to above the box, for a list that opens upward.
  private static let aboveGap: CGFloat = 13 + 8

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
    VStack(alignment: .leading, spacing: 10) {
      SlashCommandComposer(
        text: controls.$text, isFocused: controls.$isFocused, isEnabled: controls.isEnabled, fontSize: 15,
        availableCommands: controls.availableCommands,
        placeholder: "Ask anything, or type / for commands",
        suggestionPlacement: opensSuggestionsBelow ? .below(gap: Self.belowGap) : .above(gap: Self.aboveGap),
        insertion: controls.insertion, submit: controls.submit)
        .padding(.trailing, 6)
        .tourTarget(.composer)
      bar
    }
    .padding(.top, 13)
    .padding(.leading, 15)
    .padding(.trailing, 10)
    .padding(.bottom, 9)
    .background(palette.surface.color, in: shape)
    .overlay {
      shape.strokeBorder(edgeColor.color, lineWidth: 1 / displayScale)
        .allowsHitTesting(false)
    }
    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(EnigmaMenuPresenter.coordinateSpace)) } action: {
      boxFrame = $0
    }
    .enigmaCharacterTarget(MainWindowCharacter.composerTarget, at: UnitPoint(x: 0.2, y: 0.3))
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Message composer")
  }

  /// The edge picks up the accent while the field has focus, as in the mockup,
  /// and while files or an image are dragged over the window (F4).
  private var edgeColor: EnigmaColor {
    if (controls.isFocused && controls.isEnabled) || isDropTargeted { return palette.accent }
    return EnigmaEdge.control.color(in: palette, increasedContrast: contrast == .increased)
  }

  private var bar: some View {
    HStack(spacing: 2) {
      Button(action: controls.attach) {
        Image(systemName: "plus").font(EnigmaTypography.iconButtonSymbol)
      }
      .enigmaIconButtonStyle(isActive: files.selection != nil || files.isPicking)
      .disabled(controls.isAttachDisabled)
      .accessibilityLabel("Attach files")
      .accessibilityValue(files.selection == nil ? "Off" : "On")
      .help(ShortcutKeys.tip("Attach a file or folder", attachKeys))
      .tourTarget(.files)
      .enigmaTestMarker("Attach files")

      Button(action: beginCommand) {
        Text("/").font(EnigmaTypography.mono(15, weight: .medium))
      }
      .enigmaIconButtonStyle()
      .disabled(!controls.isEnabled)
      .accessibilityLabel("Commands")
      .help("Type / for commands")
      .enigmaTestMarker("Commands")

      if let route = controls.route {
        Text(route.text)
          .font(EnigmaTypography.mono(11))
          .foregroundStyle(route.color(in: palette).color)
          .lineLimit(1)
          .padding(.leading, 6)
          .accessibilityLabel(route.accessibilityLabel)
          .enigmaTestMarker("Route \(route.text)")
      }

      if !controls.inferredCommands.isEmpty {
        ComposerIntentChips(commands: controls.inferredCommands, dismiss: controls.dismissInferred)
          .padding(.leading, 6)
      }

      Spacer(minLength: 8)

      if let contextUsage { ContextRing(usage: contextUsage) }

      EnigmaMenu("Mode and model", sections: controls.menu.sections(controls.menuActions), style: .plain,
                 accessibilityValue: controls.menu.label, isPresented: controls.$isMenuPresented, returnFocus: controls.menuClosed,
                 anchorBounds: boxFrame?.insetBy(dx: 0, dy: -(Self.menuGap - EnigmaMenuPlacement.gap)),
                 picker: controls.menu.header()) {
        Text(controls.menu.label)
          .lineLimit(1)
          .truncationMode(.middle)
      }
      .tourTarget(.model)

      if controls.isResponding && showsQueueButton {
        queueButton.padding(.leading, 6)
      }
      sendButton.padding(.leading, 6)
    }
  }

  private var queueButton: some View {
    Button(action: controls.submit) {
      Image(systemName: "arrow.up").font(EnigmaTypography.iconButtonSymbol)
    }
    // Outlined: Stop stays the composer's one `accent` control.
    .enigmaIconButtonStyle()
    .disabled(!canQueue)
    .accessibilityLabel("Queue message")
    .help("Queue this message · Return")
    .enigmaTestMarker("Queue message")
  }

  private var sendButton: some View {
    Button {
      if controls.isResponding { controls.stop() } else { controls.submit() }
    } label: {
      Image(systemName: controls.isResponding ? "stop.fill" : "arrow.up")
        .font(EnigmaTypography.symbol(controls.isResponding ? 12 : 15))
    }
    .modifier(EnigmaSendButtonFocus())
    .disabled(!controls.isResponding && !controls.canSend)
    .accessibilityLabel(controls.isResponding ? "Stop response" : "Send message")
    .enigmaTestMarker(controls.isResponding ? "Stop response" : "Send message")
  }
}

/// Under the docked composer, like ChatGPT's: replies can be wrong, more often on local models.
struct ComposerNotice: View {
  var route: ComposerRouteIndicator?

  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    let text = ComposerRouteIndicator.notice(for: route)
    Text(text)
      .font(EnigmaTypography.ui(11))
      .foregroundStyle(palette.textSecondary.color)
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity)
      .enigmaTestMarker("Composer notice \(text)")
  }
}

/// The composer's one `accent` control: a 30 pt rounded square, with the
/// `accent` focus ring outside it.
private struct EnigmaSendButtonFocus: ViewModifier {
  @FocusState private var isFocused: Bool

  func body(content: Content) -> some View {
    content
      .buttonStyle(EnigmaSendButtonStyle(isFocused: isFocused))
      .focused($isFocused)
      .focusEffectDisabled()
  }
}

private struct EnigmaSendButtonStyle: ButtonStyle {
  let isFocused: Bool

  func makeBody(configuration: Configuration) -> some View {
    EnigmaSendButtonBody(isFocused: isFocused, configuration: configuration)
  }
}

private struct EnigmaSendButtonBody: View {
  let isFocused: Bool
  let configuration: ButtonStyleConfiguration
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    configuration.label
      .foregroundStyle(palette.onAccent.color)
      .frame(width: 30, height: 30)
      .background(palette.accent.color, in: shape)
      .contentShape(shape)
      .opacity(isEnabled ? 1 : EnigmaControlStyle.disabledOpacity)
      .scaleEffect(EnigmaControlStyle.pressScale(isPressed: configuration.isPressed, reduceMotion: reduceMotion))
      .enigmaFocusRing(isFocused && isEnabled, palette: palette, cornerRadius: 10)
      .animation(reduceMotion ? nil : EnigmaControlStyle.press.animation, value: configuration.isPressed)
  }
}
