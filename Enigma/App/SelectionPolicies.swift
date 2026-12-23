import AppKit

/// The modifier keys held when the previous event arrived, so a release can be told
/// apart from a press.
struct SelectionModifierTracker {
  private(set) var previous: NSEvent.ModifierFlags

  init(previous: NSEvent.ModifierFlags) { self.previous = previous }

  mutating func interrupts(type: NSEvent.EventType, flags: NSEvent.ModifierFlags, isOwnEvent: Bool) -> Bool {
    defer { if type == .flagsChanged { previous = flags } }
    return SelectionInteractionPolicy.interrupts(type: type, flags: flags, previousFlags: previous, isOwnEvent: isOwnEvent)
  }
}

/// Which events during a capture mean the user has moved on.
enum SelectionInteractionPolicy {
  /// Any key, click or scroll interrupts, and so does pressing a modifier. Releasing
  /// modifiers, such as letting go of ⇧⌥ after ⌥⇧Space, doesn't. Enigma's own
  /// tagged events never do.
  static func interrupts(type: NSEvent.EventType, flags: NSEvent.ModifierFlags,
                         previousFlags: NSEvent.ModifierFlags, isOwnEvent: Bool) -> Bool {
    guard !isOwnEvent else { return false }
    guard type == .flagsChanged else { return true }
    let now = flags.intersection(.deviceIndependentFlagsMask)
    let before = previousFlags.intersection(.deviceIndependentFlagsMask)
    return !before.isSuperset(of: now)
  }

  /// The user pressed ⌘C or ⌘X, so the clipboard is theirs. `copyKeys` are those letters' keys.
  static func isUserCopy(type: NSEvent.EventType, flags: NSEvent.ModifierFlags, keyCode: UInt16,
                         copyKeys: [CGKeyCode] = [7, 8], isOwnEvent: Bool) -> Bool {
    !isOwnEvent && type == .keyDown && flags.contains(.command) && copyKeys.contains(keyCode)
  }
}

/// ⌘C is the fallback in every app. Editors that copy the whole current line when nothing
/// is selected need a nonempty AX range first. VS Code-family editors hide their selection
/// from AX, so their copy counts only when VS Code's own metadata confirms a selection; in
/// any other app (a VS Code fork or Monaco on a web page) a copy that metadata marks as from
/// an empty selection or several cursors is rejected.
enum SelectionCapturePolicy {
  static let webCustomDataType = NSPasteboard.PasteboardType("org.chromium.web-custom-data")
  static let codeEditors: Set<String> = ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.vscodium",
    "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf"]
  static func text(in value: String?, range: CFRange) -> String? {
    guard let value, range.location >= 0, range.length > 0 else { return nil }
    let text = value as NSString
    guard range.location <= text.length, range.length <= text.length - range.location else { return nil }
    return text.substring(with: NSRange(location: range.location, length: range.length))
  }

  /// The first nonblank text: the focused element's own selection, then its range,
  /// then its text markers, then its web area's selection and markers. Later sources
  /// are never read once one succeeds.
  static func selectionText(selectedText: () -> String?, rangeText: () -> String?, focusedMarkers: () -> String?,
                            webAreaSelectedText: () -> String?, webAreaMarkers: () -> String?)
    -> (source: SelectionTextSource, text: String)? {
    func usable(_ text: String?) -> String? {
      guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
      return text
    }
    if let text = usable(selectedText()) { return (.selectedText, text) }
    if let text = usable(rangeText()) { return (.rangeText, text) }
    if let text = usable(focusedMarkers()) { return (.focusedMarkers, text) }
    if let text = usable(webAreaSelectedText()) { return (.webAreaSelectedText, text) }
    if let text = usable(webAreaMarkers()) { return (.webAreaMarkers, text) }
    return nil
  }

  /// Whether ⌘C may be sent once more, or nil when it mustn't be sent at all: after a refused
  /// read, in a line-copy editor without a selection, or in a native field (outside web content)
  /// that reports an empty range, whose Copy is disabled so ⌘C would only play the alert sound.
  /// A field that reports a range has a reliable caret, so it gets no resend.
  static func copyResend(mayCopy: Bool, range: CFRange?, inWebContent: Bool, bundleID: String?) -> Bool? {
    guard mayCopy, allowsCopy(range: range, bundleID: bundleID) else { return nil }
    if let range, range.length == 0, !inWebContent, !codeEditors.contains(bundleID ?? "") { return nil }
    return range == nil
  }

  static func allowsCopy(range: CFRange?, bundleID: String?) -> Bool {
    let bundleID = bundleID ?? ""
    let lineEditors = ["com.microsoft.VSCode", "com.jetbrains.", "com.google.android.studio", "com.sublimetext.", "dev.zed."]
    guard !codeEditors.contains(bundleID), lineEditors.contains(where: bundleID.hasPrefix) else { return true }
    return (range?.length ?? 0) > 0
  }

  static func acceptsCopy(range: CFRange?, bundleID: String?, webCustomData: @autoclosure () -> Data?) -> Bool {
    let source = VSCodeClipboardMetadata.copySource(webCustomData())
    guard codeEditors.contains(bundleID ?? "") else { return source != .emptySelection && source != .multicursor }
    if let range, range.length > 0 { return source != .emptySelection }
    return source == .selection
  }

  /// Reads `vscode-editor-data` from Chromium's web-custom-data Pickle: UInt32 payload
  /// size, UInt32 entry count, then key/value strings, each a UInt32 UTF-16 length and
  /// UTF-16LE units padded to 4 bytes. All fields are little-endian.
  enum VSCodeClipboardMetadata {
    /// VS Code reports `isFromEmptySelection: false` for several cursors even when each is
    /// empty and copies each cursor's whole line, so any `multicursorText` is ambiguous.
    enum CopySource: Equatable { case selection, emptySelection, multicursor, unknown }

    private struct EditorData: Decodable {
      let isFromEmptySelection: Bool, hasMulticursorText: Bool
      private enum Key: CodingKey { case isFromEmptySelection, multicursorText }
      init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        isFromEmptySelection = try values.decode(Bool.self, forKey: .isFromEmptySelection)
        hasMulticursorText = try values.contains(.multicursorText) && !values.decodeNil(forKey: .multicursorText)
      }
    }

    static func copySource(_ data: Data?) -> CopySource {
      guard let editor = editorData(data) else { return .unknown }
      return editor.isFromEmptySelection ? .emptySelection : editor.hasMulticursorText ? .multicursor : .selection
    }

    private static func editorData(_ data: Data?) -> EditorData? {
      guard let data else { return nil }
      var bytes = [UInt8](data), offset = 0
      func uint32() -> Int? {
        guard bytes.count - offset >= 4 else { return nil }
        defer { offset += 4 }
        return (0..<4).reduce(0) { $0 | Int(bytes[offset + $1]) << (8 * $1) }
      }
      func string() -> String? {
        guard let units = uint32(), units <= (bytes.count - offset) / 2 else { return nil }
        let size = units * 2, padded = (size + 3) & ~3
        let value = String(bytes: bytes[offset..<offset + size], encoding: .utf16LittleEndian)
        offset = min(bytes.count, offset + padded)
        return value
      }
      // Bound reads by the declared payload; Chromium may leave capacity padding after it.
      guard let size = uint32(), size <= bytes.count - 4 else { return nil }
      bytes = Array(bytes.prefix(4 + size))
      guard let count = uint32(), count <= (bytes.count - offset) / 8 else { return nil }
      for _ in 0..<count {
        guard let key = string(), let value = string() else { return nil }
        if key == "vscode-editor-data" {
          return try? JSONDecoder().decode(EditorData.self, from: Data(value.utf8))
        }
      }
      return nil
    }
  }
}
