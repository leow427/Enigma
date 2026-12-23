# F30 cloud search fixtures

Recordings from the F30 CP0 probes (2026-10-29), for the provider-search parsers
(CP2–CP5). Read through `#filePath` by `CloudSearchFixture` (CP1).

Every file is scrubbed: Codex thread and turn IDs are `thread-one` and
`turn-one`, item and call IDs `item-N`; Claude Code session IDs are
`session-one`, and `uuid`, message, request and tool IDs are numbered
placeholders (`uuid-N`, `msg-N`, `request-N`, `toolu-N`, `srvtoolu-N`);
signatures are `REDACTED`; times are `0`; local paths are under `/tmp/probe`;
account details are placeholders. Codex files keep only the server's
notifications and requests, without account, rate-limit, warning and
moderation messages. Page titles, URLs and snippets are public search results.

| File | Source | Date | Question | Scrubbed | Kind |
| --- | --- | --- | --- | --- | --- |
| `codex-web-search.jsonl` | Codex app server 0.164.0, gpt-5.6-luna, `config.web_search: "live"` with dynamic tools | 2026-10-29 | "Compare the current prices of the cheapest MacBook Air and the cheapest MacBook Pro in the US. Link your sources." | IDs, times, paths; account and warning messages dropped | Recorded |
| `codex-search-and-dynamic-tool.jsonl` | As above, with a `get_saved_note` dynamic tool answered with a fixed note | 2026-10-29 | "Look up my saved note about the conference with get_saved_note, then search the web for that conference's dates this year. Link your source." | As above | Recorded |
| `claude-code-web-search.jsonl` | Claude Code 2.1.312, `haiku` (claude-haiku-5-5), F32 tool arguments with `--tools WebSearch` | 2026-10-29 | The MacBook question above | Session, uuid, message, request and tool IDs; signatures; timestamps; paths; plugins; the `initialize` reply's account, models and agents | Recorded |
| `claude-code-init-without-websearch.jsonl` | The first lines of `claude-code-web-search.jsonl`, up to `init`, with `WebSearch` removed from `init.tools` | 2026-10-29 | None (start-up only) | As above | Derived |
