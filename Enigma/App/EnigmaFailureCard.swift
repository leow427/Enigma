import SwiftUI

/// How far a message got: this Mac at one end, who it was for at the other, and a break where the
/// trip ended. The words under it say the same, so VoiceOver skips it.
struct EnigmaRouteLine: View {
  enum Way: Equatable {
    case stopped(ReplyFailure.Trip)
    /// All the way, with no word yet that it arrived.
    case underWay
    case arrived
  }
  let way: Way
  var source = "this Mac"
  let destination: String
  /// Whether something failed, rather than a rule or a limit stopping it.
  var isProblem = true
  @State private var isNarrow = false
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast

  nonisolated static let narrowWidth: CGFloat = 330

  var body: some View {
    HStack(spacing: 7) {
      Circle().fill(palette.statusLocal.color).frame(width: 9, height: 9)
      if !isNarrow { label(source).fixedSize() }
      track
      Circle().strokeBorder((way == .stopped(.turnedAway) ? palette.statusCloud : way == .arrived ? palette.accent : rest).color, lineWidth: 2)
        .background(Circle().fill(palette.background.color))
        .overlay { if way == .arrived { Circle().fill(palette.accent.color).frame(width: 5, height: 5) } }
        .frame(width: 12, height: 12)
      label(destination).lineLimit(1).truncationMode(.middle)
    }
    .frame(height: 18)
    .frame(maxWidth: .infinity, alignment: .leading)
    .onGeometryChange(for: Bool.self) { $0.size.width < Self.narrowWidth } action: { isNarrow = $0 }
    .accessibilityHidden(true)
  }

  private var rest: EnigmaColor { contrast == .increased ? palette.textSecondary : palette.controlEdge }

  private func label(_ text: String) -> some View {
    Text(text).font(EnigmaTypography.mono(11.5)).foregroundStyle(palette.textSecondary.color)
  }

  @ViewBuilder private var track: some View {
    HStack(spacing: 4) {
      let travelled = Rectangle().fill(palette.accent.color).frame(height: 2)
      let ahead = Rectangle().fill((contrast == .increased ? palette.textSecondary : palette.contextTrack).color).frame(height: 1.5)
      switch way {
      case .underWay, .arrived:
        travelled
      case .stopped(.notReached):
        travelled.frame(width: 22)
        mark
        ahead
      case .stopped(.brokeOff):
        travelled
        mark
        ahead
      case .stopped(.turnedAway):
        travelled
        mark
      }
    }
    .frame(minWidth: 60, maxWidth: 260)
  }

  private var mark: some View {
    Text("!").font(EnigmaTypography.mono(13, weight: .bold))
      .foregroundStyle((isProblem ? palette.error : palette.attention).color)
  }
}

/// The card for a request that failed, in its reply or, before there is one, over the composer.
struct EnigmaFailureCard: View {
  let failure: ReplyFailure
  /// Where the character stands, or nil when it is already beside the card.
  var slot: EnigmaCharacterSlotID?
  var isEnabled = true
  let answer: (ReplyFailure.Answer) -> Void
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    let shape = EnigmaLedgeShape(hasLedge: slot != nil)
    VStack(alignment: .leading, spacing: 8) {
      Text(failure.sentence)
        .font(EnigmaTypography.reply(size: 15.5, weight: .medium))
        .lineSpacing(2)
        .foregroundStyle(palette.textPrimary.color)
        .accessibilityAddTraits(.isHeader)
        .enigmaTestMarker("Failure \(failure.sentence)")
      if let trip = failure.trip {
        EnigmaRouteLine(way: .stopped(trip), destination: failure.destination, isProblem: failure.isProblem)
      }
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .bottom, spacing: 12) {
          words.frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
          answers
        }
        VStack(alignment: .leading, spacing: 10) {
          words
          answers.frame(maxWidth: .infinity, alignment: .trailing)
        }
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding(.leading, slot == nil ? 0 : EnigmaLedgeShape.ledge)
    .padding(EnigmaAskCard<EmptyView>.padding)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.surface.color, in: shape)
    .enigmaEdge(shape)
    .overlay(alignment: .topLeading) {
      if let slot { EnigmaLedgeSlot(slot: slot) }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Request failed")
  }

  @ShortcutKeys(.panel(.regenerateReply)) private var tryAgainKeys

  private var words: some View {
    VStack(alignment: .leading, spacing: 3) {
      if let place = failure.place { EnigmaPlaceLine(staysHere: place.staysHere, text: place.text) }
      if let note = failure.note {
        Text(note)
          .font(EnigmaTypography.ui(12.5))
          .foregroundStyle(palette.textSecondary.color)
          .lineLimit(6)
          .textSelection(.enabled)
          .help(note)
      }
    }
  }

  private var answers: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 7) { buttons }
      VStack(alignment: .trailing, spacing: 7) { buttons }
    }
  }

  private var buttons: some View {
    ForEach(failure.answers, id: \.self) { choice in
      Button { answer(choice) } label: { Text(choice.title) }
        .enigmaAnswerStyle()
        .disabled(!isEnabled)
        .help(choice == .tryAgain ? ShortcutKeys.tip("Try again", tryAgainKeys) : "")
        .enigmaTestMarker(choice.title)
    }
  }
}
