---
name: verify
description: Check that a change to Enigma really works, by running it in the app's own test host, rendering its screens and looking at them, and trying the cases that break it. Use before calling a code change done, before opening a pull request, or when asked whether something works.
---

# Verify a change

Passing `scripts/check.sh --fast` means nothing obvious broke. This is how to find out whether
the change does what was asked.

1. **Say what should be true.** List the behaviour the task asks for, then what sits next to it
   and could break. For each, plan one way to see it. Include the cases that usually fail here:
   empty input, cancelling halfway, no network, a provider error, a refused permission, a very
   long chat.
2. **Run it inside the app.** `scripts/verify-xcode.sh test -only-testing:EnigmaTests/<Class>`
   starts Enigma itself, without windows. For behaviour no test covers, write the test.
3. **Look at it.** For anything visible, render it and open the images:

   ```sh
   TEST_RUNNER_ENIGMA_SNAPSHOT_DIR=/tmp/claude-501/shots \
     scripts/verify-xcode.sh test -only-testing:EnigmaTests/EnigmaCharacterTests
   ```

   Each screen is saved in light (`-paper`) and dark (`-ink`). Compare them with
   `docs/design/UI-Style.md`. If your screen has no snapshot, add one with `EnigmaSnapshot.save`.
4. **Clicks, focus and windows** run on GitHub. Push the branch, then run the class with the
   command that `scripts/verify-xcode.sh` prints when it refuses it.
5. **Report** what you ran and what you saw, then what you couldn't check. Give the owner short
   steps for anything only they can try, such as real permissions, a live provider or Messages.

If step 2 or 3 is refused in the sandbox, don't retry it another way. macOS starts the test app
outside any sandbox, so Claude Code's can't allow it. Push the branch and read its CI instead.

Don't start or install the app yourself. `scripts/install-app.sh` replaces the copy the owner
is using, and an unsigned copy can make macOS drop the permissions they granted.
