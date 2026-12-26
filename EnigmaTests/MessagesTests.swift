import SQLite3
import XCTest
@testable import Enigma

/// A small chat.db with the tables and columns Enigma reads. Never the user's database.
struct MessagesFixture {
  static let start = Date(timeIntervalSince1970: 1_790_000_000) // 2026-09-21 14:13:20 UTC
  static let alice = "+15551230001", bob = "bob@example.com", carol = "+15551230003"
  static let aliceChat = "iMessage;-;+15551230001", groupChat = "any;+;chat123", carolChat = "SMS;-;+15551230003"

  let url: URL

  init(directory: URL) throws {
    url = directory.appendingPathComponent("chat.db")
    var db: OpaquePointer?
    guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw MessagesError.databaseMissing }
    defer { sqlite3_close(db) }
    func run(_ sql: String) throws {
      guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
        throw MessagesError.databaseUnreadable(String(cString: sqlite3_errmsg(db)))
      }
    }
    try run("""
      PRAGMA journal_mode = WAL;
      CREATE TABLE handle (ROWID INTEGER PRIMARY KEY, id TEXT, service TEXT);
      CREATE TABLE chat (ROWID INTEGER PRIMARY KEY, guid TEXT UNIQUE NOT NULL, chat_identifier TEXT, display_name TEXT, service_name TEXT, style INTEGER);
      CREATE TABLE chat_handle_join (chat_id INTEGER, handle_id INTEGER);
      CREATE TABLE message (ROWID INTEGER PRIMARY KEY, guid TEXT, text TEXT, attributedBody BLOB, handle_id INTEGER,
        date INTEGER, is_from_me INTEGER, cache_has_attachments INTEGER DEFAULT 0,
        associated_message_type INTEGER DEFAULT 0, item_type INTEGER DEFAULT 0, error INTEGER DEFAULT 0, is_sent INTEGER DEFAULT 0);
      CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER, message_date INTEGER);
      CREATE INDEX message_idx_date ON message(date);
      CREATE INDEX chat_message_join_idx_message_date_id_chat_id ON chat_message_join(chat_id, message_date, message_id);
      INSERT INTO handle VALUES (1, '\(Self.alice)', 'iMessage'), (2, '\(Self.bob)', 'iMessage'), (3, '\(Self.carol)', 'SMS');
      INSERT INTO chat VALUES (1, '\(Self.aliceChat)', '\(Self.alice)', '', 'iMessage', 45),
        (2, '\(Self.groupChat)', 'chat123', 'Weekend Trip', 'iMessage', 43),
        (3, '\(Self.carolChat)', '\(Self.carol)', NULL, 'SMS', 45);
      INSERT INTO chat_handle_join VALUES (1, 1), (2, 1), (2, 2), (2, 3), (3, 3);
      """)
    // Text-only, attributedBody-only, a tapback, a group event, and an attachment.
    let rows: [(id: Int, chat: Int, text: String?, body: String?, handle: Int, offset: Double, fromMe: Bool, type: Int, item: Int, attachment: Bool)] = [
      (1, 1, "Are we still on for dinner?", nil, 1, 0, false, 0, 0, false),
      (2, 1, nil, "Yes! 7pm at Café Luna", 0, 60, true, 0, 0, false),
      (3, 1, "Loved “Yes! 7pm at Café Luna”", nil, 1, 120, false, 2000, 0, false),
      (4, 2, "Who's bringing the tent?", nil, 2, 300, false, 0, 0, false),
      (5, 2, "I'll bring it", nil, 0, 360, true, 0, 0, false),
      (6, 2, nil, "Bringing snacks 🍿\u{FFFC}", 3, 420, false, 0, 0, true),
      (7, 2, nil, nil, 2, 500, false, 0, 1, false),
      (8, 3, "Package delivered", nil, 3, -86_400, false, 0, 0, false),
    ]
    for row in rows {
      var statement: OpaquePointer?
      sqlite3_prepare_v2(db, """
        INSERT INTO message (ROWID, guid, text, attributedBody, handle_id, date, is_from_me, cache_has_attachments,
          associated_message_type, item_type, is_sent) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """, -1, &statement, nil)
      let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
      let date = AppleMessageDate.nanoseconds(Self.start.addingTimeInterval(row.offset))
      sqlite3_bind_int64(statement, 1, Int64(row.id))
      sqlite3_bind_text(statement, 2, "guid-\(row.id)", -1, transient)
      if let text = row.text { sqlite3_bind_text(statement, 3, text, -1, transient) } else { sqlite3_bind_null(statement, 3) }
      if let body = row.body {
        let data = MessagesFixture.attributedBody(body)
        _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 4, $0.baseAddress, Int32(data.count), transient) }
      } else { sqlite3_bind_null(statement, 4) }
      sqlite3_bind_int64(statement, 5, Int64(row.handle))
      sqlite3_bind_int64(statement, 6, date)
      sqlite3_bind_int64(statement, 7, row.fromMe ? 1 : 0)
      sqlite3_bind_int64(statement, 8, row.attachment ? 1 : 0)
      sqlite3_bind_int64(statement, 9, Int64(row.type))
      sqlite3_bind_int64(statement, 10, Int64(row.item))
      sqlite3_bind_int64(statement, 11, row.fromMe ? 1 : 0)
      guard sqlite3_step(statement) == SQLITE_DONE else { throw MessagesError.databaseUnreadable("insert") }
      sqlite3_finalize(statement)
      try run("INSERT INTO chat_message_join VALUES (\(row.chat), \(row.id), \(date))")
    }
  }

  /// Writes to a fixture database the way Messages would.
  static func execute(_ sql: String, at url: URL) {
    var db: OpaquePointer?
    sqlite3_open(url.path, &db)
    defer { sqlite3_close(db) }
    XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
  }

  /// The archive Messages writes: an NSAttributedString in typedstream format.
  static func attributedBody(_ text: String) -> Data {
    NSArchiver.archivedData(withRootObject: NSAttributedString(string: text,
      attributes: [NSAttributedString.Key("__kIMMessagePartAttributeName"): 0]))
  }
}

struct FixtureContacts: MessagesContactDirectory {
  var access: MessagesContactsAccess = .granted
  var isUnreadable = false
  var list = [
    MessagesContact(name: "Alice Smith", phones: ["(555) 123-0001"], emails: []),
    MessagesContact(name: "Bob Jones", phones: [], emails: ["Bob@Example.com"]),
  ]
  func requestAccess() async -> MessagesContactsAccess { access }
  func contacts() async throws -> [MessagesContact] {
    if isUnreadable { throw CocoaError(.fileReadUnknown) }
    return list
  }
}

/// Records osascript invocations instead of running them.
final class RecordingRunner: @unchecked Sendable {
  private let lock = NSLock()
  private var calls: [(arguments: [String], script: String)] = []
  var result = ProcessOutput(status: 0, output: "sent\n", error: "")
  /// Runs once the send is recorded, before it returns, as Messages taking its time does.
  var whileSending: (@Sendable () async -> Void)?

  var invocations: [(arguments: [String], script: String)] { lock.withLock { calls } }

  /// What each send was for, read as the script reads it: its kind, recipient and text.
  var sends: [[String]] { invocations.map { Self.parts($0, $1) } }

  static func parts(_ arguments: [String], _ input: String) -> [String] {
    let bytes = Array(input.utf8), size = Int(arguments[3]) ?? 0
    return [arguments[2], String(decoding: bytes.prefix(size), as: UTF8.self), String(decoding: bytes.dropFirst(size), as: UTF8.self)]
  }

  var run: MessagesSender.Runner {
    { [self] executable, arguments, input in
      XCTAssertEqual(executable.path, "/usr/bin/osascript")
      lock.withLock { calls.append((arguments, input)) }
      await whileSending?()
      return lock.withLock { result }
    }
  }
}

final class AppleMessageDateTests: XCTestCase {
  func testConvertsNanosecondsAndLegacySecondsFromAppleEpoch() throws {
    // 2026-09-21 14:13:20 UTC is 811,692,800 seconds after 2001-01-01.
    let date = Date(timeIntervalSince1970: 1_790_000_000)
    XCTAssertEqual(AppleMessageDate.date(811_692_800_000_000_000), date)
    XCTAssertEqual(AppleMessageDate.date(811_692_800), date)
    XCTAssertEqual(AppleMessageDate.nanoseconds(date), 811_692_800_000_000_000)
    XCTAssertEqual(AppleMessageDate.date(AppleMessageDate.nanoseconds(date)), date)
    XCTAssertNil(AppleMessageDate.date(0))
    XCTAssertEqual(AppleMessageDate.date(1), Date(timeIntervalSinceReferenceDate: 1))
  }

  func testFormatsLocalISO8601WithOffset() throws {
    let date = Date(timeIntervalSince1970: 1_790_000_000)
    XCTAssertEqual(AppleMessageDate.string(date, timeZone: try XCTUnwrap(TimeZone(identifier: "UTC"))), "2026-09-21T14:13:20Z")
    XCTAssertEqual(AppleMessageDate.string(date, timeZone: try XCTUnwrap(TimeZone(identifier: "America/New_York"))),
      "2026-09-21T10:13:20-04:00")
  }
}

final class AttributedBodyDecoderTests: XCTestCase {
  func testDecodesTypedstreamWrittenByFoundation() {
    for text in ["Hello", "Yes! 7pm at Café Luna 👋", String(repeating: "long ", count: 40), String(repeating: "é", count: 40_000)] {
      XCTAssertEqual(AttributedBodyDecoder.text(from: MessagesFixture.attributedBody(text)), text)
    }
    let mutable = NSMutableAttributedString(string: "Mutable body")
    XCTAssertEqual(AttributedBodyDecoder.text(from: NSArchiver.archivedData(withRootObject: mutable)), "Mutable body")
  }

  func testRejectsMalformedAndTruncatedArchives() {
    let valid = MessagesFixture.attributedBody("Hello there")
    XCTAssertNil(AttributedBodyDecoder.text(from: Data()))
    XCTAssertNil(AttributedBodyDecoder.text(from: Data("not an archive".utf8)))
    let textStart = valid.range(of: Data("Hello".utf8))!.lowerBound
    XCTAssertNil(AttributedBodyDecoder.text(from: valid.prefix(upTo: textStart + 4)), "A body cut inside its text")
    var oversized = valid
    let plus = oversized.firstIndex(of: 0x2B)!
    oversized[plus + 1] = 0x82
    XCTAssertNil(AttributedBodyDecoder.text(from: oversized))
    let streamtyped = Data([0x04, 0x0B]) + Data("streamtyped".utf8)
    XCTAssertNil(AttributedBodyDecoder.text(from: streamtyped + Data("NSString".utf8)))
  }
}

final class MessagesDatabaseTests: XCTestCase {
  private var root: URL!
  private var database: MessagesDatabase!

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent("MessagesDatabaseTests-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    database = MessagesDatabase(url: try MessagesFixture(directory: root).url)
  }

  override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

  func testConversationsUseLatestRealMessageAndIncludeGroupParticipants() throws {
    let conversations = try database.conversations(limit: 10)
    XCTAssertEqual(conversations.map(\.chat.guid), [MessagesFixture.groupChat, MessagesFixture.aliceChat, MessagesFixture.carolChat])
    let group = conversations[0]
    XCTAssertTrue(group.chat.isGroup)
    XCTAssertEqual(group.chat.displayName, "Weekend Trip")
    XCTAssertEqual(group.chat.handles, [MessagesFixture.alice, MessagesFixture.bob, MessagesFixture.carol])
    // The group-event row is skipped; the attachment marker is removed.
    XCTAssertEqual(group.lastMessage.text, "Bringing snacks 🍿")
    XCTAssertTrue(group.lastMessage.hasAttachments)
    XCTAssertEqual(group.lastMessage.handle, MessagesFixture.carol)
    // Tapbacks never become previews; attributedBody-only text is decoded.
    XCTAssertEqual(conversations[1].lastMessage.text, "Yes! 7pm at Café Luna")
    XCTAssertTrue(conversations[1].lastMessage.isFromMe)
    XCTAssertNil(conversations[1].lastMessage.handle)
    XCTAssertNil(conversations[1].chat.displayName, "An empty display name is not a name")
    XCTAssertEqual(conversations[1].lastMessage.date, MessagesFixture.start.addingTimeInterval(60))
    XCTAssertEqual(try database.conversations(limit: 1, oldestFirst: true).map(\.chat.guid), [MessagesFixture.carolChat])
  }

  func testMessagesPageBackwardAndShowReactions() throws {
    let latest = try database.messages(chatGUID: MessagesFixture.groupChat, limit: 2)
    XCTAssertEqual(latest.map(\.rowID), [5, 6])
    let earlier = try database.messages(chatGUID: MessagesFixture.groupChat, limit: 2, beforeMessageID: latest[0].rowID)
    XCTAssertEqual(earlier.map(\.rowID), [4])
    let direct = try database.messages(chatGUID: MessagesFixture.aliceChat, limit: 10)
    XCTAssertEqual(direct.map(\.rowID), [1, 2, 3])
    XCTAssertEqual(direct[2].reaction, "loved a message")
    XCTAssertThrowsError(try database.messages(chatGUID: "missing", limit: 5)) {
      XCTAssertEqual($0 as? MessagesError, .chatNotFound)
    }
  }

  func testSearchIsCaseAndDiacriticInsensitiveWithContext() throws {
    let cafe = try database.search("CAFE luna", limit: 5)
    XCTAssertTrue(cafe.searchedAll)
    XCTAssertEqual(cafe.hits.map(\.match.rowID), [2])
    XCTAssertEqual(cafe.hits[0].before.map(\.rowID), [1])
    XCTAssertEqual(cafe.hits[0].after, [], "Reactions are not context")
    let tent = try database.search("tent", limit: 5)
    XCTAssertEqual(tent.hits.first?.after.map(\.rowID), [5, 6])
    XCTAssertEqual(try database.search("snacks", limit: 5).hits.first?.match.chatGUID, MessagesFixture.groupChat)
    XCTAssertEqual(try database.search("nothing like this", limit: 5).hits, [])
    let limited = try database.search("delivered", limit: 5, scanLimit: 2)
    XCTAssertEqual(limited.hits, [])
    XCTAssertFalse(limited.searchedAll, "A capped scan must say it did not search everything")
    XCTAssertThrowsError(try database.search("  ", limit: 5))
    let some = try database.search("i", limit: 1)
    XCTAssertEqual(some.hits.count, 1)
    XCTAssertTrue(some.mayHaveMore)
    XCTAssertFalse(some.searchedAll, "Stopped by its match limit")
    XCTAssertFalse(limited.mayHaveMore)
  }

  /// On a long history a sort reads every message before the first row.
  func testPagesContextAndSearchReadInOrderWithoutSorting() throws {
    let connection = try SQLiteConnection(readOnly: database.url)
    defer { connection.close() }
    XCTAssertTrue(try connection.joinDates())
    for sql in [MessagesDatabase.pageSQL(joinDates: true), MessagesDatabase.neighborsSQL(after: true, joinDates: true),
                MessagesDatabase.neighborsSQL(after: false, joinDates: true), MessagesDatabase.searchSQL] {
      let plan = try connection.query("EXPLAIN QUERY PLAN " + sql, []) { $0.text(3) ?? "" }
      XCTAssertFalse(plan.isEmpty)
      XCTAssertFalse(plan.contains { $0.contains("TEMP B-TREE") }, "\(plan)\n\(sql)")
    }
  }

  /// Older databases can have rows whose copied date was never filled in.
  func testMissingJoinDatesKeepTheOrder() throws {
    func order() throws -> [[String]] {
      [try database.conversations(limit: 10).map { "\($0.chat.guid) \($0.lastMessage.rowID)" },
       try database.chats().sorted { ($0.lastActivity ?? .distantPast) > ($1.lastActivity ?? .distantPast) }.map { "\($0.guid) \(String(describing: $0.lastActivity))" },
       try database.messages(chatGUID: MessagesFixture.groupChat, limit: 10).map { "\($0.rowID)" },
       try database.messages(chatGUID: MessagesFixture.groupChat, limit: 2, beforeMessageID: 6).map { "\($0.rowID)" },
       try database.search("tent", limit: 5).hits.flatMap { $0.before + [$0.match] + $0.after }.map { "\($0.rowID)" }]
    }
    let before = try order()
    for missing in ["0", "NULL"] {
      var db: OpaquePointer?
      XCTAssertEqual(sqlite3_open(database.url.path, &db), SQLITE_OK)
      XCTAssertEqual(sqlite3_exec(db, "UPDATE chat_message_join SET message_date = \(missing) WHERE message_id IN (6, 7)", nil, nil, nil), SQLITE_OK)
      sqlite3_close(db)
      XCTAssertEqual(try order(), before)
    }
  }

  func testStopEndsASearch() async throws {
    let database = try XCTUnwrap(database)
    let search = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try database.search("tent", limit: 5)
    }
    let result = await search.result
    XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
  }

  func testConnectionsAreReadOnlyAndLeaveTheDatabaseUnchanged() throws {
    let before = try Data(contentsOf: database.url)
    _ = try database.conversations(limit: 10)
    _ = try database.search("tent", limit: 5)
    let connection = try SQLiteConnection(readOnly: database.url)
    XCTAssertThrowsError(try connection.execute("INSERT INTO handle VALUES (9, 'x', 'iMessage')"))
    XCTAssertThrowsError(try connection.execute("PRAGMA query_only = 0; DELETE FROM message"))
    connection.close()
    XCTAssertEqual(try Data(contentsOf: database.url), before)
    XCTAssertEqual(try database.chats().count, 3)
  }

  func testOutgoingListsOnlyMessagesAddedAfterTheGivenRow() throws {
    let last = try database.latestMessageID()
    XCTAssertEqual(last, 8)
    XCTAssertEqual(try database.outgoing(chatGUID: MessagesFixture.aliceChat, after: last).count, 0,
      "Earlier messages, such as row 2, are not part of a new send")
    let date = AppleMessageDate.nanoseconds(MessagesFixture.start.addingTimeInterval(600))
    MessagesFixture.execute("""
      INSERT INTO message (ROWID, guid, text, handle_id, date, is_from_me, is_sent, error) VALUES
        (20, 'g20', 'Failed', 1, \(date), 1, 1, 22), (21, 'g21', 'Sending', 1, \(date), 1, 0, 0),
        (22, 'g22', 'Sent', 1, \(date), 1, 1, 0), (23, 'g23', 'Reply', 1, \(date), 0, 0, 0);
      INSERT INTO chat_message_join VALUES (1, 20, \(date)), (1, 21, \(date)), (1, 22, \(date)), (1, 23, \(date));
      """, at: database.url)
    let rows = try database.outgoing(chatGUID: MessagesFixture.aliceChat, after: last)
    XCTAssertEqual(rows.map(\.message.rowID), [20, 21, 22], "Only this Mac's messages, oldest first")
    XCTAssertEqual(rows.map(\.isFailed), [true, false, false])
    XCTAssertEqual(rows.map(\.isSent), [true, false, true])
    XCTAssertEqual(try database.outgoing(chatGUID: MessagesFixture.aliceChat, after: 21).map(\.message.rowID), [22])
  }

  func testMissingAndPrivacyProtectedDatabasesGiveActionableErrors() throws {
    XCTAssertThrowsError(try MessagesDatabase(url: root.appendingPathComponent("absent.db")).conversations(limit: 1)) {
      XCTAssertEqual($0 as? MessagesError, .databaseMissing)
    }
    let locked = root.appendingPathComponent("locked.db")
    try Data("x".utf8).write(to: locked)
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
    XCTAssertThrowsError(try MessagesDatabase(url: locked).checkAccess()) {
      XCTAssertEqual($0 as? MessagesError, .fullDiskAccessRequired)
      XCTAssertEqual(($0 as? MessagesError)?.privacyPane, .fullDiskAccess)
      XCTAssertTrue($0.localizedDescription.contains("Full Disk Access"))
    }
  }

  /// The unsigned test host shares Enigma's bundle ID: opening the real chat.db makes macOS
  /// replace the user's Full Disk Access grant with a denial for the test build.
  func testTheTestHostNeverOpensTheRealMessagesDatabase() {
    let real = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Messages/chat.db")
    guard MessagesDatabase.defaultURL.standardizedFileURL != real.standardizedFileURL else {
      return XCTFail("The test host must not open the real chat.db")
    }
    XCTAssertThrowsError(try MessagesDatabase().checkAccess()) {
      XCTAssertEqual($0 as? MessagesError, .databaseMissing)
    }
  }
}

/// What the send card names and shows, without the card itself.
@MainActor
final class MessagesSendCardTests: XCTestCase {
  func testBlanksThatAreNotSpacesAreMarked() {
    XCTAssertEqual(MessagesSendApprovalCard.displayText("Hi\u{2800}\u{2800}there\u{FFFC}"), "Hi\u{FFFD}\u{FFFD}there\u{FFFD}", "Blanks that aren't spaces to macOS")
  }

  /// Someone who isn't in Contacts is always named, first, wherever Messages lists them.
  func testPeopleNotInContactsAreNamedFirst() {
    func names(_ people: [String?], everyone: Bool = false) -> ([String], Int) {
      let recipients = people.enumerated().map { MessagesSendApproval.Recipient(name: $1, handle: "+1 555 010\($0)") }
      let listed = MessagesSendApprovalCard.listed(MessagesSendApproval(conversationName: "Team", isGroup: true,
        recipients: recipients, service: "SMS", text: "Hi", target: .chat("c")), everyone: everyone)
      return (listed.shown.map { $0.name ?? $0.handle }, listed.more)
    }
    XCTAssertEqual(names(["A", "B", "C", "D", "E", nil]).0, ["+1 555 0105", "A", "B", "C"])
    XCTAssertEqual(names(["A", "B", "C", "D", "E", nil]).1, 2)
    XCTAssertEqual(names(["A", "B", "C", "D", "E", nil], everyone: true).0, ["+1 555 0105", "A", "B", "C", "D", "E"])
    let strangers = names(["A", nil, nil, nil, "B", nil, nil, "C"])
    XCTAssertEqual(strangers.0, ["+1 555 0101", "+1 555 0102", "+1 555 0103", "+1 555 0105", "+1 555 0106"])
    XCTAssertEqual(strangers.1, 3, "Only people in Contacts are left to the button")
  }
}

final class MessagesHandleTests: XCTestCase {
  /// The same number as Messages stores it and as people write it, with the Mac's calling code.
  func testOneNumberWrittenTwoWaysMatches() {
    let same: [(home: String?, handle: String, written: String)] = [
      ("33", "+33612345678", "06 12 34 56 78"), ("33", "+33612345678", "33612345678"),
      ("1", "+33612345678", "0033 6 12 34 56 78"), ("1", "+33612345678", "011 33 6 12 34 56 78"),
      ("34", "+34612345678", "612 345 678"), ("61", "+61412345678", "0412 345 678"),
      ("64", "+64211234567", "021 123 4567"), ("47", "+4791234567", "912 34 567"),
      ("45", "+4520123456", "20 12 34 56"), ("46", "+46701234567", "070-123 45 67"),
      ("358", "+358401234567", "040 1234567"), ("65", "+6591234567", "9123 4567"),
      ("852", "+85291234567", "9123 4567"), ("44", "+447700900123", "07700 900123"),
      ("44", "+447700900123", "+44 (0)7700 900123"), ("49", "+4915123456789", "0151 23456789"),
      ("39", "+393331234567", "333 123 4567"), ("39", "+390612345678", "06 1234 5678"),
      ("1", "+15551234567", "(555) 123-4567"), ("1", "+15551234567", "1-555-123-4567"),
      ("1", "+15551234567", "+1 (555) 123-4567 x89"), ("1", "+15551234567", "555-123-4567 ext. 89"),
      ("91", "+919812345678", "98123 45678"), ("91", "+919123456789", "9123456789"),
      ("91", "+919812345678", "91 98123 45678"), ("31", "+31612345678", "06-12345678"),
      ("41", "+41791234567", "079 123 45 67"), ("43", "+436641234567", "0664 1234567"),
      ("48", "+48501234567", "501 234 567"), ("353", "+353851234567", "085 123 4567"),
      ("36", "+36201234567", "06 20 123 4567"), ("7", "+79161234567", "8 916 123-45-67"),
      ("81", "+819012345678", "090-1234-5678"), ("82", "+821012345678", "010-1234-5678"),
      ("86", "+8613812345678", "138 1234 5678"), ("55", "+5511912345678", "(11) 91234-5678"),
      ("55", "+5555991234567", "(55) 99123-4567"), ("55", "+551132211234", "55 11 3221-1234"),
      ("52", "+5215512345678", "55 1234 5678"), ("54", "+5491112345678", "+54 11 1234-5678"),
      ("972", "+972501234567", "050-123-4567"), ("90", "+905321234567", "0532 123 45 67"),
      (nil, "+33612345678", "+33 6 12 34 56 78"), (nil, "0612345678", "06 12 34 56 78"),
      ("1", "22395", "223-95"), ("1", "Ann@Example.com", " ann@example.com"), ("1", "Club2", "club2"),
      ("1", "+15551234567", "\u{202A}+1 555 123 4567\u{202C}"),
    ]
    for (home, handle, written) in same {
      XCTAssertEqual(MessagesHandle.key(handle, home: home), MessagesHandle.key(written, home: home), "\(written) in \(home ?? "nowhere")")
    }
  }

  func testDifferentNumbersNeverMatch() {
    let different: [(home: String?, String, String)] = [
      ("1", "(212) 555-1234", "(312) 555-1234"), ("1", "555-1234", "+12125551234"), ("1", "555-1234", "+3545551234"),
      ("1", "+12125551234", "+522125551234"), ("1", "+19812345678", "+919812345678"),
      ("1", "(981) 234-5678", "+919812345678"), ("1", "(333) 123-4567", "+393331234567"),
      ("1", "(770) 090-0123", "+447700900123"), ("34", "612 345 678", "+33612345678"),
      ("47", "912 34 567", "+6591234567"), ("65", "9123 4567", "+85291234567"), ("47", "912 34 567", "+19291234567"),
      ("61", "0612 345 678", "+33612345678"), ("1", "22395", "+15551222395"), ("1", "555-1234", "(212) 555-1234"),
      ("47", "+4591234567", "+4791234567"), ("55", "+5511912345678", "+5521912345678"),
      ("49", "+4915123456789", "+49915123456789"), ("1", "Club2", "Shop2"),
      ("1", "06 12 34 56 78", "+33612345678"), (nil, "06 12 34 56 78", "+33612345678"),
    ]
    for (home, one, other) in different {
      XCTAssertNotEqual(MessagesHandle.key(one, home: home), MessagesHandle.key(other, home: home), "\(one) in \(home ?? "nowhere")")
    }
  }

  func testANewConversationDialsTheNumberAlone() {
    XCTAssertEqual(MessagesHandle.address("+44 (0)7700 900123"), "+447700900123")
    XCTAssertEqual(MessagesHandle.address("+1 (555) 123-4567 x89"), "+15551234567")
    XCTAssertEqual(MessagesHandle.address("(020) 7946-0000"), "02079460000")
    XCTAssertEqual(MessagesHandle.address(" Ann@Example.com"), "ann@example.com")
    XCTAssertEqual(MessagesHandle.address("٠٥٠ ١٢٣ ٤٥٦٧"), "0501234567")
    XCTAssertEqual(MessagesHandle.address("＋８１ ９０"), "8190")
    XCTAssertEqual(MessagesHandle.key("٠٥٠١٢٣٤٥٦٧", home: "966"), "+966501234567")
    XCTAssertEqual(["FR", "US", "CA", "GB", "KZ", "ZZ"].map { MessagesHandle.callingCode(region: $0) }, ["33", "1", "1", "44", "7", nil])
  }

  func testANameIsAskedForByTheStartsOfItsWords() {
    let names: [(asked: String, name: String, isNamed: Bool)] = [
      ("Ann", "Joanna Smith", false), ("Ed", "Fred Reed", false), ("Al", "Hal Palmer", false),
      ("Jo", "Joanna Smith", true), ("smith", "Joanna Smith", true), ("Jo Sm", "Joanna Smith", true),
      ("Jose", "José Díaz", true), ("Brien", "Pat O'Brien", true), ("小明", "王小明", true), ("민수", "김민수", true),
      ("S Smith", "Joanna Smith", false), ("J Jones", "Tom Jones", false), ("J Smith", "Joanna Smith", true),
      ("J Jo", "Joanna Jones", true), ("王 小明", "王小明", true), ("Mom", "Mom ❤️", true), ("❤️", "Mom ❤️", true), ("❤️", "Dad", false),
    ]
    for (asked, name, isNamed) in names {
      XCTAssertEqual(MessagesContact.isNamed(name, by: asked), isNamed, "\(asked) for \(name)")
    }
  }
}

final class MessagesSenderTests: XCTestCase {
  func testPassesTargetAndTextOnlyOnStandardInput() async throws {
    let runner = RecordingRunner()
    let sender = MessagesSender(run: runner.run)
    let hostile = #"" & (do shell script "touch /tmp/pwned") & ""#
    try await sender.send(hostile, to: .chat("iMessage;-;+15551230001"))
    try await sender.send("-e looks like a flag", to: .iMessage("+15559990000"))
    let calls = runner.invocations
    XCTAssertEqual(runner.sends, [["chat", "iMessage;-;+15551230001", hostile], ["imessage", "+15559990000", "-e looks like a flag"]])
    // Every account on the Mac can read the arguments.
    XCTAssertEqual(calls.map(\.arguments), [["-e", MessagesSender.script, "chat", "23", "\(hostile.utf8.count)"],
      ["-e", MessagesSender.script, "imessage", "12", "20"]])
    XCTAssertFalse(MessagesSender.script.contains("do shell script"))
    XCTAssertTrue(MessagesSender.script.contains("on run argv"))
  }

  func testMapsAutomationAndMessagesFailures() async {
    let runner = RecordingRunner()
    runner.result = ProcessOutput(status: 1, output: "",
      error: "167:220: execution error: Not authorized to send Apple events to Messages. (-1743)\n")
    do {
      try await MessagesSender(run: runner.run).send("Hi", to: .chat("x"))
      XCTFail("Expected an Automation error")
    } catch {
      XCTAssertEqual(error as? MessagesError, .automationDenied)
      XCTAssertEqual((error as? MessagesError)?.privacyPane, .automation)
    }
    XCTAssertEqual(MessagesSender.error(from: "execution error: Messages got an error: Can’t get chat id \"x\". (-1728)"), .chatNotFound)
    XCTAssertEqual(MessagesSender.error(from: "12:30: execution error: Messages got an error: Service unavailable. (-1)"),
      .sendFailed("Messages got an error: Service unavailable. (-1)"))
  }

  func testATimeoutIsUncertainAndAnUnreachableHandleIsNamed() async {
    XCTAssertEqual(MessagesSender.error(from: "execution error: Messages got an error: AppleEvent timed out. (-1712)"), .sendUncertain)
    let runner = RecordingRunner()
    runner.result = ProcessOutput(status: 1, output: "", error: "execution error: Messages got an error: Can’t get participant. (-1728)")
    for (target, expected) in [(MessagesSender.Target.iMessage("+15559990000"), MessagesError.unreachable("+15559990000")),
                               (.chat("x"), .chatNotFound)] {
      do {
        try await MessagesSender(run: runner.run).send("Hi", to: target)
        XCTFail("Expected an error")
      } catch { XCTAssertEqual(error as? MessagesError, expected) }
    }
  }

  func testMessagesQuittingMidwayIsUncertain() {
    XCTAssertEqual(MessagesSender.error(from: "execution error: Messages got an error: Connection is invalid. (-609)"), .sendUncertain)
  }

  /// The real runner: a send stopped while osascript works may have gone out.
  func testAProcessStoppedMidwayIsUncertain() async throws {
    let started = scratchPath()
    let sender = MessagesSender { _, _, _ in
      try await MessagesSender.runProcess(URL(fileURLWithPath: "/bin/sh"), ["-c", "touch '\(started.path)'; exec sleep 30"], "")
    }
    let task = Task { try await sender.send("Hi", to: .chat("x")) }
    let deadline = ContinuousClock.now + .seconds(10)
    while !FileManager.default.fileExists(atPath: started.path), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    task.cancel()
    do {
      try await task.value
      XCTFail("Expected an error")
    } catch { XCTAssertEqual(error as? MessagesError, .sendUncertain) }
  }

  func testAProcessCancelledBeforehandNeverStarts() async throws {
    let file = scratchPath()
    let task = Task {
      while !Task.isCancelled { await Task.yield() }
      return try await MessagesSender.runProcess(URL(fileURLWithPath: "/usr/bin/touch"), [file.path], "")
    }
    task.cancel()
    do {
      _ = try await task.value
      XCTFail("Expected cancellation")
    } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
  }

  /// A missed exit left a send waiting forever, about once in fifteen runs.
  func testEveryProcessThatEndsIsNoticed() async throws {
    for run in 0..<300 {
      let input = run.isMultiple(of: 2) ? "x" : String(repeating: "x", count: 100_000)
      let result = try await MessagesSender.runProcess(URL(fileURLWithPath: "/bin/cat"), [], input)
      XCTAssertEqual(result, ProcessOutput(status: 0, output: input, error: ""))
    }
  }

  /// Runs the real osascript with the sender's own script, except that it returns the text instead of sending it.
  func testOsascriptReadsTheRecipientAndTextVerbatim() async throws {
    let parts = MessagesSender.script.components(separatedBy: "  tell application \"Messages\"")
    let end = try XCTUnwrap(parts.last?.range(of: "  end tell"))
    let script = parts[0] + "  return targetKind & \"|\" & targetValue & \"|\" & messageText\n" + parts[1][end.upperBound...]
    XCTAssertFalse(script.contains("send messageText"))
    let hostile = "-e\" & (do shell script \"echo nope\") & \"\nHé 👋🏽 “ok” \\n "
    for (target, text) in [(MessagesSender.Target.chat("iMessage;-;é"), hostile), (.iMessage("+15559990000"), String(repeating: "é👋", count: 20_000))] {
      let echo = MessagesSender { executable, arguments, input in
        XCTAssertEqual(arguments[1], MessagesSender.script)
        let result = try await MessagesSender.runProcess(executable, ["-e", script] + arguments.dropFirst(2), input)
        XCTAssertEqual(result.status, 0, result.error)
        XCTAssertTrue(result.output.hasSuffix("|" + text + "\n"))
        XCTAssertTrue(result.output.hasPrefix(target == .iMessage("+15559990000") ? "imessage|+15559990000|" : "chat|iMessage;-;é|"))
        return result
      }
      try await echo.send(text, to: target)
    }
    let cut = try await MessagesSender.runProcess(MessagesSender.osascript, ["-e", script, "chat", "1", "9"], "xshort")
    XCTAssertTrue(cut.error.contains("arrived incomplete"), cut.error)
  }
}

final class MessagesToolsTests: XCTestCase {
  private var root: URL!
  private var database: MessagesDatabase!
  private let utc = TimeZone(identifier: "UTC")!

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent("MessagesToolsTests-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    database = MessagesDatabase(url: try MessagesFixture(directory: root).url)
  }

  override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

  private func tools(contacts: FixtureContacts = FixtureContacts(), runner: RecordingRunner = RecordingRunner(),
                     sender: MessagesSender? = nil,
                     approve: @escaping @Sendable (MessagesSendApproval) async -> Bool = { _ in true }) -> MessagesTools {
    var tools = MessagesTools(database: database, contacts: contacts, sender: sender ?? MessagesSender(run: runner.run),
      timeZone: utc, confirmSend: approve, gate: AllowingMessagesGate())
    tools.sendConfirmationTimeout = .zero
    tools.sendConfirmationPause = { XCTFail("A zero timeout checks once without pausing"); throw CancellationError() }
    return tools
  }

  private func json(_ result: AgentToolResult) throws -> CodexValue {
    XCTAssertTrue(result.success, result.text)
    return try JSONDecoder().decode(CodexValue.self, from: Data(result.text.utf8))
  }

  func testListConversationsResolvesNamesAndPreviews() async throws {
    let output = try json(await tools().execute(name: "list_conversations", arguments: .object(["limit": .number(2)])))
    let conversations = try XCTUnwrap(output["conversations"].array)
    XCTAssertEqual(conversations.count, 2)
    XCTAssertEqual(conversations[0]["name"].string, "Weekend Trip")
    XCTAssertEqual(conversations[0]["participants"].array?.compactMap { $0["name"].string }, ["Alice Smith", "Bob Jones"])
    XCTAssertEqual(conversations[0]["last_message"]["from"].string, MessagesFixture.carol, "Unknown senders keep their handle")
    XCTAssertEqual(conversations[1]["name"].string, "Alice Smith")
    XCTAssertEqual(conversations[1]["chat_id"].string, MessagesFixture.aliceChat)
    XCTAssertEqual(conversations[1]["last_message"]["from"].string, "me")
    XCTAssertEqual(conversations[1]["last_message"]["date"].string, "2026-09-21T14:14:20Z")
    XCTAssertEqual(output["contacts_access"].string, "granted")
  }

  func testGetMessagesPaginatesWithCursor() async throws {
    let tools = tools()
    let page = try json(await tools.execute(name: "get_messages",
      arguments: .object(["chat_id": .string(MessagesFixture.groupChat), "limit": .number(2)])))
    XCTAssertEqual(page["messages"].array?.compactMap { $0["text"].string }, ["I'll bring it", "Bringing snacks 🍿"])
    XCTAssertEqual(page["messages"].array?.last?["has_attachment"].bool, true)
    let cursor = try XCTUnwrap(page["next_before"].integer)
    let earlier = try json(await tools.execute(name: "get_messages",
      arguments: .object(["chat_id": .string(MessagesFixture.groupChat), "limit": .number(2), "before": .number(Double(cursor))])))
    XCTAssertEqual(earlier["messages"].array?.compactMap { $0["from"].string }, ["Bob Jones"])
    XCTAssertEqual(earlier["next_before"], .null)
  }

  /// A JSON string writes a line break as the two characters `\n`, which
  /// models copied into replies, so a multi-line message comes as its lines.
  func testMultiLineMessageReachesTheModelAsLinesWithoutEscapes() async throws {
    let date = AppleMessageDate.nanoseconds(MessagesFixture.start.addingTimeInterval(600))
    MessagesFixture.execute("""
      INSERT INTO message (ROWID, guid, text, handle_id, date, is_from_me) VALUES
        (30, 'g30', 'Shopping list:
      eggs\r
      
      milk', 1, \(date), 0);
      INSERT INTO chat_message_join VALUES (1, 30, \(date));
      """, at: database.url)
    let result = await tools().execute(name: "get_messages", arguments: .object(["chat_id": .string(MessagesFixture.aliceChat)]))
    XCTAssertFalse(result.text.contains(#"\n"#) || result.text.contains(#"\r"#), result.text)
    let last = try XCTUnwrap(try json(result)["messages"].array?.last)
    XCTAssertEqual(last["text"].array?.compactMap(\.string), ["Shopping list:", "eggs", "", "milk"])
  }

  func testSearchToolsReturnContextAndContacts() async throws {
    let tools = tools()
    let search = try json(await tools.execute(name: "search_messages", arguments: .object(["query": .string("café")])))
    let hit = try XCTUnwrap(search["results"].array?.first)
    XCTAssertEqual(hit["conversation"].string, "Alice Smith")
    XCTAssertEqual(hit["context_before"].array?.first?["text"].string, "Are we still on for dinner?")
    let contacts = try json(await tools.execute(name: "search_contacts", arguments: .object(["query": .string("alice")])))
    XCTAssertEqual(contacts["contacts"].array?.first?["handles"].array?.first?["chat_id"].string, MessagesFixture.aliceChat)
    let byPhone = try json(await tools.execute(name: "search_contacts", arguments: .object(["query": .string("555-123-0003")])))
    XCTAssertEqual(byPhone["other_handles"].array?.first?["handle"].string, MessagesFixture.carol)
    for part in ["555-123-00", "0555 123"] {
      let found = try json(await tools.execute(name: "search_contacts", arguments: .object(["query": .string(part)])))
      XCTAssertEqual(found["contacts"].array?.first?["name"].string, "Alice Smith", part)
    }
  }

  func testInvalidArgumentsAndPermissionErrorsAreReported() async throws {
    let tools = tools()
    let unknown = await tools.execute(name: "get_messages", arguments: .object(["chat": .string("x")]))
    XCTAssertFalse(unknown.success)
    XCTAssertTrue(unknown.text.contains("chat_id"))
    let range = await tools.execute(name: "list_conversations", arguments: .object(["limit": .number(500)]))
    XCTAssertFalse(range.success)
    for result in [unknown, range] {
      XCTAssertFalse(result.terminal, "The model can correct its arguments")
      XCTAssertNil(result.stop)
    }
    let locked = MessagesTools(database: MessagesDatabase(url: root.appendingPathComponent("none.db")),
      contacts: FixtureContacts(), confirmSend: { _ in true }, gate: AllowingMessagesGate())
    let missing = await locked.execute(name: "list_conversations", arguments: .object([:]))
    XCTAssertFalse(missing.success)
    XCTAssertTrue(missing.text.contains("Messages has no history"))
  }

  func testSendShowsExactApprovalAndSendsOnlyAfterApproval() async throws {
    let runner = RecordingRunner()
    let seen = ApprovalRecorder()
    let tools = tools(runner: runner) { await seen.record($0); return true }
    let text = "Running 10 min late — save me a seat?"
    let output = try json(await tools.execute(name: "send_message",
      arguments: .object(["recipient": .string("Alice"), "text": .string(text)])))
    let approvals = await seen.approvals
    let approval = try XCTUnwrap(approvals.first)
    XCTAssertEqual(approval.recipients, [.init(name: "Alice Smith", handle: MessagesFixture.alice)])
    XCTAssertEqual(approval.text, text)
    XCTAssertEqual(approval.service, "iMessage")
    XCTAssertEqual(approval.target, .chat(MessagesFixture.aliceChat))
    XCTAssertEqual(runner.sends, [["chat", MessagesFixture.aliceChat, text]])
    XCTAssertEqual(output["status"].string, "handed_to_messages", "The fake runner records nothing in Messages history")
    let repeated = await tools.execute(name: "send_message",
      arguments: .object(["recipient": .string("Alice"), "text": .string(text)]))
    XCTAssertFalse(repeated.success)
    XCTAssertEqual(runner.invocations.count, 1, "An identical second send is refused")
  }

  /// F27: a model not reviewed to act reads and searches, but has no send_message and can't call it.
  func testSendingOffDropsSendMessageAndRefusesIt() async throws {
    let runner = RecordingRunner()
    var tools = tools(runner: runner)
    tools.allowsSending = false
    XCTAssertEqual(tools.definitions.map(\.name), ["list_conversations", "get_messages", "search_messages", "search_contacts"])
    XCTAssertTrue(tools.instructions.contains(MessagesTools.sendingOffInstruction))
    XCTAssertFalse(tools.instructions.contains("send_message"))
    let result = await tools.execute(name: "send_message",
      arguments: .object(["recipient": .string("Alice"), "text": .string("hi")]))
    XCTAssertFalse(result.success)
    XCTAssertTrue(runner.invocations.isEmpty)
    tools.allowsSending = true
    XCTAssertTrue(tools.instructions.contains(MessagesTools.sendInstruction))
  }

  func testASendWithoutAnAnswerIsUncertainAndNotRepeated() async throws {
    let runner = RecordingRunner()
    runner.result = ProcessOutput(status: 1, output: "", error: "execution error: Messages got an error: AppleEvent timed out. (-1712)")
    let tools = tools(runner: runner)
    let arguments = CodexValue.object(["recipient": .string("+1 555 999 0000"), "text": .string("Running late")])
    let output = try json(await tools.execute(name: "send_message", arguments: arguments))
    XCTAssertEqual(output["status"].string, "handed_to_messages")
    XCTAssertTrue(output["note"].string?.contains("may or may not have been sent") == true, output["note"].string ?? "")
    // Messages created the chat meanwhile, so the same person is now reached through it.
    MessagesFixture.execute("""
      INSERT INTO handle VALUES (9, '+15559990000', 'iMessage');
      INSERT INTO chat VALUES (9, 'iMessage;-;+15559990000', '+15559990000', NULL, 'iMessage', 45);
      INSERT INTO chat_handle_join VALUES (9, 9);
      """, at: database.url)
    let again = await tools.execute(name: "send_message", arguments: arguments)
    XCTAssertFalse(again.success)
    XCTAssertTrue(again.text.contains("already handed to Messages"), again.text)
    XCTAssertEqual(runner.invocations.count, 1)
  }

  func testASendWithoutAnAnswerIsConfirmedByMessagesHistory() async throws {
    let url = database.url
    let slow = MessagesSender { _, arguments, input in
      MessagesFixture.execute(Self.outgoing(RecordingRunner.parts(arguments, input)[2], id: 20), at: url)
      return ProcessOutput(status: 1, output: "", error: "execution error: Messages got an error: AppleEvent timed out. (-1712)")
    }
    let output = try json(await tools(sender: slow).execute(name: "send_message",
      arguments: .object(["recipient": .string("Alice Smith"), "text": .string("See you")])))
    XCTAssertEqual(output["status"].string, "sent")
  }

  func testNumbersAreDialledWithoutWhatOnlyPeopleRead() async throws {
    let runner = RecordingRunner()
    var contacts = FixtureContacts()
    contacts.list.append(MessagesContact(name: "Uma Reid", phones: ["+44 (0)7700 900456 x2"], emails: []))
    let tools = tools(contacts: contacts, runner: runner)
    for recipient in ["+44 (0)7700 900123", "Uma Reid"] {
      _ = try json(await tools.execute(name: "send_message",
        arguments: .object(["recipient": .string(recipient), "text": .string("Hi")])))
    }
    XCTAssertEqual(runner.sends.map { $0[1] }, ["+447700900123", "+447700900456"])
  }

  /// A group is its own recipient, not its first person.
  func testAGroupWithoutANameIsShownAndSentToAsAGroup() async throws {
    MessagesFixture.execute("""
      INSERT INTO chat VALUES (9, 'any;+;chat9', 'chat9', NULL, 'iMessage', 43);
      INSERT INTO chat_handle_join VALUES (9, 1), (9, 2);
      """, at: database.url)
    let seen = ApprovalRecorder(), runner = RecordingRunner()
    let tools = tools(runner: runner) { await seen.record($0); return true }
    for chat in ["any;+;chat9", MessagesFixture.aliceChat] {
      _ = try json(await tools.execute(name: "send_message",
        arguments: .object(["recipient": .string(chat), "text": .string("Hi")])))
    }
    let approvals = await seen.approvals
    XCTAssertEqual(approvals.map(\.isGroup), [true, false])
    XCTAssertEqual(runner.invocations.count, 2)
  }

  func testASendThatCertainlyFailedCanBeTriedAgain() async throws {
    let runner = RecordingRunner()
    runner.result = ProcessOutput(status: 1, output: "", error: "execution error: Messages got an error: Service unavailable. (-1)")
    let tools = tools(runner: runner)
    let arguments = CodexValue.object(["recipient": .string(MessagesFixture.aliceChat), "text": .string("Hi")])
    let failed = await tools.execute(name: "send_message", arguments: arguments)
    XCTAssertFalse(failed.success)
    runner.result = ProcessOutput(status: 0, output: "sent\n", error: "")
    _ = try json(await tools.execute(name: "send_message", arguments: arguments))
    XCTAssertEqual(runner.invocations.count, 2)
  }

  /// Two calls of one step can both be waiting for an answer: only the first goes out.
  func testTwoApprovalsOfOneMessageSendItOnce() async throws {
    let runner = RecordingRunner()
    let gate = ApprovalGate()
    let tools = tools(runner: runner) { _ in await gate.wait() }
    let arguments = CodexValue.object(["recipient": .string(MessagesFixture.aliceChat), "text": .string("Hi")])
    async let one = tools.execute(name: "send_message", arguments: arguments)
    async let other = tools.execute(name: "send_message", arguments: arguments)
    await gate.open(after: 2)
    let results = await [one, other]
    XCTAssertEqual(results.filter(\.success).count, 1)
    XCTAssertEqual(runner.invocations.count, 1)
  }

  func testAPartOfANameNeverPicksSomeoneElse() async throws {
    var contacts = FixtureContacts()
    contacts.list.append(MessagesContact(name: "Joanna Smith", phones: ["+15550001234"], emails: []))
    let result = await tools(contacts: contacts).execute(name: "send_message",
      arguments: .object(["recipient": .string("Ann"), "text": .string("Hi")]))
    XCTAssertFalse(result.success)
    XCTAssertTrue(result.text.contains("No contact"), result.text)
  }

  func testDeclinedSendNeverRunsOsascript() async throws {
    let runner = RecordingRunner()
    let result = await tools(runner: runner) { _ in false }.execute(name: "send_message",
      arguments: .object(["recipient": .string(MessagesFixture.aliceChat), "text": .string("hi")]))
    XCTAssertFalse(result.success)
    XCTAssertTrue(result.text.contains("declined"))
    XCTAssertTrue(runner.invocations.isEmpty)
    XCTAssertFalse(result.terminal, "A declined send goes back to the model, not to a settings card")
    XCTAssertNil(result.stop)
  }

  func testRecipientResolutionCoversGroupsNewNumbersAndAmbiguity() async throws {
    let seen = ApprovalRecorder()
    var contacts = FixtureContacts()
    contacts.list += [MessagesContact(name: "Sam Lee", phones: ["+15550000001"], emails: []),
      MessagesContact(name: "Sam Park", phones: ["+15550000002"], emails: [])]
    let runner = RecordingRunner()
    let tools = tools(contacts: contacts, runner: runner) { await seen.record($0); return true }
    _ = try json(await tools.execute(name: "send_message",
      arguments: .object(["recipient": .string("weekend trip"), "text": .string("On my way")])))
    _ = try json(await tools.execute(name: "send_message",
      arguments: .object(["recipient": .string("+1 (555) 999-0000"), "text": .string("Hello")])))
    _ = try json(await tools.execute(name: "send_message",
      arguments: .object(["recipient": .string("555-123-0003"), "text": .string("Thanks")])))
    let approvals = await seen.approvals
    XCTAssertEqual(approvals[0].conversationName, "Weekend Trip")
    XCTAssertEqual(approvals[0].recipients.map(\.handle), [MessagesFixture.alice, MessagesFixture.bob, MessagesFixture.carol])
    XCTAssertEqual(approvals[1].target, .iMessage("+15559990000"))
    XCTAssertEqual(approvals[2].target, .chat(MessagesFixture.carolChat))
    XCTAssertEqual(approvals[2].service, "SMS")
    let ambiguous = await tools.execute(name: "send_message",
      arguments: .object(["recipient": .string("Sam"), "text": .string("Hi")]))
    XCTAssertFalse(ambiguous.success)
    XCTAssertTrue(ambiguous.text.contains("Sam Lee") && ambiguous.text.contains("Sam Park"))
    XCTAssertFalse(ambiguous.terminal, "The model asks which person is meant")
    XCTAssertNil(ambiguous.stop)
    let unknown = await tools.execute(name: "send_message",
      arguments: .object(["recipient": .string("Nobody Known"), "text": .string("Hi")]))
    XCTAssertTrue(unknown.text.contains("No contact"))
    let approvalCount = await seen.approvals.count
    XCTAssertEqual(approvalCount, 3, "Unresolved recipients never reach approval")
    XCTAssertEqual(runner.invocations.count, 3)
  }

  /// Answers the "Which one do you mean?" card, and keeps what it was asked.
  private actor Chooser {
    private(set) var asked: [MessagesRecipientChoice] = []
    let pick: @Sendable (MessagesRecipientChoice) -> Int?
    init(_ pick: @escaping @Sendable (MessagesRecipientChoice) -> Int?) { self.pick = pick }
    func choose(_ choice: MessagesRecipientChoice) -> Int? { asked.append(choice); return pick(choice) }
  }

  private actor ReceiptRecorder {
    private(set) var outcomes: [MessagesReceipt.Outcome?] = []
    func record(_ receipt: MessagesReceipt?) { outcomes.append(receipt?.outcome) }
  }

  func testAnAmbiguousNameIsChosenOnceAndNoneOfTheseGoesBackToTheModel() async throws {
    var contacts = FixtureContacts()
    // Bob has a number that Alice Smith's chat shows was in touch; Alice Jones never was.
    contacts.list.append(MessagesContact(name: "Alice Jones", phones: ["+15550009001"], emails: []))
    contacts.list.append(MessagesContact(name: "Rene Phones", phones: ["+15550003001", "+15550003002"], emails: [],
                                         labels: ["+15550003002": "work"]))
    let seen = ApprovalRecorder()
    let chooser = Chooser { choice in choice.options.first { $0.name == "Alice Jones" || $0.name == "+15550003002" }?.id }
    var tools = tools(contacts: contacts) { await seen.record($0); return true }
    tools.chooseRecipient = { await chooser.choose($0) }
    for (name, text) in [("Alice", "Hi"), ("Alice", "Again"), ("Rene Phones", "Hi")] {
      _ = try json(await tools.execute(name: "send_message", arguments: .object(["recipient": .string(name), "text": .string(text)])))
    }
    let approvals = await seen.approvals
    XCTAssertEqual(approvals.map(\.target), [.iMessage("+15550009001"), .iMessage("+15550009001"), .iMessage("+15550003002")])
    let asked = await chooser.asked
    XCTAssertEqual(asked.map(\.question), ["Which Alice do you mean?", "Which number should I use for Rene Phones?"],
                   "A name is asked about once in a request")
    XCTAssertEqual(asked[0].options.map(\.name), ["Alice Smith", "Alice Jones"], "The one in touch comes first")
    XCTAssertEqual(asked[0].options.map(\.detail), [MessagesFixture.alice, "+15550009001"])
    XCTAssertNotNil(asked[0].options[0].lastContact)
    XCTAssertNil(asked[0].options[1].lastContact)
    XCTAssertEqual(asked[1].options.map(\.detail), ["", "work"])

    let none = Chooser { _ in nil }
    tools.ledger = MessagesSendLedger()
    tools.chooseRecipient = { await none.choose($0) }
    for _ in 0..<2 {
      let refused = await tools.execute(name: "send_message", arguments: .object(["recipient": .string("Alice"), "text": .string("Hi")]))
      XCTAssertFalse(refused.success)
      XCTAssertTrue(refused.text.contains("Ask the user which one"), refused.text)
    }
    let refusedCards = await none.asked.count
    XCTAssertEqual(refusedCards, 1, "None of these is an answer too")
    let sent = await seen.approvals.count
    XCTAssertEqual(sent, 3)
  }

  /// The card's words are the same for names it doesn't repeat, so an answer belongs to the name.
  func testAnAnswerForOneNameIsNeverUsedForAnother() async throws {
    var contacts = FixtureContacts()
    contacts.list = ["Alex Kim", "Alan Kim", "Anna Kim"].enumerated().map {
      MessagesContact(name: $1, phones: ["+1555000400\($0)"], emails: [])
    } + [1, 2].map { MessagesContact(name: "Rene Phones", phones: ["+1555000500\($0)", "+1555000600\($0)"], emails: []) }
    let seen = ApprovalRecorder()
    let chooser = Chooser { choice in
      (choice.options.first { ["Alex Kim", "Alan Kim"].contains($0.name) && choice.options.count == ($0.name == "Alex Kim" ? 3 : 2) }
        ?? choice.options.first)?.id
    }
    var tools = tools(contacts: contacts) { await seen.record($0); return true }
    tools.chooseRecipient = { await chooser.choose($0) }
    for name in ["Kim, A", "Kim, Al"] {
      _ = await tools.execute(name: "send_message", arguments: .object(["recipient": .string(name), "text": .string("Hi")]))
    }
    let asked = await chooser.asked
    XCTAssertEqual(asked.map(\.question), ["Which one do you mean?", "Which one do you mean?"])
    XCTAssertEqual(asked.map(\.options.count), [3, 2])
    let names = await seen.approvals.compactMap(\.recipients.first?.name)
    XCTAssertEqual(names, ["Alex Kim", "Alan Kim"])
  }

  func testTheChoiceListsTwentyAndRepeatsOnlyAPlainName() async throws {
    var contacts = FixtureContacts()
    contacts.list = (0..<25).map { MessagesContact(name: "Sam \($0)", phones: ["+1555000\(1000 + $0)"], emails: []) }
    let chooser = Chooser { _ in 99 }
    var tools = tools(contacts: contacts)
    tools.chooseRecipient = { await chooser.choose($0) }
    let result = await tools.execute(name: "send_message", arguments: .object(["recipient": .string("Sam"), "text": .string("Hi")]))
    XCTAssertFalse(result.success, "An option that wasn't listed isn't an answer")
    let choice = await chooser.asked.first
    XCTAssertEqual(choice?.options.count, 20)
    XCTAssertEqual(choice?.more, 5)
    XCTAssertEqual(MessagesTools.question(about: "Mary-Jane O’Neil"), "Which Mary-Jane O’Neil do you mean?")
    for text in ["Sam? Press Return. Which", "Sam\nLee", "❤️", String(repeating: "Sam ", count: 20)] {
      XCTAssertEqual(MessagesTools.question(about: text), "Which one do you mean?")
    }
  }

  /// The chat keeps the turn from this receipt on, so it can't wait for Messages' history to confirm.
  func testAHandedOverSendIsReportedBeforeItIsConfirmed() async throws {
    for answers in [true, false] {
      let recorder = ReceiptRecorder(), seen = LockedBox<[MessagesReceipt.Outcome?]>()
      var tools = tools(sender: answers ? nil : MessagesSender { _, _, _ in throw MessagesError.sendUncertain })
      tools.onReceipt = { await recorder.record($1) }
      tools.sendConfirmationTimeout = .seconds(5)
      tools.sendConfirmationPause = {
        await recorder.outcomes.forEach { seen.append($0) }
        throw CancellationError()
      }
      _ = await tools.execute(name: "send_message", arguments: .object(["recipient": .string("Alice Smith"), "text": .string("Hi")]))
      XCTAssertEqual(seen.values, [.sending, answers ? .handedOver : .uncertain])
    }
  }

  func testEachSendReportsWhatBecameOfIt() async throws {
    let arguments = CodexValue.object(["recipient": .string("Alice Smith"), "text": .string("Hi")])
    func outcomes(sender: MessagesSender? = nil, approve: Bool = true, times: Int = 1) async -> [MessagesReceipt.Outcome?] {
      let recorder = ReceiptRecorder()
      var tools = tools(sender: sender) { _ in approve }
      tools.onReceipt = { await recorder.record($1) }
      for _ in 0..<times { _ = await tools.execute(name: "send_message", arguments: arguments) }
      return await recorder.outcomes
    }
    func failing(_ error: MessagesError) -> MessagesSender { MessagesSender { _, _, _ in throw error } }
    let handed = await outcomes(times: 2)
    XCTAssertEqual(handed, [.sending, .handedOver, .duplicate])
    let declined = await outcomes(approve: false)
    XCTAssertEqual(declined, [.declined])
    let uncertain = await outcomes(sender: failing(.sendUncertain))
    XCTAssertEqual(uncertain, [.sending, .uncertain])
    let failed = await outcomes(sender: failing(.sendFailed("x")))
    XCTAssertEqual(failed, [.sending, .failed(isUnreachable: false)])
    let unreachable = await outcomes(sender: failing(.unreachable("x")))
    XCTAssertEqual(unreachable, [.sending, .failed(isUnreachable: true)])
    let privacy = await outcomes(sender: failing(.automationDenied))
    XCTAssertEqual(privacy, [.sending, nil], "Its own card says what to do")
  }

  func testNewConversationPrefersPhoneThenMobileThenEmail() async throws {
    var contacts = FixtureContacts()
    contacts.list += [
      MessagesContact(name: "Pat Both", phones: ["+15550001001"], emails: ["pat@example.com"]),
      MessagesContact(name: "Quinn Mobile", phones: ["+15550002001", "+15550002002"], emails: ["quinn@example.com"],
        mobilePhones: ["+15550002002"]),
      MessagesContact(name: "Rene Phones", phones: ["+15550003001", "+15550003002"], emails: ["rene@example.com"]),
      MessagesContact(name: "Sky Email", phones: [], emails: ["sky@example.com"]),
      MessagesContact(name: "Tess Twice", phones: ["+15550005001", "(555) 000-5001"], emails: []),
      MessagesContact(name: "Uma Mobiles", phones: ["+15550006001", "+15550006002"], emails: [],
        mobilePhones: ["+15550006001", "+15550006002"]),
    ]
    let seen = ApprovalRecorder()
    let tools = tools(contacts: contacts) { await seen.record($0); return true }
    for name in ["Pat Both", "Quinn Mobile", "Sky Email", "Tess Twice"] {
      _ = try json(await tools.execute(name: "send_message",
        arguments: .object(["recipient": .string(name), "text": .string("Hi")])))
    }
    let approvals = await seen.approvals
    XCTAssertEqual(approvals.map(\.target),
      [.iMessage("+15550001001"), .iMessage("+15550002002"), .iMessage("sky@example.com"),
       .iMessage("+15550005001")])
    let twoMobiles = await tools.execute(name: "send_message",
      arguments: .object(["recipient": .string("Uma Mobiles"), "text": .string("Hi")]))
    XCTAssertFalse(twoMobiles.success)
    XCTAssertTrue(twoMobiles.text.contains("+15550006001") && twoMobiles.text.contains("+15550006002"))
    let ambiguous = await tools.execute(name: "send_message",
      arguments: .object(["recipient": .string("Rene Phones"), "text": .string("Hi")]))
    XCTAssertFalse(ambiguous.success)
    let first = try XCTUnwrap(ambiguous.text.range(of: "+15550003001"))
    let email = try XCTUnwrap(ambiguous.text.range(of: "rene@example.com"))
    XCTAssertTrue(ambiguous.text.contains("+15550003002") && first.lowerBound < email.lowerBound)
    let count = await seen.approvals.count
    XCTAssertEqual(count, 4)
  }

  func testExistingEmailConversationStillWinsOverPhone() async throws {
    var db: OpaquePointer?
    XCTAssertEqual(sqlite3_open(database.url.path, &db), SQLITE_OK)
    XCTAssertEqual(sqlite3_exec(db, """
      INSERT INTO handle VALUES (4, 'dana@example.com', 'iMessage');
      INSERT INTO chat VALUES (4, 'iMessage;-;dana@example.com', 'dana@example.com', NULL, 'iMessage', 45);
      INSERT INTO chat_handle_join VALUES (4, 4);
      """, nil, nil, nil), SQLITE_OK)
    sqlite3_close(db)
    var contacts = FixtureContacts()
    contacts.list.append(MessagesContact(name: "Dana Email", phones: ["+15550004001"], emails: ["dana@example.com"]))
    let seen = ApprovalRecorder()
    let tools = tools(contacts: contacts) { await seen.record($0); return true }
    _ = try json(await tools.execute(name: "send_message",
      arguments: .object(["recipient": .string("Dana Email"), "text": .string("Hi")])))
    let approvals = await seen.approvals
    XCTAssertEqual(approvals.first?.target, .chat("iMessage;-;dana@example.com"))
  }

  func testSameNameContactCardsAreDifferentPeopleAndAreAskedAbout() async throws {
    var contacts = FixtureContacts()
    contacts.list += [
      // A second Alice Smith; the fixture's first one already has a conversation.
      MessagesContact(name: "Alice Smith", phones: ["+15550007001"], emails: [], organization: "Acme",
        labels: ["+15550007001": "work"]),
      MessagesContact(name: "Jordan Lee", phones: ["+15550008001"], emails: [], mobilePhones: ["+15550008001"],
        labels: ["+15550008001": "mobile"]),
      MessagesContact(name: "Jordan Lee", phones: ["+15550008002"], emails: [], labels: ["+15550008002": "home"]),
      MessagesContact(name: "Casey Tran", phones: ["+15550009001"], emails: []),
      MessagesContact(name: "Casey Tran", phones: [], emails: ["casey@example.com"], organization: "Initech"),
      MessagesContact(name: "Robin Twice", phones: ["+15550010001"], emails: []),
      MessagesContact(name: "Robin Twice", phones: ["(555) 001-0001"], emails: []),
    ]
    let seen = ApprovalRecorder()
    let runner = RecordingRunner()
    let tools = tools(contacts: contacts, runner: runner) { await seen.record($0); return true }
    func ask(_ name: String) async -> String {
      let result = await tools.execute(name: "send_message",
        arguments: .object(["recipient": .string(name), "text": .string("Hi")]))
      XCTAssertFalse(result.success, name)
      XCTAssertTrue(result.text.contains("Ask the user which one"), result.text)
      return result.text
    }
    let alice = await ask("Alice Smith")
    XCTAssertTrue(alice.contains("Alice Smith: (555) 123-0001"), alice)
    XCTAssertTrue(alice.contains("Alice Smith (Acme): work +15550007001"), alice)
    let jordan = await ask("Jordan Lee")
    XCTAssertTrue(jordan.contains("mobile +15550008001") && jordan.contains("home +15550008002"), jordan)
    let casey = await ask("Casey Tran")
    XCTAssertTrue(casey.contains("Casey Tran: +15550009001"), casey)
    XCTAssertTrue(casey.contains("Casey Tran (Initech): casey@example.com"), casey)
    var count = await seen.approvals.count
    XCTAssertEqual(count, 0, "Choosing between people never reaches approval")
    XCTAssertTrue(runner.invocations.isEmpty)
    // One person saved twice with the same number is still one person.
    _ = try json(await tools.execute(name: "send_message",
      arguments: .object(["recipient": .string("Robin Twice"), "text": .string("Hi")])))
    count = await seen.approvals.count
    let target = await seen.approvals.first?.target
    XCTAssertEqual(count, 1)
    XCTAssertEqual(target, .iMessage("+15550010001"))
  }

  func testAmbiguityListsNamesOnlyForDifferentPeopleAndIsCapped() async throws {
    var contacts = FixtureContacts()
    contacts.list += [
      MessagesContact(name: "Sam Lee", phones: ["+15550000001"], emails: [], organization: "Example Co"),
      MessagesContact(name: "Sam Park", phones: ["+15550000002"], emails: ["sam@example.com"]),
      // Two cards named like the group: both people are told apart, as in the person-only case.
      MessagesContact(name: "Weekend Trip", phones: ["+15550000003"], emails: []),
      MessagesContact(name: "Weekend Trip", phones: ["+15550000004"], emails: []),
    ]
    // Listed out of order, as Contacts may enumerate them: the list is sorted before the cap.
    contacts.list += (1...25).reversed().map { MessagesContact(name: String(format: "Pat Many %02d", $0),
      phones: [String(format: "+155500200%02d", $0)], emails: []) }
    contacts.list += [MessagesContact(name: "Quill Apart", phones: ["+15550030001"], emails: []),
      MessagesContact(name: "Quill Between", phones: ["+15550030002"], emails: []),
      MessagesContact(name: "Quill Apart", phones: ["+15550030003"], emails: [])]
    let seen = ApprovalRecorder()
    let tools = tools(contacts: contacts) { await seen.record($0); return true }
    func ask(_ name: String) async -> String {
      let result = await tools.execute(name: "send_message",
        arguments: .object(["recipient": .string(name), "text": .string("Hi")]))
      XCTAssertFalse(result.success, name)
      return result.text
    }
    let sam = await ask("Sam")
    XCTAssertTrue(sam.contains("Sam Lee; Sam Park"), sam)
    XCTAssertFalse(sam.contains("+1555000000") || sam.contains("Example Co") || sam.contains("@"), sam)
    let trip = await ask("Weekend Trip")
    XCTAssertTrue(trip.contains("group Weekend Trip (chat_id \(MessagesFixture.groupChat))"), trip)
    XCTAssertTrue(trip.contains("Weekend Trip: +15550000003") && trip.contains("Weekend Trip: +15550000004"), trip)
    // One person named like a group still gets their handle, so choosing them doesn't ask again.
    var single = FixtureContacts()
    single.list.append(MessagesContact(name: "Weekend Trip", phones: ["+15550000005"], emails: []))
    let lone = await self.tools(contacts: single).execute(name: "send_message",
      arguments: .object(["recipient": .string("Weekend Trip"), "text": .string("Hi")]))
    XCTAssertFalse(lone.success)
    XCTAssertTrue(lone.text.contains("group Weekend Trip (chat_id \(MessagesFixture.groupChat)); Weekend Trip: +15550000005"),
                  lone.text)
    let many = await ask("Pat Many")
    XCTAssertTrue(many.contains("Pat Many 01; Pat Many 02") && many.contains("Pat Many 20"), many)
    XCTAssertFalse(many.contains("Pat Many 21"), many)
    let quill = await ask("Quill")
    XCTAssertTrue(quill.contains("Quill Apart: +15550030001; Quill Apart: +15550030003; Quill Between"), quill)
    XCTAssertTrue(many.contains("and 5 more (use search_contacts to narrow it down)"), many)
    let count = await seen.approvals.count
    XCTAssertEqual(count, 0)
  }

  func testSameNameChoicesLeadWithTheHandleASendWouldUse() async throws {
    var db: OpaquePointer?
    XCTAssertEqual(sqlite3_open(database.url.path, &db), SQLITE_OK)
    XCTAssertEqual(sqlite3_exec(db, """
      INSERT INTO handle VALUES (4, 'dana@example.com', 'iMessage');
      INSERT INTO chat VALUES (4, 'iMessage;-;dana@example.com', 'dana@example.com', NULL, 'iMessage', 45);
      INSERT INTO chat_handle_join VALUES (4, 4);
      """, nil, nil, nil), SQLITE_OK)
    sqlite3_close(db)
    var contacts = FixtureContacts()
    contacts.list += [
      MessagesContact(name: "Dana Email", phones: ["+15550004001"], emails: ["dana@example.com"]),
      MessagesContact(name: "Dana Email", phones: ["+15550004002", "+15550004003"], emails: ["dana.home@example.com"],
        mobilePhones: ["+15550004003"],
        labels: ["+15550004002": "home", "+15550004003": "mobile", "dana.home@example.com": "home"]),
    ]
    let result = await tools(contacts: contacts).execute(name: "send_message",
      arguments: .object(["recipient": .string("Dana Email"), "text": .string("Hi")]))
    XCTAssertFalse(result.success)
    XCTAssertTrue(result.text.contains("Dana Email: dana@example.com (chat_id iMessage;-;dana@example.com), +15550004001"),
                  result.text)
    XCTAssertTrue(result.text.contains("Dana Email: mobile +15550004003, home +15550004002, home dana.home@example.com"), result.text)
  }

  func testDuplicateCardsCombineTheirMobileLabels() {
    let plain = MessagesContact(name: "Robin Twice", phones: ["+15550010001", "+15550010002"], emails: [])
    let labelled = MessagesContact(name: "Robin Twice", phones: ["(555) 001-0001", "+15550010002"], emails: [],
      mobilePhones: ["(555) 001-0001"], labels: ["(555) 001-0001": "mobile"])
    for order in [[plain, labelled], [labelled, plain]] {
      let merged = MessagesContact.mergingDuplicates(order)
      XCTAssertEqual(merged.count, 1)
      XCTAssertEqual(merged[0].mobilePhones.map { MessagesHandle.key($0) }, ["+15550010001"])
      XCTAssertTrue(merged[0].distinguishingDescription().contains("mobile"), merged[0].distinguishingDescription())
    }
  }

  func testAutomationDenialStopsTheRequestWithSettingsGuidance() async throws {
    let runner = RecordingRunner()
    runner.result = ProcessOutput(status: 1, output: "", error: "execution error: Not authorized to send Apple events to Messages. (-1743)")
    let result = await tools(runner: runner).execute(name: "send_message",
      arguments: .object(["recipient": .string(MessagesFixture.aliceChat), "text": .string("hi")]))
    XCTAssertFalse(result.success)
    XCTAssertTrue(result.terminal)
    XCTAssertEqual(result.stop, .messages(.automationDenied), "The request ends with the error that offers Automation settings")
    XCTAssertTrue(result.text.contains("Automation"))
    XCTAssertEqual(runner.invocations.count, 1)
  }

  func testStoppedRequestEndsAsCancelledWithoutSettingsGuidance() async throws {
    let toolbox = tools()
    let result = await Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await toolbox.execute(name: "list_conversations", arguments: .object([:]))
    }.value
    XCTAssertTrue(result.terminal)
    XCTAssertEqual(result.stop, .cancelled)
    XCTAssertTrue(result.stopError is CancellationError)
  }

  func testSettingsButtonsAreNamedAfterTheirPane() {
    XCTAssertEqual(MessagesPrivacyPane.fullDiskAccess.settingsButtonTitle, "Open Full Disk Access Settings…")
    XCTAssertEqual(MessagesPrivacyPane.automation.settingsButtonTitle, "Open Automation Settings…")
    XCTAssertEqual(MessagesPrivacyPane.contacts.settingsButtonTitle, "Open Contacts Settings…")
  }

  func testWithoutContactsAccessHandlesAreShown() async throws {
    let output = try json(await tools(contacts: FixtureContacts(access: .denied)).execute(name: "list_conversations",
      arguments: .object([:])))
    XCTAssertEqual(output["contacts_access"].string, "denied")
    XCTAssertEqual(output["conversations"].array?[1]["name"].string, MessagesFixture.alice)
    let unreadable = try json(await tools(contacts: FixtureContacts(isUnreadable: true)).execute(name: "search_contacts",
      arguments: .object(["query": .string("Alice")])))
    XCTAssertEqual(unreadable["contacts_access"].string, "unavailable", "Not the same as nobody of that name")
  }

  func testACappedSearchSaysThereMayBeMore() async throws {
    func search(_ limit: Int) async throws -> CodexValue {
      try json(await tools().execute(name: "search_messages",
        arguments: .object(["query": .string("bring"), "limit": .number(Double(limit))])))
    }
    let capped = try await search(1), all = try await search(20)
    XCTAssertEqual(capped["more_matches"].bool, true)
    XCTAssertEqual(capped["searched_all_messages"].bool, false)
    XCTAssertNil(all["more_matches"].bool)
    XCTAssertEqual(all["searched_all_messages"].bool, true)
  }

  func testConfirmedSendIsReportedFromMessagesHistory() async throws {
    // Simulate Messages recording the outgoing message after osascript returns.
    let recording = sender { Self.outgoing($0, id: 20) }
    let tools = MessagesTools(database: database, contacts: FixtureContacts(), sender: recording, confirmSend: { _ in true }, gate: AllowingMessagesGate())
    let output = try json(await tools.execute(name: "send_message",
      arguments: .object(["recipient": .string("Alice Smith"), "text": .string("See you soon")])))
    XCTAssertEqual(output["status"].string, "sent")
  }

  func testFailedOrUnsentMessageInAnExistingChatIsNotReportedAsSent() async throws {
    let failed = try json(await tools(sender: sender { Self.outgoing($0, id: 20, error: 22) })
      .execute(name: "send_message", arguments: .object(["recipient": .string("Alice Smith"), "text": .string("Running late")])))
    XCTAssertEqual(failed["status"].string, "handed_to_messages", "Messages marked the message as failed")
    XCTAssertTrue(failed["note"].string?.contains("may have failed") == true)
    let pending = try json(await tools(sender: sender { Self.outgoing($0, id: 21, isSent: false) })
      .execute(name: "send_message", arguments: .object(["recipient": .string("Alice Smith"), "text": .string("On my way")])))
    XCTAssertEqual(pending["status"].string, "handed_to_messages", "Messages is still sending it")
  }

  func testSendToANewHandleIsConfirmedInTheConversationMessagesCreates() async throws {
    let seen = ApprovalRecorder()
    let tools = tools(sender: sender { Self.newChat("+15559990000", id: 10, text: $0) }) { await seen.record($0); return true }
    let output = try json(await tools.execute(name: "send_message",
      arguments: .object(["recipient": .string("+1 (555) 999-0000"), "text": .string("Hello there")])))
    let approvals = await seen.approvals
    XCTAssertEqual(approvals.first?.target, .iMessage("+15559990000"))
    XCTAssertEqual(output["status"].string, "sent")
    XCTAssertEqual(output["note"].string, "Messages history shows the message as sent.")
  }

  func testSendToANewHandleWithoutItsConversationIsOnlyHandedToMessages() async throws {
    let runner = RecordingRunner()
    let nothing = try json(await tools(runner: runner).execute(name: "send_message",
      arguments: .object(["recipient": .string("+1 (555) 999-0000"), "text": .string("Hello there")])))
    XCTAssertEqual(runner.sends, [["imessage", "+15559990000", "Hello there"]])
    XCTAssertEqual(nothing["status"].string, "handed_to_messages", "No conversation appeared")
    let group = try json(await tools(sender: sender { Self.newChat("+15559990000", id: 10, style: 43, text: $0) })
      .execute(name: "send_message", arguments: .object(["recipient": .string("+15559990000"), "text": .string("Hello group")])))
    XCTAssertEqual(group["status"].string, "handed_to_messages", "A group with the handle is not its conversation")
  }

  func testNewHandleConversationMatchesAnyFormatOfTheHandle() async throws {
    let phone = try json(await tools(sender: sender { Self.newChat("5559990000", id: 10, text: $0) })
      .execute(name: "send_message", arguments: .object(["recipient": .string("+15559990000"), "text": .string("Hi")])))
    XCTAssertEqual(phone["status"].string, "sent")
    let email = try json(await tools(sender: sender { Self.newChat("Dana@Example.com", id: 11, text: $0) })
      .execute(name: "send_message", arguments: .object(["recipient": .string("dana@example.com"), "text": .string("Hi")])))
    XCTAssertEqual(email["status"].string, "sent")
  }

  func testNewHandleIsNotConfirmedBySameTextInAnotherConversation() async throws {
    let output = try json(await tools(sender: sender { Self.outgoing($0, id: 20) })
      .execute(name: "send_message", arguments: .object(["recipient": .string("+15559990000"), "text": .string("On my way")])))
    XCTAssertEqual(output["status"].string, "handed_to_messages", "Alice's conversation is not the new handle's")
  }

  func testIdenticalMessageSentJustBeforeDoesNotConfirmAFailedSend() async throws {
    // The same text went out a moment ago, inside any time window, and this send fails.
    MessagesFixture.execute(Self.outgoing("Running late", id: 20), at: database.url)
    let output = try json(await tools(sender: sender { Self.outgoing($0, id: 21, error: 22) })
      .execute(name: "send_message", arguments: .object(["recipient": .string("Alice Smith"), "text": .string("Running late")])))
    XCTAssertEqual(output["status"].string, "handed_to_messages", "Only messages added by this send count")
  }

  func testEarlierIdenticalMessageDoesNotConfirmASendThatNeverAppears() async throws {
    MessagesFixture.execute(Self.outgoing("Running late", id: 20), at: database.url)
    let output = try json(await tools().execute(name: "send_message",
      arguments: .object(["recipient": .string("Alice Smith"), "text": .string("Running late")])))
    XCTAssertEqual(output["status"].string, "handed_to_messages", "The earlier copy was there before the send")
  }

  func testEveryNewCopyMustBeSent() async throws {
    // One copy went out and one is still sending; the one still sending may be this send.
    let output = try json(await tools(sender: sender { Self.outgoing($0, id: 20) + Self.outgoing($0, id: 21, isSent: false) })
      .execute(name: "send_message", arguments: .object(["recipient": .string("Alice Smith"), "text": .string("Running late")])))
    XCTAssertEqual(output["status"].string, "handed_to_messages")
  }

  func testAnyFailedCopyMeansNotSentWithoutWaiting() async throws {
    // Another request sent the same text at the same moment; one of the two failed.
    var tools = tools(sender: sender { Self.outgoing($0, id: 20) + Self.outgoing($0, id: 21, error: 22) })
    tools.sendConfirmationTimeout = .seconds(60)
    tools.sendConfirmationPause = { XCTFail("A failure is final, so there is nothing to wait for"); throw CancellationError() }
    let output = try json(await tools.execute(name: "send_message",
      arguments: .object(["recipient": .string("Alice Smith"), "text": .string("Running late")])))
    XCTAssertEqual(output["status"].string, "handed_to_messages")
  }

  func testOlderIdenticalMessageSyncedInDuringTheCheckIsNotConfirmation() async throws {
    // Messages in iCloud brings in an hour-old copy as a new row; this send's own row then fails.
    let url = database.url
    var tools = tools(sender: sender { Self.outgoing($0, id: 20, secondsAgo: 3600) })
    tools.sendConfirmationTimeout = .seconds(60)
    tools.sendConfirmationPause = { MessagesFixture.execute(Self.outgoing("Running late", id: 21, error: 22), at: url) }
    let output = try json(await tools.execute(name: "send_message",
      arguments: .object(["recipient": .string("Alice Smith"), "text": .string("Running late")])))
    XCTAssertEqual(output["status"].string, "handed_to_messages", "The synced copy is not this send")
  }

  func testSendWithoutAStartingPointIsNotConfirmed() async throws {
    // Resolving by chat_id reads only chats and handles, so the send goes ahead without one.
    MessagesFixture.execute("ALTER TABLE message RENAME TO message_moved", at: database.url)
    let output = try json(await tools().execute(name: "send_message",
      arguments: .object(["recipient": .string(MessagesFixture.aliceChat), "text": .string("Hi")])))
    XCTAssertEqual(output["status"].string, "handed_to_messages")
  }

  func testDifferentTextInHistoryIsNotConfirmation() async throws {
    let output = try json(await tools(sender: sender { _ in Self.outgoing("Something else", id: 20) })
      .execute(name: "send_message", arguments: .object(["recipient": .string("Alice Smith"), "text": .string("Running late")])))
    XCTAssertEqual(output["status"].string, "handed_to_messages")
  }

  func testChecksAgainAfterEachPauseUntilMessagesRecordsTheSend() async throws {
    let url = database.url
    let pauses = LockedBox(0)
    var newHandle = tools()
    newHandle.sendConfirmationTimeout = .seconds(60)
    newHandle.sendConfirmationPause = {
      let pause = pauses.update { $0 += 1; return $0 }
      if pause == 1 { MessagesFixture.execute(Self.newChat("+15559990000", id: 10, text: "Hello there"), at: url) }
      // A broken check fails here instead of spinning until the timeout.
      if pause > 3 { throw CancellationError() }
    }
    let created = try json(await newHandle.execute(name: "send_message",
      arguments: .object(["recipient": .string("+15559990000"), "text": .string("Hello there")])))
    XCTAssertEqual(created["status"].string, "sent", "The conversation is looked up again after the pause")
    XCTAssertEqual(pauses.value, 1)

    let existingPauses = LockedBox(0)
    var existing = tools()
    existing.sendConfirmationTimeout = .seconds(60)
    existing.sendConfirmationPause = {
      let pause = existingPauses.update { $0 += 1; return $0 }
      if pause == 1 { MessagesFixture.execute(Self.outgoing("On my way", id: 20), at: url) }
      if pause > 3 { throw CancellationError() }
    }
    let recorded = try json(await existing.execute(name: "send_message",
      arguments: .object(["recipient": .string("Alice Smith"), "text": .string("On my way")])))
    XCTAssertEqual(recorded["status"].string, "sent")
    XCTAssertEqual(existingPauses.value, 1)
  }

  func testStoppingDuringThePauseEndsTheCheck() async throws {
    let url = database.url
    let pauses = LockedBox(0)
    var tools = tools()
    tools.sendConfirmationTimeout = .seconds(60)
    tools.sendConfirmationPause = {
      // Were the check to go on, it would find this and report the send as confirmed.
      if pauses.update { $0 += 1; return $0 } == 2 { MessagesFixture.execute(Self.outgoing("On my way", id: 20), at: url) }
      throw CancellationError()
    }
    let output = try json(await tools.execute(name: "send_message",
      arguments: .object(["recipient": .string("Alice Smith"), "text": .string("On my way")])))
    XCTAssertEqual(output["status"].string, "handed_to_messages")
    XCTAssertEqual(pauses.value, 1, "No check after the pause was stopped")
  }

  /// A sender that, like Messages, records the send in the fixture database before returning.
  private func sender(recording sql: @escaping @Sendable (_ text: String) -> String) -> MessagesSender {
    let url = database.url, runner = RecordingRunner()
    return MessagesSender { _, arguments, input in
      MessagesFixture.execute(sql(RecordingRunner.parts(arguments, input)[2]), at: url)
      return try await runner.run(MessagesSender.osascript, arguments, input)
    }
  }

  /// An outgoing message in Alice's conversation, dated now unless `secondsAgo` says otherwise.
  private static func outgoing(_ text: String, id: Int, isSent: Bool = true, error: Int = 0,
                               secondsAgo: TimeInterval = 0) -> String {
    let date = AppleMessageDate.nanoseconds(.now.addingTimeInterval(-secondsAgo))
    return """
      INSERT INTO message (ROWID, guid, text, handle_id, date, is_from_me, is_sent, error)
        VALUES (\(id), 'g\(id)', '\(text)', 1, \(date), 1, \(isSent ? 1 : 0), \(error));
      INSERT INTO chat_message_join VALUES (1, \(id), \(date));
      """
  }

  /// The conversation Messages creates for a new handle, holding the sent message.
  private static func newChat(_ handle: String, id: Int, style: Int = 45, text: String) -> String {
    let date = AppleMessageDate.nanoseconds(.now)
    return """
      INSERT INTO handle VALUES (\(id), '\(handle)', 'iMessage');
      INSERT INTO chat VALUES (\(id), 'iMessage;\(style == 43 ? "+;chat\(id)" : "-;\(handle)")', '\(handle)', NULL, 'iMessage', \(style));
      INSERT INTO chat_handle_join VALUES (\(id), \(id));
      INSERT INTO message (ROWID, guid, text, handle_id, date, is_from_me, is_sent)
        VALUES (\(id), 'g\(id)', '\(text)', \(id), \(date), 1, 1);
      INSERT INTO chat_message_join VALUES (\(id), \(id), \(date));
      """
  }
}

/// Holds approvals until enough of them wait, then approves them all.
private actor ApprovalGate {
  private var waiting: [CheckedContinuation<Bool, Never>] = []
  func wait() async -> Bool { await withCheckedContinuation { waiting.append($0) } }
  func open(after count: Int) async {
    while waiting.count < count { try? await Task.sleep(for: .milliseconds(5)) }
    for continuation in waiting { continuation.resume(returning: true) }
    waiting = []
  }
}

actor ApprovalRecorder {
  private(set) var approvals: [MessagesSendApproval] = []
  func record(_ approval: MessagesSendApproval) { approvals.append(approval) }
}

@MainActor
final class MessagesCoordinatorTests: XCTestCase {
  private func approval() -> MessagesSendApproval {
    MessagesSendApproval(conversationName: nil, recipients: [.init(name: "Alice", handle: "+1")], service: "iMessage",
      text: "Hi", target: .chat("c"))
  }

  /// V1-14: a cancellation that lands late must not decline the next request's card.
  func testALateCancellationLeavesTheNextCardOpen() async {
    let coordinator = MessagesCoordinator(defaults: scratchDefaults())
    let first = Task { await coordinator.confirm(approval()) }
    while coordinator.pendingSend == nil { await Task.yield() }
    // Queued before the cancellation's own answer, so its card opens first.
    let second = Task { await coordinator.confirm(approval()) }
    coordinator.answer(false)
    first.cancel()
    let declined = await first.value
    XCTAssertFalse(declined)
    for _ in 0..<20 { await Task.yield() }
    XCTAssertNotNil(coordinator.pendingSend, "The next request's card stays")
    coordinator.answer(true)
    let approved = await second.value
    XCTAssertTrue(approved)
  }

  func testAClickMeantForAnotherSendCardNeverSends() async {
    let defaults = scratchDefaults()
    let coordinator = MessagesCoordinator(defaults: defaults)
    let pending = Task { await coordinator.confirm(approval()) }
    while coordinator.pendingSend == nil { await Task.yield() }
    coordinator.answer(true, to: UUID())
    coordinator.answer(false, to: UUID())
    XCTAssertNotNil(coordinator.pendingSend, "Neither answer was for this card")
    coordinator.answer(false, to: coordinator.pendingSend!.id)
    let sent = await pending.value
    XCTAssertFalse(sent)

    let slow = MessagesCoordinator(defaults: defaults, grantDelay: .seconds(600))
    let next = Task { await slow.confirm(approval()) }
    while slow.pendingSend == nil { await Task.yield() }
    XCTAssertFalse(slow.answer(true, to: slow.pendingSend!.id))
    XCTAssertNotNil(slow.pendingSend, "Too soon to have read what it sends")
    slow.answer(false)
    let sentNext = await next.value
    XCTAssertFalse(sentNext)
  }

  private func choice() -> MessagesRecipientChoice {
    MessagesRecipientChoice(question: "Which Alex do you mean?", options: [
      .init(id: 0, name: "Alex Kim", detail: "+1", lastContact: nil), .init(id: 1, name: "Alex Moreno", detail: "+2", lastContact: nil)])
  }

  func testAPickCountsOnlyForItsOwnCardAndNotAtOnce() async {
    let defaults = scratchDefaults()
    let coordinator = MessagesCoordinator(defaults: defaults)
    let pending = Task { await coordinator.choose(choice()) }
    while coordinator.pendingChoice == nil { await Task.yield() }
    XCTAssertFalse(coordinator.pick(1, for: UUID()))
    XCTAssertFalse(coordinator.pick(nil, for: UUID()))
    XCTAssertTrue(coordinator.pick(1, for: coordinator.pendingChoice!.id))
    let picked = await pending.value
    XCTAssertEqual(picked, 1)
    XCTAssertNil(coordinator.pendingChoice)
    XCTAssertNil(coordinator.pendingSend, "Picking sends nothing")

    let slow = MessagesCoordinator(defaults: defaults, grantDelay: .seconds(600))
    let next = Task { await slow.choose(choice()) }
    while slow.pendingChoice == nil { await Task.yield() }
    XCTAssertFalse(slow.pick(0, for: slow.pendingChoice!.id), "Too soon to have read it")
    XCTAssertTrue(slow.pick(nil, for: slow.pendingChoice!.id), "None of these always counts")
    let none = await next.value
    XCTAssertNil(none)
  }

  /// One card at a time: a name asked about while a send waits gets no card and no answer from it.
  func testOnlyOneMessagesQuestionIsOpen() async {
    let coordinator = MessagesCoordinator(defaults: scratchDefaults())
    let pending = Task { await coordinator.confirm(approval()) }
    while coordinator.pendingSend == nil { await Task.yield() }
    let picked = await coordinator.choose(choice())
    XCTAssertNil(picked)
    XCTAssertNil(coordinator.pendingChoice)
    XCTAssertNotNil(coordinator.pendingSend, "The send still waits")
    coordinator.answer(true)
    let sent = await pending.value
    XCTAssertTrue(sent)
  }

  func testOnlyAHintIsTakenBack() {
    let coordinator = MessagesCoordinator(defaults: scratchDefaults())
    coordinator.report(.needsPrompt)
    coordinator.withdraw([.attachWhileBusy])
    XCTAssertEqual(coordinator.issue, .hint(.needsPrompt))
    coordinator.withdraw([.needsPrompt, .attachWhileBusy])
    XCTAssertNil(coordinator.issue)
    coordinator.report(ComposerSubmission.needsPromptMessage)
    coordinator.withdraw([.needsPrompt])
    XCTAssertEqual(coordinator.issue, .problem(ComposerSubmission.needsPromptMessage), "Its words don't make it a hint")
    coordinator.report(MessagesError.fullDiskAccessRequired)
    XCTAssertEqual(coordinator.issue?.pane, .fullDiskAccess)
    coordinator.report(MessagesError.sendDeclined)
    XCTAssertNil(coordinator.issue?.pane)
  }

  func testStopAndNewChatsCloseTheChoice() async {
    let coordinator = MessagesCoordinator(defaults: scratchDefaults())
    let stopped = Task { await coordinator.choose(choice()) }
    while coordinator.pendingChoice == nil { await Task.yield() }
    // The next request's card opens before the cancellation lands.
    let next = Task { await coordinator.choose(choice()) }
    coordinator.decline()
    stopped.cancel()
    let first = await stopped.value
    XCTAssertNil(first)
    for _ in 0..<20 { await Task.yield() }
    XCTAssertNotNil(coordinator.pendingChoice, "The next request's card stays")
    next.cancel()
    let second = await next.value
    XCTAssertNil(second)
    XCTAssertNil(coordinator.pendingChoice)
  }

  func testApprovalResolvesOnlyFromTheUsersAnswer() async {
    let coordinator = MessagesCoordinator(defaults: scratchDefaults())
    let pending = Task { await coordinator.confirm(approval()) }
    while coordinator.pendingSend == nil { await Task.yield() }
    XCTAssertEqual(coordinator.pendingSend?.text, "Hi")
    coordinator.answer(true)
    let approved = await pending.value
    XCTAssertTrue(approved)
    XCTAssertNil(coordinator.pendingSend)
  }

  func testCancellingTheRequestDeclines() async {
    let coordinator = MessagesCoordinator(defaults: scratchDefaults())
    let pending = Task { await coordinator.confirm(approval()) }
    while coordinator.pendingSend == nil { await Task.yield() }
    pending.cancel()
    let approved = await pending.value
    XCTAssertFalse(approved)
    XCTAssertNil(coordinator.pendingSend)
  }

  func testCloudDisclosureIsRememberedPerProviderOnlyWhenAllowed() throws {
    let defaults = scratchDefaults()
    let coordinator = MessagesCoordinator(defaults: defaults)
    coordinator.requestDisclosure(for: .anthropic, prompt: "summarize")
    XCTAssertNil(coordinator.answerDisclosure(allow: false, to: .anthropic))
    XCTAssertFalse(coordinator.hasDisclosed(.anthropic))
    coordinator.requestDisclosure(for: .anthropic, prompt: "summarize")
    XCTAssertEqual(coordinator.answerDisclosure(allow: true, to: .anthropic), "summarize")
    XCTAssertTrue(coordinator.hasDisclosed(.anthropic))
    XCTAssertFalse(coordinator.hasDisclosed(.gemini))
  }

  func testAClickMeantForOneProvidersCardNeverAllowsTheNext() throws {
    let defaults = scratchDefaults()
    let coordinator = MessagesCoordinator(defaults: defaults, grantDelay: .seconds(60))
    coordinator.requestDisclosure(for: .anthropic, prompt: "summarize")
    XCTAssertNil(coordinator.answerDisclosure(allow: true, to: .gemini), "Not the open card")
    XCTAssertNil(coordinator.answerDisclosure(allow: true, to: .anthropic), "It only just opened")
    XCTAssertEqual(coordinator.cloudDisclosure, .anthropic, "Still waiting")
    XCTAssertFalse(coordinator.hasDisclosed(.anthropic))
    XCTAssertNil(coordinator.answerDisclosure(allow: false, to: .anthropic))
    XCTAssertNil(coordinator.cloudDisclosure, "Cancel always counts")
  }

  func testMessagesCommandIsRecognizedAndRemovedFromThePrompt() {
    let commands = ComposerCommands("/messages who texted me last?")
    XCTAssertTrue(commands.messages)
    XCTAssertEqual(commands.prompt, "who texted me last?")
    XCTAssertFalse(ComposerCommands("see ~/messages folder").messages)
  }
}

/// Records what `MessagesTools` asks, and answers from fixed lists.
actor RecordingMessagesGate: MessagesAccessGate {
  private let allowsReads: Bool
  private let allowsSearch: Bool
  private let allowedChats: Set<String>
  private(set) var reads: [(chatGUID: String, name: String)] = []
  private(set) var searches: [String] = []
  private(set) var previewChecks: [String] = []
  private(set) var messageTextMarks = 0
  private(set) var contactMarks = 0
  private(set) var participants: [[String]] = []

  init(allowsReads: Bool = true, allowsSearch: Bool = true, allowedChats: Set<String> = []) {
    self.allowsReads = allowsReads
    self.allowsSearch = allowsSearch
    self.allowedChats = allowedChats
  }

  func mayRead(chatGUID: String, name: String, participants: [String]) async -> Bool {
    reads.append((chatGUID, name))
    self.participants.append(participants)
    return allowsReads
  }

  func maySearch(query: String) async -> Bool {
    searches.append(query)
    return allowsSearch
  }

  func isAllowed(chatGUID: String) async -> Bool {
    previewChecks.append(chatGUID)
    return allowedChats.contains(chatGUID)
  }

  func didReturnMessageText() async { messageTextMarks += 1 }
  func didReturnContactDetails() async { contactMarks += 1 }
}

/// Allows every read without a card, for tests of what the tools return.
struct AllowingMessagesGate: MessagesAccessGate {
  func mayRead(chatGUID: String, name: String, participants: [String]) async -> Bool { true }
  func maySearch(query: String) async -> Bool { true }
  func isAllowed(chatGUID: String) async -> Bool { true }
  func didReturnMessageText() async {}
}

/// Holds every read back, as F30's gate does on a provider-search request.
private struct RestartingMessagesGate: MessagesAccessGate {
  func mayRead(chatGUID: String, name: String, participants: [String]) async -> Bool { true }
  func maySearch(query: String) async -> Bool { true }
  func isAllowed(chatGUID: String) async -> Bool { true }
  func didReturnMessageText() async throws { throw ProviderSearchRestart() }
}

// MARK: Gated tools (F32)

extension MessagesToolsTests {
  /// F30: every tool that returns message text hands back the restart, never the text.
  func testProviderSearchRestartHoldsEveryReadBack() async {
    var tools = tools()
    tools.gate = RestartingMessagesGate()
    let calls: [(String, [String: CodexValue])] = [("list_conversations", [:]),
      ("get_messages", ["chat_id": .string(MessagesFixture.aliceChat)]), ("search_messages", ["query": .string("Luna")])]
    for (name, arguments) in calls {
      let result = await tools.execute(name: name, arguments: .object(arguments))
      XCTAssertTrue(result.terminal, name)
      XCTAssertEqual(result.stop, .restart, name)
      XCTAssertEqual(result.text, "The request was restarted.", name)
    }
  }

  // MARK: Fitting the room left

  /// Tools with room for a result of `tokens`, less the 16 kept for the loops' wrappers.
  private func tools(room tokens: Int, gate: RecordingMessagesGate? = nil) -> MessagesTools {
    var tools = tools()
    let budget = ToolStepBudget()
    budget.measure(ContextBudget(contextWindow: tokens * 2 + 1_024, outputTokens: 1_024, overheadTokens: 0), usedTokens: 0)
    tools.stepBudget = budget
    if let gate { tools.gate = gate }
    return tools
  }

  private func fill(_ count: Int, bytes: Int) { MessagesFixture.fillAliceChat(count, bytes: bytes, at: database.url) }

  func testMessagesThatDoNotFitArePagedFromTheNewest() async throws {
    fill(30, bytes: 600)
    let result = await tools(room: 2_000).execute(name: "get_messages", arguments: .object(["chat_id": .string(MessagesFixture.aliceChat)]))
    XCTAssertLessThanOrEqual(ContextEstimate.tokens(result.text), 2_000)
    let output = try json(result)
    let messages = try XCTUnwrap(output["messages"].array)
    XCTAssertGreaterThan(messages.count, 3)
    XCTAssertLessThan(messages.count, 30)
    XCTAssertTrue(messages.last?["text"].string?.hasPrefix("plan 29 ") == true, "The newest are kept")
    XCTAssertEqual(output["truncated"], .bool(true))
    // The next page takes up where this one stopped.
    let before = try XCTUnwrap(output["next_before"].integer)
    let next = try json(await tools(room: 2_000).execute(name: "get_messages", arguments: .object([
      "chat_id": .string(MessagesFixture.aliceChat), "before": .number(Double(before))])))
    XCTAssertTrue(next["messages"].array?.last?["text"].string?.hasPrefix("plan \(29 - messages.count) ") == true)
  }

  func testOneMessageTooLongForTheRoomComesCutShort() async throws {
    fill(1, bytes: 1_900)
    let output = try json(await tools(room: 400).execute(name: "get_messages", arguments: .object(["chat_id": .string(MessagesFixture.aliceChat)])))
    XCTAssertEqual(output["messages"].array?.count, 1)
    XCTAssertTrue(output["messages"].array?.first?["text"].string?.hasPrefix("plan 0 ") == true)
    XCTAssertEqual(output["truncated"], .bool(true))
  }

  func testSearchKeepsMatchesBeforeTheirSurroundings() async throws {
    fill(12, bytes: 300)
    let search = CodexValue.object(["query": .string("plan"), "limit": .number(5)])
    let whole = try json(await tools(room: 20_000).execute(name: "search_messages", arguments: search))
    XCTAssertNil(whole["truncated"].bool)
    XCTAssertTrue(whole["results"].array?.contains { $0["context_before"].array?.isEmpty == false } == true)
    let result = await tools(room: 1_200).execute(name: "search_messages", arguments: search)
    XCTAssertLessThanOrEqual(ContextEstimate.tokens(result.text), 1_200)
    let fitted = try json(result)
    XCTAssertEqual(fitted["results"].array?.count, 5, "Every match")
    XCTAssertTrue(fitted["results"].array?.allSatisfy { $0["context_before"].array?.isEmpty == true } == true)
    XCTAssertEqual(fitted["truncated"], .bool(true))
  }

  func testAConversationListThatDoesNotFitDropsTheLast() async throws {
    let whole = try json(await tools(room: 20_000).execute(name: "list_conversations", arguments: .object([:])))
    XCTAssertNil(whole["truncated"].bool)
    let result = await tools(room: 260).execute(name: "list_conversations", arguments: .object([:]))
    XCTAssertLessThanOrEqual(ContextEstimate.tokens(result.text), 260)
    let fitted = try json(result)
    let kept = try XCTUnwrap(fitted["conversations"].array)
    XCTAssertEqual(kept, Array(try XCTUnwrap(whole["conversations"].array).prefix(kept.count)))
    XCTAssertLessThan(kept.count, 3)
    XCTAssertEqual(fitted["truncated"], .bool(true))
  }

  /// A large group's participants alone are longer than the smallest room: an allowed read still
  /// returns the newest message.
  func testALargeGroupLeavesRoomForItsMessages() async throws {
    let date = AppleMessageDate.nanoseconds(MessagesFixture.start.addingTimeInterval(2_000))
    MessagesFixture.execute("INSERT INTO chat (ROWID, guid, chat_identifier, style) VALUES (900, 'any;+;big', 'big', 43);"
      + (0..<40).map { "INSERT INTO handle (ROWID, id) VALUES (\(900 + $0), '+1555999\(1_000 + $0)');"
        + "INSERT INTO chat_handle_join VALUES (900, \(900 + $0));" }.joined()
      + "INSERT INTO message (ROWID, guid, text, handle_id, date, is_from_me) VALUES (900, 'g900', '集合\(String(repeating: "場所", count: 150))', 900, \(date), 0);"
      + "INSERT INTO chat_message_join VALUES (900, 900, \(date));", at: database.url)
    let smallest = ToolStepBudget.smallestResult
    let calls: [(String, [String: CodexValue])] = [("get_messages", ["chat_id": .string("any;+;big")]),
      ("search_messages", ["query": .string("集合")]), ("list_conversations", [:])]
    for (name, arguments) in calls {
      let gate = RecordingMessagesGate(allowedChats: ["any;+;big"])
      let result = await tools(room: smallest, gate: gate).execute(name: name, arguments: .object(arguments))
      XCTAssertTrue(result.success, "\(name): \(result.text)")
      XCTAssertLessThanOrEqual(ContextEstimate.tokens(result.text), smallest, name)
      let output = try json(result), marks = await gate.messageTextMarks
      XCTAssertEqual(output["truncated"], .bool(true), name)
      XCTAssertEqual(marks, name == "list_conversations" ? 0 : 1, name)
      if name != "list_conversations" { XCTAssertTrue(result.text.contains("集合"), result.text) }
    }
  }

  func testNoRoomAnswersWithoutAskingOrMarkingTheChat() async {
    let gate = RecordingMessagesGate()
    let tools = tools(room: ToolStepBudget.smallestResult - 1, gate: gate)
    for (name, arguments) in [("get_messages", ["chat_id": CodexValue.string(MessagesFixture.aliceChat)]),
                              ("search_messages", ["query": .string("Luna")]), ("list_conversations", [:]),
                              ("search_contacts", ["query": .string("Alice")])] {
      let result = await tools.execute(name: name, arguments: .object(arguments))
      XCTAssertFalse(result.success, name)
      XCTAssertFalse(result.terminal, name)
      XCTAssertEqual(result.text, MessagesTools.noRoom, name)
    }
    let asked = await gate.reads.count + gate.searches.count, marks = await gate.messageTextMarks
    XCTAssertEqual(asked, 0, "Nobody is asked about a read that can't be returned")
    XCTAssertEqual(marks, 0)
  }

  private func gated(_ gate: RecordingMessagesGate) -> MessagesTools {
    var tools = tools()
    tools.gate = gate
    return tools
  }

  private func read(_ chatID: String, with tools: MessagesTools) async -> AgentToolResult {
    await tools.execute(name: "get_messages", arguments: .object(["chat_id": .string(chatID)]))
  }

  func testWithoutAGateNoMessageTextIsReturned() async throws {
    let allowed = try json(await tools().execute(name: "list_conversations", arguments: .object([:])))
    XCTAssertEqual(allowed["conversations"].array?.first?["last_message"]["text"].string, "Bringing snacks 🍿")

    let ungated = MessagesTools(database: database, contacts: FixtureContacts(), confirmSend: { _ in false })
    let list = try json(await ungated.execute(name: "list_conversations", arguments: .object([:])))
    let conversations = try XCTUnwrap(list["conversations"].array)
    XCTAssertEqual(conversations.count, allowed["conversations"].array?.count, "Names and times are still listed")
    for conversation in conversations {
      XCTAssertNotEqual(conversation["last_message"], .null)
      XCTAssertEqual(conversation["last_message"]["text"], .null)
      XCTAssertEqual(conversation["last_message"]["reaction"], .null)
    }
    for (name, arguments) in [("get_messages", ["chat_id": CodexValue.string(MessagesFixture.aliceChat)]),
                              ("search_messages", ["query": .string("Luna")])] {
      let result = await ungated.execute(name: name, arguments: .object(arguments))
      XCTAssertFalse(result.success, name)
      XCTAssertEqual(result.text, MessagesTools.declinedResult, name)
    }
  }

  func testReadAsksWithChatName() async throws {
    let gate = RecordingMessagesGate()
    let output = try json(await read(MessagesFixture.groupChat, with: gated(gate)))
    XCTAssertEqual(output["messages"].array?.first?["text"].string, "Who's bringing the tent?")
    let reads = await gate.reads
    XCTAssertEqual(reads.map(\.chatGUID), [MessagesFixture.groupChat])
    XCTAssertEqual(reads.map(\.name), ["Weekend Trip"])
    let direct = RecordingMessagesGate()
    _ = try json(await read(MessagesFixture.aliceChat, with: gated(direct)))
    let directNames = await direct.reads.map(\.name)
    XCTAssertEqual(directNames, ["Alice Smith"], "A direct chat is named as summary(of:) names it")
    let members = await gate.participants
    XCTAssertEqual(members.first?.contains("Alice Smith"), true, "Anyone in a group can name it, so the card names its members")
    XCTAssertGreaterThan(members.first?.count ?? 0, 1)
    let number = await direct.participants
    XCTAssertEqual(number, [["+15551230001"]])
  }

  /// Names and numbers are free to read, but a later lookup asks before a model can put them in a query.
  func testNamesAndNumbersMarkTheChat() async {
    let calls: [(String, [String: CodexValue], Int)] = [
      ("list_conversations", [:], 1), ("search_contacts", ["query": .string("Alice")], 1),
      ("search_contacts", ["query": .string("Nobody at all")], 0),
    ]
    for (name, arguments, expected) in calls {
      let gate = RecordingMessagesGate()
      let result = await gated(gate).execute(name: name, arguments: .object(arguments))
      XCTAssertTrue(result.success, result.text)
      let marks = await gate.contactMarks
      XCTAssertEqual(marks, expected, "\(name) \(arguments)")
    }
    // A send answers with who got it, and one that can't be delivered names the handle.
    for (recipient, isReachable) in [("Alice", true), ("+15559990000", false)] {
      let gate = RecordingMessagesGate(), runner = RecordingRunner()
      if !isReachable {
        runner.result = ProcessOutput(status: 1, output: "", error: "execution error: Messages got an error: Can’t get participant. (-1728)")
      }
      var tools = tools(runner: runner) { _ in true }
      tools.gate = gate
      _ = await tools.execute(name: "send_message",
                              arguments: .object(["recipient": .string(recipient), "text": .string("Hi")]))
      let marks = await gate.contactMarks
      XCTAssertEqual(marks, 1, recipient)
    }
  }

  func testDeclinedReadReturnsNoText() async {
    let gate = RecordingMessagesGate(allowsReads: false)
    let result = await read(MessagesFixture.aliceChat, with: gated(gate))
    XCTAssertFalse(result.success)
    XCTAssertFalse(result.terminal, "The model carries on without the data")
    XCTAssertEqual(result.text, MessagesTools.declinedResult)
    let marks = await gate.messageTextMarks
    XCTAssertEqual(marks, 0)
  }

  func testUnknownChatIDFailsWithoutAsking() async {
    let gate = RecordingMessagesGate()
    let result = await read("iMessage;-;+19999999999", with: gated(gate))
    XCTAssertFalse(result.success)
    XCTAssertEqual(result.text, MessagesError.chatNotFound.localizedDescription)
    let reads = await gate.reads
    XCTAssertTrue(reads.isEmpty)
  }

  func testSearchAsksWithQuery() async throws {
    let gate = RecordingMessagesGate()
    let output = try json(await gated(gate).execute(name: "search_messages", arguments: .object(["query": .string("café")])))
    XCTAssertEqual(output["results"].array?.count, 1)
    let searches = await gate.searches
    XCTAssertEqual(searches, ["café"])
  }

  func testDeclinedSearchReturnsNoText() async {
    let gate = RecordingMessagesGate(allowsSearch: false)
    let result = await gated(gate).execute(name: "search_messages", arguments: .object(["query": .string("café")]))
    XCTAssertFalse(result.success)
    XCTAssertEqual(result.text, MessagesTools.declinedResult)
    XCTAssertFalse(result.text.contains("Luna"))
    let marks = await gate.messageTextMarks
    XCTAssertEqual(marks, 0)
  }

  func testListHidesPreviewsOfChatsNotAllowed() async throws {
    let gate = RecordingMessagesGate(allowedChats: [MessagesFixture.aliceChat])
    let result = await gated(gate).execute(name: "list_conversations", arguments: .object([:]))
    let output = try json(result)
    let conversations = try XCTUnwrap(output["conversations"].array)
    let byID = Dictionary(uniqueKeysWithValues: conversations.compactMap { c in c["chat_id"].string.map { ($0, c) } })
    let group = try XCTUnwrap(byID[MessagesFixture.groupChat])
    XCTAssertEqual(group["name"].string, "Weekend Trip", "Names stay free")
    XCTAssertEqual(group["last_message"]["text"], .null)
    XCTAssertEqual(group["last_message"]["reaction"], .null)
    XCTAssertNotEqual(group["last_message"]["date"], .null, "Times stay free")
    let carol = try XCTUnwrap(byID[MessagesFixture.carolChat])
    XCTAssertEqual(carol["last_message"]["text"], .null)
    let alice = try XCTUnwrap(byID[MessagesFixture.aliceChat])
    XCTAssertEqual(alice["last_message"]["text"].string, "Yes! 7pm at Café Luna")
    let checked = await gate.previewChecks
    XCTAssertEqual(Set(checked), [MessagesFixture.aliceChat, MessagesFixture.groupChat, MessagesFixture.carolChat])
    for hidden in ["snacks", "Package delivered"] {
      XCTAssertFalse(result.text.contains(hidden), "No hidden preview leaks anywhere in the result")
    }
  }

  func testPreviewAndSearchHitsMarkMessageText() async throws {
    let shown = RecordingMessagesGate(allowedChats: [MessagesFixture.aliceChat])
    _ = try json(await gated(shown).execute(name: "list_conversations", arguments: .object([:])))
    let shownMarks = await shown.messageTextMarks
    XCTAssertEqual(shownMarks, 1, "A shown preview is message text")

    let hidden = RecordingMessagesGate()
    _ = try json(await gated(hidden).execute(name: "list_conversations", arguments: .object([:])))
    let hiddenMarks = await hidden.messageTextMarks
    XCTAssertEqual(hiddenMarks, 0, "A list with no previews")

    let hit = RecordingMessagesGate()
    _ = try json(await gated(hit).execute(name: "search_messages", arguments: .object(["query": .string("tent")])))
    let hitMarks = await hit.messageTextMarks
    XCTAssertEqual(hitMarks, 1)

    let miss = RecordingMessagesGate()
    let none = try json(await gated(miss).execute(name: "search_messages", arguments: .object(["query": .string("zebra")])))
    XCTAssertEqual(none["results"].array?.count, 0)
    let missMarks = await miss.messageTextMarks
    XCTAssertEqual(missMarks, 0, "A search with no hits")

    let read = RecordingMessagesGate()
    _ = try json(await self.read(MessagesFixture.aliceChat, with: gated(read)))
    let readMarks = await read.messageTextMarks
    XCTAssertEqual(readMarks, 1)
  }
}

extension MessagesFixture {
  /// Adds `count` messages of `bytes` to Alice's chat, after the fixture's, with IDs from 100.
  static func fillAliceChat(_ count: Int, bytes: Int, at url: URL) {
    for index in 0..<count {
      let date = AppleMessageDate.nanoseconds(start.addingTimeInterval(1_000 + Double(index)))
      execute("""
        INSERT INTO message (ROWID, guid, text, handle_id, date, is_from_me)
          VALUES (\(100 + index), 'g\(100 + index)', 'plan \(index) \(String(repeating: "x", count: bytes))', 1, \(date), 0);
        INSERT INTO chat_message_join VALUES (1, \(100 + index), \(date));
        """, at: url)
    }
  }
}

extension AppleMessageDate {
  static func nanoseconds(_ date: Date) -> Int64 {
    Int64((date.timeIntervalSinceReferenceDate * 1_000_000_000).rounded())
  }
}
