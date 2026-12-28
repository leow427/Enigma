import XCTest
@testable import Enigma

/// F42's parts: which links count, what a question asks of a page, how a page is fitted, and why one can't be read.
@MainActor
final class LinkedPageTests: XCTestCase {
  // MARK: Links

  func testLinksInAMessage() {
    let cases: [(String, [String], writtenOut: [Bool])] = [
      ("Summarize https://acme.example/a?b=1#c, please.", ["https://acme.example/a?b=1#c"], [true]),
      ("(see http://acme.example/x)", ["http://acme.example/x"], [true]),
      ("What's on www.acme.com?", ["https://www.acme.com"], [true]),
      ("Is acme.com/plans any good", ["https://acme.com/plans"], [false]),
      ("Look at README.md and setup.py", [], []),
      ("Mail me at sam@acme.com", [], []),
      ("Open file:///etc/passwd or ftp://acme.example/x", [], []),
      ("https://user:pass@acme.example/", [], []),
      ("Nothing here.", [], []),
      ("Run `curl https://acme.example/api`", ["https://acme.example/api"], [false]),
      ("```\nlet a = \"https://acme.example/api\"\n```", ["https://acme.example/api"], [false]),
      ("<a href=\"https://acme.example/x\">", ["https://acme.example/x"], [false]),
      ("{\"url\": \"https://acme.example/x\"}", ["https://acme.example/x"], [false]),
      ("He said \"https://acme.example/x\" is best", ["https://acme.example/x"], [true]),
      ("What does https://acme.example/a? say", ["https://acme.example/a"], [true]),
      ("Is https://acme.example/a?b=1?", ["https://acme.example/a?b=1"], [true]),
      ("**https://acme.example/a** or _https://acme.example/b_", ["https://acme.example/a", "https://acme.example/b"], [true, true]),
      ("(https://acme.example/wiki/A_(b)), [x](https://acme.example/c) [https://acme.example/d](https://acme.example/d)",
       ["https://acme.example/wiki/A_(b)", "https://acme.example/c", "https://acme.example/d", "https://acme.example/d"], [true, true, true, true]),
      ("fetch('https://acme.example/a').then(go)", ["https://acme.example/a"], [false]),
      ("“https://acme.example/a”…", ["https://acme.example/a"], [true]),
      ("HTTPS://ACME.example/a", ["HTTPS://ACME.example/a"], [true]),
      ("http://localhost:3000/x https://[::1]/ www. https://", ["http://localhost:3000/x", "https://[::1]/"], [true, true]),
      ("Look at `acme.com/plans`", ["https://acme.com/plans"], [false]),
      ("总结 https://acme.example/a。谢谢", ["https://acme.example/a"], [true]),
      ("（https://acme.example/a）、https://acme.example/b！", ["https://acme.example/a", "https://acme.example/b"], [true, true]),
      ("https://zh.wikipedia.example/wiki/中文", ["https://zh.wikipedia.example/wiki/%E4%B8%AD%E6%96%87"], [true]),
      ("Compare https://a.example/ and https://b.example/", ["https://a.example/", "https://b.example/"], [true, true]),
    ]
    for (text, links, writtenOut) in cases {
      let found = PastedLinks.all(in: text)
      XCTAssertEqual(found.map(\.url.absoluteString), links, text)
      XCTAssertEqual(found.map(\.isWrittenOut), writtenOut, text)
    }
  }

  func testLinksAQuestionAsksAbout() {
    let link = "https://acme.example/a"
    XCTAssertEqual(PastedLinks.asked(in: "Summarize \(link) (that's \(link)/ again)").map(\.absoluteString), [link], "Once each")
    XCTAssertEqual(PastedLinks.asked(in: (1...5).map { "https://acme.example/\($0)" }.joined(separator: " ")).count, 5)
    let pasted = String(repeating: "Notes from a meeting about nothing. ", count: 80)
    XCTAssertEqual(PastedLinks.asked(in: "Fix the grammar: \(pasted) \(link)"), [], "A long paste is something to work on")
    for offline in ["Without browsing the internet, what might \(link) be?", "Don't open the link: what might \(link) be?",
                    "Stay offline. What is \(link)?", "From your own knowledge, what is \(link)?", "Please don't automatically open it: \(link)",
                    "What might \(link) be? Never click on that link.", "Guess what \(link) says without you opening it",
                    "Don't use the internet. What might \(link) be?", "Without the internet, what might \(link) be?",
                    "I don't want you opening the link, is \(link) a phishing address?", "I do not want you to visit the site. What is \(link)?",
                    "I don’t want Enigma opening it: \(link)", "You don't need to open the link, what does \(link) look like to you?",
                    "I would rather we don't open it. What is \(link)?", "I'd rather you didn't open the link \(link)", "No need to open the page, what is \(link)?",
                    "Don't use the web to look at it: \(link)", "Don't use web search or open any links. What might \(link) be?",
                    "Don't search the web or open the link. What might \(link) be?", "Don't use web search or the internet. What might \(link) be?",
                    "Don't open \(link), what might it be?", "What can you tell without opening \(link)?", "Avoid opening \(link)"] {
      XCTAssertEqual(PastedLinks.asked(in: offline), [], offline)
    }
    // Ruling out a search isn't ruling out the page.
    for noSearch in ["Don't search the web, what is \(link)?", "No web search needed, just summarize \(link)",
                     "Without searching, what does \(link) say?", "Why are there no search results on \(link)?",
                     "Don't use web search, just summarize \(link)", "Don’t use the web search tool. What is \(link)?",
                     "Without using web search, how long does a refund take, per \(link)?", "Don't use the web to search, summarize \(link)",
                     "Don't do any web searches, only open \(link)", "You don't need to search, just open \(link)"] {
      XCTAssertEqual(PastedLinks.asked(in: noSearch).map(\.absoluteString), [link], noSearch)
    }
    // Someone who'd rather not open it themselves is asking for just that.
    for forMe in ["Summarize \(link) so I don't have to open it", "I don't want to open the link, what does it say? \(link)",
                  "What does \(link) say? I don't need to click the link, do I?", "Summarize \(link) without me opening it",
                  "Summarize \(link) without having to visit the page", "I don't open links from strangers. What's \(link)?",
                  "Summarize \(link) without me having to search or open it", "I don't want to open \(link), what does it say?",
                  "Tell us what \(link) says so we don't have to open it"] {
      XCTAssertEqual(PastedLinks.asked(in: forMe).map(\.absoluteString), [link], forMe)
    }
    let long = "https://acme.example/" + String(repeating: "x", count: 3_000)
    XCTAssertEqual(PastedLinks.asked(in: "Summarize \(long)").map(\.absoluteString), [long], "All of it, and its own length doesn't count")
  }

  /// A model may tidy an address, and it still opens the person's. Anything else about it differs: refused.
  func testWhichSpellingsNameTheSamePage() throws {
    let own = [URL(string: "https://www.Acme.example/Docs/a%20b/?q=1&r=2#top")!, URL(string: "http://acme.example:8080/x")!]
    for same in ["https://acme.example/Docs/a%20b?q=1&r=2", "http://www.acme.example/Docs/a%20b/?q=1&r=2", " www.acme.example/Docs/a%20b?q=1&r=2 ",
                 "https://www.acme.example:443/Docs/a%20b/?q=1&r=2#other"] {
      XCTAssertEqual(PastedLinks.link(named: same, among: own), own[0], same)
    }
    XCTAssertEqual(PastedLinks.link(named: "http://acme.example:8080/x/", among: own), own[1])
    for other in ["https://acme.example/docs/a%20b?q=1&r=2", "https://acme.example/Docs/a%20b?q=1", "https://acme.example/Docs/a%20b?q=1&r=2&s=3",
                  "https://acme.example.evil.example/Docs/a%20b?q=1&r=2", "https://evil.example/https://acme.example:8080/x", "https://acme.example/x",
                  "https://sam:pw@acme.example:8080/x", "javascript:alert(1)", "file:///x", "", "acme.example"] {
      XCTAssertNil(PastedLinks.link(named: other, among: own), other)
    }
  }

  // MARK: The question

  func testWhatAQuestionAsksOfThePage() {
    let link = "https://acme.example/a"
    for whole in ["Summarize \(link)", link, "\(link) tldr", "What does this page say? \(link)", "Give me three bullet points on \(link)",
                  "Translate \(link) into French", "/think explain this article \(link)", "Résumé? \(link)".replacingOccurrences(of: "Résumé", with: "Summary")] {
      let question = LinkQuestion(whole)
      XCTAssertTrue(question.isAboutWholePage && question.needsPage && !question.mentionsInPassing, "\(whole): \(question)")
    }
    let refund = LinkQuestion("How long does a refund take, per \(link)?")
    XCTAssertFalse(refund.isAboutWholePage)
    XCTAssertTrue(refund.subject.contains("refund"), refund.subject)
    XCTAssertFalse(refund.subject.contains("acme"), "The link isn't something to look for")
    XCTAssertTrue(LinkQuestion("What does the article say about whales? \(link)").needsPage)
    for passing in ["Write an email to Sam with \(link) in it", "How do I fix CORS on \(link)", "Please draft a tweet for \(link)"] {
      XCTAssertTrue(LinkQuestion(passing).mentionsInPassing, passing)
    }
    XCTAssertFalse(LinkQuestion("Write a summary of \(link)").mentionsInPassing, "It needs the page")
  }

  func testALocalModelIsAskedToOpenTheLinkFirst() {
    let link = "https://acme.example/a"
    let cloud = Route(mode: .cloud, providerID: CloudProviderID.openAI.rawValue, modelID: "gpt", usesNetwork: true)
    func required(_ draft: String, on route: Route = NativeToolRequestTests.localRoute) -> String? {
      NativeToolPlan.make(.init(typed: ComposerCommands(draft), hasSelection: false, hasFiles: false, hasScreenshot: false,
                                searchesAutomatically: true)).openingLinks(in: draft, on: route).requiredTool
    }
    XCTAssertEqual(required("Summarize \(link)"), "read_page")
    XCTAssertNil(required("Hello"))
    XCTAssertNil(required("Write an email with \(link) in it"))
    XCTAssertNil(required("What does `curl \(link)` do?"))
    XCTAssertEqual(required("/search reviews of \(link)"), "web_search", "What was typed comes first")
    XCTAssertNil(required("Summarize \(link)", on: cloud), "A larger model decides")
  }

  // MARK: Fitting

  private func passages(_ texts: [String], _ question: String, endsEarly: Bool = false) -> PagePassages {
    PagePassages(blocks: texts.map { ArticleBlock(kind: .paragraph, text: $0) }, question: LinkQuestion(question), endsEarly: endsEarly)
  }

  func testAPageIsCutToTheRoomThereIs() {
    let texts = (0..<200).map { "Paragraph \($0) is about gardens and \"quoted\" weather, at some length, with a line\nbreak in it. "
      + ($0 == 150 ? "Refunds take thirty days. " : "") + String(repeating: "More words follow here. ", count: 10) }
    let whole = passages(texts, "Summarize this")
    XCTAssertTrue(whole.text(bytes: .max).isWhole)
    for question in ["Summarize this", "How long do refunds take?"] {
      let page = passages(texts, question)
      for bytes in [0, 5, 40, 300, 2_000, 20_000] {
        let (text, isWhole) = page.text(bytes: bytes)
        XCTAssertFalse(isWhole)
        XCTAssertLessThanOrEqual(WebSearchExcerpts.encodedBytes(text), bytes + 8, "\(question) \(bytes)")
        if bytes >= 2_000 { XCTAssertGreaterThan(WebSearchExcerpts.encodedBytes(text), bytes / 2, "\(question) \(bytes): most of the room is used") }
      }
    }
    let start = passages(texts, "Summarize this").text(bytes: 3_000).text
    XCTAssertTrue(start.hasPrefix("Paragraph 0 "))
    XCTAssertTrue(start.hasSuffix("…"))
    XCTAssertFalse(start.contains("thirty days"))
    let best = passages(texts, "How long do refunds take?").text(bytes: 6_000).text
    XCTAssertTrue(best.contains("thirty days"))
    let numbers = best.matches(of: #/Paragraph (\d+) /#).compactMap { Int($0.output.1) }
    XCTAssertEqual(numbers, numbers.sorted(), "In the page's order")
  }

  func testAQuestionThatMatchesNothingGetsTheStart() {
    let texts = (0..<200).map { "Paragraph \($0) is about gardens. " + String(repeating: "More words follow here. ", count: 10) }
    XCTAssertTrue(passages(texts, "Wie lange dauert Zebrafrist?").text(bytes: 3_000).text.hasPrefix("Paragraph 0 "))
  }

  func testAPageWhoseDownloadStoppedIsNeverWhole() {
    XCTAssertFalse(passages(["Short."], "Summarize", endsEarly: true).text(bytes: .max).isWhole)
  }

  // MARK: Reading

  /// "Paste its text here" has to work, and so does whatever else there is to answer from.
  func testAPageThatCannotBeReadStopsOnlyAQuestionWithNothingElse() async throws {
    let client = FakeSearchHTTPClient()
    client.stub(link, .response(status: 403, body: Data()))
    let reader = reader(client)
    do {
      _ = try await reader.evidence(for: "Summarize the article at \(link)") { _ in }
      XCTFail("Nothing to answer from")
    } catch { XCTAssertTrue(error is LinkedPageError, "\(error)") }
    let pasted = String(repeating: "You can read about the plan on this page. ", count: 12)
    let withText = try await reader.evidence(for: "Summarize \(link). It says: \(pasted)") { _ in }
    XCTAssertEqual(withText.notes.count, 1)
    XCTAssertEqual(withText.lines.count, 1)
    let withMore = try await reader.evidence(for: "Summarize \(link)", hasMore: true) { _ in }
    XCTAssertEqual(withMore.notes.count, 1)
  }

  func testASlowSiteIsGivenUpOn() async {
    let client = FakeSearchHTTPClient()
    client.stub(link, .hang)
    let found = await failure(client, limit: .milliseconds(20))
    XCTAssertEqual(found, .unreachable)
    XCTAssertEqual(client.cancellations, 1)
  }

  /// Stopping isn't a page that couldn't be read.
  func testStopping() async {
    let client = FakeSearchHTTPClient()
    client.stub(link, .hang)
    let reader = reader(client), link = link
    let task = Task { try await reader.read(link, for: LinkQuestion("Summarize")) }
    await client.waitForRequests(1)
    task.cancel()
    do { _ = try await task.value; XCTFail("Not stopped") } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
  }

  /// PDFKit can't be stopped, and some PDFs keep it busy for minutes. Neither the limit nor Stop waits for it.
  func testASlowPDFHoldsUpNeitherTheLimitNorStop() async throws {
    let client = FakeSearchHTTPClient(), isReading = LockedBox(false), finish = DispatchSemaphore(value: 0)
    client.stub(link, .response(status: 200, headers: ["Content-Type": "application/pdf"], body: Data("%PDF-1.7".utf8)))
    defer { for _ in 0..<2 { finish.signal() } }
    func read(limit: Duration) async -> (any Error)? {
      let reader = LinkedPageReader(client: client, networkGuard: NetworkGuard(resolver: FakeHostResolver(table: [:])), extractor: ArticleExtractor(),
                                    pdfLimit: limit, pdfPages: { _ in
        isReading.update { $0 = true }
        _ = finish.wait(timeout: .now() + 10)
        return (nil, ["Words"])
      })
      do { _ = try await reader.read(link, for: LinkQuestion("Summarize")); return nil } catch { return error }
    }
    var started = ContinuousClock.now
    let slow = await read(limit: .milliseconds(50))
    XCTAssertEqual(slow as? LinkedPageFailure, .pdfTooSlow)
    XCTAssertLessThan(started.duration(to: .now), .seconds(5))

    isReading.update { $0 = false }
    started = .now
    let reading = Task { await read(limit: .seconds(60)) }
    for _ in 0..<5_000 where !isReading.value { try await Task.sleep(for: .milliseconds(1)) }
    reading.cancel()
    let stopped = await reading.value
    XCTAssertTrue(stopped is CancellationError, "\(String(describing: stopped))")
    XCTAssertLessThan(started.duration(to: .now), .seconds(5))
  }

  /// A PDF gets File Mode's limit, and only from a client that reads PDFs.
  func testTheClientReadsAPDFOnlyForALink() async throws {
    defer { SearchStubProtocol.reset() }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [SearchStubProtocol.self]
    let address = URL(string: "https://a.example/paper.pdf")!
    for (type, isRead) in [("application/pdf", true), ("application/octet-stream", true), ("image/png", false)] {
      SearchStubProtocol.reply = { _ in (200, ["Content-Type": type], Data(count: 4_000)) }
      let linked = try await URLSessionSearchHTTPClient(configuration: configuration, pdfBytes: 3_000).send(URLRequest(url: address), maximumBytes: 1_000)
      XCTAssertEqual(linked.body.count, isRead ? 3_000 : 0, type)
      XCTAssertEqual(linked.truncated, isRead, type)
      let search = try await URLSessionSearchHTTPClient(configuration: configuration).send(URLRequest(url: address), maximumBytes: 1_000)
      XCTAssertEqual(search.body.count, 0, "\(type) in a search")
    }
    SearchStubProtocol.reply = { _ in (200, ["Content-Type": "text/html"], Data(count: 4_000)) }
    let page = try await URLSessionSearchHTTPClient(configuration: configuration, pdfBytes: 3_000).send(URLRequest(url: address), maximumBytes: 1_000)
    XCTAssertEqual(page.body.count, 1_000, "A page keeps its own limit")
  }

  // MARK: The tool

  func testNoRoomAndWrongArguments() async {
    let client = FakeSearchHTTPClient()
    let steps = ToolStepBudget()
    steps.measure(ContextBudget(contextWindow: 8_192, outputTokens: 1_024, overheadTokens: 1_024), usedTokens: 6_100)
    let tool = tool(client, "Summarize \(link)", budget: steps)
    let result = await tool.execute(name: "read_page", arguments: .object(["url": .string(link.absoluteString)]))
    XCTAssertEqual(result.text, ReadPageTool.noRoom)
    for arguments in [CodexValue.object([:]), .object(["url": .number(1)]), .object(["url": .string(link.absoluteString), "note": .string("x")]), .string("x")] {
      let wrong = await tool.execute(name: "read_page", arguments: arguments)
      XCTAssertTrue(wrong.text.hasPrefix("Invalid tool arguments"), wrong.text)
    }
    XCTAssertTrue(client.requests.isEmpty)
  }

  // MARK: Models without tools

  /// Room for fewer pages than were linked: the model and the person hear which one it didn't get.
  func testAPageThereIsNoRoomForIsNamed() async throws {
    let pages = (1...3).map { index in
      WebSearchResult(source: WebSearchSource(title: "Page \(index)", url: URL(string: "https://site\(index).example/a")!, isLinkedPage: true),
                      snippets: [String(repeating: "Whales sing. ", count: 200)], kind: .page,
                      passages: passages((0..<20).map { _ in String(repeating: "Whales sing. ", count: 10) }, "Compare these"))
    }
    let grounded = try await WebSearchContext.prepare(messages: [ChatMessage(role: .user, content: "Compare these")], results: pages) {
      try ChatContextPreparer.prepare($0, budget: ContextBudget(contextWindow: 2_000, outputTokens: 100, overheadTokens: 100)) {
        $0.reduce(0) { $0 + $1.content.utf8.count }
      }
    }
    XCTAssertFalse(grounded.sources.isEmpty)
    XCTAssertFalse(grounded.leftOutPages.isEmpty)
    XCTAssertEqual(grounded.sources.count + grounded.leftOutPages.count, 3)
    let text = try XCTUnwrap(grounded.prepared.messages.last?.content)
    for page in grounded.leftOutPages { XCTAssertTrue(text.contains("\(page.url): " + ReadPageTool.leftOutNote)) }
    XCTAssertLessThanOrEqual(grounded.prepared.inputTokenCount, 1_800)
  }

  /// The page and what a typed /search found, in one answer.
  func testAPageBesideSearchResults() async throws {
    let page = WebSearchResult(source: WebSearchSource(title: "Mine", url: link, isLinkedPage: true), snippets: ["Whales sing."], kind: .page,
                               passages: passages(["Whales sing."], "Summarize"))
    let found = WebSearchResult(source: WebSearchSource(title: "Found", url: URL(string: "https://b.example/")!), snippets: ["Whales also dive."])
    let budget = ContextBudget(contextWindow: 8_192, outputTokens: 1_024, overheadTokens: 1_024)
    let grounded = try await WebSearchContext.prepare(messages: [ChatMessage(role: .user, content: "Whales?")], results: [page, found], notes: ["A note."]) {
      try ChatContextPreparer.prepare($0, budget: budget) { $0.reduce(0) { $0 + $1.content.utf8.count / 3 } }
    }
    let prompt = try XCTUnwrap(grounded.prepared.messages.last?.content)
    XCTAssertTrue(prompt.contains("Whales sing.") && prompt.contains("Whales also dive.") && prompt.contains("A note."), prompt)
    XCTAssertEqual(grounded.sources.map(\.title), ["Mine", "Found"])
    XCTAssertEqual(grounded.cutPages, [])
  }

  // MARK: Saved chats

  /// Chats saved before F42 open as they were, and an ordinary source is saved as before.
  func testSourcesSavedBeforeAndAfter() throws {
    let old = try JSONDecoder().decode(WebSearchSource.self, from: Data(#"{"title":"A","url":"https://acme.example/a"}"#.utf8))
    XCTAssertNil(old.isLinkedPage)
    XCTAssertFalse(String(decoding: try JSONEncoder().encode(old), as: UTF8.self).contains("isLinkedPage"))
    let own = WebSearchSource(title: "A", url: link, isLinkedPage: true)
    XCTAssertEqual(try JSONDecoder().decode(WebSearchSource.self, from: JSONEncoder().encode(own)), own)
  }
}

/// Those that read a page of HTML: the extractor needs the app around it, as `ArticleExtractorTests` does.
extension ArticleExtractorTests {
  func testWhyALinkCannotBeRead() async {
    let words = String(repeating: "Plenty of words about a garden in spring. ", count: 30)
    let cases: [(String, FakeSearchHTTPClient.Reply, LinkedPageFailure)] = [
      ("payment", .response(status: 402, body: Data()), .needsSignIn),
      ("forbidden", .response(status: 403, body: Data()), .turnedAway(403)),
      ("LinkedIn's own", .response(status: 999, body: Data()), .turnedAway(999)),
      ("gone", .response(status: 410, body: Data()), .missing(410)),
      ("busy", .response(status: 429, body: Data()), .siteError(429)),
      ("broken", .response(status: 503, body: Data()), .siteError(503)),
      ("http only", .response(status: 301, headers: ["Location": "http://acme.example/a"], body: Data()), .insecure),
      ("round and round", .response(status: 302, headers: ["Location": link.absoluteString], body: Data()), .redirects),
      ("a wall", htmlPage("<p>Sign in to continue reading this story.</p>"), .needsSignIn),
      ("a check", htmlPage("<p>Checking your browser before you go on to the site, which takes a few seconds.</p>"), .checksVisitors),
      ("a form", htmlPage("<h1>Welcome back</h1><p>Use the account your company gave you to reach the shared drive and its files.</p><form><input name=u><input type=\"password\"></form>"), .needsSignIn),
      ("a zip", .response(status: 200, headers: ["Content-Type": "application/zip"], body: Data("PK".utf8)), .notAPage),
      ("a broken PDF", .response(status: 200, headers: ["Content-Type": "application/pdf"], body: Data("%PDF-1.7 nope".utf8)),
       .pdf("This PDF can’t be opened. It may be damaged.")),
      ("this Mac", .response(status: 200, headers: ["Content-Type": "text/html"], body: Data(words.utf8), remoteAddress: "10.0.0.2"), .localNetwork),
    ]
    for (name, answer, expected) in cases {
      let client = FakeSearchHTTPClient()
      client.stub(link, answer)
      let found = await failure(client)
      XCTAssertEqual(found, expected, name)
    }

    let sent = FakeSearchHTTPClient()
    sent.stub(link, .response(status: 302, headers: ["Location": "https://acme.example/login?next=/a"], body: Data()))
    sent.stub(URL(string: "https://acme.example/login?next=/a")!, htmlPage("<p>\(words)</p>"))
    let found = await failure(sent)
    XCTAssertEqual(found, .needsSignIn, "Sent on to the site's sign-in page")
    sent.stub(link, .response(status: 302, headers: ["Location": "https://login.acme.example/"], body: Data()))
    sent.stub(URL(string: "https://login.acme.example/")!, htmlPage("<p>Welcome back to Acme, the place for gardens and everything that grows in them.</p>"))
    let short = await failure(sent)
    XCTAssertEqual(short, .needsSignIn, "Its front page")
  }

  /// Moved to a page about signing in, which isn't one to sign in on.
  func testAPageAboutSigningInIsRead() async throws {
    let client = FakeSearchHTTPClient(), moved = "https://acme.example/identity/protocols/oauth2"
    client.stub(link, .response(status: 301, headers: ["Location": moved], body: Data()))
    client.stub(URL(string: moved)!, htmlPage("<article><p>\(String(repeating: "How apps get a token without a password. ", count: 40))</p></article>"))
    let page = try await reader(client).read(link, for: LinkQuestion("Summarize"))
    XCTAssertTrue(page.result.snippets.joined().contains("get a token"))
  }

  func testWhatIsRead() async throws {
    let words = String(repeating: "Plenty of words about a garden in spring. ", count: 30)
    let client = FakeSearchHTTPClient()
    client.stub(link, htmlPage("<article><p>\(words)</p></article>"))
    var page = try await reader(client).read(link, for: LinkQuestion("Summarize"))
    XCTAssertEqual(page.title, "T")
    XCTAssertNil(page.note)
    XCTAssertEqual(page.source.isLinkedPage, true)

    client.stub(link, htmlPage("<article><p>Opening hours are nine to five on weekdays, and ten to two on a Saturday in summer.</p></article>"))
    page = try await reader(client).read(link, for: LinkQuestion("Summarize"))
    XCTAssertTrue(page.note?.contains("very little text") == true, "\(page.note ?? "nothing")")

    client.stub(link, htmlPage("<article><p>\(String(repeating: words, count: 3))</p><p>Subscribe to continue reading.</p></article>"))
    page = try await reader(client).read(link, for: LinkQuestion("Summarize"))
    XCTAssertTrue(page.note?.contains("only the start") == true, "\(page.note ?? "nothing")")

    for (type, body) in [("text/plain", "First.\r\n\r\n  let x = 1\n  let y = 2"), ("application/json", "{\"answer\": 42}"), ("text/markdown", "# Title\n\nWords.")] {
      client.stub(link, .response(status: 200, headers: ["Content-Type": type], body: Data(body.utf8)))
      page = try await reader(client).read(link, for: LinkQuestion("Summarize"))
      XCTAssertEqual(page.passages.text(bytes: .max).text, body.replacingOccurrences(of: "\r\n", with: "\n"), type)
      XCTAssertNil(page.note, type)
    }
  }

  /// Two links to compare: the first doesn't take the room the second needs.
  func testTwoLinksShareTheRoom() async throws {
    let budget = ContextBudget(contextWindow: 16_384, outputTokens: 1_024, overheadTokens: 1_024)
    let steps = ToolStepBudget()
    steps.measure(budget, usedTokens: 14_336 - 6_000)
    let client = FakeSearchHTTPClient(), other = URL(string: "https://b.example/b")!
    client.stub(link, longPage("First"))
    client.stub(other, longPage("Second"))
    let tool = tool(client, "Compare \(link) and \(other)", cap: 16_000, budget: steps)
    var sizes: [Int] = []
    for url in [link, other] {
      let result = await tool.execute(name: "read_page", arguments: .object(["url": .string(url.absoluteString)]))
      XCTAssertTrue(result.success, result.text)
      let size = result.text.utf8.count / 3
      sizes.append(size)
      steps.add(size)
    }
    XCTAssertGreaterThan(sizes[0], 1_500)
    XCTAssertLessThanOrEqual(sizes[0], 2_000, "A third: one for each page and one for the reply's next step")
    XCTAssertGreaterThan(sizes[1], 1_500, "\(sizes)")
  }

  func testAResultFitsItsSizeAndShrinksLater() async throws {
    let client = FakeSearchHTTPClient()
    client.stub(link, longPage("Line"))
    let events = LockedBox<[AssistantActivityEvent]>([])
    let result = await tool(client, "Summarize \(link)", cap: 1_000, events: events)
      .execute(name: "read_page", arguments: .object(["url": .string(link.absoluteString)]))
    XCTAssertLessThanOrEqual(result.text.utf8.count, 3_000)
    XCTAssertGreaterThan(result.text.utf8.count, 2_000)
    let shrunk = ToolStepBudget.shrunkSearchResult(result.text)
    XCTAssertFalse(shrunk.contains("Line 1 "))
    XCTAssertTrue(shrunk.contains(link.absoluteString))
    XCTAssertEqual(events.value, [.readingPage("acme.example"), .pageNote(ReadPageTool.partLine(for: link))])
  }

  func testOnlySomeOfTheLinksCouldBeRead() async throws {
    let client = FakeSearchHTTPClient()
    client.stub(where: { $0.url?.path == "/1" || $0.url?.path == "/3" }, longPage("Line"))
    client.stub(where: { $0.url?.path == "/2" }, .response(status: 404, body: Data()))
    let evidence = try await reader(client).evidence(for: "Summarize " + (1...4).map { "https://acme.example/\($0)" }.joined(separator: " "), onActivity: { _ in })
    XCTAssertEqual(evidence.results.map(\.source.url.path), ["/1", "/3"])
    XCTAssertEqual(evidence.notes.count, 2)
    XCTAssertTrue(evidence.notes[0].contains("404") && evidence.notes[1].contains("first 3"), "\(evidence.notes)")
    XCTAssertEqual(evidence.lines.count, 2)
    XCTAssertEqual(client.requests.count, 3)
    let prompt = "Summarize https://acme.example/2"
    do { _ = try await reader(client).evidence(for: prompt, onActivity: { _ in }); XCTFail("Nothing to answer from") }
    catch { XCTAssertTrue(error.localizedDescription.hasSuffix("Your draft has been kept."), "\(error)") }
    let beside = try await reader(client).evidence(for: prompt, hasMore: true, onActivity: { _ in })
    XCTAssertEqual(beside.notes.count, 1, "A screenshot is still there to answer from")
    let none = try await reader(client).evidence(for: "Hello", onActivity: { _ in })
    XCTAssertTrue(none.isEmpty)
  }
}

// MARK: What both use

private let link = URL(string: "https://acme.example/a")!

@MainActor
private func reader(_ client: FakeSearchHTTPClient, limit: Duration = .seconds(60)) -> LinkedPageReader {
  LinkedPageReader(client: client, networkGuard: NetworkGuard(resolver: FakeHostResolver(table: [:])),
                   extractor: ArticleExtractor(timeout: .seconds(20)), limit: limit)
}

@MainActor
private func failure(_ client: FakeSearchHTTPClient, limit: Duration = .seconds(60)) async -> LinkedPageFailure? {
  do { _ = try await reader(client, limit: limit).read(link, for: LinkQuestion("Summarize")); return nil }
  catch { return error as? LinkedPageFailure }
}

@MainActor
private func htmlPage(_ body: String, status: Int = 200) -> FakeSearchHTTPClient.Reply {
  .response(status: status, headers: ["Content-Type": "text/html"], body: Data("<html><head><title>T</title></head><body>\(body)</body></html>".utf8))
}

@MainActor
private func tool(_ client: FakeSearchHTTPClient, _ question: String, cap: Int = 2_000, budget: ToolStepBudget? = nil,
                  events: LockedBox<[AssistantActivityEvent]> = LockedBox([])) -> ReadPageTool {
  ReadPageTool(pages: reader(client), ownWords: { [question] }, cap: cap, stepBudget: budget,
               onActivity: { event in events.update { $0.append(event) } }, onSource: { _ in })
}

@MainActor
private func longPage(_ name: String) -> FakeSearchHTTPClient.Reply {
  htmlPage("<article>" + (0..<400).map { "<p>\(name) \($0) is a paragraph about gardens, weather and seasons in the north.</p>" }.joined() + "</article>")
}
