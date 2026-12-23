# Settings redesign mockup

Open [settings.html](settings.html) in a browser. It is a clickable drawing with sample data, not
the app. Enigma's Settings has been built from it: [Welcome-and-Settings.md](../../Welcome-and-Settings.md#settings)
describes the app as it is now, and the rest of this page describes the design as it was proposed.

A link can open a page, a row and a theme: `settings.html#abilities,screen,dark`.

## What was wrong

- **Twelve pages, several nearly empty.** You had to know that a setting was under Screen and not
  Permissions, and some permissions were on both.
- **A heading for almost every row.** General had four headings for six settings, so you read
  everything twice.
- **Everything the same size.** Headings and row titles were both 13.5 pt and notes were 12 pt, so
  nothing led the eye.
- **The useful words were hidden** behind ⓘ, **Model details**, **Having trouble?** and
  **› Advanced**: four ways to open something.
- **It didn't look like Enigma.** The character, the serif question, `●` and `○`, and the route line
  were everywhere except here.

## What changes

1. **Six pages, not twelve,** and the sidebar says how each one is set, such as "4 of 5 are ready".
   Often that answers the question without opening the page.
2. **One way to open things.** A setting is a plain line. Opening it turns it into a card with
   everything else about it. Nothing is behind ⓘ.
3. **Models asks "Who should answer new chats?"** with the same card, words and marks as the model
   menu. The model or account in use has a check, so **Preferred provider** isn't needed.
4. **Abilities lists what Enigma can do by how you start it,** as the main page does. If one needs a
   permission, its button is on the line.
5. **Privacy draws what leaves this Mac.** Each line goes to whoever gets it, stops to ask, or stays
   here. Turning a switch redraws its line.
6. **Choices you can see.** Light and Dark, and the panel and the window, are pictures.
7. **Bigger type with clear steps:** 26 pt page titles, 15 pt headings, 14 pt rows, 13 pt notes.

## Where every setting goes

| Today | New place |
| --- | --- |
| General: Appearance, Open with ⌃⌥, Show sidebar, Welcome and tour | General |
| General: Start mode | Models, the question at the top |
| General: Recognize commands from your wording | Abilities, Without the slash |
| Shortcuts: opening Enigma, selected text, in-app shortcuts, Restore Defaults | Shortcuts |
| Shortcuts: Same as summon, Double-tap speed, Backup | Shortcuts, More for selected text |
| Shortcuts: Commands | Shortcuts, Give a command its own shortcut |
| On this Mac: models, Model details, Check performance, Delete, Context size | Models, in each model's row |
| On this Mac: Import text GGUF, Engine for imported models | Models, Use your own model file |
| On this Mac: hardware, Check again, catalog version | Models, This Mac |
| On this Mac: Saved file changes | Abilities, files |
| Cloud: ChatGPT, Claude, Free models, Having trouble? | Models, in each account's row |
| Cloud: Preferred provider | Models, the check on the account in use (**Use** on the others) |
| Cloud: Preferred model, Manual model ID, Model list, Thinking or Effort | Models, in that account's row |
| Cloud: API keys | Models, API keys |
| Search and maps | Abilities, `/search` |
| Selection | Abilities, selected text |
| Screen | Abilities, `/screen`; the picture switch is also on Privacy |
| Files | Abilities, files |
| Messages | Abilities, `/messages` |
| Permissions | Privacy, What macOS lets Enigma do |
| Approvals | Privacy, What you always allow |
| About | About |

Old links keep working: each former page name opens its new page at the right row.

## Rules in UI-Style.md this changed

- Settings groups sit on cards → only an opened row, the question and the privacy drawing do.
- Settings uses SF Pro only → commands and route lines are monospace, and the one question is serif.
- The character isn't in Settings → it asks on Models and stands on About.
- Appearance is a text control → it is three pictures.
- The navigation is grouped, with icons → six pages, each with its current state.
- The window is 820 by 680 pt → 880 by 720 pt.

## Not drawn

A download in progress, an update that is ready, a failed sign-in or key test, **Reset** beside a
changed shortcut, the lists of blocked sites and more than one approval, and a Mac with no model yet.
Buttons that would leave Settings do nothing.

## Where the app differs

- **Chat memory** is a menu, not a row of buttons, so it can say which sizes this Mac rules out.
- A key's field opens from **Add key…**, so no page starts with empty password fields.
- There is no **Without the slash**: Enigma always recognizes commands from your wording now, so that switch is gone.
- Switches and buttons keep the app's own sizes.
