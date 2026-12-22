import SwiftUI

/// What makes an open menu the model picker: a question that is also its search field, where the
/// words would go, and its first section as a row of answers.
struct EnigmaPickerHeader: Equatable {
  struct Place: Equatable {
    let staysHere: Bool
    let text: String
  }

  var question = "Who should answer?"
  /// One for each item in the first section.
  var places: [Place]
  /// A step for the character to stand on, where it isn't already beside the field.
  var hasLedge = true
}

/// The open model picker. The first section is a row of modes, the last stays at the bottom, and the
/// models between them scroll. Any letter filters them, and `1` `2` `3` pick a mode before that.
struct EnigmaPickerList: View {
  let header: EnigmaPickerHeader
  let presentation: EnigmaMenuPresenter.Presentation
  let maximumHeight: CGFloat
  /// Changes when the list should take keyboard focus again.
  var focusRequest = 0
  /// Changes when Escape should clear what was typed.
  var clearRequest = 0
  var reportHeight: (CGFloat) -> Void = { _ in }
  var reportFiltering: (Bool) -> Void = { _ in }
  let dismiss: () -> Void
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var query = ""
  @State private var highlighted: AnyHashable?
  @State private var fixedHeight: CGFloat?
  @State private var modelsHeight: CGFloat?
  /// Models are hidden below the visible part, so the picker says there's more.
  @State private var hasMoreBelow = false
  /// Where the pointer was when the rows last moved under it: resting there doesn't highlight a row.
  @State private var restingPointer = CGPoint.zero
  @FocusState private var isFocused: Bool

  static let width: CGFloat = 340
  /// Longer lists scroll, so the picker stays a glance.
  static let tallest: CGFloat = 440
  private static let rowHeight: CGFloat = 28
  private static let padding: CGFloat = 5

  private var modes: [EnigmaMenuItem] { presentation.sections.first?.items ?? [] }
  private var footer: [EnigmaMenuItem] { presentation.sections.dropFirst().last?.items ?? [] }
  private var groups: [EnigmaMenuSection] {
    Self.matching(query, in: Array(presentation.sections.dropFirst().dropLast()))
  }
  private var chosenMode: EnigmaMenuItem? { modes.first(where: \.isSelected) ?? modes.first }

  /// What the arrow keys go through: the modes count as one row, then the models, then the footer.
  private var stops: [EnigmaMenuItem] {
    let mode = modes.first { $0.id == highlighted } ?? chosenMode
    return ([mode].compactMap(\.self) + groups.flatMap(\.items) + footer).filter(\.isEnabled)
  }

  /// The groups with a model or a heading that has every typed word.
  static func matching(_ query: String, in groups: [EnigmaMenuSection]) -> [EnigmaMenuSection] {
    let words = query.split(separator: " ")
    guard !words.isEmpty else { return groups }
    return groups.compactMap { group in
      var group = group
      group.items = group.items.filter { item in
        let text = "\(group.title ?? "") \(item.title)"
        return words.allSatisfy { text.localizedCaseInsensitiveContains($0) }
      }
      return group.items.isEmpty ? nil : group
    }
  }

  var body: some View {
    let shape = EnigmaLedgeShape(hasLedge: header.hasLedge)
    let room = max(0, min(maximumHeight, Self.tallest) - (fixedHeight ?? 0))
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 0) {
        question
        modeRow
      }
      .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { top in
        fixedHeight = top + Self.footerHeight(footer.count)
        report()
      }
      ScrollViewReader { scroller in
        ScrollView {
          models.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            // It keeps its size while it filters, so nothing jumps under the typed letters.
            guard query.isEmpty else { return }
            modelsHeight = height
            report()
          }
        }
        .onChange(of: highlighted) { _, row in
          if let row { scroller.scrollTo(row) }
        }
      }
      .scrollBounceBehavior(.basedOnSize)
      .scrollIndicators((modelsHeight ?? 0) > room + 0.5 ? .visible : .automatic)
      .onScrollGeometryChange(for: Bool.self) { geometry in
        geometry.contentOffset.y + geometry.containerSize.height < geometry.contentSize.height - 6
      } action: { _, more in hasMoreBelow = more }
      .overlay(alignment: .bottom) { if hasMoreBelow { EnigmaMoreRowsStrip() } }
      .frame(height: min(modelsHeight ?? estimatedModelsHeight, room))
      EnigmaHairline().padding(.vertical, 4)
      ForEach(footer) { row($0) }
    }
    .padding([.horizontal, .bottom], Self.padding)
    .frame(width: Self.width, alignment: .topLeading)
    .background(palette.menu.color, in: shape)
    .clipShape(shape)
    .enigmaEdge(shape)
    .overlay(alignment: .topLeading) {
      if header.hasLedge {
        EnigmaMark(style: .filled).frame(width: 34, height: 34).offset(x: 3, y: 6)
      }
    }
    .focusable()
    .focused($isFocused)
    .focusEffectDisabled()
    .onAppear {
      highlighted = firstHighlight
      restingPointer = NSEvent.mouseLocation
      isFocused = true
      announce(prefix: "\(header.question) \(place.text)")
    }
    .onChange(of: focusRequest) { _, _ in isFocused = true }
    .onChange(of: clearRequest) { _, _ in setQuery("") }
    .onKeyPress(.downArrow) { move(by: 1); return .handled }
    .onKeyPress(.upArrow) { move(by: -1); return .handled }
    .onKeyPress(.leftArrow) { moveMode(by: -1) }
    .onKeyPress(.rightArrow) { moveMode(by: 1) }
    // Key handlers run inside a view update, so what they change waits a turn.
    .onKeyPress(.return) { Task { pickHighlighted() }; return .handled }
    .onKeyPress(.escape) {
      Task { if query.isEmpty { dismiss() } else { setQuery("") } }
      return .handled
    }
    .onKeyPress(phases: [.down, .repeat], action: type)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(presentation.label)
    .accessibilityAction(.escape) { dismiss() }
    .enigmaTestMarker("Menu \(presentation.label)")
  }

  // MARK: Rows

  private var place: EnigmaPickerHeader.Place {
    let index = modes.firstIndex { $0.id == highlighted } ?? modes.firstIndex { $0.id == chosenMode?.id } ?? 0
    return header.places.indices.contains(index) ? header.places[index] : .init(staysHere: true, text: "")
  }

  private var question: some View {
    VStack(alignment: .leading, spacing: 1) {
      Group {
        if query.isEmpty {
          Text(header.question).font(EnigmaTypography.reply(size: 16.5, weight: .medium))
        } else {
          HStack(spacing: 1) {
            Text(query).font(EnigmaTypography.ui(14)).lineLimit(1).truncationMode(.head)
            Rectangle().fill(palette.accentText.color).frame(width: 1.5, height: 16)
          }
        }
      }
      .foregroundStyle(palette.textPrimary.color)
      .frame(height: 22)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(header.question)
      .accessibilityValue(query)
      .accessibilityHint("Type to find a model")
      .accessibilityAddTraits(.isHeader)
      .enigmaTestMarker(query.isEmpty ? "Picker question" : "Picker query \(query)")
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        glyph(staysHere: place.staysHere)
        Text(place.text)
          .font(EnigmaTypography.ui(12))
          .foregroundStyle(palette.textSecondary.color)
          .fixedSize(horizontal: false, vertical: true)
      }
      .enigmaTestMarker("Picker place \(place.text)")
    }
    .padding(.top, 9)
    .padding(.leading, header.hasLedge ? EnigmaLedgeShape.ledge + 4 : 9)
    .padding(.trailing, 4)
    .frame(maxWidth: .infinity, minHeight: 52, alignment: .topLeading)
  }

  private var modeRow: some View {
    HStack(spacing: 5) {
      ForEach(Array(modes.enumerated()), id: \.element.id) { index, mode in
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button { pick(mode) } label: {
          HStack(spacing: 5) {
            HStack(spacing: 1) {
              ForEach(mode.glyphs, id: \.self) { glyph(staysHere: $0) }
            }
            Text(mode.title)
              .font(EnigmaTypography.ui(13, weight: .medium))
              .foregroundStyle(palette.textPrimary.color)
            Spacer(minLength: 0)
            Text("\(index + 1)")
              .font(EnigmaTypography.mono(11))
              .foregroundStyle(palette.textSecondary.color)
              // They only pick a mode before typing.
              .opacity(query.isEmpty ? 1 : 0)
              .accessibilityHidden(true)
          }
          .padding(.horizontal, 11)
          .frame(height: Self.rowHeight)
          .background { if mode.isSelected { shape.fill(palette.userBubble.color) } }
          .overlay { edge(shape, isHighlighted: highlighted == mode.id, isChosen: mode.isSelected) }
          .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(!mode.isEnabled)
        .onHover { if $0 { hover(mode) } }
        .accessibilityLabel(mode.title)
        .accessibilityValue(header.places.indices.contains(index) ? header.places[index].text : "")
        .accessibilityAddTraits(mode.isSelected ? [.isSelected] : [])
        .enigmaTestMarker("Menu item \(mode.title)")
      }
    }
    .padding(.horizontal, 4)
    .padding(.vertical, 5)
  }

  private var models: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
        HStack(spacing: 6) {
          if let staysHere = group.staysHere { glyph(staysHere: staysHere) }
          Text(group.title ?? "")
            .font(EnigmaTypography.ui(11.5, weight: .medium))
            .foregroundStyle(palette.textSecondary.color)
        }
        .padding(.horizontal, 9)
        .frame(height: 24, alignment: .bottomLeading)
        .padding(.bottom, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        ForEach(group.items) { row($0).id($0.id) }
      }
      if groups.isEmpty, !query.isEmpty {
        Text("No models match")
          .font(EnigmaTypography.ui(13))
          .foregroundStyle(palette.textSecondary.color)
          .padding(.horizontal, 9)
          .padding(.vertical, 10)
          .enigmaTestMarker("No models match")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func row(_ item: EnigmaMenuItem) -> some View {
    let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
    return Button { pick(item) } label: {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(item.isSelected ? "✓" : "")
          .font(EnigmaTypography.ui(12, weight: .semibold))
          .foregroundStyle(palette.accentText.color)
          .frame(width: 12)
        Text(item.title)
          .font(EnigmaTypography.ui(13, weight: item.isSelected ? .semibold : .regular))
          .foregroundStyle(palette.textPrimary.color)
          .lineLimit(1)
          .truncationMode(.middle)
        Spacer(minLength: 8)
        if let detail = item.detail {
          Text(detail)
            .font(EnigmaTypography.mono(11))
            .foregroundStyle(palette.textSecondary.color)
            .lineLimit(1)
            .fixedSize()
        }
      }
      .padding(.horizontal, 9)
      .frame(height: Self.rowHeight)
      .background { if item.isSelected { shape.fill(palette.textPrimary.color.opacity(0.08)) } }
      .overlay { edge(shape, isHighlighted: highlighted == item.id && item.isEnabled, isChosen: false) }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!item.isEnabled)
    .opacity(item.isEnabled ? 1 : EnigmaControlStyle.disabledOpacity)
    .onHover { if $0 { hover(item) } }
    .accessibilityLabel(item.title)
    .accessibilityValue(detail(of: item) ?? "")
    .accessibilityAddTraits(item.isSelected ? [.isSelected] : [])
    .enigmaTestMarker("Menu item \(item.title)")
  }

  private func glyph(staysHere: Bool) -> some View {
    let route: ComposerRouteIndicator = staysHere ? .local : .cloud
    return Text(route.glyph)
      .font(EnigmaTypography.mono(11, weight: .semibold))
      .foregroundStyle(route.color(in: palette).color)
      .accessibilityHidden(true)
  }

  @ViewBuilder private func edge(_ shape: RoundedRectangle, isHighlighted: Bool, isChosen: Bool) -> some View {
    let color = EnigmaEdge.control.color(in: palette, increasedContrast: contrast == .increased).color
    if isHighlighted {
      shape.strokeBorder(color, lineWidth: 1.5)
    } else if isChosen {
      shape.strokeBorder(color, lineWidth: 1)
    }
  }

  // MARK: Size

  private static func footerHeight(_ rows: Int) -> CGFloat { 9 + CGFloat(rows) * rowHeight + padding }

  /// A first guess, until the models have been measured.
  private var estimatedModelsHeight: CGFloat {
    groups.reduce(0) { $0 + 26 + CGFloat($1.items.count) * Self.rowHeight }
  }

  private func report() {
    guard let fixedHeight, let modelsHeight else { return }
    reportHeight(min(fixedHeight + modelsHeight, Self.tallest))
  }

  // MARK: Keys

  private func hover(_ item: EnigmaMenuItem) {
    if NSEvent.mouseLocation != restingPointer { highlighted = item.id }
  }

  /// What VoiceOver hears after a model's name: whose it is, as the heading shows, and what's news about it.
  private func detail(of item: EnigmaMenuItem) -> String? {
    let details = [groups.first { $0.items.contains { $0.id == item.id } }?.title, item.detail].compactMap(\.self)
    return details.isEmpty ? nil : details.joined(separator: ", ")
  }

  /// Return on it changes nothing: the model in use, or Auto.
  private var firstHighlight: AnyHashable? {
    guard let chosenMode, chosenMode.glyphs.count < 2 else { return chosenMode?.id }
    return groups.flatMap(\.items).first { $0.isSelected && $0.isEnabled }?.id ?? chosenMode.id
  }

  private func setQuery(_ text: String) {
    guard text != query else { return }
    query = text
    restingPointer = NSEvent.mouseLocation
    reportFiltering(!text.isEmpty)
    highlighted = text.isEmpty ? firstHighlight : groups.flatMap(\.items).first(where: \.isEnabled)?.id
    if text.isEmpty || highlighted != nil { return announce() }
    // One that can't be used now is found, but not picked.
    let found = groups.first?.items.first
    SpokenStatus.announce(found.map { "\($0.title), \(detail(of: $0) ?? ""), not available" } ?? "No models match")
  }

  private func type(_ press: KeyPress) -> KeyPress.Result {
    guard press.modifiers.isDisjoint(with: [.command, .control]) else { return .ignored }
    if press.key == .delete || press.characters == "\u{7F}" {
      let left = press.modifiers.contains(.option) ? "" : String(query.dropLast())
      Task { setQuery(left) }
      return .handled
    }
    let text = press.characters
    if query.isEmpty {
      if text == " " { Task { pickHighlighted() }; return .handled }
      if let number = Int(text), (1...max(1, modes.count)).contains(number), modes.indices.contains(number - 1) {
        Task { pick(modes[number - 1]) }
        return .handled
      }
    }
    guard !text.isEmpty, text.allSatisfy({ $0.isLetter || $0.isNumber || $0.isPunctuation || $0.isSymbol || $0 == " " }),
          !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .privateUse }) else { return .ignored }
    Task { setQuery(query + text) }
    return .handled
  }

  /// Around and around: past the last comes the first.
  private func move(by step: Int) {
    let stops = stops
    guard !stops.isEmpty else { return }
    let current = stops.firstIndex { $0.id == highlighted }
    restingPointer = NSEvent.mouseLocation
    highlighted = stops[current.map { ($0 + step + stops.count) % stops.count } ?? (step > 0 ? 0 : stops.count - 1)].id
    announce()
  }

  private func moveMode(by step: Int) -> KeyPress.Result {
    guard let index = modes.firstIndex(where: { $0.id == highlighted }) else { return .ignored }
    highlighted = modes[(index + step + modes.count) % modes.count].id
    announce()
    return .handled
  }

  /// The picker keeps the focus while the highlight moves, so VoiceOver is told what Return would pick.
  private func announce(prefix: String? = nil) {
    let stops = stops
    guard let index = stops.firstIndex(where: { $0.id == highlighted }) else { return }
    let item = stops[index]
    let isMode = modes.contains { $0.id == item.id }
    let row = SpokenStatus.row(item.title, detail: isMode ? (prefix == nil ? place.text : nil) : detail(of: item),
                               isCurrent: item.isSelected, index: index, count: stops.count)
    SpokenStatus.announce([prefix, row].compactMap(\.self).joined(separator: " "))
  }

  private func pickHighlighted() {
    if let item = stops.first(where: { $0.id == highlighted }) { pick(item) }
  }

  private func pick(_ item: EnigmaMenuItem) {
    guard item.isEnabled else { return }
    item.action()
    dismiss()
  }
}
