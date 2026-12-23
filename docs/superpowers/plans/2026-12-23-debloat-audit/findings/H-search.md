# H. Search

Read in full: 27 of 27 files. Not read: none.

Summary: The section is healthy and already lean. Most of its length is wording rules, tuned numbers and dated reasons, and those are behaviour. About 150 of the 8,170 app lines can go, tests stay about level. The savings are values nothing reads, entry points only tests call, and a few helpers written twice. The word lists look alike but do different jobs, so none is merged here. Every bundled data file is either loaded or used by the update scripts and tests. No finding changes a word list, weight, cutoff in use or time limit, so none needs the search evaluation scripts if built as written. Nothing was built or run: line counts are estimates from reading the code.

## H-1. Drop the entry points and values that only tests use
Kind: dead code
Lines: about -36 in the app, about +5 in tests
Where: Enigma/Search/Engines/SearchEngine.swift:18, 49-50; Engines/DuckDuckGoEngine.swift:16-17, 28-31; PageReader.swift:109-112, 194, 235-312; PassageRanker.swift:254-256; WebSearchTool.swift:37-44; LocationService.swift:323, 360; SearchAssist.swift:33-34; SourceQuality.swift:239; OnDeviceSearch.swift:468-497, 677-678; BraveSearchClient.swift:5, 8, 110, 164
Now: These have no reader in the app:
- `SearchEngine.weight` and DuckDuckGo's copy. Ranking reads `RankingTuning.engineWeights`.
- `SearchRegion.code`.
- the `page` option of `DuckDuckGoEngine.request`; its comment says nothing asks for later pages.
- `NetworkGuard.allows`; the app calls `check`.
- `PassageRanker.score`; the app calls `scoreWithLemmas`.
- the short `WebSearchTool` init with no budget.
- `FetchedPage.requestedURL`, passed through two functions.
- `ApproximateLocation.coordinates`.
- `SearchQueryPlan.outcome`; the trace gets its own literals.
- `PageVerdict.offTopic` and `.duplicate`, which `PageChecks.basic` never returns.
- `BraveSearchClient.evidenceTokens`. `tokensPerSource` there is read, but repeats `WebSearchLimits.tokensPerSource` (both 2,048).
Change: Delete them. Brave uses `WebSearchLimits`. Move the short `WebSearchTool` init and a `score` helper into test extensions. Tests ask for `check(url) == .allowed`, compare country and language, and drop `weight` from three fake engines. The assertions on `weight`, `requestedURL`, `coordinates` and the later-page payload go with the code they test; `latitude`, `longitude` and `coordinate` are still checked in the same test (WebSearchTests:341-346).
Same behaviour because: whole-word `git grep` over `Enigma/` found no reader for each. Readers in tests: SearchEngineTests:63-65, 92-95, 202; SearchRankingTests:125; PageReaderTests:44-111, 264, 394; PassageRankerTests:122-176; NativeToolPartsTests:16-167; ToolStepBudgetTests:71; WebSearchTests:28, 347, 1942; NativeToolRequestTests:805. `.offTopic` and `PageVerdict.duplicate` have none; other `.duplicate` hits are Messages receipts.
Covered by: the compiler for the removals; PageReaderTests, SearchEngineTests, NativeToolPartsTests, PassageRankerTests.
Risk: low. Each item stands alone, so any can be left out.
Touches: the files above; EnigmaTests: SearchEngineTests, SearchRankingTests, SearchSiteRunnerTests, SearchAssistTests, OnDeviceSearchTests, PageReaderTests, PassageRankerTests, NativeToolPartsTests, ToolStepBudgetTests, WebSearchTests, NativeToolRequestTests. Overlaps H-5 (`outcome`).
Confidence: proven for "not read in the app"; line counts are estimates.

## H-2. Record each helper-call result once
Kind: duplication
Lines: about -18 in the app, 0 in tests
Where: Enigma/Search/OnDeviceSearch.swift:464-499, 502-539
Now: `queryPlan` and `check` each repeat `trace?.recordStep(...)` and the same fallback return in every branch, ten calls in all.
Change: In each function, let the `switch` produce the result and its trace word, then record once and return once. Keep the early "fallback" and "skipped" records at 0 ms. Keep every trace word as it is.
Same behaviour because: every branch already records the same step with the same `milliseconds`, then returns; only the word and value differ. No `await` sits between them.
Covered by: SearchAssistTests and OnDeviceSearchTests, which read the recorded steps. SearchAssistTests asserts model, fallback, junk and failed for the rewrite, and yes, no and failed for the check. No assertion was found for either timeout, or for the check's junk and skipped: write those first.
Risk: low
Touches: OnDeviceSearch.swift. Do it with H-1's `outcome`.
Confidence: proven

## H-3. Use one set-up for fixed-format dates
Kind: duplication
Lines: about -20 in the app, 0 in tests
Where: Enigma/Search/WeatherLookup.swift:700-709, 1125-1131; Engines/GoogleNewsSearch.swift:46-60; SearchAssist.swift:40-42; WebSearchContext.swift:22-25; WebSearchTool.swift:47-53; ArticleExtractor.swift:97-98, 118-126
Now: `WeatherLookup.formatter(_:_:)` sets up a formatter with the fixed `en_US_POSIX` locale. Five other places do the same by hand.
Change: Move that function and `Calendar.gregorianGMT` out of WeatherLookup into a small shared file, and call them. `SearchAssist` passes `.current`, its default today. `ArticleExtractor` still sets `isLenient = false` afterwards. Keep the stored formatters stored.
Same behaviour because: locale, time zone and format strings stay the same. The shared function also sets a Gregorian calendar, which Google News, SearchAssist, WebSearchContext and WebSearchTool leave to the locale.
Covered by: SearchFactsAndNewsTests, ArticleExtractorTests, NativeToolPartsTests (dates in two time zones), SearchAssistTests, PlacesAndWeatherTests.
Risk: low
Touches: the files above, a new file, project.pbxproj. Overlaps H-9.
Confidence: needs a check: on a Mac set to a Buddhist or Japanese calendar, confirm that a formatter with the `en_US_POSIX` locale and no calendar already writes Gregorian years.

## H-4. Drop the author and language that page reading extracts but never uses
Kind: dead code
Lines: about -17 in the app (7 Swift, 10 in EnigmaExtract.js), about -3 in tests
Where: Enigma/Search/ArticleExtractor.swift:15-16, 25-30, 420-421, 435; OnDeviceSearch.swift:782, 795; Enigma/Resources/SearchData/readability/EnigmaExtract.js:144-151, 246-247
Now: The script works out an author and a language for each page. `ExtractedArticle` stores both, and nothing in the app reads them.
Change: Remove both fields, their payload keys and the script lines. Keep `names`, which the publisher line still uses. Do not touch Readability.js, which is pinned upstream code.
Same behaviour because: `git grep` for `.byline` and `.language` finds no read of either on an article in `Enigma/`. The page-language check works on the text itself (SourceQuality.swift:356), not this field.
Covered by: ArticleExtractorTests for the other fields. Its assertions at 96, 97 and 436 go with the fields. WebSearchLiveTests:175 prints the language and needs an edit.
Risk: low
Touches: the files above; ArticleExtractorTests, OnDeviceSearchTests, SourceQualityTests (they construct the type), WebSearchLiveTests.
Confidence: proven. Ask the owner first if showing authors is planned.

## H-5. Keep one "value or nil after a time limit" helper
Kind: duplication
Lines: about -12 in the app, 0 in tests
Where: Enigma/Search/OnDeviceSearch.swift:617-630; Engines/SearchSiteRunner.swift:83-95
Now: The same task-group function is written twice. One takes the limit and clock as arguments, the other reads them from its type.
Change: Put the first version beside `LookupTimeLimit` (WeatherLookup.swift:136) and call it from both. The runner passes `Self.primaryTimeout` and `clock`.
Same behaviour because: the bodies match line for line apart from where the limit and clock come from.
Covered by: SearchSiteRunnerTests and OnDeviceSearchTests, both with a manual clock.
Risk: low. Leave `LookupTimeLimit.run` and `SearchAssistCall.run` alone: they throw, or tell a failure from a timeout.
Touches: OnDeviceSearch.swift, SearchSiteRunner.swift, WeatherLookup.swift. Overlaps H-9.
Confidence: proven

## H-6. Rank a text page's passages from the blocks already made
Kind: duplication
Lines: about -7 in the app, 0 in tests
Where: Enigma/Search/OnDeviceSearch.swift:782-788; PassageRanker.swift:75-80
Now: For a `text/plain` page the app splits the text into blocks, then calls `passages(fromPlainText:)`, which splits the same text again.
Change: Use `PassageRanker.passages(from: article.blocks)` for both formats, and delete `passages(fromPlainText:lineBreaks:)`. Keep its comment on `paragraphBlocks`.
Same behaviour because: the deleted function is only `passages(from: paragraphBlocks(text, lineBreaks:))`, and the article's blocks are `paragraphBlocks(fetched.content)` with the same default. It also saves a second pass over the page.
Covered by: PassageRankerTests `testPlainTextSplitsOnBlankLines`, changed to call the two steps. No OnDeviceSearchTests case with a `text/plain` page was found: write one first.
Risk: low
Touches: OnDeviceSearch.swift, PassageRanker.swift, PassageRankerTests.
Confidence: proven

## H-7. Share the place-finding loop in LocationIntent
Kind: duplication
Lines: about -9 in the app, 0 in tests
Where: Enigma/Search/LocationService.swift:115-123, 300-310
Now: `weatherPlace` and `mapsArea` run the same loop over different patterns: trim, skip "the", skip times, home, work and languages, stop at the first place.
Change: Add `firstPlace(_ pattern:, in:)` with that loop and call it from both. Leave the patterns alone.
Same behaviour because: the two loop bodies are identical, and each keeps its own pattern.
Covered by: SearchRoutingTests, a large table of questions, routes and places.
Risk: low
Touches: LocationService.swift. Overlaps H-9.
Confidence: proven

## H-8. Tidy the smaller repeats
Kind: duplication
Lines: about -32 in the app, 0 in tests
Where: Enigma/Search/Engines/WikipediaSearch.swift:36-41, 66-73, 113-117; Engines/WikidataFacts.swift:70-77, 367-372; Engines/GoogleNewsSearch.swift:33-34; PlaceSearch.swift:80-96; WeatherLookup.swift:711-713, 933-936; OnDeviceSearch.swift:355-358, 427-430; WebSearchSettingsSection.swift:7, 10, 14, 40-46; ResultRanking.swift:16-17, 191, 212
Now and change, each on its own:
- Wikipedia and Wikidata build the same GET request and read JSON the same way. Share one request builder, one query joiner (Google News can use it too) and one JSON getter that takes the size limit. About -8.
- `MapKitPlaceSearch.measured` rebuilds two structs to set one distance and unwraps `origin` twice. Make `distanceMeters` and `place` `var` and set it in `nearest`. About -7.
- `WebSearchSettingsSection.Part.all` is never shown: the app passes `.main` and `.advanced` (SettingsPages.swift:222, 228). Remove it, its header and three conditions. Three render tests then show both parts. About -6.
- `WeatherCardModel` has its own copy of `WeatherLookup.element`. Share one that takes an optional array. About -4.
- The ranking cutoff has two numbers. The app always passes 0.08 (`OnDeviceSearchTiming.rankingCutoff`); the 0.15 default reaches only tests. Remove the default, have those tests pass 0.15, and drop the second weight lookup in `merge`. About -3.
- `WikipediaSearch.language(for:)` repeats `PageChecks.baseLanguage`. Call it. About -2.
- Building article sources from read outcomes is written twice. Share one function. About -2.
Same behaviour because: each pair was compared and gives the same output for the same input. Wikidata also checks for cancellation before a request; keep that check in the shared getter, since a cancelled request already fails in Wikipedia's path.
Covered by: SearchEngineTests, SearchFactsAndNewsTests, PlacesAndWeatherTests, WeatherCardTests, SearchRankingTests, OnDeviceSearchTests, EnigmaSettingsTests.
Risk: low. The cutoff change must leave 0.08 alone: it decides which pages are read.
Touches: the files above; SearchRankingTests, EnigmaSettingsTests:1085, 1136, 1141, WebSearchTests:1226. The settings item overlaps section D.
Confidence: likely: read side by side, not compiled

## H-9. Give the wording rules and weather's separate jobs their own files
Kind: split
Lines: 0 in the app, 0 in tests
Where: Enigma/Search/LocationService.swift:7-317; WeatherLookup.swift:1-223, 225-523, 526-726, 728-1131
Now: Half of LocationService.swift is `LocationIntent`, the question rules used by routing and search policy. The rest asks macOS for the location. WeatherLookup.swift holds the forecast request, the place finder, the report text for the model, and the card with its day rules.
Change: Move `LocationIntent` to LocationIntent.swift beside SearchRouting.swift. Split WeatherLookup.swift into forecast, geocoder, report and card files. Move code only. Private members used across the new files become internal.
Buys: a change to question wording no longer opens the permission code, and a change to place matching no longer opens the card. The time limit helper stops living in a weather file though places use it too.
Same behaviour because: only the location of the code changes.
Covered by: the compiler; SearchRoutingTests, PlacesAndWeatherTests, WeatherCardTests.
Risk: low, but it makes `git blame` harder to follow and conflicts with any open branch on these files. The `LocationIntent` move is worth the most; the weather split is optional.
Touches: both files, up to five new ones, project.pbxproj (it lists files one by one). Do it after H-3, H-5 and H-7.
Confidence: proven

## Looked at and left alone

- Word lists (`SearchQueryRewrite.dropped`, `PassageRanker.stopWords`, `LocationIntent`, `WebSearchPolicy`): they overlap but do different jobs. Merging them changes results and would need the evaluation scripts.
- The four nearby patterns in SearchRouting.swift:63-70: they could be built from one list, but it saves no lines.
- `manifest.json` in SearchData: the app never reads it; two list scripts and SourceQualityTests do.
- `SearchEngine` with one conformer: three test fakes use it, and the F29 plan keeps it for a second site.
- `WebSearchProvider`'s three `search` versions: Brave uses the base one, and WebSearchTests has a fake for the middle one. Removing a step saves about 5 lines and edits about ten fakes.
- Query rewrite and the "enough?" check: used for imported text-only local models.
- `DuckDuckGoEngine.regionCodes` and the extractor's counters: test-only, but the tests need them to check live code.
- `searchWeb` (about 217 lines): one ordered pipeline that reads top to bottom.
- `WeatherTool.execute` and `OnDeviceSearch.searchWeather`: similar steps, different fallbacks and errors.
- Address ranges, charset decoding and the one-answer continuations: each has its own rules and dated reasons.
- Rounding coordinates to about 1 km in three places: sharing it saves nothing, though one function would make the privacy rule easier to keep right.
- The "request was stopped" result and the sorted JSON encoder, both also in MessagesTools: sharing saves 2 or 3 lines.

## Possible bugs seen

None.
