# Enigma's privacy policy

*Draft, not in force yet. It describes Enigma 0.13.6. The date goes here when it's published.*

Enigma is a Mac app made by one developer. It has no accounts, no ads, no analytics and no server of
its own. The developer can't see your chats, files, messages or searches. The only thing that ever
reaches the developer is a report you choose to send.

This page says what stays on your Mac, what goes to which company and when, and how to delete it all.
In the app, **Settings → Privacy** shows what your own settings do.

## The short version

- **With a model on your Mac**, your questions and the answers stay on your Mac.
- **With a cloud model**, the conversation goes to the company you chose. **Auto** picks for each
  question. A new reply says which model wrote it.
- **Web, place and weather searches** leave your Mac, whichever model answers.
- **Your texts, pictures and files** go to a company only after you allow it or choose a cloud model
  for them. [Your messages](#your-messages-and-contacts) says what a cloud model can look up without asking.
- **Crash and bug reports** are sent only when you press **Send Report**.

## What stays on your Mac

| What | Where | For how long |
| --- | --- | --- |
| Your 10 most recent chats: titles, your messages, the replies, their sources, where attached files are (not what's in them), and for a long chat a summary | `~/Library/Application Support/AI Spotlight/chats.json` | Until you delete the chat, or ten newer ones replace it. If the file is damaged, Enigma keeps a copy for about a week. |
| Copies of files a model changed, from before and after, for **Undo**. They can hold private text. | `File Changes` in the same folder | Until you undo the change or delete the copies in **Settings → Abilities**, under **Saved file changes**. A temporary chat's copies go when it ends. |
| Files you save from a chat | Documents › Enigma, or a folder you chose | Until you delete them |
| Models you download, and the programs that run them | The same Application Support folder | Until you delete them |
| API keys, and your ChatGPT sign-in | Your Mac's Keychain | Until you remove them or sign out |
| Your settings, including the Messages chats you chose to **Always** allow, by name | Enigma's preferences | Until you delete them |
| A short log of what Enigma did, such as "Request finished". It has no chat text, searches, links or file names. | `~/Library/Logs/Enigma`, and macOS's own log | The newest 512 KB; macOS clears its own |

These aren't saved: temporary chats, pictures of your screen and the text read from them, text you
selected in other apps, what Enigma read from Messages and Contacts, your location, and the pages it
read for you. A picture of your screen is written to a temporary file for a moment and then deleted.
A reply or a summary that quotes any of these is saved with its chat.

## What leaves your Mac

### Your questions

| If you use | It goes to | What goes |
| --- | --- | --- |
| A model on your Mac | Nobody | Nothing |
| ChatGPT | OpenAI, through its Codex program | Your message, the earlier part of the chat, and what you attached or allowed |
| Claude | Anthropic, through its Claude Code program | The same |
| Free models, or your own Gemini key | Google | The same. **On Google's free tier, Google may use what you send to improve its products.** |
| Your own OpenAI or Anthropic key | OpenAI or Anthropic | The same |

You use your own account or key, and that company's privacy policy applies to what it receives. With
your own OpenAI key, Enigma asks OpenAI not to store the request.

A chat's title is written by a model too: one on your Mac for a chat that stayed there, otherwise the
company's.

### Web, place and weather searches

These start when you type **/search** or **/maps**, or by themselves when a question needs one. To stop
the second kind, turn off **Search without being asked** in **Settings → Privacy**.

**ChatGPT and Claude search the web themselves.** OpenAI or Anthropic writes the search and runs it, not
your Mac. With every other model, and when their own search isn't available, your Mac sends the search.
Places and weather always go from your Mac.

| Your Mac sends it to | What goes | When |
| --- | --- | --- |
| DuckDuckGo | A short search written from your question, your region and language, and your city for a question about what's nearby | Web searches |
| Wikipedia | The search | Web searches, except about the past day or week |
| Wikidata | The name of the person, place or thing you asked about | Web searches about something with a name |
| Google News | The search, your region and language | Questions about news |
| Brave Search, instead of the four above, if you saved a Brave key | The search, your region and language, your city for a question about what's nearby, and your key | Web searches |
| The websites in the results | A request for the page, without cookies | Web searches |
| The website of a link you paste | The same | Any question with a link in it, even with automatic search off |
| Open-Meteo | A place name, or your location rounded to about 1 km | Weather |
| Apple Maps | What you're looking for, and an area or your location rounded to about 1 km | Places, and finding your city |

Each of them sees your IP address, as when you visit a website.

A model that chooses when to search can repeat words from your chat in the search. Once the chat holds
something from your messages, contacts or files, Enigma asks before such a search. Simpler models
don't choose: their search is made only from your question and what you attached to it.

### Your messages and contacts

Enigma can read Messages only if you gave it Full Disk Access, and Contacts only if macOS lets it. It
looks when you type **/messages**, or when a model decides that your question needs it. With a model on
your Mac, nothing leaves.

- **What a cloud model can look up without asking:** the names, phone numbers and email addresses in your
  chats and contacts, and when a chat was last used.
- **What needs your yes:** the text of messages. Enigma asks for each chat and company, unless you chose
  **Always**.
- **Sending:** a message goes out only after you approve it, through Apple's Messages app.

### Your files

Enigma reads only the files and folders you attach. With a model on your Mac they stay here, including the
words read from scanned pages. They go to OpenAI, through your ChatGPT account, only when you choose
Cloud or **Use Codex**. If you switch a chat to Cloud later, its earlier replies go too, and they can
quote your files.

### Your screen, pictures and selected text

**/screen** and **/snapshot** take a picture when you ask. The words in it are read on your Mac. With a
cloud model, those words can go with your question. The picture itself goes only if you allow it. Enigma
asks once, and your yes covers every later picture and every company, until you turn off **Let cloud
models see pictures** in **Settings → Privacy**.

Text you select in another app is read only when you press the shortcut, and goes wherever that chat's
questions go.

### Your location

Used only for a question about what's near you, and only if macOS lets Enigma have it. The model that
answers, including a cloud model, can get your exact location, or places with their distance from you.
Search sites get your city at most. Apple Maps and Open-Meteo get your location rounded to about 1 km.
Turn off **Use my location for nearby questions** in **Settings → Privacy** to stop this.

### Updates and downloads

- **Once a day**, Enigma asks GitHub whether there's a new version, and installs it when you quit. GitHub
  sees your IP address and Enigma's version. Both can be turned off in **Settings → About**.
- **Models and the programs that run them** come from Hugging Face and GitHub when you install them.
- **OpenAI's Codex program** comes from GitHub when you set up ChatGPT and your Mac needs it. Enigma then
  keeps it up to date by itself.
- **Claude Code** comes from Anthropic, if you ask Enigma to install it.
- **Lists of available models** come from the companies whose key or account you use. Only your key or
  sign-in goes with that. With Free models, Enigma also sends the word "hi" once a day to a newer model,
  to see whether it answers quickly.

None of these requests holds anything from your chats.

## Reports you send

Reports go to the developer through [Formspree](https://formspree.io), a company that turns the form into
an email. Formspree sees your IP address. A report doesn't say who you are unless you add your email
address. If sending fails, **Email Instead** opens the same text in your own mail app, and then the
developer sees your address. You can read the whole report before you send it.

- **A bug report** holds what you write, Enigma's version, your macOS version, your Mac's chip and memory,
  which models you use, and which one answered last. Enigma's log and one saved chat go only if you switch them on.
- **A crash report** holds where in the code Enigma stopped, Enigma's version, your Mac's model and its
  macOS version, and what you add yourself. It has no chats, file names, paths or anything you typed before
  the crash. After a crash, Enigma makes it from the file macOS keeps about the crash, and offers it to you.

Reports are used only to fix Enigma. To have one deleted, write to **enigmabugreporting@gmail.com** and
say roughly when you sent it.

## How to delete everything

1. In Enigma's Settings, sign out of ChatGPT and remove any API keys, including a Brave key. Turn off
   **Open at login** if it's on.
2. Quit Enigma, and move it from Applications to the Trash.
3. In Finder, choose **Go → Go to Folder…** and delete these, if they're there:
   - `~/Library/Application Support/AI Spotlight`
   - `~/Library/Logs/Enigma`
   - `~/Library/Preferences/com.leow427.AISpotlight.plist`
   - `~/Library/Caches/com.leow427.AISpotlight`
   - `~/Library/WebKit/com.leow427.AISpotlight`
   - `~/Library/HTTPStorages/com.leow427.AISpotlight`
4. Delete the files you saved in Documents › Enigma, if you don't want them.
5. In **System Settings → Privacy & Security**, remove Enigma from any list it's in.

Claude Code stays on your Mac with its own sign-in, because other apps can use it too. macOS keeps its own
crash files in `~/Library/Logs/DiagnosticReports`.

To delete only some of it, right-click a chat and choose **Delete Chat…**, or use the lists in
**Settings → Models** and **Settings → Abilities**.

What a company already received is in that company's hands. Delete it in your account there.

## Changes and questions

If Enigma starts sending something new, this page changes with that version. Questions go to
**enigmabugreporting@gmail.com**.
