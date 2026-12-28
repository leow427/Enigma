import SwiftUI

// File mode cards: the attached files over the composer, the line that offers
// Review and Undo after a task changes files, and the review sheet.

/// Attached files and folders, one row each: what may be done with them, where they go, and a remove
/// button. Under them, why they are read only and any notice.
struct FileAttachmentCard: View {
  @ObservedObject var files: FileModeCoordinator
  let access: FileAccessLevel
  let isCloud: Bool
  let isBusy: Bool
  /// The local model that can't change files (F27), so read only says why.
  var blockedModelName: String? = nil
  let useCodex: () -> Void
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let selection = files.selection {
        ForEach(selection.attachments) { attachment in
          HStack(spacing: 8) {
            Image(systemName: attachment.isDirectory ? "folder" : "doc")
              .font(EnigmaTypography.symbol(12))
              .foregroundStyle(palette.accentText.color)
              .accessibilityHidden(true)
            Text(attachment.name)
              .font(EnigmaTypography.ui(12.5, weight: .medium))
              .foregroundStyle(palette.textPrimary.color)
              .lineLimit(1)
            Text("\(access.rawValue.lowercased()) ·")
              .font(EnigmaTypography.ui(12))
              .foregroundStyle(palette.textSecondary.color)
              .fixedSize()
            // Without Codex a cloud model gets nothing from them.
            EnigmaSmallPlace(staysHere: !goesToCodex, text: goesToCodex ? "goes to Codex when you send" : "stays on this Mac")
              .lineLimit(1)
              .layoutPriority(1)
            Spacer(minLength: 4)
            Button { files.remove(id: attachment.id) } label: {
              Image(systemName: "xmark").font(EnigmaTypography.smallIconButtonSymbol)
            }
            .enigmaIconButtonStyle(size: CGSize(width: 24, height: 22))
            .accessibilityLabel("Remove \(attachment.name)")
            .disabled(isBusy || files.isWorking)
            .enigmaTestMarker("Remove \(attachment.name)")
          }
          .accessibilityElement(children: .contain)
          .accessibilityLabel(attachment.name)
          .frame(minHeight: 28)
        }
        if access == .readOnly {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let blockedModelName {
              note(SensitiveTools.offNotice(blockedModelName))
                .enigmaTestMarker("Read only reason")
              // Through the card that asks about Codex, which then switches to Cloud.
              Button("Switch to Cloud", action: useCodex)
                .enigmaButtonStyle(.text)
                .disabled(isBusy || files.isWorking)
                .enigmaTestMarker("Switch to Cloud")
            } else {
              note(isCloud ? "Choose Codex to work with these files." : "Choose a local model to work with these files.")
              Button("Use Codex", action: useCodex)
                .enigmaButtonStyle(.text)
                .disabled(isBusy || files.isWorking)
                .enigmaTestMarker("Use Codex")
            }
          }
        } else {
          note("Text changes at once. Code asks first when ChatGPT is set up.")
        }
      }
      if let notice = files.notice { note(notice) }
      if let notice = files.protectedWrite {
        EnigmaStatusLine(.attention, notice.message)
        if case .cloudRequired = notice {
          Button("Use Codex", action: useCodex)
            .enigmaButtonStyle(.secondary)
            .disabled(isBusy || files.isWorking)
            .enigmaTestMarker("Use Codex for protected edits")
        }
      }
      if let problem = files.problem(in: .attachments) {
        FileProblemLine(text: problem) { files.dismissProblem(in: .attachments) }
      }
    }
    .enigmaCard(padding: 10)
  }

  private var goesToCodex: Bool { isCloud && access == .readWrite }

  private func note(_ text: String) -> some View {
    Text(text)
      .font(EnigmaTypography.ui(12))
      .foregroundStyle(palette.textSecondary.color)
      .fixedSize(horizontal: false, vertical: true)
  }
}

/// After a task changes files: how many and where, with Undo and Review, and earlier
/// change sets in a menu. Under it, why one of them couldn't be reviewed or undone.
struct FileChangeSummary: View {
  @ObservedObject var files: FileModeCoordinator
  let isBusy: Bool
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    if let latest = files.visibleChanges.first {
      VStack(alignment: .leading, spacing: 6) {
        line(latest)
        ForEach(files.visibleChanges) { change in
          if let problem = files.problem(in: .change(change.id)) {
            FileProblemLine(text: problem) { files.dismissProblem(in: .change(change.id)) }
          }
        }
      }
      .padding(.horizontal, 2)
    }
  }

  private func line(_ latest: WorkspaceChangeSummary) -> some View {
    HStack(alignment: .center, spacing: 6) {
      // With one file attached, that file is what changed.
      let attached = latest.selection.attachments
      let isOneFile = attached.count == 1 && !attached[0].isDirectory
      (Text("\(isOneFile ? attached[0].name : latest.countText) changed").fontWeight(.semibold).foregroundStyle(palette.textPrimary.color)
        + Text(isOneFile ? "" : " in \(latest.selection.displayName)").foregroundStyle(palette.textSecondary.color))
        .font(EnigmaTypography.ui(13))
        .lineLimit(1)
        .truncationMode(.middle)
      Button("Undo") { Task { await files.undo(latest) } }
        .enigmaButtonStyle(.text)
        .disabled(isBusy || files.isWorking)
        .enigmaTestMarker("Undo file changes")
      Button("Review") { Task { await files.review(latest) } }
        .enigmaButtonStyle(.text)
        .enigmaTestMarker("Review file changes")
      if files.visibleChanges.count > 1 {
        EnigmaMenu("Earlier changes", sections: [EnigmaMenuSection(items: files.visibleChanges.dropFirst().map { change in
          EnigmaMenuItem(id: change.id, title: change.menuTitle, detail: change.menuDetail) {
            Task { await files.review(change) }
          }
        })], style: .plain) {
          Text("Earlier changes")
        }
        .fixedSize()
      }
      if latest.isTemporary {
        Text("Undo ends when you leave this chat")
          .font(EnigmaTypography.ui(11.5))
          .foregroundStyle(palette.textTertiary.color)
          .lineLimit(1)
          .enigmaTestMarker("Undo ends with this chat")
      }
      Spacer(minLength: 0)
    }
  }
}

/// The files a task changed, before and after, with Undo, as in
/// `FileChangesReview`. Done is the sheet's one `accent` button, since most changes look right.
struct FileChangesReview: View {
  let changeSet: WorkspaceChangeSet
  /// Why Undo didn't work, said here since the sheet covers everything else.
  var error: String? = nil
  var dismissError: () -> Void = {}
  var isWorking = false
  /// Deletes the record, in Settings.
  var delete: (() -> Void)? = nil
  let undo: () -> Void
  @State private var isDeleting = false
  @Environment(\.dismiss) private var dismiss
  @Environment(\.enigmaPalette) private var palette

  static let size = CGSize(width: 660, height: 480)
  static let deleteNote = "Your files stay as they are now. These changes can’t be undone afterwards."

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 4) {
        Text("\(changeSet.summary.countText) changed")
          .font(EnigmaTypography.ui(19, weight: .semibold))
          .tracking(-0.3)
          .foregroundStyle(palette.textPrimary.color)
          .accessibilityAddTraits(.isHeader)
        Text(changeSet.selection.displayName)
          .font(EnigmaTypography.mono(11.5))
          .foregroundStyle(palette.textSecondary.color)
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          let changes = changeSet.changes.filter { $0.before != $0.after }
          ForEach(changes) { change in
            FileChangeRow(change: change, startsOpen: change.id == changes.first?.id)
          }
        }
        .overlay(alignment: .bottom) { EnigmaHairline() }
      }
      if let error { FileProblemLine(text: error, dismiss: dismissError) }
      HStack(alignment: .center) {
        Text("Undo restores the files to how they were before this task.")
          .font(EnigmaTypography.ui(12))
          .foregroundStyle(palette.textSecondary.color)
        Spacer()
        if delete != nil {
          Button("Delete Copies…") { isDeleting = true }
            .enigmaButtonStyle(.text)
            .disabled(isWorking)
            .enigmaTestMarker("Delete Copies")
        }
        Button("Undo Changes", action: undo)
          .enigmaButtonStyle(.secondary)
          .disabled(isWorking)
          .enigmaTestMarker("Undo Changes")
        EnigmaReturnButton("Done") { dismiss() }
          .enigmaTestMarker("Done reviewing")
      }
    }
    .padding(24)
    .frame(width: Self.size.width, height: Self.size.height)
    .background(palette.background.color)
    .alert("Delete the saved copies?", isPresented: $isDeleting) {
      Button("Delete", role: .destructive) { delete?() }
      Button("Cancel", role: .cancel) { }
    } message: { Text(Self.deleteNote) }
  }
}

/// One changed file: what happened and its path, opening to the lines that changed, or to the whole
/// text of a file that is new or gone.
private struct FileChangeRow: View {
  /// What to show, worked out off the main thread.
  private enum Preview: Equatable, Sendable {
    case lines(FileLineDiff)
    case text(String, isShortened: Bool)
    case note(String)
  }

  let change: WorkspaceChange
  var startsOpen = false
  @State private var preview: Preview?
  @State private var saveError: String?
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      EnigmaDisclosure("\(change.kind) · \(change.path)", isExpanded: startsOpen) {
        VStack(alignment: .leading, spacing: 10) {
          switch preview {
          case .lines(let diff):
            ForEach(diff.hunks, id: \.first?.id) { block($0) }
            if diff.isShortened { note("Preview shortened. The full file is saved for Undo.") }
          case .text(let text, let isShortened):
            box { Text(text).foregroundStyle(palette.textPrimary.color).textSelection(.enabled).padding(10) }
            if isShortened { note("Preview shortened. The full file is saved for Undo.") }
          case .note(let text): note(text)
          case nil: note("Comparing…")
          }
          if change.before.data != nil {
            Button("Save Original…", action: saveOriginal)
              .enigmaButtonStyle(.secondary)
              .accessibilityLabel("Save the original of \(change.path)")
              .enigmaTestMarker("Save Original")
          }
          if let saveError { EnigmaStatusLine(.problem, saveError) }
        }
        .padding(.top, 4)
        .padding(.bottom, 8)
        .task { preview = await Self.preview(of: change) }
      }
      .padding(.vertical, 6)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(alignment: .top) { EnigmaHairline() }
  }

  private static func preview(of change: WorkspaceChange) async -> Preview {
    await Task.detached(priority: .userInitiated) {
      func text(_ data: Data?) -> String? { data.flatMap { try? WorkspaceDocument.text(path: change.path, data: $0) } }
      guard let before = change.before.data, let after = change.after.data else {
        guard let text = text(change.before.data ?? change.after.data) else { return .note("This file isn’t text, so there’s no preview.") }
        return .text(String(text.prefix(12_000)), isShortened: text.count > 12_000)
      }
      guard let old = text(before), let new = text(after) else { return .note("This file isn’t text, so there’s no preview.") }
      let diff = FileLineDiff(from: old, to: new)
      return diff.hunks.isEmpty ? .note("The words are the same. Only formatting, line endings or file details changed.") : .lines(diff)
    }.value
  }

  private func block(_ lines: [FileLineDiff.Line]) -> some View {
    box {
      // Lazy: hundreds of long lines take most of a second to lay out at once.
      LazyVStack(alignment: .leading, spacing: 0) {
        ForEach(lines) { line in
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(line.number)")
              .foregroundStyle(palette.textTertiary.color)
              .frame(minWidth: 34, alignment: .trailing)
            Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ")
              .foregroundStyle(line.kind == .added ? palette.accentText.color : palette.textSecondary.color)
            Text(line.text.isEmpty ? " " : line.text)
              .strikethrough(line.kind == .removed, color: palette.textTertiary.color)
              .foregroundStyle(line.kind == .added ? palette.textPrimary.color : palette.textSecondary.color)
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 1.5)
          .background(line.kind == .added ? palette.accent.color.opacity(0.12) : line.kind == .removed ? palette.hover.color : .clear)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel("\(line.kind == .added ? "Added line" : line.kind == .removed ? "Removed line" : "Line") \(line.number): \(line.text)")
        }
      }
      .padding(.vertical, 6)
    }
  }

  private func box(@ViewBuilder _ content: () -> some View) -> some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    return content()
      .font(EnigmaTypography.mono(11.5))
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(palette.surface.color, in: shape)
      .clipShape(shape)
      .enigmaEdge(shape)
  }

  private func note(_ text: String) -> some View {
    Text(text)
      .font(EnigmaTypography.ui(11.5))
      .foregroundStyle(palette.textSecondary.color)
      .fixedSize(horizontal: false, vertical: true)
  }

  /// The one way to the earlier version when Undo can't run, as after a folder is renamed.
  private func saveOriginal() {
    let panel = NSSavePanel()
    panel.title = "Save Original"
    panel.nameFieldStringValue = (change.path as NSString).lastPathComponent
    let save = { (response: NSApplication.ModalResponse) in
      guard response == .OK, let url = panel.url else { return }
      do { try change.saveOriginal(to: url); saveError = nil } catch { saveError = "The original couldn’t be saved. \(error.localizedDescription)" }
    }
    if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: save) } else { panel.begin(completionHandler: save) }
  }
}
