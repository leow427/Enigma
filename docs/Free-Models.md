# Free models

**Free models** gives you cloud models with no paid plan: Gemini's free tier on
your own Google key. When one model reaches its free limit, Enigma moves to the
next most capable one and tells you. Apple's own cloud model (Private Cloud
Compute) joins the list on macOS 27 once Apple grants Enigma access; until then
it is hidden.

## Setting it up

1. Open **Settings → Models**, or reach the cloud step of welcome setup (**Want
   backup from the cloud?**). Both show a **Free models** row after ChatGPT and
   Claude.
2. Choose **Get a key…** (in setup, **Get a free Gemini key**). Google AI Studio opens; create a key there.
3. Paste the key into **Paste your Gemini key** and choose **Save**. Enigma
   saves it in the Keychain, puts **Free models** in use, lists
   the free models and tests the key.

The row then reads **✓ in use** (in setup, **ready · selected for cloud**). If you've chosen another
account since, **Use** switches back. **Remove key**, in the opened row, removes it.
The same key also serves the **Gemini** API provider under **API keys**.

## Which model answers

The free models, in the order Enigma tries them:

1. Gemini 3.6 Flash (the default)
2. Apple's cloud model (macOS 27, once available; text only, skipped for a
   request with an image)
3. Gemini 3.5 Flash-Lite
4. Gemini 3.8 Flash

Gemini 3.8 Flash is the most capable but comes last: in a live check on
2026-10-31 its free tier took 8 to 91 seconds to answer "hi", against under a
second for 3.6 Flash and 3.5 Flash-Lite. Choose it in ⌘K to try it first.

Once a day, for people who use Free models, Enigma sends "hi" to the newest Flash
and the newest Flash-Lite in Gemini's list when they're newer than the ones above
(`FreeModelCatalog.answersQuickly`). One that starts answering within 3 seconds
goes in front of the version it follows, and a choice of that version moves to it.
If it is slow on a later day, both go back. Each check uses one free request of
that model.

Each Gemini model has its own free limit, so stepping down buys more use. Older
Gemini models are left out on purpose (owner, 2026-10-31). A saved choice
of a model that's no longer offered moves to the top one.

A request goes to the model you chose in ⌘K or **Settings → Models**. If that model:

- **reached its free daily limit**, Enigma retries on the next model, says
  **Switched to *next*: *model* reached its free daily limit (resets *time*).**,
  and keeps the next model selected for later requests. ⌘K marks the spent model
  **out until *time***. A model you pick before the next one has answered stays
  your choice. If the next model is busy and a later one answers, your choice
  stays too, and the notice says **Answered with** instead of **Switched to**.
- **is busy** (a per-minute limit, Google's 503 "overloaded", or no answer
  within 12 seconds, or 90 with `/think`, which says nothing until it has
  finished thinking), Enigma retries on the next model for this
  request only and says **Answered with *next*: *model* is busy right now.**
- **is no longer offered by Google** (a 404), Enigma does the same and says
  **Answered with *next*: *model* isn't available.**

A reply's label names the model that actually answered. A retry happens only
before anything has streamed or any tool has run, so a tool never runs twice.

When every model is busy, the reply ends with **The free models are busy right
now. Try again in a moment.** "Free limits reached" is said only when every one
has reached its daily limit.

When every free model is out, chat and screenshots in Cloud answer on this Mac
with **Free models are out until *time*. Answered on this Mac.** Your wording is read
as in Local then, so a model without tools of its own still searches. `/compact` uses
this Mac's model too, without the notice. `/messages`, and a picture this Mac's
model can't read, still go to Free models and say what's wrong. Free models never
fall back to a paid provider.

## Auto

Auto may use Apple's cloud model. It uses free Gemini models only if you turn on
**Auto may use free Gemini models** in the Free models row (off by default),
because on Google's free tier your prompts may be used to improve Google's
products. With the switch off, or with every free model out, Auto answers on
this Mac. Auto's switches last for one request; they don't change your selected
model.

## Privacy

- On Google's free tier, prompts may be used to improve Google's products. The
  row says so, and Auto stays off Gemini unless you allow it.
- If billing is on for the key's Google project, Google charges for these
  requests.
- Permission cards for Messages name **Google (Gemini's free tier)** as where
  the text goes.
- A pasted key is saved first and then checked. If the check fails, the key stays
  and the row says why (in setup, **last check failed**), with **Check again** in the opened row.
  The reason goes once the key works, also when you test or replace it under **API keys**.
- The key is stored in the Keychain, like the other API keys. See
  [Cloud-Model-Selection.md](Cloud-Model-Selection.md#privacy).

## How it works

- `CloudProviderID.free` is a provider like the others. Its client,
  `FreeModelPool` (`Enigma/Cloud/FreeModelPool.swift`), tries the models in
  order through the Gemini client (and later the Apple one), once each: the next
  model answers sooner than a busy one tried again.
- `FreeModelCatalog` (`Enigma/Cloud/FreeModels.swift`) holds the ranking.
  `FreeModelUsage` remembers which models are spent and until when, from
  Google's `QuotaFailure` (`PerDay` quota). Daily limits reset at midnight Pacific
  time, as Google documents; `RetryInfo.retryDelay` isn't read, because a daily
  limit has been seen with "1s". A model with no reset time waits an hour.
- Gemini 3 models think at `low` and 3.5 Flash-Lite at `minimal`, Google's
  default for it (owner, 2026-12-21); `/think` asks for `high`.
- A daily-limit switch in Cloud mode posts `freeModelSwitched` with a `FreeSwitch`:
  the model it moves from and the one it moves to. `CloudSettingsModel` moves the
  preferred model only while the first is still chosen.
- The Settings and welcome row is `FreeModelsConnectionControls`
  (`Enigma/Cloud/CloudConnectionControls.swift`).

## Limitations

- Gemini 3.8 Flash's free tier allows few requests a day (20 when checked on
  2026-10-31) and is often overloaded; a chat with tools uses one request per
  round trip. The 12-second wait (90 with `/think`) covers only the start of a reply.
- Only how fast and how often the models answer was checked live (2026-10-31).
  The daily limit's error and tool use are tested against fixtures written from
  Google's documentation; a live check of those is still to do.
- Google sets the free limits and can change them or the models at any time.
- Apple's cloud model needs an entitlement Enigma doesn't have yet.

## Tests

`FreeModelsTests` covers the ranking, quota parsing, the fallback and its
notices, Auto's privacy switch, the all-out local answer, the Settings row, the
key paste and ⌘K's **out until** detail, with offline fakes. Run it with
`scripts/verify-xcode.sh test -only-testing:EnigmaTests/FreeModelsTests`.
