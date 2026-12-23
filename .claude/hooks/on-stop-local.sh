#!/bin/bash
# .claude/hooks/on-stop-local.sh
#
# Keeps Claude from finishing on this Mac while changed code hasn't passed scripts/check.sh --fast.
# Hooks run outside Claude Code's sandbox, so this never runs the project's code. It compares
# fingerprints of the files, and has Claude run the check through its own Bash tool. It runs on:
#
#   SessionStart      notes how the code looks, so a session that changes nothing needs no check
#   UserPromptSubmit  allows three tries again after a message from the owner
#   PreToolUse        before an edit in another checkout of this repo, notes how that one looks;
#                     before the check, notes the code it is about to check
#   PostToolUse       after the check passed, records the pass if the code is still the same
#   Stop              sends Claude back, at most three times for each message from the owner

# Cloud sessions use on-stop.sh
[ "$CLAUDE_CODE_REMOTE" != "true" ] || exit 0

# Outside the project, where sandboxed commands can't write. A pass is a file named after the
# fingerprint of the code that passed, so it holds in every checkout and session.
state="$HOME/.claude/enigma-check"
passed_line="All checks passed (fast)."

say_to_owner() {
  jq -n --arg text "$1" '{systemMessage: $text}'
}

if ! command -v jq > /dev/null; then
  echo '{"systemMessage": "The local check hook needs jq, so nothing makes sure the code was checked."}'
  exit 0
fi
input=$(cat)
field() {
  jq -r "$1 // empty" <<< "$input"
}

# A checkout's settings can name programs for git to start, so those are off.
plain_git() {
  git -c core.fsmonitor=false -c core.hooksPath=/dev/null -c core.quotePath=off "$@"
}

# The checkout that holds folder $1, if it belongs to this repo and has the check.
checkout_of() {
  local folder=$1 top
  while [ ! -d "$folder" ]; do
    [ "$folder" != "${folder%/*}" ] || return 1
    folder=${folder%/*}
  done
  top=$(plain_git -C "$folder" rev-parse --show-toplevel 2> /dev/null) || return 1
  [ "$(common_folder "$top")" = "$(common_folder "$CLAUDE_PROJECT_DIR")" ] || return 1
  plain_git -C "$top" cat-file -e HEAD:scripts/check.sh 2> /dev/null || return 1
  echo "$top"
}

common_folder() {
  plain_git -C "$1" rev-parse --path-format=absolute --git-common-dir 2> /dev/null
}

# One hash of every file that isn't ignored, names and contents. Like CI, it leaves out the docs.
fingerprint() (
  cd "$1" || exit 1
  plain_git ls-files --cached --others --exclude-standard -- . ':(exclude)*.md' ':(exclude)docs/' |
    sort -u | while IFS= read -r file; do [ ! -f "$file" ] || printf '%s\n' "$file"; done > "$scratch"
  { cat "$scratch"; plain_git hash-object --no-filters --stdin-paths < "$scratch"; } | shasum | cut -d ' ' -f 1
)

# Remembers how checkout $1 looked when this session first came to it.
note_start() {
  local note
  note="$session/start-$(printf '%s' "$1" | shasum | cut -c 1-16)"
  [ -e "$note" ] || printf '%s\n%s\n' "$1" "$(fingerprint "$1")" > "$note"
}

# The checkout that Bash command $1 checks, when it is the check and nothing else.
checked_by() {
  local folder
  case "$1" in
    'scripts/check.sh --fast') folder=$(field .cwd) ;;
    /*/scripts/check.sh\ --fast) folder=${1%/scripts/check.sh --fast} ;;
    *) return 1 ;;
  esac
  [ -d "$folder" ] || return 1
  folder=$(cd "$folder" && pwd -P) || return 1
  [ "$(checkout_of "$folder")" = "$folder" ] && echo "$folder"
}

session="$state/sessions/$(field .session_id | tr -cd 'A-Za-z0-9_-')"
mkdir -p "$session" "$state/passes" || exit 0
scratch=$(mktemp) || exit 0
trap 'rm -f "$scratch"' EXIT

case "$(field .hook_event_name) $(field .tool_name)" in
  'SessionStart '*)
    if checkout=$(checkout_of "$(field .cwd)"); then note_start "$checkout"; fi
    ;;

  'UserPromptSubmit '*)
    # Background tasks, other sessions and the app send prompts too, each in a tag such as
    # <task-notification>. Only the owner's own messages start the count again.
    automated='^<[a-z]+-[a-z-]+[ >]'
    [[ "$(field .prompt)" =~ $automated ]] || rm -f "$session/tries"
    ;;

  'PreToolUse Bash')
    checkout=$(checked_by "$(field .tool_input.command)") || exit 0
    fingerprint "$checkout" > "$session/before-$(field .tool_use_id | tr -cd 'A-Za-z0-9_-')"
    ;;

  'PreToolUse '*)
    file=$(field '.tool_input.file_path // .tool_input.notebook_path')
    if checkout=$(checkout_of "${file%/*}"); then note_start "$checkout"; fi
    ;;

  'PostToolUse Bash')
    # Claude Code calls this only after a command that succeeded, or one it moved to the background.
    checkout=$(checked_by "$(field .tool_input.command)") || exit 0
    before="$session/before-$(field .tool_use_id | tr -cd 'A-Za-z0-9_-')"
    [ -e "$before" ] || exit 0
    checked=$(cat "$before")
    rm -f "$before"
    jq -e --arg line "$passed_line" '(.tool_input.run_in_background | not)
      and (.tool_response.backgroundTaskId | not) and (.tool_response.interrupted | not)
      and (.tool_input.dangerouslyDisableSandbox | not)
      and ((.tool_response.stdout // "") | rtrimstr("\n") | endswith($line))' <<< "$input" > /dev/null || exit 0
    if [ "$(fingerprint "$checkout")" != "$checked" ]; then
      echo "The code changed while the check ran, so this pass doesn't count. Run it again." >&2
      exit 2
    fi
    touch "$state/passes/$checked"
    rm -f "$session/tries"
    ;;

  'Stop '*)
    # Claude is called again when a subagent finishes. Dev servers and other commands don't count.
    if jq -e 'any(.background_tasks[]?; .type == "subagent" or .type == "workflow")' <<< "$input" > /dev/null; then
      exit 0
    fi
    if checkout=$(checkout_of "$(field .cwd)"); then
      note="$session/start-$(printf '%s' "$checkout" | shasum | cut -c 1-16)"
      [ -e "$note" ] || printf '%s\n\n' "$checkout" > "$note"
    fi
    unchecked=() commands='' given_up=''
    for note in "$session"/start-*; do
      [ -e "$note" ] || continue
      { read -r checkout; read -r at_start; } < "$note"
      [ -d "$checkout" ] || continue
      now=$(fingerprint "$checkout")
      if [ "$now" = "$at_start" ] || [ -e "$state/passes/$now" ]; then continue; fi
      if [ "$now" = "$(cat "$note.given-up" 2> /dev/null)" ]; then given_up+=" $checkout"; continue; fi
      unchecked+=("$note" "$now")
      if [ "$checkout" = "$(cd "$(field .cwd)" && pwd -P)" ]; then
        commands+="  scripts/check.sh --fast"$'\n'
      else
        commands+="  $checkout/scripts/check.sh --fast"$'\n'
      fi
    done
    if [ -z "$commands" ]; then
      if [ -n "$given_up" ]; then
        say_to_owner "Still unchecked: the code in$given_up hasn't passed scripts/check.sh --fast."
      else
        rm -f "$session/tries"
      fi
      exit 0
    fi

    # However often the code changes in between, the count goes on.
    tries=$(cat "$session/tries" 2> /dev/null || echo 0)
    if [ "$tries" -ge 3 ]; then
      for ((i = 0; i < ${#unchecked[@]}; i += 2)); do echo "${unchecked[i + 1]}" > "${unchecked[i]}.given-up"; done
      say_to_owner "Not verified: after three tries the code still hasn't passed: $(tr -s ' \n' ' ' <<< "$commands")"
      exit 0
    fi
    echo $((tries + 1)) > "$session/tries"
    {
      echo "The code changed and hasn't passed the fast check (reminder $((tries + 1)) of 3). Run exactly this with"
      echo "the Bash tool, in the foreground, with a 10-minute timeout, one command per call:"
      printf '%s' "$commands"
      echo "If it fails, fix the cause. Never weaken, skip or delete a test or a check to make it pass."
      echo "If a check is wrong or something is blocked, don't work around it. Say what's blocking you."
    } >&2
    exit 2
    ;;
esac
exit 0
