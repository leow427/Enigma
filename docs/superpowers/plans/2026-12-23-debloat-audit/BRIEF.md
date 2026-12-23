# Debloat audit: rules for every auditor

Enigma is a native macOS app in Swift 6. The owner wants the code **smaller and easier to maintain**.
A little faster is welcome, but it isn't the point. Hard limits, in the owner's words: no quality loss,
no lost functionality, no lost speed, and the app behaves exactly as it does now.

You audit one section and write one findings file. You don't change any code.

## Rules

- Read only, apart from your own findings file. Edit no other file in the repo.
- Don't build, run tests, launch the app or run `xcodebuild`: ten auditors share this Mac.
- No git command that changes anything. `git log`, `git show`, `git grep` and `git blame` are fine.
- Start no other agents. Don't use the web.
- The repository is public. Put no home paths, email addresses or keys in your file.
- Read every file in your section in full before you judge it. Read callers elsewhere as needed.
- `node floorplan/query.mjs show <file>` says what a file is and what uses it. It can lag the code.

## What to look for, in order of value

1. **Dead code**: declarations, parameters, enum cases, branches, resources and settings nothing reaches.
   Includes code kept alive only by its own tests, and leftovers of removed features (the embedded
   llama.cpp engine and its bridge, the old long model list, older routing).
2. **Duplication**: the same logic written twice, in your section or across sections.
3. **Needless layers**: protocols with one real conformer that no test fakes, wrappers that only forward,
   options nobody passes, overload ladders, state that can be derived.
4. **Hand-written code the platform already covers** at macOS 26.0 and Swift 6, when behaviour is identical.
5. **Files and types that do several unrelated jobs**, where a named split makes changes safer. Moving code
   isn't shrinking it, so say what the split buys.
6. **Speed**, only when it comes free with a simplification or is an obvious waste on a hot path.
7. **Comments** that repeat the code, or are out of date. Keep comments that explain why.

## What doesn't count

- Style, renaming, reformatting, or squeezing lines together. Fewer lines that are harder to read is a loss.
- Anything that changes what a user sees, hears (VoiceOver), waits for or can recover from. That includes
  error wording, animation, permission prompts, privacy checks and on-device fallbacks.
- Removing a guard, an edge case or a fallback because it looks unlikely. Check `git log -S` / `git blame`
  first: most were added for a real bug. If you can't tell why it's there, say so and leave it.
- Migration code for data saved by older released versions, unless you can show no released version wrote it.
- New dependencies.
- Deleting, skipping or loosening tests. A test may go only with the dead code it tests, or when another
  named test makes the same checks.

## Already decided

`docs/superpowers/plans/2026-12-21-codebase-review/` holds a bug review of the whole app from two days ago;
nearly all its fixes are merged. It rejected: splitting the app into packages, a dependency-injection
container, an event bus, one shared error type, one tool loop for all cloud chat, and breaking up large but
cohesive files such as `EnigmaControls.swift`. Don't bring these back without new evidence.
Two of its structure fixes were accepted and aren't built: V1-23 (`fixes/V1.md`) and V2-22 (`fixes/V2.md`).
If you find a bug, put it in a short list at the end. Don't hunt for them.

## Dead-code hints

`sections/unused-hints.txt` lists declared names that appear once in the app, or only once outside tests.
It's a rough text search: SwiftUI, Codable, protocols, `@objc`, selectors and string keys cause false hits.
Check each hint in your files yourself, and don't trust the list to be complete.

## Your findings file

Write `findings/<your section>.md`:

    # <section>
    Read in full: <n> of <n> files. Not read: <list, or none>
    Summary: 3 to 6 plain sentences: how healthy the section is, and the total lines that can really go.

    ## <ID>. <what to do, in plain words>
    Kind: dead code | duplication | needless layer | platform covers it | split | speed | comments
    Lines: about -N in the app, -N in tests (net, after what replaces them)
    Where: file:line, file:line
    Now: what the code does today
    Change: the exact change, enough for someone else to build it
    Same behaviour because: the evidence. For dead code, the searches you ran and what they returned
    Covered by: tests that would catch a mistake, or "none: write <test> first"
    Risk: low | medium | high, and why
    Touches: every file the change edits, and any other finding it overlaps
    Confidence: proven | likely | needs a check (say which)

Order findings by value for risk. IDs are your section letter and a number (`A-1`). Then add:

- **Looked at and left alone**: things that look like bloat but aren't, one line each with the reason.
- **Possible bugs seen**, if any.

Be honest about size. Count lines, don't guess. Ten solid findings beat forty thin ones, and "this section
is already lean" is a good answer when it's true. Never pad.

Your final message to me: at most 12 lines, with total net lines, the top five findings by ID, anything you
couldn't read or check, and nothing else.
