import SwiftUI

/// Settings → Models: who answers new chats, the models on this Mac, and the cloud accounts.
struct ModelsSettingsPage: View {
  let startPreferences: StartPreferences
  let advisor: LocalModelAdvisor
  let chat: LocalChatViewModel
  let settings: CloudSettingsModel

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SettingsTitle("Models")
      WhoAnswersCard(startPreferences: startPreferences, chat: chat, settings: settings)
      LocalModelManagerSection(advisor: advisor, chat: chat, cloud: settings)
      CloudAccountsSection(settings: settings)
    }
  }
}

/// The page's one question, asked as Enigma asks anything: the character on the card's step, its words
/// in the reply's type, and three answers.
struct WhoAnswersCard: View {
  @ObservedObject var startPreferences: StartPreferences
  @ObservedObject var chat: LocalChatViewModel
  @ObservedObject var settings: CloudSettingsModel
  @State private var character = EnigmaCharacterController(state: .asking)
  @Environment(\.enigmaPalette) private var palette

  static let title = "Who should answer new chats?"
  static let note = "Used at launch, for each new chat, and for each selection chat."
  static let slot: EnigmaCharacterSlotID = "settings.models"

  var body: some View {
    let shape = EnigmaLedgeShape()
    VStack(alignment: .leading, spacing: 0) {
      Text(Self.title)
        .font(EnigmaTypography.reply(size: 18.5, weight: .semibold))
        .foregroundStyle(palette.textPrimary.color)
        .accessibilityAddTraits(.isHeader)
        .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
        .settingsLandingTarget(Self.title)
        .enigmaTestMarker(Self.title)
        .padding(.leading, 42)
      HStack(spacing: 8) {
        ForEach(ChatMode.allCases) { mode in
          WhoAnswersChoice(mode: mode, isSelected: startPreferences.mode == mode) { startPreferences.mode = mode }
        }
      }
      .padding(.top, 12)
      .accessibilityElement(children: .contain)
      .accessibilityLabel(Self.title)
      Text("\(SettingsAnswers(mode: startPreferences.mode, chat: chat, settings: settings).sentence) \(Self.note)")
        .font(EnigmaTypography.ui(13.5))
        .foregroundStyle(palette.textSecondary.color)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 11)
    }
    .padding(EdgeInsets(top: 12, leading: 16, bottom: 16, trailing: 16))
    .background(palette.surface.color, in: shape)
    .enigmaEdge(shape)
    .overlay(alignment: .topLeading) { EnigmaLedgeSlot(slot: Self.slot) }
    .enigmaCharacterStage(character)
    .onAppear { character.move(to: Self.slot, .instant) }
    .padding(.bottom, 2)
  }
}

/// Auto, Local or Cloud, with the marks each has everywhere.
private struct WhoAnswersChoice: View {
  let mode: ChatMode
  let isSelected: Bool
  let choose: () -> Void
  @Environment(\.enigmaPalette) private var palette
  @FocusState private var isFocused: Bool
  @State private var isHovered = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 17, style: .circular)
    Button(action: choose) {
      HStack(spacing: 7) {
        HStack(spacing: 0) {
          if mode != .cloud { SettingsPlaceGlyph(staysHere: true) }
          if mode != .local { SettingsPlaceGlyph(staysHere: false) }
        }
        Text(mode.displayName)
          .font(EnigmaTypography.ui(13.5, weight: isSelected ? .semibold : .medium))
          .foregroundStyle((isSelected || isHovered ? palette.textPrimary : palette.textSecondary).color)
      }
      .frame(maxWidth: .infinity, minHeight: 34)
      .background { if isSelected || isHovered { shape.fill((isSelected ? palette.userBubble : palette.hover).color) } }
      .overlay { EnigmaEdgeStroke(shape: shape, edge: isSelected ? .control : .border) }
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .focused($isFocused)
    .focusEffectDisabled()
    .enigmaFocusRing(isFocused, palette: palette, cornerRadius: 19, outset: 2)
    .onHover { isHovered = $0 }
    .accessibilityLabel(mode.displayName)
    .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    .enigmaTestMarker("New chats: \(mode.displayName)")
  }
}
