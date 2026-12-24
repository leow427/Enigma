import AppKit
import Carbon

/// A lossless eager snapshot: decline clipboard use if any representation cannot be read.
@MainActor
struct SelectionPasteboardSnapshot {
  let items: [[NSPasteboard.PasteboardType: Data]]

  init?(_ board: NSPasteboard) {
    let changeCount = board.changeCount
    var snapshot: [[NSPasteboard.PasteboardType: Data]] = []
    for item in board.pasteboardItems ?? [] {
      var values: [NSPasteboard.PasteboardType: Data] = [:]
      for type in item.types {
        guard let data = item.data(forType: type) else { return nil }
        values[type] = data
      }
      snapshot.append(values)
    }
    guard board.changeCount == changeCount else { return nil }
    items = snapshot
  }

  /// A password manager's copy, which it had kept off this account's other devices.
  var needsHostOnly: Bool {
    let markers = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"].map { NSPasteboard.PasteboardType($0) }
    return items.contains { item in markers.contains { item[$0] != nil } }
  }

  func restore(_ board: NSPasteboard, ifUnchanged count: Int) {
    guard board.changeCount == count else { return }
    // The board can't say it was limited to this Mac, so a marked copy always goes back that way.
    if needsHostOnly { board.prepareForNewContents(with: .currentHostOnly) } else { board.clearContents() }
    let restored = items.map { values in
      let item = NSPasteboardItem()
      for (type, data) in values { item.setData(data, forType: type) }
      return item
    }
    if !restored.isEmpty { board.writeObjects(restored) }
  }
}

/// Puts the clipboard back at once if Enigma quits while a copy or paste is borrowing it.
@MainActor
enum SelectionClipboardLoan {
  private static var restore: (id: UUID, now: () -> Void)?

  static func begin(_ now: @escaping () -> Void) -> UUID {
    let id = UUID()
    restore = (id, now)
    return id
  }

  static func end(_ id: UUID) { if restore?.id == id { restore = nil } }

  static func restoreNow() {
    restore?.now()
    restore = nil
  }

  /// A wait that a cancelled request can't cut short: restoring early would hand a slow app the old clipboard.
  static func wait(_ duration: Duration) async { await Task { try? await Task.sleep(for: duration) }.value }
}

/// The keys that type a letter with ⌘ held. Key codes name places on the keyboard, so on Dvorak
/// the QWERTY place of C types another command.
enum CommandKey {
  /// The QWERTY places of C, V and X are tried first: a layout can type a letter from two keys.
  static func code(for letter: String, types: (CGKeyCode) -> String?) -> CGKeyCode? {
    ([8, 9, 7] + Array(0...127)).first { types($0)?.lowercased() == letter }
  }

  /// In the layout in use, or, when that has no Latin letters, the one macOS reads shortcuts with. Nil if
  /// neither types it.
  @MainActor static func code(for letter: String) -> CGKeyCode? {
    // A loop, because each copy must be taken exactly once; a lazy sequence can run its closure twice.
    for copy in [TISCopyCurrentKeyboardLayoutInputSource, TISCopyCurrentASCIICapableKeyboardLayoutInputSource] {
      guard let source = copy()?.takeRetainedValue(),
            let data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { continue }
      if let key = code(for: letter, layout: Unmanaged<CFData>.fromOpaque(data).takeUnretainedValue() as Data) { return key }
    }
    return nil
  }

  static func code(for letter: String, layout: Data) -> CGKeyCode? {
    layout.withUnsafeBytes { bytes in
      guard let keys = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
      return code(for: letter) { key in
        var dead: UInt32 = 0, length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = UCKeyTranslate(keys, key, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8), UInt32(LMGetKbdType()),
                                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, characters.count, &length, &characters)
        return status == noErr && length > 0 ? String(utf16CodeUnits: characters, count: length) : nil
      }
    }
  }
}

/// ⌘C wrapped in a lossless, ownership-aware clipboard round trip. Every item on the
/// clipboard is saved first and put back afterwards unless something newer was copied;
/// if it can't all be saved, nothing is copied. Injectable so tests use a private board.
@MainActor
enum SelectionCopyTransaction {
  /// How long each ⌘C gets to change the clipboard. Electron editors sometimes drop the
  /// first one, so it is sent once more; with nothing selected the capture ends after both.
  static let attempts: [Duration] = [.milliseconds(160), .milliseconds(240)]
  static let interval: Duration = .milliseconds(20)
  static let marker = NSPasteboard.PasteboardType("com.enigma.selection-copy")

  /// `resend` allows the second ⌘C. `userCopied` reports a ⌘C or ⌘X the user pressed during the
  /// capture, whose copy must never be restored over. `accept` may read the copy's
  /// `org.chromium.web-custom-data` before the clipboard is restored.
  static func perform(board: NSPasteboard, resend: Bool = true, mayContinue: () -> Bool,
                      userCopied: @escaping () -> Bool = { false }, postCopy: () -> Bool, accept: (() -> Data?) -> Bool,
                      wait: (Duration) async -> Void = SelectionClipboardLoan.wait) async -> String? {
    // Yield once, so input during the Accessibility read cancels the capture before anything is sent.
    await wait(interval)
    guard mayContinue(), let snapshot = SelectionPasteboardSnapshot(board) else { return nil }
    board.clearContents()
    board.setString(UUID().uuidString, forType: marker)
    let base = board.changeCount
    var sent = 0, elapsed = Duration.zero, budget = Duration.zero
    let loan = SelectionClipboardLoan.begin {
      let count = board.changeCount
      if count >= base, count <= base + sent, !userCopied() { snapshot.restore(board, ifUnchanged: count) }
    }
    defer { SelectionClipboardLoan.end(loan) }
    sending: for limit in resend ? attempts : [attempts[0]] {
      guard board.changeCount == base, mayContinue(), postCopy() else { break }
      sent += 1
      budget += limit
      while elapsed < budget {
        await wait(interval)
        elapsed += interval
        if board.changeCount != base || !mayContinue() { break sending }
      }
    }
    // Let every ⌘C sent land, within the whole window even after one ⌘C or a cancel, so a slow
    // one can't overwrite the restored clipboard.
    let window = attempts.reduce(Duration.zero, +)
    while board.changeCount < base + sent, elapsed < window {
      await wait(interval)
      elapsed += interval
    }
    let count = board.changeCount
    // More changes than ⌘Cs sent means something else wrote the clipboard: never read or restore over it.
    let ours = count > base && count <= base + sent && !userCopied()
    var text: String?
    if ours, mayContinue(), accept({ board.data(forType: SelectionCapturePolicy.webCustomDataType) }) {
      text = board.string(forType: .string)
    }
    let unchanged = board.changeCount == count
    if count == base || ours { snapshot.restore(board, ifUnchanged: count) }
    return unchanged ? text : nil
  }
}

/// One process-targeted paste with a lossless, ownership-aware clipboard restore.
/// The injectable operations keep transaction ordering and failure paths testable
/// without sending keyboard events to real applications during unit tests.
@MainActor
enum SelectionPasteTransaction {
  enum Outcome: Equatable { case sent, unavailable, clipboardUnavailable, eventUnavailable }

  static func perform(text: String, pid: pid_t, board: NSPasteboard,
                      isAvailable: () -> Bool, activate: () async -> Bool,
                      isSafeToPaste: () -> Bool, postPaste: (pid_t) -> Bool,
                      settle: () async -> Void) async -> Outcome {
    guard !Task.isCancelled, !text.isEmpty, text.utf8.count <= 256_000, isAvailable(), await activate(),
          !Task.isCancelled, isAvailable(), isSafeToPaste() else { return .unavailable }
    guard let snapshot = SelectionPasteboardSnapshot(board) else { return .clipboardUnavailable }
    // There for a moment, and meant for this Mac only.
    board.prepareForNewContents(with: .currentHostOnly)
    var ownedCount = board.changeCount
    let loan = SelectionClipboardLoan.begin { snapshot.restore(board, ifUnchanged: ownedCount) }
    defer {
      SelectionClipboardLoan.end(loan)
      snapshot.restore(board, ifUnchanged: ownedCount)
    }
    let written = board.setString(text, forType: .string)
      && board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
      && board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"))
    ownedCount = board.changeCount
    guard written else { return .clipboardUnavailable }
    guard postPaste(pid) else { return .eventUnavailable }
    await settle()
    return .sent // Dispatch is not proof that an external editor accepted the paste.
  }
}
