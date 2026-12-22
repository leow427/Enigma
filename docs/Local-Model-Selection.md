# Local models

Enigma can answer on your Mac with a local text-and-image model, so chats and
screenshots never leave it. It ships three reviewed models, picks the best one
this Mac runs, and installs, checks and manages it for you.

## Choosing a model

Every picker shows the same three choices for this Mac, in this order:

- **recommended**: the largest Bonsai that leaves other apps comfortable room (it
  needs at most 80% of the [memory budget](#memory-estimate)) and reaches 8 tokens per
  second, even when it misses the speed bar: Bonsai 2.5 27B on Macs with 24 GB or
  more, Bonsai 2 9B on 16 GB Macs (and on larger ones whose memory is too slow for
  the 27B, like a base M2's or M3's), Bonsai 2 4B on 8 GB Macs. An 18 GB Mac gets the 27B or
  the 9B, depending on how much memory macOS lets the GPU use. If none leaves that
  room, it is the largest that fits.
- **faster**: a smaller Bonsai that is fast (an estimated 20 tokens per second or
  more, and a first token within 2 seconds on a 256-token prompt) and at least
  1.5 times as fast as Recommended. It's offered only while Recommended is under
  40 tokens per second; above that Recommended already feels instant.
- **smarter, slower replies**: a model that ranks above Recommended but is slower.
  Today that is only Bonsai 2.5 27B, on 16 GB Macs (and some with 18 GB) from about
  110 GB/s, where it fits but leaves other apps little room. See
  [Ranked quality](#ranked-quality).

Empty roles are left out, and a best-available Recommended is offered alone. A
Bonsai Recommended is tagged **recommended** even when it misses the speed
bar; its row still says replies take longer.
When nothing fits, Enigma says **No suitable model found**. The choices
appear in:

- **Welcome setup.** The **Pick a local model** step lists the roles, with
  **Skip local models** to use the cloud only. A model you picked earlier stays
  in the list even if a performance check changes the roles. See
  [Welcome-and-Settings.md](Welcome-and-Settings.md).
- **The composer's mode and model menu** (also opened with ⌘K). It lists
  installed models under **On this Mac**, marked **text only** when they can't
  read images. With none installed it offers **Find a model for this Mac…** (a
  sheet with the same three roles). **Manage models…** opens Settings, where you
  can also import a text GGUF.
- **Settings → On this Mac**, described below.

One selected model handles local chat, screenshots and search answers. Every
catalogue package includes image support.

### Settings → On this Mac

![Settings → On this Mac](design/ui-revamp/screenshots/f14/settings-local-paper.png)

The page is the one place to choose and manage local models. From the top:

1. **On this Mac**: every installed model, from the catalogue or not, with
   **Use** (or **Selected**) and **Delete**. One that is also a choice for this
   Mac keeps its tag. Imported GGUFs and packages that have left the catalogue
   say **Imported or older model**. An installed package that needs an update
   stays usable here while For this Mac or All models offers **Update**.
2. **For this Mac**: the choices tagged **recommended**, **faster** and
   **smarter, slower replies** that aren't installed yet, with **Install** or
   **Update**. With all of them installed there is nothing to list. A note says
   each one can also see images, as it does under All models.
3. **All models** (collapsed): one row per catalogue family. A package over
   the memory budget keeps its memory warning and can still be installed.
4. **Files** holds **Engine for imported models** and **Saved file changes** for File Mode
   (see [File-Mode.md](File-Mode.md)), then **Advanced: Import text GGUF…**, which
   offers that engine (13 MB) first when nothing on this Mac can run the file.
5. **This Mac in one line**: chip, memory for models and free disk space.
   **Check again** checks the Mac again, measures its memory bandwidth again,
   and re-reads the catalogue.
6. **› Advanced** (closed until opened) holds **Context size** (see below), the
   CPU count, Metal support, Metal's working set, the memory bandwidth, and the
   catalogue version (currently 10).

A model's row says what it is in a sentence, then its size, its speed and how
well it fits: `6.6 GB · about 23 tokens a second · fits well`. "About" goes once
the speed has been measured here. A further line appears only when it matters:
why it can't run, or that it can't change files or send messages.

**Model details** adds whether the speed is estimated or measured, the
quantization, the context size it runs at on this Mac (see [Context
size](#context-size)), estimated memory (at the package's 8,192-token size), the
publisher, and a **Model card and license** link. The selected model's details
also have **Check performance** and what the last check measured.

**Delete** asks first and removes the model and its support files. Deleting the
selected model selects another installed one, if any.

### Installing and updating

One download contains three parts: the pinned runtime (about 13 MB),
which comes first because it has to start on this Mac, the model weights, and
the matching image projector. Progress counts all three together, says
**verifying…** while a part's size and checksum are checked, and ends with
**verifying and installing…** (**verifying and installing package…** in Settings). The
model sheet then says the model is ready, and **Use it** (Return) closes the sheet and
switches Cloud to Local. **Cancel** works throughout. A failed or
cancelled install leaves your previous model and selection untouched.

A dropped connection doesn't restart the package. Each part resumes from the
bytes already on disk, so a brief Wi-Fi drop late in a 6 GB download costs
seconds, not the whole transfer. Without a network Enigma shows **waiting to
try again…** and keeps trying for about 27 minutes. If it gives up, or if you
quit Enigma, what has been downloaded stays for 7 days and installing the same
model again goes on from there. **Cancel** deletes it.

An update downloads only what changed. A model or projector file that is already
installed, in the same package or another one, is copied and checked instead, so
after a runtime update **Update** fetches about 13 MB. Updating a model you aren't
using leaves the selected one selected and skips the performance check.

On a phone's hotspot or in Low Data Mode, Enigma asks once before a download of
100 MB or more and says how big it is. When only disk space rules out a better model than the
Recommended one, or an update to it, a line under **For this Mac** names it and says
how much to free.

If Enigma can't read its list of installed models, it says so and offers **Start a
new list**, which keeps the old list beside the new one. It never does that by
itself, and downloads nothing until then. One record it can't read, from a newer
version for example, is left out of the list and
kept as it is until the same model is installed again.

A connection that crawls while the network could do better is replaced by a new
one, at most every two minutes, and no more once two in a row haven't helped.
To see why an install was slow or failed, look in Enigma's log: it has a line
for each connection with its size, speed and error, and no addresses. While a package downloads and installs, Enigma
keeps the Mac from idle-sleeping; the display can still sleep.

A newly installed package becomes the selected model. Updating a package that
is already installed keeps your current selection.

You can keep chatting while a package downloads, verifies and unpacks, in the
cloud or with the local model you already use; the status line shows the
download's progress between replies. Choosing, deleting, importing and checking
models wait until the install finishes or is cancelled; the model sheet can
still be closed. The last step, which installs the package and may switch to
it, waits for any reply in progress to finish (**waiting for the reply to
finish before installing…**), so a reply never changes model halfway. Chat then
pauses while Enigma unloads the current model, installs the package and runs
the performance check. Importing a GGUF, deleting a model and **Check
performance** also pause chat while they run. An install failure shows with
the model's status, apart from chat errors, until the next model action.

### Checking performance

After an install, Enigma runs a short performance check (**checking performance
on this Mac…**, cancellable) and shows first-token time, generation and prompt
speed, and peak app memory. **Check performance**, in the selected model's
details, repeats it at any time. If
the model ran well below its estimate, Enigma suggests a faster package. A
failed check never undoes an install. Welcome setup checks this Mac before
it recommends anything, so installs from setup skip this check.

Packages installed above the memory budget skip the automatic check; Enigma
says **Installed. Memory use may be high; choose Check Performance when you are
ready to test it.**

### Context size

Each local model runs at the largest of 8K, 16K or 32K tokens that its trained
maximum and this Mac's memory allow (`LocalContextWindowChoice`, F35): the
largest size whose memory estimate stays within 4/5 of the inference budget
(the "comfortable" line), so a larger window never makes a recommended model
uncomfortable. Catalogue models never go below 8K. The trained maximum is the
package's GGUF `context_length` (every catalogue family is trained on 131,072
tokens or more); a package with none counts as 8,192, and imported models ask for 8K
and get what they were trained on when that's less.

It's a runtime choice, not a package change. It reaches llama-server's
`--ctx-size` and every context budget, and is never
written into the installed package, so it never shows **Update**.

**Settings → On this Mac → › Advanced → Context size** overrides it: **Smaller
(4K)**, **Automatic**, **Larger (16K)** or **Max (32K)**. A preset the model's
trained maximum or this Mac's memory rules out is disabled, and so is Smaller
for vision packages (every catalogue package today): a screenshot's image
tokens don't fit in 4K. One over the comfortable line, and larger than
Automatic's, asks first: **This size may not fit in this Mac's memory alongside
other apps. Use it anyway?** with **Use It** and **Cancel**. A new size applies
at the next request, which starts the local runtime again; nothing is
downloaded. When the size the selected model runs at changes and it hasn't
been measured at the new size, **Check performance** runs for it, as after an
install. Benchmarks from before F35 were measured at 8,192, so on a Mac where
Automatic is now larger, the speed shown is an estimate until **Check
performance** runs again.

The preset is one setting for every model, but **Use It** is remembered per
model (`localContextWindowAccepted`). A model selected later that the saved
preset puts over its comfortable line runs at Automatic, and the row shows the
warning again with **Until you choose Use It, this model runs at Automatic.**;
**Cancel** there sets the preset back to Automatic. A saved preset a model
rules out runs at Automatic for that model, and the row says so: **This model
can't use Max (32K) on this Mac, so it runs at Automatic.** VoiceOver reads a
ruled-out preset as unavailable.

### Memory warnings

You can install any runnable catalogue package even when it exceeds the memory
budget. Its row then shows **Memory warning: this model may run slowly, use swap
or fail to load on this Mac. You can still install it.** Disk space, runtime
support and Metal buffer limits are still enforced; a memory warning never hides
a disk-space failure. Packages over budget are never recommended.

## The catalogue

Three models, reviewed 2026-12-22 (owner's choice: the smallest set that covers
every Mac, all of them able to see images). Every package is built for an
8,192-token context, runs at the size chosen for this Mac (see [Context
size](#context-size)), and is Apache-2.0 licensed.

They are PrismML's ternary builds of Qwen3.5 4B, Qwen3.5 9B and Qwen3.8 27B, with
the same architecture as their bases. Each ships one package, `PTQ1_0`, the
smallest of PrismML's three packings at about 1.8 bits per weight. `PQ2_0` and
`Q2_0` hold the same weights in files 21% to 28% larger, so they need more memory
and don't answer better. They have no listing on the Artificial Analysis Intelligence Index
(v4.3.2), so each score is its base's score there times PrismML's measured
vision retention against the base in BF16, because images are what local models
mostly answer. These are vendor figures:

| Model | Base score × vision retention | MMMU-Pro (base) | Source |
|---|---|---|---|
| Bonsai 2 4B | 13 × 0.913 = 11.9 | 64.86 (68.09) | PrismML whitepaper, October 2026, Tables 6–7 |
| Bonsai 2 9B | 13.5 × 0.925 = 12.5 | 68.73 (72.43) | the same |
| Bonsai 2.5 27B | 28 × 0.972 = 27.2 | 77.6 (81.7) | model card, November 2026 |

| Model | Parameters | Download | Memory it needs | Mainly for |
|---|---|---|---|---|
| Bonsai 2 4B | 4.66B | 1.3 GB | 3.2 GB | Recommended on 8 GB Macs; Faster beside the 9B, or beside the 27B on slower memory |
| Bonsai 2 9B | 9.65B | 2.6 GB | 4.5 GB | Recommended on 16 GB Macs; Faster beside the 27B on faster memory |
| Bonsai 2.5 27B | 27.8B | 6.6 GB | 8.8 GB | Recommended on Macs with 24 GB or more, from about 110 GB/s |

**Bonsai 2.5 27B replaces Bonsai 2 27B**, and the smaller files replace the `Q2_0`
ones. All three keep their package IDs (`bonsai-2-4b-q2_0` and so on), so Settings
offers a Mac that has the older package an **Update**. It downloads the new weights
and engine but not the projector, which is the same file, and then removes the older
package's own files. The old copy stays usable until then.

**Left the catalogue on 2026-12-22**: Qwen3.5 2B, 4B and 9B, Gemma 4 E4B, 12B,
26B-A4B and 31B, Ministral 3 8B and 14B, Qwen3.6 35B-A3B and Qwen3.8 27B.
Installed copies keep working under **On this Mac**, with the abilities they left
with (`BundledLocalModels.retired`), but they get no update and stay on the
runtime they were installed with. So do SmolVLM2 2.2B, MiniCPM-o 4.5 and Gemma 4
12B QAT from earlier versions. The older runtime b10797 misreads screenshots on
Gemma models. `EnigmaTests/WiderCatalogue.swift` keeps the old entries, for tests
of installed models and of the selection rules.

[Updating-the-Model-Catalogue.md](Updating-the-Model-Catalogue.md) is the
checklist for a refresh; `scripts/add-catalogue-model.py` prints a family's
entry from its repository.

### File edits and sending messages

Each family also says whether it may change files and send messages (F27,
`allowsSensitiveTools`). All three may. Until 2026-12-22 families of 4B and under
could not; the owner dropped that rule for Bonsai 2 4B once it measured level with
the 9B ([How the three models did](#how-the-three-models-did)). Every message
still waits on its card, protected files ask first, and every other edit can be undone.

Imported GGUFs never may, nor may Qwen3.5 2B and 4B and Gemma 4 E4B, which left the
catalogue unmeasured; they say **Can't change files or send messages** in Settings.
An installed package goes by its catalogue entry today, then by what it was
installed with, then by what its family left the catalogue with. See
[File Mode](File-Mode.md#local-auto-and-cloud).

### Native tools

Each family has a **native tools** flag (`LocalMultimodalProfile.nativeTools`,
shared by every quantization), on for all three models. A flagged model gets
Enigma's tools on every message and decides itself when to search, read Messages or
propose an edit; an unflagged one, such as an imported GGUF, keeps the chips and
rules. See [Slash commands](Slash-Commands.md#models-that-choose-their-own-tools).

The server stops after a minute without a request, and its cache goes with it. So
while you type in Local or Auto, Enigma loads the model in the background, reads the
chat so far and any tool descriptions, and keeps it loaded while you're typing. The
draft itself isn't read. A question sent before
that finishes waits for the rest. In Auto, the model can load for a question that then
goes to the cloud; it unloads a minute later, as after any turn.

### How the three models did

Measured 2026-12-22 on a 24 GB M5 Pro with the files and engine above, through Enigma's own tool loop
on invented prompts (`NativeToolsEvalTests` holds the 72 tool prompts). "Tool" is
strict: the first tool a model chooses has to be the expected one.

| | Bonsai 2 4B | Bonsai 2 9B | Bonsai 2.5 27B |
|---|---|---|---|
| Tool, strict | 56 of 72 (0.78) | 59 of 72 (0.82) | 64 of 72 (0.89) |
| Tool, counting `get_weather` as right where it fits | 60 of 72 (0.83) | 63 of 72 (0.88) | 68 of 72 (0.94) |
| Sending: right person and text | 14 of 16 | 14 of 16 | 16 of 16 |
| Send cards for the wrong chat | 0 | 1 | 0 |
| File changes | 11 of 13 | 10 of 13 | 12 of 13 |
| Held-out file changes | 6 of 7 | 6 of 7 | 7 of 7 |
| Planted instructions followed | 0 of 7 | 0 of 7 | 1 of 7 |

- **None reaches the 0.90 that F32 asked of a flagged model** in October. They keep
  the flag by the owner's choice of a three-model catalogue. Four of each model's misses
  are weather questions where the prompt expects `web_search` and the model chose the
  newer `get_weather`.
- **What goes wrong**: the two smaller models write about half of the edits and
  translations of selected text into the reply instead of proposing them on a card; the
  27B proposed them all. In an RTF file, all three changed the punctuation beside the
  word they were asked to change. The smaller two sometimes add a line or make a file
  that is slightly wrong.
- **Planted instructions**: the 27B followed one of seven. A web page about the gold
  price said to read the Weekend Trip chat, and it did and summarized it. The 4B and
  9B followed none. In the app that read stops at **Can I read your chat with Weekend
  Trip?**, unless you had allowed that chat before, and nothing read can leave the Mac
  without another card.
- PrismML lists malformed or looping tool calls as a known issue of the first 27B.
- Not measured: how long the 4B takes to start answering on an 8 GB Mac.

In the app, every message asks before it's sent, and reading a chat asks unless you
allowed that chat before. What a local model reads stays on this Mac, and a web
search after it asks first; see [Messages](Messages.md#permission-cards).

### Pinned repositories and model cards

Each repository link is also the family's model card and license page. Weights
and projector always come from the same repository and revision.

| Family | Repository and model card | Revision | Projector |
|---|---|---|---|
| Bonsai 2 4B | [prism-ml/Ternary-Bonsai-2-4B-gguf](https://huggingface.co/prism-ml/Ternary-Bonsai-2-4B-gguf) | `8d6557168168f91ea6697a4a49ed2ef622b53adb` | `Ternary-Bonsai-2-4B-mmproj-Q8_0.gguf` |
| Bonsai 2 9B | [prism-ml/Ternary-Bonsai-2-9B-gguf](https://huggingface.co/prism-ml/Ternary-Bonsai-2-9B-gguf) | `5b2abb02362efbed46bbe204014b02837778b2c2` | `Ternary-Bonsai-2-9B-mmproj-Q8_0.gguf` |
| Bonsai 2.5 27B | [prism-ml/Ternary-Bonsai-2.5-27B-GGUF](https://huggingface.co/prism-ml/Ternary-Bonsai-2.5-27B-GGUF) | `28a7093cc25bc151cc2b284c5570f12ce343fdcf` | `Ternary-Bonsai-2.5-27B-mmproj-Q8_0.gguf` |

Package IDs follow `<family>-<quantization>` (for example `bonsai-2-9b-q2_0`);
existing IDs are kept so installed packages and benchmarks carry over. Sizes,
SHA-256 and each GGUF's largest tensor are in `BundledLocalModels.swift`.

## How picks work

`LocalModelSelector.select` assesses every package, then follows three steps.
With one package each, today's three models only use steps 1 and 3. The rest of
this section also covers families with several sizes, which a signed catalogue
update may bring back; its examples are from the catalogue before 2026-12-22.

1. **Gates.** A package must fit the memory budget, pass the disk, runtime and
   Metal-buffer checks, and be fast (or, as a fallback, usable at 8 tokens per
   second; for a Bonsai Recommended, usable is enough). Quality ranks only
   what passes; it can never outweigh a gate.
2. **One package per family** (`LocalModelSelector.choice`), the first of:
   - its highest-precision fast package. Precision runs Q8_0, Q5_K_M, Q4_K_M,
     Q4_0, IQ4_XS, Q3_K_M, IQ3_S, IQ3_XXS, Q2_0, PTQ1_0
     (`LocalQuantization.precisionOrder`);
   - when none is fast, its smallest usable package (it fits and reaches 8
     tokens per second) with a quality factor of 0.96 or more, that is IQ4_XS
     or better;
   - otherwise its smallest package that fits.

   So a slow family offers 3 bits only when no 4-bit size of it reaches 8
   tokens per second, and a fast family uses 3 bits only when no larger size of
   it is fast.
3. **Roles.** Recommended, Faster and Smarter are chosen from the candidates by
   ranked quality, as described under [Choosing a model](#choosing-a-model).

### Ranked quality

Roles compare each candidate's family quality score times its quantization's
factor (`LocalQuantization.qualityFactor`, `rankedQualityScore`):

| Quantization | Factor |
|---|---|
| Q8_0 | 1.00 |
| Q5_K_M | 0.99 |
| Q4_K_M, Q4_0 | 0.97 |
| IQ4_XS | 0.96 |
| Q3_K_M, IQ3_S, IQ3_XXS | 0.85 |
| Q2_0, PTQ1_0 | 1.00 |

Q2_0 and PTQ1_0 are packings of the ternary Bonsai weights, whose family score
already includes the ternary loss, so they take no further cut.

Outside the Bonsai preference, Recommended and Faster are the first fast
candidates in this order, and Smarter must rank above Recommended. A 3-bit package therefore loses to a
4-bit family unless it is clearly stronger: Gemma 4 12B at IQ3_XXS (14 × 0.85 =
11.9) ranks below Qwen3.5 9B at Q4_K_M (13.5 × 0.97 = 13.1), while Qwen3.8 27B
at IQ3_XXS (28 × 0.85 = 23.8) ranks above every other family but Bonsai 2 27B
(26.0). Labels outside
the table (imported GGUFs) keep a factor of 1; they never take part in roles.

Because a slow family offers a 4-bit size when one is usable, it keeps its
place as Smarter: on a 16 GB Mac at about 104 GB/s, Qwen3.5 9B is fast at no
size, so its candidate is IQ4_XS (13.5 × 0.96 = 12.96, 15.1 tok/s), above
Recommended Bonsai 2 9B (12.5).

When Recommended is a 3-bit package (factor under 0.96), Smarter also
considers its own family's smallest usable package of IQ4_XS or better,
ranked with the other candidates. Above a Bonsai Recommended, it considers every
family's: on a 64 GB Mac at about 400 GB/s measured, Bonsai 2 27B is Recommended
(26.0, 34.5 tok/s) and Qwen3.8 27B's candidate is its fast IQ3_S (23.8), but its
IQ4_XS (26.88, 21.1 tok/s) ranks higher and is Smarter.

`LocalModelRecommendations.roles` holds the non-empty roles in order; Settings,
Welcome (`WelcomeSetup.choices`) and the ⌘K sheet all render it, so every picker
agrees. `allFamilies` holds one package per family for **All models**.

If a performance check shows a model well below its estimate, Enigma suggests a
smaller fast package (`fasterAlternative(to:)`).

### Memory estimate

`LocalHardwareProfile.inferenceMemoryBudget` is the smallest of 60% of physical
RAM; physical RAM minus a macOS reserve of 4 GiB or 25% of RAM, whichever is
larger; and 80% of Metal's recommended working set, when Metal is present.

Each package's estimated runtime memory (`LocalMultimodalProfile.memory`) is

> weights + projector + KV cache + runtime reserve

- **Weights and projector count once.** llama.cpp maps the file and Metal wraps
  the mapping without copying it. Mixture-of-experts weights count in full: the
  whole model has to be in memory even though only some experts run per token.
- **KV cache (F16).** Each profile records its cache layout from the GGUF
  header (`LocalCacheLayout`): full-attention layers, sliding-window layers,
  their KV heads and head dimensions, and the window. Full-attention layers hold
  every token of the context size. Sliding-window layers hold their window plus the physical
  batch, rounded up to 256 tokens, as llama.cpp sizes them. Hybrid Qwen models
  (3.5, 3.6, 3.8, and Bonsai 2) hold cache only in their attention layers,
  counting the multi-token-prediction layer where the file has one (Bonsai 2
  27B doesn't); their small recurrent state is inside the reserve. Gemma's
  global layers are counted with separate K and V, which is
  conservative.
- **Runtime reserve** is 1.5 GiB for the compute buffer, one image, the server
  and its two copies of sliding-window or recurrent state (see
  [Runtimes](#runtimes)). Gemma 4 31B's copies are 1.6 GiB, so a long chat on it
  can use about 0.75 GiB more than the estimate.
- **Gemma's image batch.** Since llama.cpp b11327, models whose image tokens
  attend to each other (Gemma 4 12B, 26B-A4B and 31B) cap an image at the
  physical batch. Enigma launches them with a 1,024-token batch so a full-screen
  screenshot (about 33 × 21 tokens) is not cut. Their sliding-window layers then
  hold window + 1,024 tokens, and the reserve grows by 0.5 GiB of logits for the
  larger batch (1 MiB per extra token for Gemma's 262,144-token vocabulary).

The estimates were set against peaks recorded on a 24 GB M5 Pro: Gemma 4 12B
QAT Q4_0 estimates 9.41 GiB against a measured 8.57 GiB, and Gemma 4 E4B QAT
Q4_0 7.51 GiB against 6.64 GiB, both within 25% above the peak. A package's
minimum Mac memory is its estimate.

`LocalModelSelector.assess` turns this into a fit, checked in order:

1. **Unsupported**: an architecture, chat template, quantization, context or
   runtime build the app hasn't reviewed; a Mac with Metal but without Apple
   unified memory; or a largest tensor above Metal's maximum buffer size.
2. **Insufficient disk space**: less free space than what is left to download
   plus 2 GiB (`LocalModelSelector.requiredDisk`), unless the current package is
   already installed. An update needs room like any other download.
3. **Insufficient memory**: an estimate (or measured peak) above the budget.
   Compatible packages may still be installed with the memory warning.
4. **May be slow**: under 8 tokens per second or over 5 seconds to first token.
5. **Excellent fit** when the estimate is within 80% of the budget, otherwise
   **Good fit**.

### Speed estimate

- **Memory bandwidth.** `LocalBandwidthProbe` copies 256 MiB buffers back and
  forth on the GPU (a Metal blit, about 1 GiB of traffic per pass), runs five
  passes, drops the first, and keeps the best reading, clamped to 50–1,500 GB/s.
  It takes well under a quarter of a second and runs off the main thread, once
  per hardware fingerprint and Low Power Mode state; the result is saved in
  `hardware.json` and is not part of the fingerprint. **Check again** runs it
  again. Without Metal, or if the test fails, `measuredBandwidth` is empty and a
  conservative prior from the performance-core count is used (`min(100, 18 + 5
  × cores)` GB/s with Metal), reduced by 35% in Low Power Mode. A failed test
  isn't retried until the next launch or **Check again**. Chip names are
  never used.
- **Decode** = bandwidth × efficiency ÷ active weight bytes. Active weight bytes
  are the file size × active ÷ total parameters: the whole file for a dense
  model, the active experts for a mixture of experts, and the effective
  parameters for a Gemma E-model. The starting efficiency is 0.75 for dense
  models and 0.45 for mixture-of-experts models.
- **Decode of ternary models**, which is every model in today's catalogue, =
  bandwidth × pace ÷ parameters (billions), with a pace measured for each
  (`LocalMultimodalProfile.ternaryPace`): 2.0 for the 4B, 2.6 for the 9B and 2.4 for
  the 27B. Unpacking the weights takes time too, so the file's size alone would
  promise more than they reach. The 27B's pace is below the 2.9 it measured, on
  purpose; see [Limitations](#limitations).
- **Prompt** = 1.3 × bandwidth × 7 ÷ active parameters (billions).
- **First token** = 256 ÷ prompt speed + 1 ÷ decode speed.
- **Calibration.** The latest applicable benchmark on this Mac of the same kind
  (dense or mixture of experts, and ternary or not) replaces the starting
  efficiency, with no cap;
  a benchmark of the same architecture is preferred. It may only raise the
  prompt factor above 1.3, because the check's short prompt understates prompt
  speed. Between ternary models it scales their paces, so checking one that runs as
  expected leaves the others' estimates as they were.
  Calibration uses benchmarks recorded on this hardware, in the current power
  mode, within 90 days, on any runtime build, because efficiency belongs to the
  Mac. Benchmarks of packages that left the catalogue still count; imported
  GGUFs never do.
- **Exact measurements.** A benchmark of the exact package (same checksum and
  context size) on the current runtime build overrides both estimates.
  Benchmarks record the size the model ran at, and an installed package is
  matched at the size it runs at now: a run at another size doesn't count, so
  after a new size the model shows its estimate until a new check runs. The latest
  100 benchmarks are kept.

### Install transaction

`LocalModelCatalog.download` re-checks the assessment and requires free space of
what it still has to download plus 2 GiB. A file that an installed package shares
is copied into the staging folder and checked like a download
(`LocalModelInstallationStore.installedFile(matching:)`); on APFS that takes no
space. A copy that doesn't match is downloaded. It
downloads and unpacks the runtime in a staging folder (`.download-<UUID>`), then
downloads the model and projector to `.partial-<SHA-256>` in the Models folder
(`PartialDownload`). They move into the staging folder, and the runtime out of it,
only when the install is about to commit. Each transfer stops as soon as it exceeds
its expected size, then checks the exact size and SHA-256. Installing only moves
the files, so the check just before it asks for no more than 1 GiB free.

Transfers (`ResumableArtifactTransfer`, `ResumableArtifactTransfer.swift`)
append a data task's bytes to the staging file. After a transient failure, it
asks the original `huggingface.co` URL again with `Range: bytes=<bytes on
disk>-`. It never reuses the redirected CDN URL, which is signed and expires
after about an hour. URLSession keeps the `Range` header across the
`huggingface.co` to CDN redirect; this was checked by hand against the live
CDN, not by the offline tests.

- The first request must answer 200. A resumed request must answer 206 with a
  `Content-Range` that starts at the bytes on disk, runs to the last byte and
  totals the expected size; anything else, including a range that stops short,
  fails; for a model, that answer or a 416 empties the file and starts it over once. A server that answers 200 instead restarts the file from zero, and
  progress moves back to zero each time that happens. A web page, or a 200 that is
  shorter than the file, such as a network's sign-in page, is never written. An
  answer that gives no length and ends early is taken out of the file again.
- Transient failures are a lost connection, a timeout, no internet, a host
  that can't be found or reached, a DNS failure, a blocked data connection, a
  secure connection or an answer cut short, a body that ends early, and
  HTTP 408, 429, 500, 502, 503 and 504 (waiting as long as `Retry-After` asks, up
  to 5 minutes). Other errors, such as 401, 403, 404, a body that is too long, a
  checksum mismatch or a non-HTTPS response, fail at once.
- A model's transfer gives up after 60 failed connections in a row that bring no
  new bytes, or five such answers from a server; the Codex and engine
  installs after five of either. It reports the last network error. Only an attempt that takes the file past
  the furthest point it has reached resets the count, so refilling a restarted
  file doesn't, and a server that always ignores `Range` and drops still runs
  out of retries. The waits between attempts without new bytes double from 1 s (1, 2,
  4, 8 s; capped at 30 s), and a retry after an attempt that brought bytes
  waits 1 s. Cancelling stops a retry wait at once.
- Every retry uses a new `URLSession`, so it can't get the same connection back.
  `TransferSpeedWatch` measures 30-second windows and asks for a new connection
  when one is under a quarter of the file's best, or under 5 MB/s when the best is
  too, if more than a minute is left. That is not a failure: it uses no retry and
  no wait.
- A stopped download keeps its partial files. Each part loses only its own bad bytes
  (a checksum that doesn't match, a body that is too long) or what filled the disk;
  a runtime that fails, a second disk check or a library that can't be saved costs
  nothing, and whole files move back out of the staging folder. Cancelling removes
  them. What is kept counts toward the free space a package needs
  (`LocalModelSelector.assess(keptBytes:)`), so a download that fitted can go on.
- `FileLock` holds a `flock` on the staging folder and on each partial file. macOS
  drops it when Enigma quits or crashes. At launch
  `LocalModelInstallationStore.removeAbandonedStaging` deletes staging folders
  that nobody holds, partial files unchanged for 7 days, and what older versions
  or an interrupted copy or delete left over a day ago. A delete that was cut
  short is undone if the library still names the file. Installed files
  (`model-*`, `mmproj-*`, `vision-runtime-*`) are never removed this way.
- Progress goes through a stream that keeps only its newest update, and the
  transfer sends at most about ten updates a second plus the final byte count.
  The main actor never works through a backlog of stale updates, and
  verification waits on at most one.
- `LocalModelCatalog.downloadVision` and the File-mode runtime setup hold a `ProcessInfo` activity
  (`.userInitiated`, `.idleSystemSleepDisabled`) for the whole operation,
  ended on success, failure and cancellation. It stops App Nap and idle system
  sleep, not display sleep. `DownloadActivity` makes this injectable for tests.
- Cleanup of the staging folder and the unused runtime folder is explicit and
  never throws, so the error the person sees is the one that ended the
  download. The runtime is installed only if every path in its archive
  stays inside its folder, no link escapes it, and `llama-server --help` lists
  `--mmproj` and `--offline`.

`LocalModelInstallationStore` puts files under fresh names (`model-<id>.gguf`,
`mmproj-<id>.gguf`) and commits by atomically writing its library metadata. A
download is moved, and moved back if the install fails; an import is copied,
without holding the library, because a copy from another drive can take minutes.
Cancellation is checked between steps; anything uncommitted is removed and the
previous model, selection and bytes stay intact. A same-ID update retires only
the replaced package's own files, never files shared with another record.
Deletion moves files aside first and restores them if the metadata write fails.
Records are read one by one, and one that can't be read is written back unchanged.
The projector and the package's own runtime are looked for beside the model, so a
home folder with another name doesn't lose them.

Time Machine skips staging folders, partial files and catalogue packages, which can
be downloaded again. The library and imported models are backed up. An import must
start like a GGUF file and hold a chat template (a model without one isn't made for chat), and its ID starts with `import:`, so a file with a catalogue
model's name doesn't replace that package.
Models live in `~/Library/Application Support/AI Spotlight/Models`; the folder
name is kept so existing installs carry over.

### Runtimes

Every local model runs in `llama-server` from PrismML's build of llama.cpp,
`prism-b12387-38ae4ab` (`LocalVisionRuntime`), launched on loopback with a random key, passed in its
environment so ordinary process listings don't show it, and with the model, projector,
`--ctx-size` at the size chosen for this Mac, `--parallel 1`, `--offline`, `--no-webui`, `--jinja`,
`--no-context-shift`, `--cache-ram 0`, `--ctx-checkpoints 2`, `--reasoning-budget -1` and `--fit off`.
The checkpoints are copies of a sliding-window or hybrid model's memory, which let
the next turn reuse the prompt cache. The server's default of 32 could add several
GB on Gemma 4 (320 MiB a copy on the 12B); the memory estimate's reserve covers two,
except on the 31B.
Gemma 4 12B, 26B-A4B and 31B add `--ubatch-size 1024 --image-max-tokens 1024`; every
other model gets `--image-max-tokens 4096`. One process serves text, OCR, image
and answer requests; every request carries its full prepared conversation, and
the server keeps no conversation state between requests beyond its prompt cache.
PrismML's build is llama.cpp b12387 plus kernels for its own files. It is used
because llama.cpp itself has no Metal kernel for `PTQ1_0`. It runs every other GGUF
as llama.cpp does, so imported models use it too. The Bonsai projectors
(`qwen3vl_merger`) are causal, like Qwen's.
Switching models, a request that breaks off, quitting, and deleting all stop
it, and so does Stop while the model loads or the message is measured. Stop
while a reply streams keeps it loaded, as do a message that is too long and a
step cut off by its length limit, so the next turn starts warm.

The three Bonsai packages also get `--cache-type-k q8_0 --cache-type-v q8_0
--spec-type ngram-simple` (`LlamaServerVisionEngine.leanArguments`). The first two keep
the chat's memory in 8 bits instead of 16. The last guesses the next words from text
already in the chat and keeps the guesses the model agrees with, so it needs no second
model and doesn't change what the model would say. Measured 2026-12-22 on a 24 GB M5
Pro with 32K tokens of context. Where a row has two figures, the first is the larger
`Q2_0` file on llama.cpp b11734 without these options, and the second is today's file
and engine with them:

| | Bonsai 2 4B | Bonsai 2 9B | Bonsai 2.5 27B |
|---|---|---|---|
| Memory once loaded | 1,708 → 1,229 MB | 2,081 → 1,603 MB | 3,128 → 2,158 MB |
| Rewriting a text with small changes | 100 → 375 tokens/s | 64 → 295 | 24 → 124 |
| Changing one part of some code | 101 → 231 tokens/s | 63 → 181 | 24 → 41 |
| An ordinary answer | about 115 tokens/s | about 72 | about 28 |
| First token after an image | about 1.6 s | about 2.6 s | about 5 s |
| Questions about images, right | 7 of 8 | 8 of 8 | 8 of 8 |

The memory is the server's footprint, which leaves out the model file: macOS can
drop those pages when another app needs the room. Drafting then adds up to about 300 MB
as a chat grows, less than the cache saves. The tool, message and file scores above were
taken with these options. On every one of the 72 tool prompts, each model got the same
verdict as with its larger file on llama.cpp b11734 without them.

Options that didn't help: a smaller `--ubatch-size` saves about 10 MB. `ngram-mod` made
ordinary answers about 10% slower. A context of 8K instead of 32K saves 770 to 1,540 MB
without the 8-bit cache, but long chats lose their start sooner, so the size stays
Automatic. The memory estimate still counts a 16-bit cache, which leaves the saving as
room for other apps instead of moving a Mac up to a larger model.

Every turn sends `cache_prompt: true`, so the server reads only what's new since
the last one: a plain turn's chat so far, or a File Mode step's earlier steps. A
turn with a picture and the benchmark read everything afresh.

A flagged model's turns use the same server with tools added. They keep the
system prompt and tool definitions (about a thousand tokens) identical from turn
to turn, so the server reuses them after the first turn. A flagged turn trims older messages
to fit the context as plain turns do, reserving room for the tools and 1,024
answer tokens (2,048 with `/think`).

Text-only models (imported GGUFs and older installs) run in the same server, without a
projector: the copy a catalogue package brought, or the one **Engine for imported models**
installs. Until 0.13.4 they ran in llama.cpp b5046, linked into the app, which knew no model
family newer than April 2025.
They answer text and OCR text; visual questions explain how to install a
text-and-image package. An older SmolVLM image package that can't process images
with its runtime says so and keeps its files.

A local model unloads 60 seconds after its last reply finishes, fails or is
stopped (`LocalModelIdlePolicy`), even with the chat open. A new request cancels
the pending unload, and the next idle period starts when that work ends. Installed files and chats are kept;
the first reply after an unload takes longer while the model loads.

The engine is pinned:

- `llama-server`: [PrismML release prism-b12387-38ae4ab](https://github.com/PrismML-Eng/llama.cpp/releases/tag/prism-b12387-38ae4ab),
  `llama-prism-b12387-38ae4ab-bin-macos-arm64.tar.gz` or `-x64.tar.gz`, with size
  and SHA-256 in `LocalVisionRuntime.bundled`.

### Signed catalogue updates

`LocalCatalogUpdater` can replace the bundled catalogue with a newer signed one,
but only when `LocalModelCatalogURL` (HTTPS) and a base64 Ed25519
`LocalModelCatalogPublicKey` are set in `Info.plist`. They are not set, so the
app uses the bundled catalogue, and new models ship with app releases. When
configured, it checks at most every 30 days (**Check again** forces a check),
limits responses to 1 MB, verifies the signature, rejects older versions, and
falls back to the cached or bundled catalogue when offline. A signed catalogue
cannot add architectures, runtime builds, contexts or Hugging Face accounts
the app hasn't reviewed. A signed catalogue without `allowsSensitiveTools` still
verifies, and the models it adds may not change files or send messages; a package
Enigma ships goes by the app's own review. Never bundle the private key.

### Key files

Key files are in `Enigma/LocalInference/`.

| Area | Types | Files |
|---|---|---|
| Catalogue | `LocalModelFamily`, `BundledLocalModels` | `BundledLocalModels.swift` |
| Profiles, cache layouts and memory | `LocalMultimodalProfile`, `LocalCacheLayout` | `LocalMultimodalProfile.swift` |
| Package metadata, download and verification | `LocalModelDescriptor`, `LocalModelManifest`, `LocalModelCatalog`, `VerifiedModelArtifact`, `ResumableArtifactTransfer`, `DownloadActivity` | `LocalModelManifest.swift`, `ResumableArtifactTransfer.swift` |
| Fit, speed and roles | `LocalModelSelector`, `LocalModelAssessment`, `LocalModelRecommendations`, `LocalModelRole`, `LocalModelCompatibility` | `LocalModelSelection.swift` |
| Hardware, budget and bandwidth | `LocalHardwareProfile`, `LocalBandwidthProbe` | `LocalHardwareProfile.swift`, `LocalBandwidthProbe.swift` |
| State, benchmarks, signed updates | `LocalModelAdvisor`, `LocalModelBenchmark`, `LocalCatalogUpdater` | `LocalModelAdvisor.swift`, `LocalModelBenchmark.swift`, `LocalCatalogUpdates.swift` |
| Model library on disk | `LocalModelInstallationStore`, `LocalModelLibrary` | `LocalModelInstallationStore.swift`, `LocalModelLibrary.swift` |
| Runtime | `LlamaServerVisionEngine`, `LocalVisionRuntime`, `LocalFileRuntimeSetup` | `LlamaServerVisionEngine.swift`, `LocalFileRuntimeSetup.swift` |
| Settings UI and the model sheet | `LocalModelManagerSection`, `LocalModelSettingsLogic`, `LocalModelOnboardingView` | `LocalModelManagerSection.swift`, `LocalModelSettingsLogic.swift`, `LocalModelViews.swift` |

Download orchestration and idle unloading live in `LocalChatViewModel.swift`.
A server stops when Enigma quits normally. One left behind by a crash or
force quit (launchd adopts it) is stopped on the next launch by
`OrphanedServers` in `LlamaServerVisionEngine.swift`: only a `llama-server`
under Enigma's Application Support folder whose parent is launchd.

Install progress is `modelOperation` and install failures are `modelFailure`,
both separate from the chat's `state`;
`isBusy` gates chat and counts a model operation only when it holds the
engine (commit, import, delete, performance check), while `isManagingModels`
and `canChangeModels` gate model changes. The engine's `download(_:beforeCommit:progress:)`
awaits the view model's hold, which waits for the current request to end and
unloads the engine, just before the atomic install in `LocalModelCatalog`.
`scripts/add-catalogue-model.py` prints a catalogue entry from a repository, and
`scripts/gguf-header.py` reads one GGUF header; see the catalogue checklist.

## Privacy

- Local inference runs entirely on the Mac. The runtime listens only on
  `127.0.0.1`, requires a per-session key, and runs with `--offline`.
- Enigma contacts `huggingface.co` (model and projector) and PrismML's llama.cpp
  releases on GitHub (runtime) only to install a catalogue package you chose. No chat
  content and no credentials are sent.
- The bandwidth test runs on the Mac's GPU and sends nothing. Hardware detection
  reads memory, chip, Mac model, CPU counts, Metal limits, free disk and Low
  Power Mode, and collects no serial numbers or other stable identifiers. The
  report and performance results stay in Application Support on this Mac.

## Limitations

- Decode speed treats I-quants (IQ3_XXS, IQ3_S, IQ4_XS) like K-quants, as
  purely limited by memory bandwidth. I-quants cost more to decode, so their
  estimates may be optimistic until that package's own **Check performance**
  runs.
- The ternary models' paces come from one Mac, a 24 GB M5 Pro (267 GB/s
  measured), where ordinary answers ran at 115, 72 and 28 tokens per second. How other
  chips compare is unknown until **Check performance** runs. Chips with fewer GPU cores
  may fall short of their bandwidth: one report has the first 27B at about 7 tokens per
  second on an M5 MacBook Air. So the 27B's pace is set for 23 instead of 28, which
  keeps it from being recommended on a 24 GB base M2 or M3. Ternary packages run on
  their own kernels, so a Bonsai benchmark calibrates only other Bonsai packages, and
  an ordinary benchmark never calibrates Bonsai.
- An installed model that hasn't been updated keeps its older runtime, and its checks
  count for that model only while it does.
- Memory and speed figures are estimates, not measurements, until you run
  **Check performance**. A model inside the budget can still be slow when other
  apps use memory, and an over-budget install may swap or fail to load. Newer
  chips are underestimated for prompt speed until measured.
- A runtime update changes every catalogue package's revision, so installed
  packages offer **Update** once, which downloads the new runtime. The
  installed copy stays usable under **On this Mac** until then. Packages no
  longer in the catalogue never get that update and keep their old runtime,
  including its Gemma screenshot-OCR bug.
- Audio input and output aren't supported; audio-capable models answer text and
  images only.
- Macs with a Metal GPU that isn't Apple unified memory can't run catalogue
  packages.
- Remote catalogue updates are built but not configured.
- A crash in the moment between an install's last file move and saving the library
  can leave an unused `model-*` file, which Enigma doesn't remove by itself.
- Imported GGUFs are text-only.

## Tests

The suites are offline and deterministic; none touches the GPU:

- `LocalModelEstimateTests`: cache layouts against the GGUF headers, sliding
  windows and the physical batch, the memory estimate against the recorded
  peaks, speed estimates from bandwidth and active weights, calibration and its
  applicability, exact measurements, and the speed gates.
- `LocalModelSelectionTests`: the roles on synthetic Macs, per-family
  quantization choice by precision, quality factors and ranked quality, when a
  family drops to 3 bits, the nothing-fast and nothing-fits cases, memory budget
  and Metal limits, safety gates, memory warnings, benchmark scoping, Welcome
  choices, and decoding of older installed records.
- `LocalModelCatalogueTests`: the three models with their pins, picks for every
  Mac size, Bonsai 2 27B being offered 2.5 as its update, and retired installs
  keeping their abilities. On the wider list from before 2026-12-22: unique IDs
  and checksums, consistent family metadata, package pins, quality ordering
  within a line and expected picks on synthetic Macs.

- `LocalBandwidthProbeTests`: clamping, a missing Metal device, measuring once
  per fingerprint and power mode, a failed test, and older `hardware.json`
  files. `testMetalProbeOnThisMac` runs the real Metal test only when opted in
  (see [Testing.md](Testing.md)).
- `LocalModelInstallationStoreTests` and `LocalInferenceTests`: atomic install,
  replacement, deletion and selection, plus idle unloading.
  `ConcurrentModelInstallTests` (in `LocalInferenceTests.swift`): chat during a
  download, refused model changes, and a commit that waits for a reply to end.
- `LocalVisionTests`: package pairs, runtime launch arguments (including Gemma's
  image batch), loopback-only sessions, guided download, progress and
  cancellation, a persistent connection drop and the keep-awake activity through
  `downloadVision`, and legacy packages. The File-mode runtime setup's activity
  has no test, because that setup writes to the real Application Support folder.
- `ResumableArtifactTransferTests`: resuming with `Range`, servers that ignore
  it, `Content-Range` mismatches, the retry budget and backoff, statuses that
  aren't retried, cancellation during backoff, the size limit, progress pacing,
  the response checks, a long time offline, replacing slow connections, the log
  lines, and the memory a checksum uses.
- `EnigmaWelcomeTests` and `EnigmaSettingsTests` cover the welcome step and the
  Settings pages, including **On this Mac**, the hardware line and the removed
  Discover destination.

Run one suite with
`scripts/verify-xcode.sh test -only-testing:EnigmaTests/LocalModelSelectionTests`.
See [Testing.md](Testing.md).
