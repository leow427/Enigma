# Reviewing Enigma

For `/code-review` and the reviewer in `docs/reviewer.md`.

Enigma runs on people's own Macs and can read their messages, files, screen and selected text.
These are failures here, worst first:

1. **Private content gets out.** Prompts, queries, URLs, messages, or page and file text are sent,
   logged or saved where the spec doesn't say so. A permission prompt or a stay-on-this-Mac
   fallback is skipped. Fetched web content can reach the local network or run scripts.
2. **People lose something.** A chat, a file or an edit that can't be undone, or a message sent
   that they didn't confirm.
3. **Updates break.** `appcast.xml`, signing or the release scripts change so that installed copies
   can't update, or could take an update that isn't ours.
4. **It crashes, hangs or loses a reply**, including on cancel, timeout and concurrent requests.
5. **It isn't what was asked.** Part of the task is missing, or an exact value or wording from the
   spec is different.
6. **The checks get weaker.** A test is deleted, skipped or loosened, or `scripts/check.sh`,
   `.claude/`, CI, `not_in_fast` or `skippedTests` changes without a reason that holds up.

For each finding give the file and line, what happens and with which input, and the fix. If you
can't point to the line, don't report it. If you aren't sure, say so.

Leave out what CI already checks: compile errors, failing tests and ShellCheck. `/code-review` may
add up to five nits, after everything else; the reviewer adds none. If nothing needs fixing, say
that.
