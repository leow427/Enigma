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
      XCTAssertEqual(WorkspaceService.savedChanges(in: journalRoot).count, 1, "Snapshot must exist before any write")
    })
    try await workspace.apply([.patch(path: "notes.txt", old: "original", new: "changed"),
      .delete(path: "delete.txt"), .create(path: "new.txt", content: "new"), .move(from: "move.txt", to: "moved.txt")])
    let changes = await workspace.changeSet()
    XCTAssertEqual(changes.count, 5)
    XCTAssertEqual(WorkspaceService.savedChanges(in: journal).first, changes)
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
    let snapshot = await workspace.snapshotURL
    let saved = try JSONDecoder().decode(WorkspaceChangeSet.self, from: Data(contentsOf: snapshot))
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
    for record in records {
      let url = journal.appendingPathComponent(record.id.uuidString + ".json")
      try JSONEncoder().encode(record).write(to: url)
      if record.createdAt == nil {
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2 * 86_400)], ofItemAtPath: url.path)
      }
    }
    let saved = WorkspaceService.savedChanges(in: journal)
    XCTAssertEqual(saved.map(\.id), records.reversed().map(\.id))
    XCTAssertEqual(saved[0].menuTitle, "Project · 1 file")
    XCTAssertNotNil(saved[0].menuDetail)
    let newest = await FileModeCoordinator(picker: NoFilePicker(), journalDirectory: journal).changes.first?.id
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
