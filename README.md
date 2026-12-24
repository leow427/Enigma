# Enigma

Enigma is a native macOS assistant that lives in the menu bar. Press **Option
and Control** together in any app to open it, ask a question, and get an answer
from a model running on your Mac or from a cloud provider you connect.

![Enigma's main window](docs/images/main-page-paper.png)

## What it does

- **Local or cloud, your choice.** Run a recommended local model through
  llama.cpp, or connect a ChatGPT plan through Codex, a Claude plan through
  Claude Code, Gemini's free tier, or OpenAI, Anthropic, or Gemini with an API
  key. **Auto** picks between local and cloud for each request.
- **Ask about what you're looking at.** Select text in another app and tap
  **Option** twice to ask about it, translate it, or `/edit` it and paste the
  revision back. Use `/screen` or `/snapshot` to ask about your screen.
- **Work with files.** Attach files or folders and let a local model, or Codex
  with your permission, read and edit them. Every change can be reviewed and
  undone. Save a reply or a code block as a file too.
- **Search the web, places, and weather.** Search runs on your Mac with no
  account or key. ChatGPT and Claude Code can use their own search instead, and
  a Brave Search key is optional.
- **Read and send Messages.** Use `/messages` to read, search, and send Apple
  Messages. Nothing is sent until you approve it.
- **Private by default.** Chat history is saved only on this Mac, and a
  temporary chat isn't saved at all. Enigma asks before a cloud model sees your
  first picture or reads your texts, and asks macOS to keep its windows out of
  screen sharing.

See [docs/](docs/README.md) for how each feature works.

## Requirements

- macOS 26 or later.
- Xcode 26 to build.
- For local models: enough memory and disk for the model you pick. Enigma
  recommends models that fit your Mac.
- For cloud models: a ChatGPT or Claude plan, a free Gemini key, or an API key
  from OpenAI, Anthropic, or Google. Enigma downloads Codex when you sign in to
  ChatGPT, and can run Anthropic's installer for Claude Code.

## Install

1. Download the latest `Enigma-<version>.zip` from
   [Releases](https://github.com/leow427/Enigma/releases).
2. Unzip it and drag `Enigma.app` into Applications. If you open it from
   somewhere else, Enigma offers to move itself there, because it can only
   update itself from Applications.
3. Open it. Releases after 0.12.0 are notarized by Apple, so macOS only asks
   you to confirm opening an app downloaded from the Internet. Older releases
   need **Open Anyway** in System Settings → Privacy & Security the first time.

Later versions arrive by themselves: Enigma checks once a day, downloads the
update, and installs it when it quits or when you choose **Restart to Update**
in its menu. See [docs/Updates.md](docs/Updates.md).

## Build and run

Open `Enigma.xcodeproj` and run the `Enigma` scheme. To install a signed copy
as `/Applications/Enigma.app`:

```sh
scripts/install-app.sh
```

Some features need macOS permissions: Accessibility for the shortcuts and
selected text, Screen Recording for `/screen` and `/snapshot`, and Full Disk
Access for `/messages`. The tour and **Settings → Privacy** show their status. See
[docs/Distribution.md](docs/Distribution.md) for signing and installing, and
[docs/Welcome-and-Settings.md](docs/Welcome-and-Settings.md) for first-run
setup.

## Tests

```sh
scripts/check.sh --fast   # the script checks, a build, and the tests that don't need the running app
scripts/check.sh          # everything this Mac can run without showing windows
```

Tests that open windows run in each pull request's CI. See [docs/Testing.md](docs/Testing.md) for details and
[AGENTS.md](AGENTS.md) for contribution guidelines.

## Project layout

| Path | Contents |
| --- | --- |
| `Enigma/` | The app: `App/` (windows, panel, settings, shortcuts), `Chat/`, `Cloud/`, `LocalInference/`, `Screen/`, `Files/`, `Search/`, `Messages/`, `Resources/` |
| `EnigmaTests/` | The XCTest suite |
| `scripts/` | The checks, install, icon, and release scripts, and the tools that update the model catalogue and search lists and evaluate search and File Mode |
| `docs/` | Feature docs, guides, the design reference, and history |

## License

Enigma is freeware, not open source: it is free to use, personally or at work,
under the [Enigma Freeware License](LICENSE). Share links to the official
[releases page](https://github.com/leow427/Enigma/releases) rather than hosting
copies yourself. Modifying, reusing, or redistributing the app or its source
code is not permitted.

Third-party components keep their own licenses, listed in
[Enigma/Resources/ThirdPartyNotices.txt](Enigma/Resources/ThirdPartyNotices.txt).
