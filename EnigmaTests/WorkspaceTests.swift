import Darwin
import XCTest
@testable import Enigma

final class WorkspaceTests: XCTestCase {
  private var root: URL!
  private var project: URL!
  private var journal: URL!

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    project = root.appendingPathComponent("Project")
    journal = root.appendingPathComponent("Recovery")
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    try Data("original text\nneedle\n".utf8).write(to: project.appendingPathComponent("notes.txt"))
    try Data("private".utf8).write(to: root.appendingPathComponent("private.txt"))
  }

  override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

  private func service(file: Bool = false, level: FileAccessLevel = .readWrite,
                       failure: (@Sendable (Int) throws -> Void)? = nil) throws -> WorkspaceService {
    let attachment = try WorkspaceAttachment.select(file ? project.appendingPathComponent("notes.txt") : project)
    return try WorkspaceService(selection: WorkspaceSelection(attachments: [attachment]),
      accessLevel: level, journalDirectory: journal, failureAfterWrite: failure)
  }

  func testSelectAndReadIndividualFileWithoutSiblingAccess() async throws {
    let workspace = try service(file: true)
    let listing = try await workspace.listFiles().entries
    XCTAssertEqual(listing, ["notes.txt"])
    let text = try await workspace.readFile("notes.txt")
    XCTAssertTrue(text.contains("original"))
    do { _ = try await workspace.readFile("private.txt"); XCTFail() }
    catch { XCTAssertEqual(error as? FileModeError, .outsideWorkspace) }
    do { try await workspace.apply([.create(path: "new.txt", content: "no")]); XCTFail() }
    catch { XCTAssertEqual(error as? FileModeError, .outsideWorkspace) }
  }

  func testSelectFolderAndSearchNamesAndText() async throws {
    let workspace = try service()
    let listing = try await workspace.listFiles().entries
    XCTAssertTrue(listing.contains("notes.txt"))
    let results = try await workspace.searchFiles("needle").matches
    XCTAssertEqual(results, ["notes.txt:2: needle"])
    let names = try await workspace.searchFiles("notes", namesOnly: true).matches
    XCTAssertEqual(names, ["notes.txt"])
  }

  func testTextSearchIncludesContentBeyondReadPreviewLimit() async throws {
    try Data((String(repeating: "first line filler ", count: 2_500) + "\nlate needle\n").utf8)
      .write(to: project.appendingPathComponent("long.txt"))
    let workspace = try service()
    let results = try await workspace.searchFiles("late needle").matches
    XCTAssertEqual(results, ["long.txt:2: late needle"])
  }

  func testAListingSaysWhenThereIsMore() async throws {
    let many = project.appendingPathComponent("many")
    try FileManager.default.createDirectory(at: many, withIntermediateDirectories: true)
    for index in 0..<250 { try Data().write(to: many.appendingPathComponent(String(format: "%03d.txt", index))) }
    let workspace = try service()
    let first = try await workspace.listFiles("many")
    XCTAssertEqual(first.entries.count, 200)
    XCTAssertTrue(first.hasMore)
    let all = try await workspace.listFiles("many", limit: 250)
    XCTAssertEqual(all.entries.count, 250)
    XCTAssertFalse(all.hasMore)
    let result = await AgentFileTools(workspace: workspace).execute(name: "list_files", arguments: .object(["path": .string("many")]))
    XCTAssertTrue(result.text.contains(#""has_more":true"#), result.text)
  }

  /// One folder with more names than are read used to fail the whole search.
  func testSearchGoesPastAHugeFolderAndSaysItStoppedEarly() async throws {
    let huge = project.appendingPathComponent("huge")
    try FileManager.default.createDirectory(at: huge, withIntermediateDirectories: true)
    for index in 0...10_000 { XCTAssertTrue(FileManager.default.createFile(atPath: huge.path + "/f\(index)", contents: nil)) }
    try FileManager.default.createDirectory(at: project.appendingPathComponent("later"), withIntermediateDirectories: true)
    try Data("a needle".utf8).write(to: project.appendingPathComponent("later/found.txt"))
    let workspace = try service()
    let result = try await workspace.searchFiles("needle")
    XCTAssertEqual(result.matches, ["notes.txt:2: needle", "later/found.txt:1: a needle"])
    XCTAssertTrue(result.isTruncated)
    let whole = try await workspace.searchFiles("needle", path: "later")
    XCTAssertFalse(whole.isTruncated)
    do { _ = try await workspace.searchFiles("needle", path: "missing"); XCTFail("A mistyped folder is an error") } catch {}
  }

  func testSearchReadsOnlyTheStartOfBinaries() async throws {
    for index in 0..<4 {
      try Data(count: 1_500_000).write(to: project.appendingPathComponent("a\(index).bin"))
    }
    let workspace = try service()
    let result = try await workspace.searchFiles("needle")
    XCTAssertEqual(result.matches, ["notes.txt:2: needle"])
    XCTAssertFalse(result.isTruncated)
    XCTAssertLessThan(result.bytesRead, 100_000)
  }

  func testStopEndsASearchInsideAFolder() async throws {
    for index in 0..<400 {
      try Data(repeating: UInt8(ascii: "a"), count: 9_000).write(to: project.appendingPathComponent("a\(index).txt"))
    }
    let workspace = try service()
    let started = expectation(description: "Reading files")
    started.assertForOverFulfill = false
    // Cancelled once the search is reading this one folder.
    await workspace.onSearchRead { started.fulfill() }
    let search = Task { try await workspace.searchFiles("needle") }
    await fulfillment(of: [started], timeout: 5)
    search.cancel()
    let result = await search.result
    XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
  }

  func testSearchSaysWhichFilesWereTooLargeToSearch() async throws {
    try Data(repeating: UInt8(ascii: "a"), count: WorkspaceAccess.fileLimit + 1).write(to: project.appendingPathComponent("big.txt"))
    let result = try await service().searchFiles("needle")
    XCTAssertEqual(result.matches, ["notes.txt:2: needle"])
    XCTAssertEqual(result.tooLarge, 1)
  }

  func testOnlyFilesWithoutTheirContentsCountAsNotDownloaded() {
    XCTAssertTrue(WorkspaceAccess.isNotDownloaded(flags: UInt32(SF_DATALESS) | UInt32(UF_HIDDEN)))
    XCTAssertFalse(WorkspaceAccess.isNotDownloaded(flags: UInt32(UF_HIDDEN)))
  }

  func testNewFilesAreReadableLikeAnyOther() async throws {
    let workspace = try service()
    try await workspace.apply([.create(path: "new.txt", content: "hello")])
    let mask = umask(0); umask(mask)
    let attributes = try FileManager.default.attributesOfItem(atPath: project.appendingPathComponent("new.txt").path)
    XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.uint16Value, 0o666 & ~UInt16(mask))
  }

  func testRejectTraversalAbsolutePathsAndSymlinkEscapes() async throws {
    try FileManager.default.createSymbolicLink(at: project.appendingPathComponent("escape"), withDestinationURL: root)
    try FileManager.default.createSymbolicLink(at: project.appendingPathComponent("link.txt"), withDestinationURL: root.appendingPathComponent("private.txt"))
    let workspace = try service()
    for path in ["../private.txt", "sub/../../private.txt", root.appendingPathComponent("private.txt").path,
                 "escape/private.txt", "link.txt"] {
      do { _ = try await workspace.readFile(path); XCTFail("Read escaped: \(path)") } catch {}
      do { try await workspace.apply([.write(path: path, content: "bad")]); XCTFail("Write escaped: \(path)") } catch {}
    }
    XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("private.txt"), encoding: .utf8), "private")
    let listing = try await workspace.listFiles().entries
    XCTAssertEqual(listing, ["notes.txt"])
  }

  func testRejectHardLinksSpecialFilesAndProtectedSettings() async throws {
    try FileManager.default.linkItem(at: root.appendingPathComponent("private.txt"), to: project.appendingPathComponent("hard.txt"))
    XCTAssertEqual(mkfifo(project.appendingPathComponent("pipe").path, 0o600), 0)
    try FileManager.default.createDirectory(at: project.appendingPathComponent(".git"), withIntermediateDirectories: false)
    let workspace = try service()
    for path in ["hard.txt", "pipe"] {
      do { _ = try await workspace.readFile(path); XCTFail(path) } catch {}
    }
    do { try await workspace.apply([.create(path: ".git/config", content: "no")]); XCTFail() }
    catch { XCTAssertEqual(error as? FileModeError, .unsafeFile) }
  }

  func testLocalReadOnlyRejectsEveryMutation() async throws {
    let workspace = try service(level: .readOnly)
    let mutations: [WorkspaceMutation] = [.write(path: "notes.txt", content: "no"),
      .append(path: "notes.txt", content: "no"),
      .patch(path: "notes.txt", old: "original", new: "no"), .create(path: "new.txt", content: "no"),
      .move(from: "notes.txt", to: "renamed.txt"), .delete(path: "notes.txt")]
    for mutation in mutations {
      do { try await workspace.apply([mutation]); XCTFail() }
      catch { XCTAssertEqual(error as? FileModeError, .readOnly) }
    }
    XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
  }

  func testSnapshotPrecedesWriteAndUndoRestoresModifiedDeletedCreatedAndMovedFiles() async throws {
    try Data("delete me".utf8).write(to: project.appendingPathComponent("delete.txt"))
    try Data("move me".utf8).write(to: project.appendingPathComponent("move.txt"))
    let journalRoot = journal!
    let workspace = try service(failure: { _ in
      XCTAssertEqual(WorkspaceJournalStore(directory: journalRoot).summaries().records.count, 1, "Snapshot must exist before any write")
    })
    try await workspace.apply([.patch(path: "notes.txt", old: "original", new: "changed"),
      .delete(path: "delete.txt"), .create(path: "new.txt", content: "new"), .move(from: "move.txt", to: "moved.txt")])
    let changes = await workspace.changeSet()
    XCTAssertEqual(changes.count, 5)
    XCTAssertEqual(try WorkspaceJournalStore(directory: journal).load(changes.id), changes)
    // A fresh service simulates restoring a durable journal after app restart.
    let recovery = try WorkspaceService(selection: changes.selection, accessLevel: .readWrite, journalDirectory: journal)
    let undone = try await recovery.undo(changes)
    XCTAssertTrue(undone.isUndone)
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("notes.txt"), encoding: .utf8), "original text\nneedle\n")
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("delete.txt"), encoding: .utf8), "delete me")
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("move.txt"), encoding: .utf8), "move me")
    XCTAssertFalse(FileManager.default.fileExists(atPath: project.appendingPathComponent("new.txt").path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: project.appendingPathComponent("moved.txt").path))
  }

  func testFailedPartialEditRollsBackEntireOperation() async throws {
    let workspace = try service(failure: { count in if count == 1 { throw FileModeError.operation("Injected failure") } })
    do {
      try await workspace.apply([.create(path: "a-new.txt", content: "new"), .write(path: "notes.txt", content: "changed")])
      XCTFail()
    } catch {}
    XCTAssertFalse(FileManager.default.fileExists(atPath: project.appendingPathComponent("a-new.txt").path))
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("notes.txt"), encoding: .utf8), "original text\nneedle\n")
    let changes = await workspace.changeSet()
    XCTAssertEqual(changes.count, 0)
  }

  func testUndoPreservesNewerUserChangesAndFirstSnapshotAcrossWrites() async throws {
    let workspace = try service()
    try await workspace.apply([.write(path: "notes.txt", content: "first")])
    try await workspace.apply([.write(path: "notes.txt", content: "second")])
    let changes = await workspace.changeSet()
    XCTAssertEqual(String(data: changes.changes[0].before.data!, encoding: .utf8), "original text\nneedle\n")
    try Data("user changes".utf8).write(to: project.appendingPathComponent("notes.txt"))
    do { _ = try await workspace.undo(changes); XCTFail() }
    catch { XCTAssertEqual(error as? FileModeError, .conflict) }
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("notes.txt"), encoding: .utf8), "user changes")
  }

  func testFailedRollbackPreservesConcurrentEditAndDurableRecoveryCopies() async throws {
    let file = project.appendingPathComponent("notes.txt")
    let original = try Data(contentsOf: file)
    let workspace = try service(failure: { count in
      if count == 1 {
        try Data("newer external edit".utf8).write(to: file)
        throw FileModeError.operation("Injected failure after external edit")
      }
    })
    do {
      try await workspace.apply([.write(path: "notes.txt", content: "agent edit"),
        .create(path: "z-new.txt", content: "not written")])
      XCTFail("Unsafe rollback must stop and retain recovery")
    } catch { XCTAssertTrue(error.localizedDescription.contains("could not be restored")) }
    XCTAssertEqual(try Data(contentsOf: file), Data("newer external edit".utf8))
    XCTAssertFalse(FileManager.default.fileExists(atPath: project.appendingPathComponent("z-new.txt").path))
    let id = await workspace.changeSet().id
    let saved = try WorkspaceJournalStore(directory: journal).load(id)
    XCTAssertEqual(saved.changes.first { $0.path == "notes.txt" }?.before.data, original)
    do { _ = try await workspace.undo(saved); XCTFail("Undo must also preserve the external edit") }
    catch { XCTAssertEqual(error as? FileModeError, .conflict) }
    XCTAssertEqual(try Data(contentsOf: file), Data("newer external edit".utf8))
  }

  func testEditsAndUndoPreserveFinderMetadataAndFilePermissions() async throws {
    let file = project.appendingPathComponent("notes.txt")
    let tag = Data("fixture-tag".utf8)
    XCTAssertEqual(tag.withUnsafeBytes { setxattr(file.path, "com.ai-spotlight.test", $0.baseAddress, tag.count, 0, 0) }, 0)
    let created = Date(timeIntervalSince1970: 1_500_000_000)
    try FileManager.default.setAttributes([.posixPermissions: 0o640, .creationDate: created], ofItemAtPath: file.path)
    XCTAssertEqual(chflags(file.path, UInt32(UF_HIDDEN)), 0)
    func assertDateAndHidden(_ url: URL, _ when: String) throws {
      var info = stat()
      XCTAssertEqual(lstat(url.path, &info), 0, when)
      XCTAssertEqual(info.st_birthtimespec.tv_sec, 1_500_000_000, when)
      XCTAssertNotEqual(info.st_flags & UInt32(UF_HIDDEN), 0, when)
    }
    let workspace = try service()
    try await workspace.apply([.write(path: "notes.txt", content: "Edited")])
    try assertDateAndHidden(file, "edited")
    var bytes = Data(count: tag.count)
    XCTAssertEqual(bytes.withUnsafeMutableBytes { getxattr(file.path, "com.ai-spotlight.test", $0.baseAddress, tag.count, 0, 0) }, tag.count)
    XCTAssertEqual(bytes, tag)
    let changes = await workspace.changeSet()
    XCTAssertEqual(changes.changes.first?.before.attributes["com.ai-spotlight.test"], tag)
    _ = try await workspace.undo(changes)
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
    XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o640)
    try assertDateAndHidden(file, "undone")
    let mover = try service()
    try await mover.apply([.move(from: "notes.txt", to: "moved.txt")])
    try assertDateAndHidden(project.appendingPathComponent("moved.txt"), "moved")
    _ = try await mover.undo(mover.changeSet())
    try assertDateAndHidden(file, "move undone")
  }

  /// Opening a file in Finder, tagging it or changing its permissions isn't an edit: Undo works,
  /// and the new tag or permissions stay.
  func testUndoAllowsMetadataChangesAndKeepsThem() async throws {
    let file = project.appendingPathComponent("notes.txt")
    func set(_ name: String, _ value: String) {
      let data = Data(value.utf8)
      XCTAssertEqual(data.withUnsafeBytes { setxattr(file.path, name, $0.baseAddress, data.count, 0, 0) }, 0)
    }
    set("com.ai-spotlight.kept", "before")
    let workspace = try service()
    try await workspace.apply([.write(path: "notes.txt", content: "Edited")])
    set("com.apple.lastuseddate#PS", "0123456789abcdef")
    set("com.ai-spotlight.tag", "added")
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    // Neither do they stop the task's next edit.
    try await workspace.verifyChanges()
    try await workspace.apply([.append(path: "notes.txt", content: " twice")])
    try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.path)
    _ = try await workspace.undo(workspace.changeSet())
    XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "original text\nneedle\n")
    for name in ["com.ai-spotlight.kept", "com.ai-spotlight.tag"] {
      XCTAssertGreaterThan(getxattr(file.path, name, nil, 0, 0, 0), 0, name)
    }
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
    XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o640)
  }

  private func setTag(_ value: String, on file: URL) {
    let data = Data(value.utf8)
    XCTAssertEqual(data.withUnsafeBytes { setxattr(file.path, "com.ai-spotlight.tag", $0.baseAddress, data.count, 0, 0) }, 0)
  }

  private func isTagged(_ file: URL) -> Bool { getxattr(file.path, "com.ai-spotlight.tag", nil, 0, 0, 0) > 0 }

  private func isHidden(_ file: URL) -> Bool {
    var info = stat()
    return lstat(file.path, &info) == 0 && info.st_flags & UInt32(UF_HIDDEN) != 0
  }

  /// What the user changes while a card asks is theirs: the edit keeps it, and so does Undo.
  func testAChangeToAFilesTagsWhileACardAsksSurvivesTheEdit() async throws {
    func url(_ name: String) -> URL { project.appendingPathComponent(name) }
    let edits: [(change: WorkspaceMutation, result: String)] = [
      (.write(path: ".envrc", content: "B=2"), ".envrc"), (.move(from: ".envrc", to: "moved.txt"), "moved.txt")]
    for edit in edits {
      try Data("A=1".utf8).write(to: url(".envrc"))
      let workspace = try service(), file = url(".envrc")
      try await workspace.apply([edit.change], confirm: { _ in
        setxattr(file.path, "com.ai-spotlight.tag", "x", 1, 0, 0) == 0
          && chflags(file.path, UInt32(UF_HIDDEN)) == 0 && chmod(file.path, 0o600) == 0
      })
      XCTAssertTrue(isTagged(url(edit.result)), edit.result)
      XCTAssertTrue(isHidden(url(edit.result)), edit.result)
      var info = stat()
      XCTAssertEqual(lstat(url(edit.result).path, &info), 0)
      XCTAssertEqual(info.st_mode & 0o777, 0o600, edit.result)
      _ = try await workspace.undo(workspace.changeSet())
      XCTAssertTrue(isTagged(file), "after Undo of \(edit.result)")
      XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "A=1")
      try FileManager.default.removeItem(at: file)
    }
  }

  /// The words changed while a card asks still stop the edit.
  func testAChangeToAFilesTextWhileACardAsksStopsTheEdit() async throws {
    let file = project.appendingPathComponent(".envrc")
    try Data("A=1".utf8).write(to: file)
    let workspace = try service()
    do {
      try await workspace.apply([.write(path: ".envrc", content: "B=2")], confirm: { _ in
        try? Data("A=3".utf8).write(to: file)
        return true
      })
      XCTFail("The newer text must stay")
    } catch { XCTAssertEqual(error as? FileModeError, .conflict) }
    XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "A=3")
    let changes = await workspace.changeSet()
    XCTAssertEqual(changes.count, 0)
  }

  /// What the user did to a moved file comes back with it, wherever in the chain of moves it was done.
  func testUndoOfAMoveKeepsTheUsersMetadata() async throws {
    let file = project.appendingPathComponent("notes.txt")
    func url(_ name: String) -> URL { project.appendingPathComponent(name) }
    for tagFirst in [true, false] {
      let workspace = try service()
      try await workspace.apply([.move(from: "notes.txt", to: "b.txt")])
      if tagFirst { setTag("x", on: url("b.txt")); XCTAssertEqual(chflags(url("b.txt").path, UInt32(UF_HIDDEN)), 0) }
      try await workspace.apply([.move(from: "b.txt", to: "c.txt")])
      if !tagFirst { setTag("x", on: url("c.txt")); XCTAssertEqual(chflags(url("c.txt").path, UInt32(UF_HIDDEN)), 0) }
      try await workspace.apply([.append(path: "c.txt", content: "more")])
      _ = try await workspace.undo(workspace.changeSet())
      XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "original text\nneedle\n")
      XCTAssertTrue(isTagged(file), "tagged before the second move: \(tagFirst)")
      XCTAssertTrue(isHidden(file), "hidden before the second move: \(tagFirst)")
      XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: project.path).filter { ["b.txt", "c.txt"].contains($0) }, [])
      XCTAssertEqual(removexattr(file.path, "com.ai-spotlight.tag", 0), 0)
      XCTAssertEqual(chflags(file.path, 0), 0)
    }
    // Moved and back: the file is its own original again.
    let workspace = try service()
    try await workspace.apply([.move(from: "notes.txt", to: "b.txt")])
    try await workspace.apply([.move(from: "b.txt", to: "notes.txt")])
    try await workspace.apply([.append(path: "notes.txt", content: "more")])
    setTag("x", on: file)
    _ = try await workspace.undo(workspace.changeSet())
    XCTAssertTrue(isTagged(file))
    XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "original text\nneedle\n")
  }

  func testUndoKeepsAHiddenFileHiddenThroughADeleteAndACreate() async throws {
    let file = project.appendingPathComponent("notes.txt")
    XCTAssertEqual(chflags(file.path, UInt32(UF_HIDDEN)), 0)
    let workspace = try service()
    try await workspace.apply([.delete(path: "notes.txt")])
    try await workspace.apply([.create(path: "notes.txt", content: "New")])
    _ = try await workspace.undo(workspace.changeSet())
    XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "original text\nneedle\n")
    XCTAssertTrue(isHidden(file))
  }

  /// A crash after the journal is saved and before the file is replaced leaves the last edit's bytes.
  func testUndoAfterAnInterruptedSecondEditRestoresTheOriginal() async throws {
    let file = project.appendingPathComponent("notes.txt")
    let workspace = try service()
    try await workspace.apply([.write(path: "notes.txt", content: "first")])
    try await workspace.apply([.write(path: "notes.txt", content: "second")])
    try Data("first".utf8).write(to: file)
    let restarted = try WorkspaceService(selection: workspace.selection, accessLevel: .readWrite, journalDirectory: journal)
    _ = try await restarted.undo(workspace.changeSet())
    XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "original text\nneedle\n")
  }

  func testSavedChangesComeBackNewestFirst() async throws {
    var records: [WorkspaceChangeSet] = []
    for day in 1...3 {
      let workspace = try service()
      try await workspace.apply([.write(path: "notes.txt", content: "Day \(day)")])
      var record = await workspace.changeSet()
      XCTAssertNotNil(record.createdAt)
      record.conversationID = nil
      record.createdAt = Date(timeIntervalSince1970: Double(day) * 86_400)
      records.append(record)
    }
    // One from before the date was saved: its file's date places it.
    records[1].createdAt = nil
    // As versions before this one saved them: one JSON file each.
    let store = WorkspaceJournalStore(directory: journal)
    for record in records {
      try store.delete(record.id)
      let url = journal.appendingPathComponent(record.id.uuidString + ".json")
      try JSONEncoder().encode(record).write(to: url)
      if record.createdAt == nil {
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2 * 86_400)], ofItemAtPath: url.path)
      }
    }
    XCTAssertEqual(store.summaries().records.map(\.id), records.reversed().map(\.id))
    _ = store.open()
    let saved = store.summaries().records
    XCTAssertEqual(saved.map(\.id), records.reversed().map(\.id), "And the same once rewritten")
    XCTAssertEqual(saved[0].menuTitle, "Project · 1 file")
    XCTAssertNotNil(saved[0].menuDetail)
    let files = await FileModeCoordinator(picker: NoFilePicker(), journalDirectory: journal)
    await files.loadChanges()
    let newest = await files.changes.first?.id
    XCTAssertEqual(newest, records[2].id)
  }

  func testReplacingAWholeFileNeedsAllOfItRead() async throws {
    let long = String(repeating: "0123456789", count: 300)
    let file = project.appendingPathComponent("long.txt")
    try Data(long.utf8).write(to: file)
    let workspace = try service()
    func write(_ path: String) async -> FileModeError? {
      do { try await workspace.apply([.write(path: path, content: "short")], requireFullRead: true); return nil }
      catch { return error as? FileModeError }
    }
    _ = try await workspace.readExcerpt("long.txt")
    var refused = await write("long.txt")
    XCTAssertEqual(refused, .partlyRead)
    try await workspace.apply([.move(from: "long.txt", to: "renamed.txt")])
    refused = await write("renamed.txt")
    XCTAssertEqual(refused, .partlyRead, "Moving it doesn't count as reading it")
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("renamed.txt"), encoding: .utf8), long)
    _ = try await workspace.readExcerpt("renamed.txt")
    _ = try await workspace.readExcerpt("renamed.txt", offset: 2_000)
    refused = await write("renamed.txt")
    XCTAssertNil(refused)
    refused = await write("renamed.txt")
    XCTAssertNil(refused, "The task wrote all of it")
    try await workspace.apply([.move(from: "renamed.txt", to: "again.txt")])
    refused = await write("again.txt")
    XCTAssertNil(refused, "Read in full, then moved")
  }

  /// Editing part of a file, or reading part of a newer version, isn't reading it.
  func testPartialReadsAndEditsDoNotCountAsAFullRead() async throws {
    let long = String(repeating: "0123456789", count: 300)
    let file = project.appendingPathComponent("long.txt")
    func write(_ workspace: WorkspaceService) async -> FileModeError? {
      do { try await workspace.apply([.write(path: "long.txt", content: "short")], requireFullRead: true); return nil }
      catch { return error as? FileModeError }
    }
    try Data(long.utf8).write(to: file)
    var workspace = try service()
    _ = try await workspace.readExcerpt("long.txt")
    try await workspace.apply([.append(path: "long.txt", content: "end")])
    var refused = await write(workspace)
    XCTAssertEqual(refused, .partlyRead, "after an append")

    try Data(("start " + long).utf8).write(to: file)
    workspace = try service()
    _ = try await workspace.readExcerpt("long.txt")
    try await workspace.apply([.patch(path: "long.txt", old: "start", new: "begin")], requireObservedPatch: true)
    refused = await write(workspace)
    XCTAssertEqual(refused, .partlyRead, "after a patch")

    workspace = try service()
    _ = try await workspace.readExcerpt("long.txt")
    _ = try await workspace.readExcerpt("long.txt", offset: 2_000)
    try Data(("changed " + long).utf8).write(to: file)
    _ = try await workspace.readExcerpt("long.txt")
    refused = await write(workspace)
    XCTAssertEqual(refused, .partlyRead, "after another app changed it")
  }

  func testAQueryOverSeveralLinesIsFoundInAWindowsFile() async throws {
    try Data("one\r\ntwo\r\nthree".utf8).write(to: project.appendingPathComponent("windows.txt"))
    let excerpt = try await service().readExcerpt("windows.txt", query: "one\ntwo")
    XCTAssertTrue(excerpt["text"].string?.contains("two") == true)
  }

  func testAMoveWritesTheNewFileBeforeDeletingTheOldOne() async throws {
    let source = project.appendingPathComponent("notes.txt")
    for destination in ["a.txt", "z.txt"] {
      let workspace = try service(failure: { count in
        if count == 1 { XCTAssertTrue(FileManager.default.fileExists(atPath: source.path)) }
      })
      try await workspace.apply([.move(from: "notes.txt", to: destination)])
      _ = try await workspace.undo(workspace.changeSet())
    }
  }

  func testASaveByAnotherAppJustBeforeTheReplacementIsKept() throws {
    let access = try WorkspaceAccess(selection: WorkspaceSelection(attachments: [.select(project)]))
    for name in ["notes.txt", "new.txt"] {
      let file = project.appendingPathComponent(name)
      XCTAssertThrowsError(try access.replace(access.location(name, writing: true), data: Data("Enigma".utf8),
        beforeRename: { try Data("newer".utf8).write(to: file) })) { XCTAssertEqual($0 as? FileModeError, .conflict) }
      XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "newer")
    }
    // A save after the caller read the file, and one just before a delete.
    let file = project.appendingPathComponent("notes.txt"), location = try access.location("notes.txt", writing: true)
    let read = try access.info(location)
    try Data("saved since".utf8).write(to: file)
    for data in [Data("Enigma".utf8), nil] {
      XCTAssertThrowsError(try access.replace(location, replacing: .some(read), data: data)) { XCTAssertEqual($0 as? FileModeError, .conflict) }
    }
    XCTAssertThrowsError(try access.replace(location, data: nil, beforeRename: { try Data("newer".utf8).write(to: file) })) {
      XCTAssertEqual($0 as? FileModeError, .conflict)
    }
    XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "newer")
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: project.path).sorted(), ["new.txt", "notes.txt"])
  }

  func testEditsAndUndoRetainExplicitMacOSAccessRules() async throws {
    let file = project.appendingPathComponent("notes.txt")
    // A restrictive, harmless ACL provides a stable metadata fixture without giving anyone access.
    let text = "!#acl 1\ngroup:ABCDEFAB-CDEF-ABCD-EFAB-CDEF0000000C:everyone:12:deny:writeattr\n"
    let acl = try XCTUnwrap(acl_from_text(text))
    defer { acl_free(UnsafeMutableRawPointer(acl)) }
    XCTAssertEqual(acl_set_file(file.path, ACL_TYPE_EXTENDED, acl), 0)
    let workspace = try service()
    let access = try WorkspaceAccess(selection: workspace.selection)
    let path = try access.location("notes.txt")
    let original = try access.permissions(path)
    XCTAssertNotNil(original.acl)
    try await workspace.apply([.write(path: "notes.txt", content: "Edited")])
    XCTAssertEqual(try access.permissions(path), original)
    let changes = await workspace.changeSet()
    _ = try await workspace.undo(changes)
    XCTAssertEqual(try access.permissions(path), original)
  }

  func testIndividualFileCanBeReopenedAfterEditAndRecoveredAfterDeletion() async throws {
    let workspace = try service(file: true)
    try await workspace.apply([.write(path: "notes.txt", content: "Edited")])
    let selection = workspace.selection
    let reopened = try WorkspaceService(selection: selection, accessLevel: .readWrite, journalDirectory: journal)
    let text = try await reopened.readFile("notes.txt")
    XCTAssertEqual(text, "Edited")
    try await reopened.apply([.delete(path: "notes.txt")])
    let deleted = await reopened.changeSet()
    let recovery = try WorkspaceService(selection: selection, accessLevel: .readWrite, journalDirectory: journal)
    _ = try await recovery.undo(deleted)
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("notes.txt"), encoding: .utf8), "Edited")
  }

  func testCaseAliasesCannotCreateConflictingUndoEntries() async throws {
    let workspace = try service()
    do { try await workspace.apply([.write(path: "NOTES.txt", content: "alias")]); XCTFail() }
    catch { XCTAssertEqual(error as? FileModeError, .nameMismatch("notes.txt")) }
    let text = try await workspace.readFile("notes.txt")
    XCTAssertEqual(text, "original text\nneedle\n")
  }

  func testAmbiguousPatchAndInvalidLaterMutationLeaveAllFilesUntouched() async throws {
    let workspace = try service()
    do {
      try await workspace.apply([.write(path: "notes.txt", content: "valid first"),
        .patch(path: "notes.txt", old: "not present", new: "bad")])
      XCTFail()
    } catch {}
    let text = try await workspace.readFile("notes.txt")
    XCTAssertEqual(text, "original text\nneedle\n")
    XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
  }

  func testRevocationRejectsLateReadsAndWrites() async throws {
    let workspace = try service()
    await workspace.revoke()
    do { _ = try await workspace.readFile("notes.txt"); XCTFail() }
    catch { XCTAssertEqual(error as? FileModeError, .inactive) }
    do { try await workspace.apply([.write(path: "notes.txt", content: "late")]); XCTFail() }
    catch { XCTAssertEqual(error as? FileModeError, .inactive) }
  }

  func testQueryExcerptFindsLateTextWithBoundedUnicodeOffsets() async throws {
    let content = String(repeating: "🌿 Keep this line.\n", count: 4_000) + "Target: before\n"
    try Data(content.utf8).write(to: project.appendingPathComponent("notes.txt"))
    let workspace = try service()
    let excerpt = try await workspace.readExcerpt("notes.txt", query: "Target: before")
    XCTAssertTrue(excerpt["text"].string!.contains("Target: before"))
    XCTAssertLessThanOrEqual(excerpt["text"].string!.count, 2_000)
    XCTAssertEqual(excerpt["total_characters"].integer, content.count)
    XCTAssertEqual(excerpt["has_more"].bool, false)
    let offset = try XCTUnwrap(excerpt["offset"].integer)
    XCTAssertEqual(excerpt["text"].string, String(content.dropFirst(offset)))
    try await workspace.apply([.patch(path: "notes.txt", old: "Target: before", new: "Target: after")])
    try await workspace.verifyChanges()
    _ = try await workspace.undo(workspace.changeSet())
    XCTAssertEqual(try Data(contentsOf: project.appendingPathComponent("notes.txt")), Data(content.utf8))
  }

  func testFirstWriteRejectsConcurrentChangesSinceRead() async throws {
    for mutation in [WorkspaceMutation.write(path: "notes.txt", content: "new"),
      .patch(path: "notes.txt", old: "original", new: "new")] {
      let workspace = try service()
      try Data("original".utf8).write(to: project.appendingPathComponent("notes.txt"))
      _ = try await workspace.readFile("notes.txt")
      try Data("original plus user work".utf8).write(to: project.appendingPathComponent("notes.txt"))
      do { try await workspace.apply([mutation]); XCTFail("Do not overwrite a newer file") }
      catch { XCTAssertEqual(error as? FileModeError, .conflict) }
      let changes = await workspace.changeSet()
      XCTAssertEqual(changes.count, 0)
      XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("notes.txt"), encoding: .utf8), "original plus user work")
    }
  }

  func testReadAliasesCannotHideConcurrentChangesFromFirstWrite() async throws {
    for alias in ["./notes.txt", "NOTES.TXT"] {
      let workspace = try service()
      try Data("original".utf8).write(to: project.appendingPathComponent("notes.txt"))
      _ = try await workspace.readFile(alias)
      try Data("original plus user work".utf8).write(to: project.appendingPathComponent("notes.txt"))
      do { try await workspace.apply([.write(path: "notes.txt", content: "new")]); XCTFail() }
      catch { XCTAssertEqual(error as? FileModeError, .conflict) }
    }
  }

  func testVerificationDetectsExternalChangesWithoutRollingThemBack() async throws {
    let workspace = try service()
    try await workspace.apply([.write(path: "notes.txt", content: "agent edit")])
    try Data("newer user text".utf8).write(to: project.appendingPathComponent("notes.txt"))
    do { try await workspace.verifyChanges(); XCTFail("A journal alone cannot prove current contents") }
    catch { XCTAssertEqual(error as? FileModeError, .conflict) }
    let changes = await workspace.changeSet()
    do { _ = try await workspace.undo(changes); XCTFail("Undo must preserve concurrent user text") }
    catch { XCTAssertEqual(error as? FileModeError, .conflict) }
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("notes.txt"), encoding: .utf8), "newer user text")
    XCTAssertEqual(changes.changes.first?.before.data, Data("original text\nneedle\n".utf8))
  }

  func testPatchErrorsDistinguishMissingAndAmbiguousMatches() async throws {
    let workspace = try service()
    for (old, expected) in [("missing", FileModeError.patchNotFound), ("e", .patchAmbiguous)] {
      do { try await workspace.apply([.patch(path: "notes.txt", old: old, new: "x")]); XCTFail() }
      catch { XCTAssertEqual(error as? FileModeError, expected) }
    }
    let changes = await workspace.changeSet()
    XCTAssertEqual(changes.count, 0)
  }

  func testLocalPatchMustUseAnObservedExcerptInsteadOfGuessingUnseenText() async throws {
    let initial = String(repeating: "Unchanged line\n", count: 1_000) + "Status: before.\n"
    try Data(initial.utf8).write(to: project.appendingPathComponent("notes.txt"))
    let workspace = try service()
    _ = try await workspace.readExcerpt("notes.txt", limit: 500)
    do {
      try await workspace.apply([.patch(path: "notes.txt", old: "Status:", new: "Status: after.")], requireObservedPatch: true)
      XCTFail("A guessed match outside the excerpt must not run")
    } catch { XCTAssertEqual(error as? FileModeError, .patchUnobserved) }
    XCTAssertEqual(try Data(contentsOf: project.appendingPathComponent("notes.txt")), Data(initial.utf8))
    _ = try await workspace.readExcerpt("./notes.txt", query: "Status:")
    try await workspace.apply([.patch(path: "notes.txt", old: "Status: before.", new: "Status: after.")], requireObservedPatch: true)
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("notes.txt"), encoding: .utf8),
      initial.replacingOccurrences(of: "Status: before.", with: "Status: after."))
  }

  func testQuerySearchesTheWholeFileEvenAfterAnEarlierExcerptOffset() async throws {
    let workspace = try service()
    let excerpt = try await workspace.readExcerpt("notes.txt", offset: 20, query: "original")
    XCTAssertEqual(excerpt["text"].string, "original text\nneedle\n")
    let unfiltered = try await workspace.readExcerpt("notes.txt", query: "")
    XCTAssertEqual(unfiltered["text"], excerpt["text"])
    let missing = try await workspace.metadata("absent.txt")
    XCTAssertEqual(missing["exists"].bool, false)
  }

  func testSearchResultsAreObservedTextForLocalPatches() async throws {
    let workspace = try service()
    _ = try await workspace.searchFiles("original")
    try await workspace.apply([.patch(path: "notes.txt", old: "original text", new: "changed text")], requireObservedPatch: true)
    let text = try await workspace.readFile("notes.txt")
    XCTAssertEqual(text, "changed text\nneedle\n")
  }

  func testAppendKeepsProtectedWritePolicyAndFileSizeLimit() async throws {
    let workspace = try WorkspaceService(selection: .init(attachments: [.select(project)]), accessLevel: .readWrite,
      journalDirectory: journal, writePolicy: .local(cloudAvailability: { .available(modelID: "test") }, notice: { _ in }))
    try Data("let value = 1\n".utf8).write(to: project.appendingPathComponent("source.swift"))
    do { try await workspace.apply([.append(path: "source.swift", content: "let other = 2\n")]); XCTFail() }
    catch { XCTAssertEqual(error as? FileModeError, .protectedWriteRequiresCloud) }
    do {
      try await workspace.apply([.append(path: "notes.txt", content: String(repeating: "a", count: WorkspaceAccess.fileLimit))])
      XCTFail()
    } catch { XCTAssertEqual(error as? FileModeError, .tooLarge) }
    let changes = await workspace.changeSet()
    XCTAssertEqual(changes.count, 0)
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("source.swift"), encoding: .utf8), "let value = 1\n")
  }
}

@MainActor
private final class NoFilePicker: WorkspacePicking {
  func pick() async -> [URL]? { nil }
}

/// The records behind Review and Undo.
final class WorkspaceJournalTests: XCTestCase {
  private var root: URL!
  private var project: URL!
  private var journal: URL!
  private var store: WorkspaceJournalStore { WorkspaceJournalStore(directory: journal) }

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    project = root.appendingPathComponent("Project")
    journal = root.appendingPathComponent("Recovery")
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    try write("one", to: "a.txt")
    try write("two", to: "b.txt")
    try write("three", to: "c.txt")
  }

  override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

  private func write(_ text: String, to name: String) throws {
    try Data(text.utf8).write(to: project.appendingPathComponent(name))
  }

  private func read(_ name: String) -> String? { try? String(contentsOf: project.appendingPathComponent(name), encoding: .utf8) }

  private func service(_ selection: WorkspaceSelection? = nil, conversation: UUID? = nil, isTemporary: Bool = false) throws -> WorkspaceService {
    try WorkspaceService(selection: selection ?? WorkspaceSelection(attachments: [.select(project)]), accessLevel: .readWrite,
      journalDirectory: journal, conversationID: conversation, isTemporary: isTemporary)
  }

  /// Every kind of change in one task.
  private func changed() async throws -> WorkspaceChangeSet {
    let workspace = try service()
    try await workspace.apply([.write(path: "a.txt", content: "ONE"), .delete(path: "b.txt"),
      .move(from: "c.txt", to: "moved.txt"), .create(path: "new.txt", content: "new")])
    return await workspace.finish()
  }

  /// What's in the folder, besides its lock.
  private func records() throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: journal.path).filter { $0 != ".lock" }.sorted()
  }

  private func names(_ id: UUID) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: journal.appendingPathComponent(id.uuidString).path).sorted()
  }

  /// As versions before this one saved it: one JSON file, contents included.
  @discardableResult
  private func saveOld(_ set: WorkspaceChangeSet) throws -> URL {
    try store.delete(set.id)
    try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: true)
    let url = journal.appendingPathComponent(set.id.uuidString + ".json")
    try JSONEncoder().encode(set).write(to: url)
    return url
  }

  func testARecordComesBackWholeAndPrivate() async throws {
    let set = try await changed()
    XCTAssertEqual(try store.load(set.id), set)
    XCTAssertEqual(store.summaries().records, [set.summary])
    let folder = journal.appendingPathComponent(set.id.uuidString)
    for name in try names(set.id) {
      let mode = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)[.posixPermissions] as? Int
      XCTAssertEqual(mode, 0o600, name)
    }
    XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int, 0o700)
  }

  func testAnOldRecordIsRewrittenAndStillUndoes() async throws {
    let set = try await changed()
    let old = try saveOld(set)
    XCTAssertEqual(store.summaries().records, [set.summary], "Listed before it is rewritten too")
    _ = store.open()
    XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
    XCTAssertEqual(try store.load(set.id), set)
    _ = try await service(set.selection).undo(try store.load(set.id))
    XCTAssertEqual(["a.txt", "b.txt", "c.txt", "moved.txt", "new.txt"].map(read), ["one", "two", "three", nil, nil])
    XCTAssertTrue(store.summaries().records.isEmpty)
    XCTAssertEqual(try records(), [], "Undone, so nothing is kept")
  }

  func testUndoneOldRecordsGoAndUnreadableOnesStayAndAreCounted() async throws {
    var undone = try await changed()
    undone.isUndone = true
    let gone = try saveOld(undone)
    let broken = journal.appendingPathComponent(UUID().uuidString + ".json")
    try Data("{\"id\":".utf8).write(to: broken)
    let other = journal.appendingPathComponent("notes.json")
    try Data("mine".utf8).write(to: other)
    _ = store.open()
    XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path))
    XCTAssertEqual(try Data(contentsOf: broken), Data("{\"id\":".utf8))
    XCTAssertTrue(FileManager.default.fileExists(atPath: other.path), "Not one of its files")
    XCTAssertEqual(store.summaries().unreadable, 1)
    let files = await FileModeCoordinator(picker: NoFilePicker(), journalDirectory: journal)
    await files.loadChanges()
    let unreadable = await files.unreadableChanges
    XCTAssertEqual(unreadable, 1)
  }

  /// A crash can stop the rewrite after any step.
  func testAnInterruptedRewriteLosesNothing() async throws {
    let set = try await changed()
    // While the new form was being written.
    let old = try saveOld(set)
    let half = journal.appendingPathComponent(set.id.uuidString + ".tmp/" + set.id.uuidString)
    try FileManager.default.createDirectory(at: half, withIntermediateDirectories: true)
    try Data("half".utf8).write(to: half.appendingPathComponent("index.json"))
    XCTAssertEqual(store.summaries().records.map(\.id), [set.id])
    _ = store.open()
    XCTAssertEqual(try store.load(set.id), set)
    XCTAssertEqual(try records(), [set.id.uuidString])
    // Before the old form was deleted.
    try JSONEncoder().encode(set).write(to: old)
    XCTAssertEqual(store.summaries().records.map(\.id), [set.id], "Listed once")
    _ = store.open()
    XCTAssertEqual(try records(), [set.id.uuidString])
    XCTAssertEqual(try store.load(set.id), set)
  }

  /// An older Enigma, still open when this one rewrote its record, then saved the rest of its task.
  func testAnOldRecordBesideANewOneIsTheNewerOfTheTwo() async throws {
    let set = try await changed()
    var stored: Set<String> = []
    let start = WorkspaceChangeSet(id: set.id, selection: set.selection, changes: Array(set.changes.prefix(1)),
                                   conversationID: set.conversationID, createdAt: set.createdAt)
    try store.delete(set.id)
    try store.save(start, finished: true, stored: &stored)
    try JSONEncoder().encode(set).write(to: journal.appendingPathComponent(set.id.uuidString + ".json"))
    _ = store.open()
    XCTAssertEqual(try store.load(set.id), set)
    XCTAssertEqual(try records(), [set.id.uuidString])
    // A damaged new form is replaced too.
    try JSONEncoder().encode(set).write(to: journal.appendingPathComponent(set.id.uuidString + ".json"))
    try Data().write(to: journal.appendingPathComponent(set.id.uuidString + "/index.json"))
    _ = store.open()
    XCTAssertEqual(try store.load(set.id), set)
    // Undone in the older copy, so nothing is left to undo.
    var undone = set
    undone.isUndone = true
    try JSONEncoder().encode(undone).write(to: journal.appendingPathComponent(set.id.uuidString + ".json"))
    _ = store.open()
    XCTAssertEqual(try records(), [])
  }

  func testATasksNextSaveBringsBackARecordAnotherCopyDeleted() async throws {
    let workspace = try service()
    try await workspace.apply([.write(path: "a.txt", content: "ONE")])
    let id = await workspace.changeSet().id
    try store.delete(id)
    try await workspace.apply([.write(path: "b.txt", content: "TWO")])
    let set = await workspace.finish()
    XCTAssertEqual(try store.load(id), set)
    _ = try await service(set.selection).undo(try store.load(id))
    XCTAssertEqual(["a.txt", "b.txt"].map(read), ["one", "two"])
  }

  func testChangesThatCancelOutLeaveNoCopies() async throws {
    let workspace = try service(conversation: UUID(), isTemporary: true)
    try await workspace.apply([.write(path: "a.txt", content: "ONE")])
    try await workspace.apply([.write(path: "a.txt", content: "one")])
    XCTAssertEqual(try records().count, 1)
    let set = await workspace.finish()
    XCTAssertEqual(set.count, 0)
    XCTAssertEqual(try records(), [])
  }

  /// Two copies of Enigma opened together both used to rewrite, and each deleted what the other had moved.
  func testCopiesOpenedTogetherLoseNoOldRecords() async throws {
    let set = try await changed()
    try store.delete(set.id)
    var ids: Set<UUID> = []
    for _ in 0..<12 {
      let copy = WorkspaceChangeSet(id: UUID(), selection: set.selection, changes: set.changes, conversationID: nil, createdAt: Date())
      ids.insert(copy.id)
      try saveOld(copy)
    }
    let store = store
    let locks = await withTaskGroup(of: WorkspaceJournalLock?.self) { group in
      for _ in 0..<4 { group.addTask { store.open() } }
      return await group.reduce(into: []) { $0.append($1) }
    }
    XCTAssertEqual(locks.compactMap(\.self).count, 4)
    XCTAssertEqual(Set(store.summaries().records.map(\.id)), ids)
    XCTAssertEqual(try records(), ids.map(\.uuidString).sorted())
    for id in ids { XCTAssertEqual(try store.load(id).changes, set.changes) }
  }

  func testAnotherCopyLeavesAnOpenOnesTemporaryRecords() async throws {
    let lock = try XCTUnwrap(store.open())
    let workspace = try service(conversation: UUID(), isTemporary: true)
    try await workspace.apply([.write(path: "a.txt", content: "ONE")])
    let id = await workspace.finish().id
    _ = store.open()
    XCTAssertTrue(store.exists(id), "Its chat is still open in the first copy")
    withExtendedLifetime(lock) {}
  }

  func testAFolderWithoutAnIndexIsNoRecordAndGoesOnceItIsOld() async throws {
    let set = try await changed()
    let folder = journal.appendingPathComponent(set.id.uuidString)
    try FileManager.default.removeItem(at: folder.appendingPathComponent("index.json"))
    XCTAssertTrue(store.summaries().records.isEmpty)
    XCTAssertEqual(store.summaries().unreadable, 0)
    _ = store.open()
    XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), "A task may be saving it")
    _ = store.open(now: Date(timeIntervalSinceNow: 7_200))
    XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
  }

  func testDamagedContentsAreNeverRestored() async throws {
    let set = try await changed()
    let name = try XCTUnwrap(names(set.id).first { $0 != "index.json" })
    try Data("damaged".utf8).write(to: journal.appendingPathComponent(set.id.uuidString + "/" + name))
    XCTAssertThrowsError(try store.load(set.id))
    XCTAssertEqual(store.summaries().records.count, 1, "Listing opens no contents")
    let files = await FileModeCoordinator(picker: NoFilePicker(), journalDirectory: journal)
    await files.loadChanges()
    await files.undo(set.summary)
    let error = await files.error
    XCTAssertNotNil(error)
    XCTAssertEqual(read("a.txt"), "ONE")
  }

  /// Every write used to save every file's contents again.
  func testALaterEditWritesOnlyItsOwnContents() async throws {
    let workspace = try service()
    try await workspace.apply([.write(path: "a.txt", content: "first")])
    let id = await workspace.changeSet().id
    let folder = journal.appendingPathComponent(id.uuidString)
    func numbers() throws -> [String: Int] {
      try Dictionary(uniqueKeysWithValues: names(id).filter { $0 != "index.json" }.map {
        ($0, try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent($0).path)[.systemFileNumber] as? Int ?? 0)
      })
    }
    let before = try numbers()
    try await workspace.apply([.write(path: "b.txt", content: "second")])
    let after = try numbers()
    XCTAssertEqual(after.filter { before[$0.key] != nil }, before, "Files already saved aren't written again")
    XCTAssertGreaterThan(after.count, before.count)
    for number in 1...8 { try await workspace.apply([.write(path: "b.txt", content: "version \(number)")]) }
    let last = try names(id).count
    XCTAssertLessThanOrEqual(last, after.count + 1, "Contents no longer needed go")
    let set = await workspace.changeSet()
    XCTAssertEqual(try store.load(id), set)
  }

  func testFilesEnigmaMadeAreKnownFromEarlierRecordsInEitherForm() async throws {
    let set = try await changed()
    let path = try XCTUnwrap(set.changes.first { $0.path == "new.txt" }?.absolutePath)
    let expected = [path: Set([WorkspaceChange.hash(Data("new".utf8))])]
    XCTAssertEqual(store.origins().filter { $0.key == path }, expected)
    try saveOld(set)
    XCTAssertEqual(store.origins().filter { $0.key == path }, expected)
  }

  // MARK: Temporary chats

  @MainActor
  private func coordinator() async throws -> FileModeCoordinator {
    let files = FileModeCoordinator(picker: ProjectPicker(url: project), journalDirectory: journal)
    await files.loadChanges()
    return files
  }

  @MainActor
  func testATemporaryChatsRecordGoesWithIt() async throws {
    let files = try await coordinator()
    let chat = UUID()
    files.conversationID = chat
    await files.activate(from: .menu)
    var tools = try files.begin(access: .readWrite, isTemporary: true)
    try await tools.workspace.apply([.write(path: "a.txt", content: "ONE")])
    await files.finish(workspace: tools.workspace)
    XCTAssertEqual(files.changes.count, 1, "It can be undone while the chat is open")
    files.discardChanges(inTemporaryChat: chat)
    XCTAssertTrue(files.changes.isEmpty)
    XCTAssertEqual(try records(), [])
    // A task that ends after its chat is gone.
    tools = try files.begin(access: .readWrite, isTemporary: true)
    try await tools.workspace.apply([.write(path: "a.txt", content: "one more")])
    await files.finish(workspace: tools.workspace)
    XCTAssertTrue(files.changes.isEmpty)
    XCTAssertEqual(try records(), [])
    XCTAssertEqual(read("a.txt"), "one more", "The person's own files stay as they are")
  }

  @MainActor
  func testATemporaryChatThatIsKeptKeepsItsRecord() async throws {
    let files = try await coordinator()
    let chat = UUID()
    files.conversationID = chat
    await files.activate(from: .menu)
    let first = try files.begin(access: .readWrite, isTemporary: true)
    try await first.workspace.apply([.write(path: "a.txt", content: "ONE")])
    await files.finish(workspace: first.workspace)
    // Kept while its second task is still running.
    let second = try files.begin(access: .readWrite, isTemporary: true)
    try await second.workspace.apply([.write(path: "b.txt", content: "TWO")])
    files.keepChanges(ofTemporaryChat: chat)
    await files.finish(workspace: second.workspace)
    files.discardChanges(inTemporaryChat: chat)
    XCTAssertEqual(store.summaries().records.map(\.isTemporary), [false, false], "So the next launch keeps them")
    XCTAssertEqual(files.changes.count, 2)
  }

  @MainActor
  func testAKeptChatsRecordThatCouldntBeMarkedIsMarkedBeforeQuitting() async throws {
    let files = try await coordinator()
    let chat = UUID()
    files.conversationID = chat
    await files.activate(from: .menu)
    let tools = try files.begin(access: .readWrite, isTemporary: true)
    try await tools.workspace.apply([.write(path: "a.txt", content: "ONE")])
    await files.finish(workspace: tools.workspace)
    let folder = journal.appendingPathComponent(try XCTUnwrap(files.changes.first).id.uuidString)
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
    files.keepChanges(ofTemporaryChat: chat)
    XCTAssertEqual(store.summaries().records.map(\.isTemporary), [true], "It couldn't be written")
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    files.saveBeforeQuit()
    XCTAssertEqual(store.summaries().records.map(\.isTemporary), [false])
  }

  /// The list can still be loading when the first task starts.
  @MainActor
  func testLoadingTheListLeavesOutTheTaskThatIsRunning() async throws {
    let files = FileModeCoordinator(picker: ProjectPicker(url: project), journalDirectory: journal)
    try files.attach([project])
    let tools = try files.begin(access: .readWrite)
    try await tools.workspace.apply([.write(path: "a.txt", content: "ONE")])
    await files.loadChanges()
    XCTAssertTrue(files.changes.isEmpty)
    try await tools.workspace.apply([.write(path: "a.txt", content: "one")])
    await files.finish(workspace: tools.workspace)
    XCTAssertTrue(files.changes.isEmpty, "Nothing changed in the end")
  }

  @MainActor
  func testDeletingSavedCopiesLeavesTheFiles() async throws {
    let workspace = try service()
    try await workspace.apply([.write(path: "a.txt", content: "ONE")])
    let set = await workspace.finish()
    let files = try await coordinator()
    await files.deleteRecords([set.id])
    XCTAssertTrue(files.changes.isEmpty)
    XCTAssertNil(files.error)
    XCTAssertEqual(try records(), [])
    XCTAssertEqual(read("a.txt"), "ONE")
  }

  func testATemporaryChatsRecordGoesAtTheNextLaunchUnlessItsTaskWasCutShort() async throws {
    let done = try service(conversation: UUID(), isTemporary: true)
    try await done.apply([.write(path: "a.txt", content: "ONE")])
    let finished = await done.finish().id
    let cut = try service(conversation: UUID(), isTemporary: true)
    try await cut.apply([.write(path: "b.txt", content: "TWO")])
    let unfinished = await cut.changeSet().id
    _ = store.open()
    XCTAssertFalse(store.exists(finished))
    XCTAssertTrue(store.exists(unfinished), "Its files may be half changed")
  }

  /// The tidying runs in the background, so on a busy Mac a task can finish before it does.
  func testATemporaryChatsRecordMadeSinceLaunchIsNotTidiedAway() async throws {
    let launch = Date()
    let task = try service(conversation: UUID(), isTemporary: true)
    try await task.apply([.write(path: "a.txt", content: "ONE")])
    let id = await task.finish().id
    _ = store.open(now: launch)
    XCTAssertTrue(store.exists(id), "Its chat is still open")
    _ = store.open()
    XCTAssertFalse(store.exists(id), "The next launch")
  }

  // MARK: Review

  @MainActor
  func testAFailedUndoNamesTheWayToTheOriginalWhichIsExact() async throws {
    let workspace = try service()
    try await workspace.apply([.write(path: "a.txt", content: "ONE")])
    let set = await workspace.finish()
    let files = try await coordinator()
    try write("newer", to: "a.txt")
    await files.undo(set.summary)
    XCTAssertEqual(read("a.txt"), "newer")
    XCTAssertTrue(files.error?.contains("Save Original…") == true, files.error ?? "none")
    try FileManager.default.moveItem(at: project, to: root.appendingPathComponent("Renamed"))
    await files.undo(set.summary)
    XCTAssertTrue(files.error?.contains("Save Original…") == true, files.error ?? "none")
    try FileManager.default.removeItem(at: root.appendingPathComponent("Renamed"))
    await files.undo(set.summary)
    XCTAssertTrue(files.error?.contains("Save Original…") == true, files.error ?? "none")
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    let copy = root.appendingPathComponent("copy.txt")
    let loaded = await files.load(set.id)
    try XCTUnwrap(loaded?.changes.first { $0.path == "a.txt" }).saveOriginal(to: copy)
    XCTAssertEqual(try Data(contentsOf: copy), Data("one".utf8))
    XCTAssertEqual(files.changes.count, 1)
  }

  func testReviewShowsTheLinesThatChangedWhereverTheyAre() {
    let old = (1...6_000).map { "line \($0)" }
    var new = old
    new[4_999] = "changed"
    let diff = FileLineDiff(from: old.joined(separator: "\n"), to: new.joined(separator: "\n"))
    XCTAssertEqual(diff.hunks.count, 1)
    XCTAssertFalse(diff.isShortened)
    XCTAssertEqual(diff.hunks[0].map(\.number), [4_997, 4_998, 4_999, 5_000, 5_000, 5_001, 5_002, 5_003])
    XCTAssertEqual(diff.hunks[0].filter { $0.kind == .removed }.map(\.text), ["line 5000"])
    XCTAssertEqual(diff.hunks[0].filter { $0.kind == .added }.map(\.text), ["changed"])
  }

  func testNearbyChangesShareARunAndFarOnesDoNot() {
    let old = (1...60).map { "line \($0)" }
    var new = old
    new[9] = "ten"
    new[14] = "fifteen"
    new.insert("added", at: 50)
    let diff = FileLineDiff(from: old.joined(separator: "\n"), to: new.joined(separator: "\n"))
    XCTAssertEqual(diff.hunks.count, 2)
    let ids = diff.hunks.flatMap { $0.map(\.id) }
    XCTAssertEqual(Set(ids).count, ids.count)
    XCTAssertEqual(diff.hunks[1].map(\.text), ["line 48", "line 49", "line 50", "added", "line 51", "line 52", "line 53"])
  }

  func testLineEndingsAloneAreNotChangedLinesAndLongTextsAreShortened() {
    XCTAssertTrue(FileLineDiff(from: "a\r\nb\r\n", to: "a\nb\n").hunks.isEmpty)
    XCTAssertEqual(FileLineDiff(from: "a\r\nb", to: "a\nc").hunks.first?.map(\.kind), [.same, .removed, .added])
    let long = FileLineDiff(from: "", to: (1...1_000).map { "\($0)" }.joined(separator: "\n"))
    XCTAssertTrue(long.isShortened)
    XCTAssertEqual(long.hunks.joined().count, FileLineDiff.lineLimit)
    let wide = FileLineDiff(from: "a", to: String(repeating: "x", count: 5_000))
    XCTAssertTrue(wide.isShortened)
    XCTAssertEqual(wide.hunks.first?.last?.text.count, FileLineDiff.characterLimit)
    let many = FileLineDiff(from: (1...3_000).map { "old \($0)" }.joined(separator: "\n"), to: (1...3_000).map { "new \($0)" }.joined(separator: "\n"))
    XCTAssertEqual(many.hunks.count, 1)
    XCTAssertTrue(many.isShortened)
    for kind in [FileLineDiff.Line.Kind.removed, .added] {
      XCTAssertEqual(many.hunks[0].filter { $0.kind == kind }.count, FileLineDiff.lineLimit / 2, "Some of each")
    }
  }

  func testFarApartChangesInALongFileShowOnlyThemselves() {
    let old = (1...5_000).map { $0 % 7 == 0 ? "" : "line \($0)" }
    var new = old
    new[4] = "early"
    new[4_899] = "late"
    let diff = FileLineDiff(from: old.joined(separator: "\n"), to: new.joined(separator: "\n"))
    XCTAssertEqual(diff.hunks.count, 2)
    XCTAssertFalse(diff.isShortened)
    XCTAssertEqual(diff.hunks.joined().filter { $0.kind == .added }.map(\.text), ["early", "late"])
    XCTAssertEqual(diff.hunks.joined().filter { $0.kind == .removed }.map(\.number), [5, 4_900])
    // Moved to the other end: nothing in between is shown as changed.
    var moved = old
    moved.append(moved.removeFirst())
    let move = FileLineDiff(from: old.joined(separator: "\n"), to: moved.joined(separator: "\n"))
    XCTAssertEqual(move.hunks.joined().filter { $0.kind != .same }.map(\.text), ["line 1", "line 1"])
  }

  /// Every changed line, put back together, gives the other text.
  func testTheComparisonIsExact() {
    // The same texts every run. (SplitMix64)
    struct Seeded: RandomNumberGenerator {
      var state: UInt64
      mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
      }
    }
    var random = Seeded(state: 12)
    // Over 1,000 lines it first matches the lines that appear once.
    for (size, words, odds) in [(12, 20, 6), (60, 20, 6), (130, 20, 6), (1_500, 3_000, 100), (2_500, 800, 200)] {
      for _ in 0..<40 {
        let old = (0..<size).map { _ in "\(Int.random(in: 0..<words, using: &random))" }
        let new = old.filter { _ in Int.random(in: 0..<odds, using: &random) > 0 }.flatMap { Int.random(in: 0..<odds, using: &random) > 0 ? [$0] : [$0, "new"] }
        let diff = FileLineDiff(from: old.joined(separator: "\n"), to: new.joined(separator: "\n")), lines = diff.hunks.joined()
        XCTAssertFalse(diff.isShortened, "All of it is compared")
        let removed = Dictionary(uniqueKeysWithValues: lines.filter { $0.kind == .removed }.map { ($0.number, $0.text) })
        let added = Dictionary(uniqueKeysWithValues: lines.filter { $0.kind == .added }.map { ($0.number, $0.text) })
        XCTAssertTrue(removed.allSatisfy { old[$0.key - 1] == $0.value } && added.allSatisfy { new[$0.key - 1] == $0.value })
        XCTAssertEqual(old.enumerated().filter { removed[$0.offset + 1] == nil }.map(\.element),
                       new.enumerated().filter { added[$0.offset + 1] == nil }.map(\.element))
      }
    }
  }

  func testAChangeFarAlongALongLineIsShown() {
    let start = String(repeating: "word ", count: 1_000)
    let diff = FileLineDiff(from: start + "old end", to: start + "new end")
    XCTAssertTrue(diff.isShortened)
    XCTAssertEqual(diff.hunks.joined().map { String($0.text.suffix(7)) }, ["old end", "new end"])
    let two = FileLineDiff(from: start + "old one\n" + start + "old two", to: start + "new one\n" + start + "new two")
    XCTAssertEqual(two.hunks.joined().map { String($0.text.suffix(7)) }, ["old one", "old two", "new one", "new two"])
  }
}

@MainActor
private final class ProjectPicker: WorkspacePicking {
  let url: URL
  init(url: URL) { self.url = url }
  func pick() async -> [URL]? { [url] }
}
