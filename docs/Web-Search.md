# Web Search

Enigma can ground answers in current web results, nearby places and the weather.
Search runs on this Mac with no account or key: Enigma asks DuckDuckGo and
Wikipedia, reads the result pages itself, and hands the best passages to your
selected model, local or cloud, which writes the answer and lists the sources it
was given. Places come from Apple Maps and the weather from Open-Meteo.
Questions that need fresh information search automatically, **/search** forces a
search for one message, and **/maps** finds places. Models that choose their own
tools decide for themselves when to search, look up places or check the weather;
see [On models that choose their own tools](#on-models-that-choose-their-own-tools).
On ChatGPT and Claude Code those models search the web with their provider's own
search instead; see [Cloud models' own search](#cloud-models-own-search).

A question with a link in it is answered from that page instead of a search; see
[Links you paste](#links-you-paste).

## Set up

None. Search works from the first launch, in Local, Cloud and Auto.

**Brave Search, optional.** If you have a Brave Search API key with **LLM
Context** access, you can paste it into **Settings → Abilities**: open **Search the web
and find places**, choose **Add key…** beside **Search with Brave instead**, and **Save**. While a key is
saved, web searches go to Brave instead of running on this Mac, and the
row reads **key saved**; places and weather still use Apple Maps and
Open-Meteo. Brave bills its usage separately, and the key is stored in the macOS
Keychain. **Remove** goes back to on-device search from the next search.

![Settings → Abilities, with web search open](design/ui-revamp/screenshots/f14/settings-abilities-search-paper.png)

## Automatic search

**Search without being asked** is on by default. Turn
it off for manual-only search; the choice is remembered and applies in Local,
Cloud and Auto.

On models without native tools, Enigma decides on this Mac, from the wording of
the current question alone, with no extra model call. Questions like these
search:

- News and recent developments: "latest AI news", "what's happening in …"
- Facts that change: who holds an office, weather and forecasts, stock and
  crypto prices, exchange or mortgage rates, scores, opening times and schedules
- Nearby places and local weather without a named place: "cafes near me",
  "weather today" (see [Location](#location))
- Questions with words like "latest", "today", "this week" or "this weekend"
  ("whats" without an apostrophe counts as "what's"), and questions
  about this year's elections, releases or events
- Explicit requests such as "look up … online"

These don't search automatically:

- Text in quotes, backticks or code blocks
- Rewriting, translating, summarizing "this", writing code, and other tasks on
  text you supply
- Questions about your own work, such as "the current file" or "my latest draft",
  and about something in front of you: "what's new in this function"
- Questions about you, your day or your people that only have a time word, such
  as "how are you today" or "what should my goals be for this week". A word such
  as "latest", "news", "scores", "price", "open", "tickets" or "where can I
  watch" still searches
- Historical questions, and requests such as "don't search" or "stay offline"
- File Mode and Messages requests, typed or recognized
- Questions about this chat, such as "the first message I sent you"
- Questions about your own communications, even when Messages isn't
  recognized. Texts, text messages, iMessages, SMS, voicemails, DMs and missed
  calls almost always mean your own, so any "my", "me", "I" or "our" anywhere
  in the message is enough: "who's been blowing up my phone with texts
  today". This can also hold back a public question such as "what are the latest
  SMS rules for my store"; type `/search` for those. Messages, emails, chats and calls
  have public meanings too, so they need "my", "me", a relative or "did I get"
  right next to them: "what are the most recent messages from my dad", "what
  emails came in today", "what did Mom say today", or a call with family such
  as "what did Grandpa say on the phone yesterday". News about others still
  searches, such as "the latest message from the White House on tariffs" or
  "when is the next earnings call for my stock", and so does a draft that
  can't tell, such as "what's the latest from Sam". A typed `/search` always
  searches.

Each message is decided on its own. Searching one question doesn't make the next
one search.

### The search chip

When a draft would search automatically, a `search` chip appears in the
composer bar while you type, so you know before sending. Click the chip to send
that message without searching; it stays off while you keep editing, on every
route (Local, Cloud and Auto), and comes back for the next message or when you
clear the field. With automatic search off there's no chip.
A typed `/screen` or `/snapshot` shows no chip, so the request it sends after
its capture never searches automatically; type `/search` with it to search.
That request is answered without search, with one exception: in Auto with Cloud
set up, a message that asks for a web lookup ("search the web", "look this up",
"latest news", "current price" and similar) isn't sent. Enigma keeps the capture
and draft and says "Use /search in your message to look this up on the web."
See [How Auto decides](Cloud-Model-Selection.md#how-auto-decides).
The chip follows the automatic-search setting. See [Slash commands](Slash-Commands.md#recognized-commands).

## Explicit search with /search

Type **/search** anywhere in a message to search for that message only, even
for a timeless question and even when automatic search is off. It's highlighted
in the draft and stays visible until the message is accepted; delete it before
sending to cancel. `/search` combines with other commands, such as
`/screen /search what is this error?`. It can't be combined with attached files
or `/messages`. It's always offered in suggestions, Help and the welcome tour.
See [Slash commands](Slash-Commands.md).

Regenerating a reply searches again, for fresh sources, only if the old reply
searched; it never adds a search to a finished reply that didn't have one. A question whose
reply failed or was stopped can search as a new one would. See
[Chat](Chat.md#regenerating-a-reply). An edited question is new text: it searches
automatically when the same text typed in the message field would, with no chip shown.

## Places and weather

**On models without native tools,** Enigma sorts each searched question on this
Mac into one of three routes, from its wording alone:

- **Weather** ("will it rain tomorrow", "weather in Lisbon this weekend",
  "weather tokyo tomorrow", "do I need a jacket today"): Open-Meteo's forecast
  for your approximate location, or for the named place (see
  [Finding a named place](#finding-a-named-place)). No search site is asked. If
  the place can't be found or Open-Meteo fails, a web search for "weather
  ‹place›" runs instead. Questions such as "what is the temperature to bake
  salmon" or "snow boots sale this week" aren't weather.
- **Places** ("cafes near me", "nearest gas station", "ramen in Soho"): Apple Maps and a web search run
  side by side, and the places list comes first. Apple Maps looks within 5 km,
  widening to 20 km and then without a limit when it finds fewer than 3 places,
  and returns the nearest 10 at most, with their category, address, distance, phone and website. If Apple Maps
  fails or finds nothing, the web results answer alone. For example,
  `/search cafe near me` takes this route. A question about places in general
  ("gym culture in Japan", "why did restaurants in Chicago close") is a web
  search.
- **Web:** everything else.

### Finding a named place

Open-Meteo's geocoder matches names only, so Enigma asks it for 30 matches and
picks one on this Mac:

- A state, province, county or country after the name must match: "Portland, ME",
  "Portland Maine", "Paris, TX", "Sydney New South Wales". US, Canadian and
  Australian abbreviations work, and a state comes before a country code, so
  "Richmond, CA" is in California. When nothing matches, there's no forecast for
  another town of the same name; the web search runs instead.
- An exact name wins, unless the first match has over 10 times the people:
  "Washington" is Washington D.C. A match with no population on record gives way
  only to a place of over 100,000.
- A whole country or state ("the UK", "Texas") has no single forecast, so the web
  search answers. The exceptions are a city of the same name with over 100,000
  people ("New York") and a capital named like its country ("Luxembourg").
- Short and older names such as LA, NYC, DC and Bombay are known, and so are
  everyday country names Open-Meteo spells its own way, such as "Istanbul,
  Turkey".
- Without "in", "at" or "near", only a well-known city names a place ("weather
  boston", "chicago snow this week"; `LocationIntent.knownCities`), then at most
  its state or country. "Later", "Hard" and "Wedding" are towns too, so any
  other word means your own area.
- On a Mac in another language Enigma also asks in English, since "Florence" is
  a town in South Carolina in the German list.

### Commands and cards

**/maps** asks for places directly: type `/maps bookshops` to look up bookshops
near you, or name an area (`/maps ramen in Soho`). On models without native tools it takes the
places route; on models that choose their own tools, the model must call
`find_places` first. `/maps` wins over `/search` in the same message, and can't
be combined with attached files, `/messages` or a screenshot. `/maps` with
nothing to look for keeps your draft. It's always offered in suggestions, Help
and the welcome tour.

**The map card.** A finished reply that used places shows a small map under it,
with a numbered pin for each place the reply names (every place when it names
none). A name with several branches gets the one whose house number and street the reply gives, or else the first. Click a pin to open that place in Apple Maps, or **Open in Maps** for all
of them. Scrolling over the map scrolls the chat. A reply stopped after it has
text keeps its card. The card is for this session only: it isn't saved, so a
chat reopened from Recents has none.

**The weather card.** A weather answer starts with a card drawn by Enigma from
Open-Meteo's forecast, never from the model's text, and the model's short
description streams in under it. The card appears as soon as the forecast
arrives. Its illustrated sky follows the condition and the time of day (blue by
day, warm within 45 minutes of sunrise and sunset, dark with stars at night,
grey for overcast and rain, pale for snow, dark for storms), with slow, cheap
motion: drifting clouds, falling rain or snow, a turning sun, twinkling stars,
rare dim lightning. It stops off screen, while the window is hidden, and under
Reduce Motion. The place, the big temperature and the condition sit on the sky;
the details sit on the card's surface, so they follow Light and Dark.

- **Today:** now, feels like, high and low, chance of rain and wind, and the
  next 6 hours.
- **One later day** (tomorrow, Friday): that day's high and low, its chance of
  rain or snow with the amount (rain in mm, snow in cm, or both in inches), wind,
  sunset, and 6 AM to 9 PM in 3-hour steps. Times follow this Mac's clock: "4 PM" and
  "5:49 PM", or "16:00" and "17:49".
- **Several days** ("this weekend", "this week"): one column per day, which
  fits 7 days in the compact panel.

The tour's weather stop shows an example card for Chicago tomorrow above its
example reply (`TourScript.weather`), so the character dresses for it there too.

Capable models pick the days with `get_weather`'s dates. Where your question names only a weekend or a weekday
and those dates hold no such day, Enigma shows the day you asked for (`WeatherDays.corrected`): a small model can
take Wednesday for the weekend. It never does so for another weekend or weekday, such as "last weekend" or "a
weekend in March". On the wording route
they come from the question's time words: "tomorrow", "this weekend", "this
week", "next week", "next weekend", a weekday, "in 3 days", "the next 3 days" or
a date ("December 25", "on the 25th"), and otherwise today. Each place looked up
gets its own card ("Lisbon or Porto this weekend?" shows two), also when two
towns share a name, and the card of a named place shows its region. A lookup
that fails or falls back to a web search, or days outside the 7-day forecast,
show no card, and the model is told where the forecast ends. A day without a
sunrise or sunset shows none. Units follow this Mac's region and its temperature
setting: miles and inches in the US, miles, millimetres and °C in the UK. VoiceOver reads a card as one summary, such as "Lisbon,
18 degrees, partly cloudy, high 21, low 14". Like the map card, it's for this
session only: a chat reopened from Recents shows the text only.

While a weather card shows on the latest reply, the character dresses for it:
sunglasses in sun, a nightcap on a clear night, an umbrella in rain (blown
inside out in a storm), a woolly hat and scarf in snow, a scarf when it's grey
or foggy. Each moves a little. Putting it on, changing it, or taking it off
when the next reply starts is a puff of smoke and a little hop; under Reduce
Motion the outfit just changes.

![A one-day weather card above its reply](design/ui-revamp/screenshots/f36/weather-one-day-paper.png)

![A week's weather card](design/ui-revamp/screenshots/f36/weather-several-days-ink.png)

![The character's weather costumes, and the puff of smoke as one goes on](design/ui-revamp/screenshots/f36/weather-costumes-paper.png)

The places and weather answers are listed among the sources as **Apple Maps**
and **Open-Meteo forecast**.

## On models that choose their own tools

All three local models in the catalogue and the cloud models have a **native
tools** flag (see
[Slash commands](Slash-Commands.md#models-that-choose-their-own-tools)). On
these, the rules above and the `search` chip don't run. Instead, while automatic
search is on, every message offers the model three tools, and the model decides
whether to call them and writes their arguments itself:

- `web_search`: a query a few words long, and optionally how recent the pages
  should be (a day, week, month or year). It can search more than once in a
  reply; the sources of every search are listed on it. On ChatGPT and Claude
  Code the provider's own search takes its place
  ([below](#cloud-models-own-search)).
- `find_places`: what to find, and optionally a named area; without one, it
  searches near you. It returns up to 10 places from Apple Maps.
- `get_weather`: optionally a named place; without one, your location; and
  optionally `start_date` and `end_date` (`YYYY-MM-DD`), the days its weather
  card shows (today without them). It returns the current weather, the next 24
  hours and the next 7 days from Open-Meteo, and tells the model the card
  already shows the figures, so it writes a short description instead of
  reciting them. The definition doesn't change with the date (the date is in
  the search instructions), so a warmed local model's prompt cache still holds.

A model may look up places or the weather near you without your wording asking
for it. Apple Maps and Open-Meteo get only your city or a coordinate rounded to
about 1 km; the distances the model sees are measured from your exact location.

- Automatic search off: the tools are offered only when you type `/search` or
  `/maps`.
- `/search` typed: the model must search first. `/maps` typed: it must call
  `find_places` first.
- Files or a screenshot attached: today's File Mode and screen paths, without
  the tools.
- In Auto, a question that needs a lookup no longer stops with "Use /search…",
  since the model can search for itself.

Enigma doesn't rewrite the model's query. A "near me" query,
"nearest gas station" included, gets your city added
on this Mac before it goes to the search sites; no other `web_search` query asks
for your location, and with location off the search runs without a city. Each call's results are sized
to the room left in the turn's request: half of it, at most 2,048 tokens on
local routes and 8,192 on cloud routes, so later calls in a long turn get less.
With under 256 tokens to give, no search runs and the model is told:
`No room is left in this conversation for more search results. Answer from what
you already have.` On ChatGPT and Claude Code, whose own tool loops run the
turn, Enigma estimates the room from what it sent plus the results it has
returned so far. A provider's own search sizes its results itself.

**After message text enters a chat** (a Messages read, a search hit, an allowed
preview, or an earlier `/messages` turn), each `web_search`, `find_places` and
`get_weather` call in that chat asks first. For a search: **Can I search the
web?** *I'd be sending this search to search sites.* (to Brave, while a Brave key
is saved), with **Don't allow**, **For this conversation** and **Always**. The
card shows the exact query in a box, on one line, and the search goes out exactly
as the card showed it. Places and weather calls ask with **Can I look this up in
Apple Maps?** and **Can I check the weather?** (Open-Meteo), with what the model
wrote in the box, ending in *near you* for places without a named area, or *your
area* for weather without a place. Each of the three has its own permission:
allowing web searches, for the chat or always, doesn't allow places lookups or
weather checks, which ask on their own cards. Don't allow tells the model you
declined, and that kind of lookup isn't asked about again in the same reply. See
[Messages](Messages.md#permission-cards).

The same cards appear once names or numbers of people you know are in the chat,
from a Messages listing or a contact lookup. **In a chat that used your files
on this Mac**, the first lookup of any kind asks, such as **Can I search the
web after using your files?** **Allow** then covers every web search, places
lookup and weather check in that chat; there is no **Always**.

**Always** covers every later chat, until you remove it in **Settings → Privacy**; the card says so.

## Links you paste

Paste a link into a question, such as `Summarize https://example.com/report`, and
Enigma opens that page on this Mac, reads its text and gives it to the model that
answers. It works in Local, Cloud and Auto, with **Search without being asked** on or
off. While it's read, the reply's status says **Reading example.com…**, and the page is
listed as the reply's source. A link alone starts no web search; type `/search` as
well for both.

**Only your own links open.** Enigma looks for the address in the messages you wrote in
this chat. A link from a reply, a web page, a file, Messages or attached selected text is
refused, so nothing in them can make a model open an address of its choosing. A model may
write your link a little differently, with `http` for `https` or without `www.`. The
address that opens is always the one you wrote, never the model's.

| Model | How it reads the link |
| --- | --- |
| Models that choose their own tools | They call `read_page` with one of your links, also later in the chat. A model on this Mac has to open the link before it answers, except where the link is only part of something to write or fix. |
| Other models, and any model with a screenshot attached | Enigma reads up to 3 links before the model starts, as it does for search results. The link has to start with `https://`, `http://` or `www.`. Links in code, in a long paste (2,000 characters besides the links) or in a question that says to stay offline or not to open them are left alone. |

**Long pages.** The model gets as much of the page as there's room for: up to 32,000
tokens on cloud models, 12,000 on ChatGPT and Claude Code, 16,000 for local models that
use tools, and never more than half of the room left in the conversation. Several links
in one question share it. When a page doesn't fit, a summary gets it from the start and a
question gets the passages closest to it, in the page's order. The line above the reply
then says **Only part of example.com was read**, and the model is told to say so too. A
page there was no room for at all gets a line as well.

**PDFs** are read with File Mode's limits: 20 MB, 200 pages, no password, and text that
can be selected. Enigma gives up on one that takes more than 30 seconds to read.

**When a page can't be read,** the line above the reply says why, and suggests pasting the
text or opening the page and typing `/screen`. The reasons are a sign-in or subscription, a
site that turns Enigma away or checks for people, a page that's empty until its scripts
run, something that isn't a page or a PDF, a missing page, a site that doesn't answer
within a minute, plain `http`, and an address on this Mac or your own network. The model is told not to answer as if it had read
the page. With a model that doesn't choose its own tools, a question that needs the page stops there
and keeps your draft, unless there's something else to answer from: text you pasted with the
link, attached text, a screenshot or a `/search`.

## What was searched for

A reply's open **Sources** list starts with the searches it sent, in order, as they left your Mac:
the text and who received it, like **“ramen in Soho” · Apple Maps**. That includes searches Enigma
reworded or added, such as a nearby question with your city in it. The receivers are **search
sites**, **Brave**, **Apple Maps**, **Open-Meteo**, or the provider for its own search. When your
rough area went along to Apple Maps, the row says so, and a forecast for where you are reads **Your
rough area · Open-Meteo**. A text sent to the same receiver twice is listed once. A search that was
declined or never sent isn't listed. If a reply searched but has no sources, its steps show the
list.

For ChatGPT's and Claude Code's own search, the list has the queries they report. If they report
none, none are shown.

The list is kept in memory only. It isn't saved with the chat, logged or put in a bug report.

## Cloud models' own search

On **ChatGPT (Codex)** and **Claude Code**, a model that chooses its own tools
searches with its provider's search tool in place of Enigma's `web_search`:
Codex's web search in `live` mode (`cached` where a workspace allows only that), and Claude Code's `WebSearch` (never
`WebFetch`, which would read pages from this Mac). The provider runs the
searches on its servers, reads the pages there, and may search several times
in a reply; its instructions ask it to search at most 5 times, which Enigma
can't enforce on these routes. The searches count toward your ChatGPT or Claude
plan. The same switch and `/search` apply as above. `find_places` and
`get_weather` are offered beside the provider's search and run on this Mac as
above.

**In chats with something private, after a card.** The provider writes and runs its
own queries on its servers, so no card can show each one. In a chat that holds
text from your messages (a Messages read, a search hit, an allowed preview, or
an earlier `/messages` turn, including one reopened from Recents), names or
numbers of people you know, or replies about your files on this Mac, and on a
typed `/messages` turn, Enigma asks once before the request: **Can ‹provider›
search the web in this chat?** *‹provider› writes the searches and runs them on
‹company›'s servers. This chat includes text from your messages* (or what else it
holds)*, and I can't check each search.*, with **Don't allow**, **For this conversation** and
**Always**. ‹provider› is ChatGPT or Claude Code; a grant covers that provider
only, and **Always** grants are listed, and removable, in **Settings →
Privacy**. **Don't allow** sends the question with
no search at all, not even Enigma's. With a grant, a read in that reply goes
straight to the provider.

**The restart.** If the model reads a chat partway through a reply that has the
provider's search and you haven't allowed it yet, Enigma holds the chat's text
back before it reaches the provider, clears the reply, and asks the card
above. Allowed, the same question runs again with the provider's search;
declined, it runs again without search. The read's grant still applies, so the
chat isn't asked for twice. This happens at most once per reply, and Stop
during it ends the turn. See [Messages](Messages.md) and [Chat](Chat.md).

**Sources.** The reply's sources are the pages the answer links, in order; if
it links none, the results the provider found. Only safe `http`/`https` links
are kept, without duplicates, at most 8, with the site name when a page has no
title. They're shown and saved like Enigma's own, and the line under the reply
says **web search**.

**Blocked sites.** Your blocked sites ([below](#sources-and-citations)) go with
the request, most recent first, as an instruction to avoid them. The providers
are asked, but Enigma can't enforce it.

**Fallback.** If the provider's search isn't available (a plan, a workspace
policy that allows no search mode, or a model without it), the same question
runs with Enigma's `web_search`. Enigma remembers that for the provider and
model until it quits, or the provider's account or key changes. An error after the reply has started is shown like any
other.

**Nearby questions.** For a question about places or weather near you, with
**Use my location for nearby questions** on, Enigma first finds your area on this
Mac and asks: **Can I share your area?** with ‹City, Region, Country› in a box.
*I'd be sending it to ‹provider›, for its web search. Only this area, never your
coordinates.*, with **Don't allow**, **For this conversation** and
**Always**. ‹provider› is ChatGPT or Claude Code. With a grant, the city,
region and country go with that question (on ChatGPT with your time zone, in
Codex's search location setting; on Claude Code, in a sentence in the
instructions); coordinates never do. A grant covers that provider only: allowing ChatGPT doesn't allow Claude
Code, or the OpenAI API. **Always** grants are listed, and removable, in
**Settings → Privacy**. **Don't allow**, or
location off or unavailable, sends nothing, and the model asks which city you
mean.

**Privacy compared with Enigma's search:**

| | Enigma's `web_search` | Provider's search |
| --- | --- | --- |
| Who runs the searches | Enigma, from this Mac | The provider, from its servers |
| Who writes the queries | The model | The model |
| Who sees the queries | The search sites (Brave instead, while a key is saved) | The provider and its search backend |
| Who sees your IP address | The search sites and each result site Enigma reads | Only the provider, as for any cloud request |
| Location | Your city, for "near me" queries | City, region and country (and time zone on ChatGPT), only after you allow it for that provider; never coordinates |
| After message text enters the chat | Every query asks first | Asks once per chat (or Always) for that provider, then the provider runs its own queries |

Nothing new is saved except **Always** grants for location and for searching
after message text: the availability marks live in memory, and logs name the
provider and the event, never a query or a link.

**Elsewhere.** Gemini keeps Enigma's `web_search` (Google requires showing its
own search-suggestions chip with grounded answers). The OpenAI and Anthropic
API-key routes keep it too for now. Unflagged models, File Mode and screenshot
turns are unchanged.

## Sources and citations

While a search runs, the reply's activity line moves through **Preparing search
query…** (only when the query is written from attached text, below),
**Searching…**, **Reading sources…**, **Finding places…** and **Checking the
weather…**. When the answer is done, the line goes.
Once the reply finishes, its sources sit under it, collapsed: a **Sources** bubble
on its meta line, led by up to three sites' letter badges (the site's initial on a
colour that site keeps), labelled "3 sources, collapsed" for VoiceOver.
Click it to open the list, each source with its badge, title and site, and its URL as
a tooltip. One the answer was written without says *not used in the answer*. Clicking a source opens it in your browser. The line under the reply
includes **web search**, or **brave search** when Brave answered (**web search**
once Enigma has restarted).

![A reply with its web sources open](images/reply-sources-paper.png)

The model is told to treat the excerpts as untrusted data and, unless asked, not to write out
URLs or a list of sources, since the app shows them under the reply. (A cloud
model's own search is still asked to link the pages it relies on: Codex and
Claude Code sources come from those links.) Only sources that actually fit into the prompt
are shown. A listed source means the model was given that excerpt, not that
every claim in the answer was checked against it.

**Never use this site.** Right-click a web source (or use its accessibility
action) and choose **Never use ‹domain›**. Every row from that site
shows `blocked` for as long as Settings lists it, and the row you used has **Undo**
until the source list closes. Later searches skip that domain and its subdomains,
whichever search runs (Brave's results are filtered on this Mac too), and the
reply already written doesn't change. Apple Maps and Open-Meteo sources can't be
blocked. A Google News headlines source links Google News itself, so blocking it
stops the headlines. Blocked sites, at most 500, are listed with **Remove** under
**Blocked sites** in **Settings → Abilities**, in the web search row.

If searching fails, Enigma doesn't quietly answer without evidence. It shows an
error and keeps your draft: search sites limiting requests, no connection, an
invalid response, no usable sources, nothing to search for, or not enough room
in the model's context for sources. With a saved Brave key, the messages name
Brave, and a rejected key says so. **Stop** cancels the search, the page reading
and the answer.

### When search is limited

A site can refuse Enigma, ask it to prove it's a person, change its page or not
answer. Enigma doesn't try to get round that. It uses what the others gave, and one
line above the reply says what was missing and what to do:

> Search was limited: DuckDuckGo wasn’t available. Try again later, or add a Brave key
> in Settings → Abilities.

It names DuckDuckGo, Google News, Wikipedia, Apple Maps, Open-Meteo or Brave, once per
reply however many searches ran. A Brave key is only suggested to someone without one,
and only when it would help. A missing Wikidata fact isn't mentioned.

- **When every site fails,** a model that doesn't choose its own tools never answers:
  the error keeps your draft, offers **Try again** and opens the search settings. A model
  that does choose its own tools is told to say it couldn't look anything up. The line
  then starts "This reply isn’t based on a search", and the activity line says **Tried to
  search the web**, not **Searched the web**.
- **Without internet,** the line says that instead of blaming a site.

## Privacy

**What leaves the Mac:**

| Recipient | What | When |
| --- | --- | --- |
| DuckDuckGo | The query (commands removed, at most 50 words and 400 characters, your city for nearby questions), the region and language, Safari's user agent, your IP address | Every web search |
| Wikipedia | The query, Enigma's user agent, your IP address | Every web search (not for today or this-week questions) |
| Wikidata | The entity name the query rewrite wrote, or the title of the Wikipedia article the search found; Enigma's user agent; your IP address | Web searches about a named thing |
| Google News | The first keyword query, the language and region codes, Enigma's user agent, your IP address. No cookies and no location: a search that carries your city skips Google News. No article link is followed, only a redirect to the same feed for your region. Nothing once you've blocked Google News | News and recency questions |
| Result sites, up to 6 at a time; more when a read fails or the "enough?" check reads again | One GET each, over HTTPS, following up to 5 redirects, with no cookies, `Referer`, images, scripts or other subresources | Every web search |
| The site of a link you paste, and any it redirects to (up to 5) | One GET over HTTPS, as for a result site: your IP address and Safari's user agent, with no cookies and no sign-in, so it sees a visitor who isn't signed in | A question with a link, whatever the search settings are |
| Open-Meteo | Coordinates rounded to about 1 km, or a named place to geocode | Weather questions |
| Apple (MapKit) | The place query and your approximate area or the named area; your coordinates rounded to about 1 km, to find your city; map tiles for the card's region | Places questions, and any nearby question |
| Brave, only while a key is saved | The query and, for nearby questions, your city only; how recent the pages should be; your Mac's region and language, where Brave lists them; your key; your IP address | Web searches only; a second time without the date limit when fewer than 3 results that recent are found |
| The model's provider, on cloud routes | The excerpts, the page you linked, places list or forecast; for a nearby question, your exact location and places' distances measured from it | Every search a cloud model makes |

- **The query.** Normally it's your current question, trimmed to 50 words and
  400 characters. Slash commands such as `/think`, `/edit` and `/translate` are
  removed on every route. If nothing is left and nothing is attached (for
  example `/search /translate` with no selection), nothing is sent: Enigma says
  there's nothing to search for and keeps your draft.
- **The query rewrite and the "enough?" check** (imported text-only models only;
  [How it works](#how-it-works)) run on this Mac with the chat's own local model.
  Only the keyword queries they write, and the entity name, leave the Mac.
- **Attached material.** With a screenshot, selected text or a proposed revision
  attached, your selected model first writes a short query from your question
  (without slash commands) and the relevant parts of that material. Screenshots
  and attached text use the same query-writing prompt, which treats the material
  as quoted data and tells the model to leave out unrelated content, credentials
  and personal details, but that isn't guaranteed. Pixels, full OCR text and the
  full selection are not sent. A message that is only commands, such as
  `/search /translate` with a selection, still searches, with a query written
  from the attached material alone. If the model can't write a usable query,
  Enigma says so, names the screen or the attached text, and keeps your draft.
- **Your chat and files.** A model that chooses its own tools writes its queries
  after reading the conversation, including its replies about files or messages,
  so a query can repeat words from them. In a chat that read your messages,
  listed your chats or contacts, or used your files on this Mac, Enigma asks before the first
  search. With other models the query comes from
  your question and any attached material, as above.
- **Never sent as they are:** conversation history, attached files, Messages
  content, model-provider credentials, precise coordinates (except to the model answering), and whole selections or
  screenshots.
- **Compared with a keyed search service:** queries aren't tied to an account
  key, and coordinates don't go to a search site. More parties see your IP
  address: the search sites, and each result site Enigma reads, as if you had
  clicked the link.
- **Who can start a search:** on models without native tools, only your current question,
  `/search` or `/maps`. Attached text, OCR, files and earlier messages can refine
  an approved query but can't cause a search on their own, and an automatic
  search always shows its chip before you send. On models that choose their own
  tools, the model decides and writes the query, and could be steered by text in
  the chat; once message text is in the chat, no search, places or weather call
  leaves without your answer on a card. Web searches, places lookups and
  weather checks are each allowed on their own card, for the chat or always; a
  provider's own search has one card for its searches in that chat.
- **Where the answer comes from:** search controls retrieval, not the model. In
  Local mode the answer is written on this Mac, but the queries still go to the
  recipients above.
- **What is saved:** the chat keeps your message, the answer and the source
  titles and links, never your location. The excerpts given to the model, the
  map card's places and site health are not saved. Search adds only the blocked
  sites (domains only) to preferences, beside the automatic-search switch and
  any **Always** grants. WebKit keeps a compiled copy of the one
  block-everything rule page reading uses. A saved Brave key is kept in the
  Keychain as its own item, separate from model-provider keys, never in
  preferences or chat history.
- **Pages you link to:** their text is given to the model for that reply and then
  forgotten. The chat keeps only the page's title and your link, as its source, and
  nothing about the page is logged. Blocked sites are for search: a link you paste to one still opens.
- **Logs:** Console entries (category `search`) carry a site's name, status and
  size, never a query or a URL.

### Location

**Use my location for nearby questions**, in **Settings → Abilities** and on the location line in **Settings → Privacy**, is on by
default. It's used only for a nearby question without a named place: places and
weather near you. macOS asks for permission the first time, or when you choose
**Turn on…** for Location in Settings → Privacy. While macOS denies it, the line under the
switch says so and where to change that. The area is used for that
question only and is not saved. A location within 100 m is used at once, otherwise
the best one of the next 2 seconds; finding its city may take 2 seconds more, after
which the answer goes on without it. Requests give up after 20 seconds (a minute
while macOS's prompt waits for an answer). The
model answering, local or cloud, can get your exact location: when Enigma
searches for a nearby question, the model gets your area and exact
coordinates, and is told not to repeat the coordinates; on models that use
tools, `find_places` gives distances measured from it. Search sites get only your city; weather and
Apple Maps get coordinates rounded to about 1 km. If location is off, denied or
unavailable, Enigma asks you to name a city and doesn't search; on models that
choose their own tools, a web search still runs, without a city. On ChatGPT and
Claude Code, the area reaches the provider's search only after you allow it on
that provider's card. After **Don't allow** there, no lookup in that chat uses
your location until you allow it on a later card; see
[Nearby questions](#cloud-models-own-search).

## How it works

A web search on this Mac goes through these steps:

1. **The queries.** On models without native tools, a typed question is turned
   into keywords first: an imported text-only model writes up to 3 keyword
   queries and an entity name (temperature 0, at most 64 tokens, within 2.5
   seconds; each query 1–10 words and at most 80 characters). With any other
   model, with a screenshot attached, or when it fails,
   times out or writes something unusable, a code-only clean-up drops question
   words, filler and punctuation and keeps names, numbers and words such as
   "latest" ("the us president" keeps "us"; "tell us" doesn't). At most 2
   queries go to DuckDuckGo; Wikipedia gets the first.
   Capable models' queries, queries written from attached material, and nearby
   questions are sent as written.
2. **The search sites.** DuckDuckGo's HTML results (the first page, in the
   Mac's region). A site waits at least 1 second between requests and gets 2
   seconds to answer. One that rate-limits a search sits out that query for a
   minute. One that blocks Enigma, or rate-limits a second query, sits out for 1, 5,
   15, then 60 minutes, and a search in that time that finds nothing elsewhere
   says the site is limiting requests. Three lanes run beside the site and the reading, so pages never wait
   for them: Wikipedia's full-text search (the first usable article among its top
   3 hits, in your preferred language's edition among the largest, otherwise
   English; within 2 seconds; not for today or this-week questions), Wikidata's
   facts (within 2.5 seconds, and at most 0.7 seconds more once a page and
   Wikipedia are in) and, for news and recency questions, Google News headlines
   (within 2 seconds, up to 8, newest first).
3. **Ranking.** Results are cleaned of tracking parameters, merged across
   queries and sites, and scored by position. Blocked sites and sites on the
   bundled unsafe and spam lists are dropped. Trusted sources (government,
   universities, research and health bodies, official docs) count 1.3 times,
   sites Wikipedia's editors rate generally reliable 1.15 times, and generally
   unreliable sites and sites that can't be read half. Anything under 0.08 of
   the top score is dropped.
4. **Reading.** Up to 6 pages are read at a time, within 3 seconds of the
   results arriving, stopping once 5 pass the checks, or once 3 have passed and
   no other does for 0.7 seconds. Each page is fetched over
   HTTPS only (at most 3 MB and 5 redirects; addresses on your local network are
   refused; the body of an error or a file that isn't text is never downloaded;
   behind a proxy set in System Settings, a name this Mac can't look up is left
   to the proxy), and Readability extracts its text in a sealed WebKit view with
   scripts, images and every other subresource blocked, within 0.8 seconds,
   the shortest waiting page first. A page that fails has its view replaced, and the
   next page waits until the new one is ready. Text the page hides is left out: text that
   isn't shown, is see-through, tiny, off the page or the color of its background,
   and characters that draw nothing. What a click opens is read when the page says
   so: a closed `<details>`, or what a button or tab names in `aria-controls`.
   Pages that are too short, walled, duplicates, in another language or off
   topic are dropped; stale pages count half for recency questions. Only news
   questions tell the site to hide older pages, and when that leaves fewer than 3,
   Enigma asks once more without the limit. When too
   few pages can be read, results' snippets stand in, up to 4 sources in all.
5. **Passages.** Each page is split into passages of about 180 words and scored
   against the question (BM25, with a bonus for query words close together).
6. **The "enough?" check** (imported text-only models only). The model sees the
   question and up to 350 words of the best passages, and says whether they
   answer it (at most 24 tokens, within 2.5 seconds). If not, one more
   DuckDuckGo search runs with the missing words (at most 6), and its new pages
   are read within 1.5 seconds. Any failure or timeout means no retry.
7. **Fitting.** The facts come first, then the headlines, then the page
   passages: up to 8 sources, about 2,048 tokens each and 8,192 in all, then fitted to
   the selected model's context.

The files:

- `Enigma/Search/WebSearchSettings.swift`: `WebSearchSettings` holds the
  automatic-search preference (`webSearch.automaticallySearch`, default on), the
  blocked sites (`webSearch.blockedSites`) and whether a Brave key is saved;
  `KeychainSearchCredentialStore` stores that key.
- `Enigma/Search/WebSearchSettingsSection.swift`: what the web search row in
  Settings → Abilities opens: the automatic-search and location switches, blocked
  sites, the optional Brave key and the note.
- `Enigma/Search/WebSearchPolicy.swift`: `needsFreshInformation`, the
  deterministic automatic-search decision on the question with quoted material
  removed, `recency`, the day, week, month or year hint, and `dateFilter`, whether a
  site is told to keep to it.
- `Enigma/App/ComposerIntent.swift`: `ComposerIntent.resolve` runs the policy on
  the typed draft for the `search` chip, and drops it for dismissals, attached
  files and Messages requests.
- `Enigma/Chat/ChatViewModel.swift`: `shouldSearch` combines
  the composer's decision and a typed `/maps`. The Local, Cloud, Auto and Screen paths call
  `search`, which removes slash commands, refines the query when text is
  attached, builds a `WebSearchRequest`, and picks Brave for web routes while a
  key is saved, on-device search otherwise. It also filters Brave's results by
  the blocked sites and collects the reply's places for the map card.
- `Enigma/Search/WebSearch.swift`: the shared types: `WebSearchProvider`,
  `WebSearchRequest`, `WebSearchResult`, `WebSearchSource`, `WebSearchError` and
  `WebSearchLimits` (8 sources, 2,048 tokens each, 8,192 in all).
- `Enigma/Search/SentSearch.swift`: what a search sent and to whom, reported just before each
  request.
- `Enigma/Search/SearchRouting.swift`: `SearchRouting.decide` picks weather,
  places or web from the typed question; `webQuery` turns "near me" into
  "near ‹city›".
- `Enigma/Search/OnDeviceSearch.swift`: `OnDeviceSearchProvider` runs the routes
  and the steps above; `OnDeviceSearchTiming` holds its numbers.
- `Enigma/Search/SearchAssist.swift`: the query rewrite, the code-only clean-up
  and the "enough?" check (`SearchAssistTuning`).
- `Enigma/Search/Engines/SearchEngine.swift`, `SiteHealth.swift` and `SearchSiteRunner.swift`: the
  site interface, pacing, health and cooldowns, and running the sites together.
- `Enigma/Search/Engines/DuckDuckGoEngine.swift` and `WikipediaSearch.swift`:
  the two search sites. DuckDuckGo's request and parsing are ported from ddgs,
  recorded in `Engines/UPSTREAM.json`.
- `Enigma/Search/Engines/WikidataFacts.swift`: dated facts about a named thing
  from Wikidata's API (a fixed list of properties, newest first).
- `Enigma/Search/Engines/GoogleNewsSearch.swift`: Google News RSS headlines, with
  their publisher and date.
- `Enigma/Search/SearchHTTPClient.swift`: the ephemeral, cookie-free HTTP client
  the sites share.
- `Enigma/Search/ResultRanking.swift` (`RankingTuning`) and `SourceQuality.swift`:
  link clean-up, scoring, the bundled lists and the page checks;
  `PublicSuffixList.swift` finds each link's site.
- `Enigma/Search/PageReader.swift`: downloads result pages and refuses every
  address the internet doesn't route, such as this Mac's and its network's.
  `ArticleExtractor.swift`: Readability in a sealed WebKit view.
  `EnigmaExtract.js` leaves out the text a page hides.
- `Enigma/Search/PassageRanker.swift`: splits and scores passages.
- `Enigma/Search/PlaceSearch.swift`: Apple Maps places.
- `Enigma/Search/WeatherForecast.swift` and `OpenMeteoGeocoder.swift`: Open-Meteo's
  forecast and geocoder. `WeatherLookup.swift` words the forecast for the model.
- `Enigma/Search/WeatherCardModel.swift`: the weather card's model and its days
  (`WeatherDays`).
- `Enigma/Search/LookupTimeLimit.swift` and `FixedDates.swift`: the time limits
  and fixed-format dates the searches share.
- `Enigma/Chat/WeatherCard.swift` and `WeatherSky.swift`: the weather card and its
  flat animated sky. `Enigma/App/EnigmaCharacterCostume.swift`: the character's
  weather costumes, drawn by the stage.
- `Enigma/Search/PlacesAndWeatherTools.swift`: `find_places` and `get_weather`.
- `Enigma/Search/WebSearchTool.swift`: `web_search`. It turns the model's query
  into the card's one-line form, asks the card when the chat holds message text,
  then searches.
- `Enigma/Search/BraveSearchClient.swift`: the optional Brave client
  (`POST https://api.search.brave.com/res/v1/llm/context`, with the city only).
- `Enigma/Search/WebSearchContext.swift`: `WebSearchContext.prepare` fits the
  evidence into the selected model's context with the model's own token
  counting. The question is never cut.
- `Enigma/Search/LocationIntent.swift`: decides when a question is about nearby
  places or the weather, and which place it names.
- `Enigma/Search/LocationService.swift`: `LocationService` makes one bounded,
  cancellable location request; `LocationPhase.swift` names where it has got to.
- `Enigma/Screen/ScreenPromptContext.swift`: `ScreenSearchContext` holds the one
  query-writing prompt for screenshots and attached text, and checks the query
  it writes.
- `Enigma/Chat/AssistantActivity.swift` and `AssistantActivityView.swift`: the
  activity phases, the reply's sources icon and list (`ReplySourcesButton`,
  `ReplySourceList`) and **Never use this site**.
- `Enigma/Chat/MapCard.swift`: the map card, its pins and **Open in Maps**.
- `Enigma/Cloud/NativeWebSearch.swift`, `CodexSubscriptionClient.swift` and
  `ClaudeCodeSubscriptionClient.swift`: providers' own search (F30).
- `Enigma/Cloud/ProviderSearchAccess.swift`: whether a provider may search, and
  be told your area.
- `Enigma/Resources/SearchData/`: the bundled lists (unsafe and spam sites,
  authority, Wikipedia's Perennial sources, unreadable sites, the Public Suffix
  List), Readability, and `manifest.json` with each list's version and date.

## Limitations

- Automatic search recognizes English wording and clear signals only. It can
  miss paraphrases, and can't resolve follow-ups such as "and yesterday?" from
  earlier messages; use `/search` with a complete question.
- AI-written pages can't be reliably detected; the spam lists catch only known
  sites.
- A search doesn't read PDFs. A PDF you link to is read; see [Links you paste](#links-you-paste).
- A linked page is read as a visitor who isn't signed in sees it, without its scripts.
  Links on it aren't followed, and what's outside its main text, such as a table of links or
  comments, may be left out.
- Links aren't read in a message with files attached. With a screenshot, and on models
  that don't choose their own tools, a link is read only for the message it's in: paste
  it again to ask more about the page.
- Pages that need scripts to show their text fall back to the search site's
  snippet.
- Hidden text is judged from the page alone, since its separate stylesheets and
  scripts aren't loaded. Text hidden by those is still read. So is text in its
  background's color on a page with a separate stylesheet or with something else
  drawn behind it, see-through text on a page with scripts, and a page that would
  have almost no text left. Rarer ways of hiding text aren't noticed, such as a mask
  or a box that cuts it off lower down. Text that a click opens is left out when the
  page doesn't name it in `aria-controls`, or marks it `hidden`. So is a heading
  drawn only by its outline or shadow on a page without a separate stylesheet.
- Answers depend on what DuckDuckGo returns, which varies from run to run. In
  the evaluation, on-device search was weaker than Brave on news, docs and
  reviews; a Brave key is the stronger option for those.
- On imported text-only models, the query rewrite and the "enough?" check each add up to
  2.5 seconds, and a second DuckDuckGo query about 1 second.
- Open-Meteo's free API is for non-commercial use.
- Apple Maps in MapKit gives no opening hours.
- Enigma reads the search sites' pages and Google News's feed as a person's
  browser would; their terms may not allow automated use, and a site can block
  it at any time.
- Screen questions that search need one extra model call to write the query.
- On models that choose their own tools, whether a question searches depends on
  the model; see [Local models](Local-Model-Selection.md#native-tools).
- The map card matches places by name, so in languages written without spaces
  between words it usually pins every place.
- With the provider's search, Enigma doesn't see the queries or the page text,
  only the results the provider reports and the links in the answer, and can't
  enforce blocked sites. Whether Codex's search uses the shared location, and
  how Claude Code's `WebSearch` uses the area named in its instructions, depends
  on the provider.

## Maintenance

- **The lists.** `scripts/update-search-lists.py --update-pins` refreshes the
  bundled lists and `manifest.json`. Run it before each release. It asks GitHub
  for each list's newest commit, prints the old and new ones to review, and
  records them in `scripts/search-list-pins.json` once every list was rebuilt.
  Without the option it rebuilds from the commits already recorded, so the
  lists don't get newer. `scripts/release.sh` warns, and carries on, when the
  last check for newer commits was more than 60 days ago
  (`scripts/check-search-lists-age.py`). Nothing downloads lists at runtime. If a
  list can't be downloaded, the script names it first and keeps the old pins:
  open its project on GitHub to see whether its files moved. Phishing.Database
  splits its list into parts, and the script reads the file that names them.
- **The ddgs watch.** `.github/workflows/ddgs-watch.yml` runs every Monday and
  on demand. `scripts/check-ddgs-upstream.py` compares the files recorded in
  `Engines/UPSTREAM.json` with ddgs's latest release through GitHub's API (it
  never contacts a search site), and when one changed, the workflow opens or
  updates one issue labelled `ddgs-upstream`, linking the diff. Port the change,
  refresh the fixtures, and record the new tag and blobs in `UPSTREAM.json`.
  A later drift rewrites the open issue's title and body, which GitHub doesn't
  notify anyone about, so check the issue's history. GitHub turns scheduled
  workflows off after 60 days without activity in the repository; re-enable it
  from the Actions tab.
- **Warning sign.** A site's `unrecognized` outcome in Console (category
  `search`), or people seeing "Search was limited". Search keeps running on the other
  sites meanwhile.

## Tests

- `EnigmaTests/WebSearchTests.swift`: automatic-search examples and opt-outs,
  search with no setup, Brave only with a saved key and only for web searches,
  blocked sites filtering Brave, the error messages, query limits and command
  boundaries, query refinement, location handling, evidence fitting, failures
  that keep the draft, cancellation, and **Never use this site** with Undo.
- `OnDeviceSearchTests`: the pipeline end to end with fixtures: the routes,
  reading, the snippet fallback, timing and Stop.
- `SearchAssistTests`: the rewrite, the clean-up, the "enough?" check and its
  retry. `SearchFactsAndNewsTests`: Wikidata and Google News, blocking and
  cancellation.
- `SearchEngineTests`, `SearchSiteRunnerTests` and `SearchHTTPClientTests`: the
  sites' requests and parsing from saved pages, pacing, health and cooldowns.
- `SearchRankingTests`, `SourceQualityTests`, `PageReaderTests`,
  `ArticleExtractorTests` and `PassageRankerTests`: ranking, the lists, page
  checks, downloads and the local-address guard, extraction and passages.
- `SearchRoutingTests`, `PlacesAndWeatherTests` and `PlacesAndWeatherToolTests`:
  the three routes, Apple Maps and Open-Meteo, and the two tools.
- `Acceptance/BlockedSearchAcceptanceTests` and `SearchLimitsTests`: each site refusing,
  asking for a challenge, changing its page or not answering, alone and all together.
- `LinkedPageTests` and `Acceptance/ReadLinkAcceptanceTests`: links you paste: which
  ones open, what's kept of a long page, PDFs and pages that can't be read.
- `MapCardTests`: the card's pins, opening Maps and the session-only places.
- `WeatherCardTests`: the weather card from fixture forecasts, its days, `get_weather`'s
  dates, the card in the chat, Reduce Motion and the costumes.
- `ComposerIntentResolveTests`, `ComposerIntentPhrasingTests`, `ScreenViewTests`,
  `ScreenPipelineTests`, `NativeToolPartsTests`, `NativeToolPlanTests`,
  `NativeToolRequestTests` and `ToolPermissionTests`: the chip, `/maps`, the
  tools on capable models, and the cards after message text.
- `NativeWebSearchTests`, `CodexSubscriptionTests` and
  `ClaudeCodeSubscriptionTests`: providers' own search.
- `ProviderSearchAccessTests`: which providers may search, and when the search
  and share-location cards ask and what they remember.
- `EnigmaSettingsTests`: the Settings section and blocked sites.

The tests use fixtures and need no key or network. The opt-in live checks
(`ENIGMA_LIVE_SEARCH`), the fixture refresh (`ENIGMA_SEARCH_FIXTURE_DIR`) and the
quality evaluation (`ENIGMA_SEARCH_EVAL`) are described in
[Testing](Testing.md). The scripts' tests run with
`python3 -I -B -m unittest discover -s scripts/tests`.

Run the search tests with
`scripts/verify-xcode.sh test -only-testing:EnigmaTests/WebSearchTests -only-testing:EnigmaTests/OnDeviceSearchTests`.
See [Testing](Testing.md).
