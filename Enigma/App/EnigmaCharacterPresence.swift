/// Whether the stage draws the character, and where.
enum EnigmaCharacterPresence {
  /// Not drawn. It takes its slot at once when that's laid out, growing from nothing if `grows`.
  case waiting(for: EnigmaCharacterSlotID?, grows: Bool)
  case drawn(at: EnigmaCharacterSlotID)
  /// Still drawn where it was: the new slot isn't laid out yet. `number` tells moves apart.
  case moving(to: EnigmaCharacterSlotID, by: EnigmaCharacterTransition, number: Int)

  /// Where it is or is heading.
  var slot: EnigmaCharacterSlotID? {
    switch self {
    case .waiting(let slot, _): slot
    case .drawn(let slot), .moving(let slot, _, _): slot
    }
  }

  var isDrawn: Bool { if case .waiting = self { false } else { true } }

  mutating func move(to slot: EnigmaCharacterSlotID, by transition: EnigmaCharacterTransition, number: Int) {
    if case .waiting(_, let grows) = self {
      self = .waiting(for: slot, grows: grows)
    } else {
      self = .moving(to: slot, by: transition, number: number)
    }
  }

  /// No longer drawn. What it was told before it was drawn still holds.
  mutating func hide() {
    if isDrawn { self = .waiting(for: slot, grows: false) }
  }
}
