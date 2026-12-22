# shellcheck shell=sh
# The parts of scripts/release.sh that need no build, so scripts/tests/test_release_steps.py
# can run them against a scratch repository. Sourced, never run on its own.

fail() {
  echo "release: $*" >&2
  exit 1
}

say() {
  echo "release: $*"
}

# MARK: Notarizing

# shellcheck disable=SC2154 # The caller sets temporary and notary_profile.
# Sends $1 to Apple's notary service and waits for its answer. Returns 1, after printing Apple's
# log, when it isn't accepted. Uses the caller's $temporary and $notary_profile, and sets
# submission_id, submission_status and keep_app (so a later failure keeps the signed app).
notarize() {
  xcrun notarytool submit "$1" --keychain-profile "$notary_profile" \
    --output-format json > "$temporary/submission.json" || fail "uploading to Apple's notary service failed"
  submission_id=$(plutil -extract id raw -o - "$temporary/submission.json" 2>/dev/null || true)
  [ -n "$submission_id" ] || fail "the notary service returned no submission ID"
  # shellcheck disable=SC2034 # release.sh's cleanup reads it.
  keep_app=true
  say "submitted $submission_id; waiting for Apple"
  # Poll rather than `notarytool wait`, so a dropped connection costs one check
  # instead of the whole release. Gives up after about four hours.
  submission_status=""
  polls=0
  while :; do
    xcrun notarytool info "$submission_id" --keychain-profile "$notary_profile" \
      --output-format json > "$temporary/notarization.json" 2> "$temporary/notarization.err" || true
    submission_status=$(plutil -extract status raw -o - "$temporary/notarization.json" 2>/dev/null || true)
    case "$submission_status" in
      Accepted | Invalid | Rejected) break ;;
    esac
    polls=$((polls + 1))
    [ "$polls" -lt 480 ] \
      || fail "still waiting on Apple after four hours; check later with: xcrun notarytool info $submission_id --keychain-profile $notary_profile"
    if [ $((polls % 10)) -eq 0 ]; then
      if [ -n "$submission_status" ]; then
        say "still $submission_status after $((polls / 2)) minutes"
      else
        say "could not reach the notary service after $((polls / 2)) minutes: $(tail -n 1 "$temporary/notarization.err" | cut -c 1-200)"
      fi
    fi
    sleep "${RELEASE_POLL_SECONDS:-30}"
  done
  if [ "$submission_status" != Accepted ]; then
    cat "$temporary/notarization.json" >&2 || true
    xcrun notarytool log "$submission_id" --keychain-profile "$notary_profile" >&2 || true
    return 1
  fi
  say "notarized (submission $submission_id)"
}

# shellcheck disable=SC2154
# Attaches the ticket to $1 and checks it. Apple's ticket service can lag a moment behind an
# Accepted result, so it retries. stapler reports its errors on stdout.
staple() {
  staples=0
  until xcrun stapler staple "$1" > "$temporary/staple.log" 2>&1; do
    staples=$((staples + 1))
    if [ "$staples" -ge 5 ]; then
      cat "$temporary/staple.log" >&2
      fail "stapling the notarization ticket failed; submission $submission_id is notarized, so stapling can be retried"
    fi
    say "stapling failed; trying again in 30 seconds ($staples of 5)"
    sleep "${RELEASE_POLL_SECONDS:-30}"
  done
  xcrun stapler validate "$1" > "$temporary/staple.log" 2>&1 \
    || { cat "$temporary/staple.log" >&2; fail "the stapled ticket does not validate"; }
}

# MARK: CI

# Prints the ID of the CI run that vouches for commit $1: the newest one that
# passed or is still going. Prints nothing when there is none, and returns 2
# when the newest one that finished failed. A cancelled run says nothing.
ci_run_for() {
  ci_runs=$(gh run list --workflow ci.yml --commit "$1" --limit 20 \
    --json databaseId,headSha,status,conclusion \
    --jq '.[] | [.databaseId, .headSha, .status, (.conclusion // "")] | join(" ")') || return 1
  while read -r ci_id ci_sha ci_status ci_conclusion; do
    # The commit is checked here too: a run of another commit proves nothing.
    [ "$ci_sha" = "$1" ] || continue
    if [ "$ci_status" != completed ] || [ "$ci_conclusion" = success ]; then
      echo "$ci_id"
      return 0
    fi
    case "$ci_conclusion" in
      cancelled | skipped) ;;
      *) return 2 ;;
    esac
  done <<EOF
$ci_runs
EOF
}

# Sets ci_run to the run that must pass before commit $1 is published, starting
# one when there is none (a commit that only changes documentation gets none).
find_or_start_ci() {
  ci_result=0
  ci_run=$(ci_run_for "$1") || ci_result=$?
  [ "$ci_result" != 2 ] || fail "CI failed for $1; fix it, or re-run it if it was a flaky test, then release"
  [ "$ci_result" = 0 ] || fail "could not ask GitHub for the CI runs of $1 (in a GitHub outage: --skip-ci-check)"
  [ -z "$ci_run" ] || return 0
  say "no CI run for $1 yet; starting one"
  gh workflow run ci.yml --ref main >/dev/null || fail "could not start CI"
  # GitHub lists a new run a few seconds after it accepts it.
  ci_tries=0
  while [ -z "$ci_run" ]; do
    ci_tries=$((ci_tries + 1))
    [ "$ci_tries" -le 24 ] || fail "the CI run just started isn't for $1; main may have moved. Pull and release again"
    sleep "${RELEASE_POLL_SECONDS:-5}"
    ci_run=$(ci_run_for "$1") || true
  done
}

# Waits for run $1 of commit $2 and stops the release unless it passed.
require_ci_success() {
  ci_tries=0
  while :; do
    gh run watch "$1" --exit-status >/dev/null 2>&1 || true
    # `watch` also stops on a dropped connection, so the result is read separately.
    ci_state=$(gh run view "$1" --json headSha,status,conclusion \
      --jq '[.headSha, .status, (.conclusion // "")] | join(" ")' 2>/dev/null) || ci_state=""
    case "$ci_state" in
      "$2 completed success") return 0 ;;
      "$2 completed "*) fail "CI run $1 did not pass (${ci_state##* }); nothing was published" ;;
    esac
    ci_tries=$((ci_tries + 1))
    [ "$ci_tries" -lt 20 ] || fail "could not read the result of CI run $1; nothing was published"
    sleep "${RELEASE_POLL_SECONDS:-5}"
  done
}

# MARK: Debug symbols

# The UUIDs in a binary or a dSYM, one per architecture.
debug_uuids() {
  dwarfdump --uuid "$1" | awk '{ print $2, $3 }' | sort
}

# Zips the dSYMs folder $1 to $2 after checking that Enigma's matches the binary $3.
# Without them a crash report from this version shows only addresses.
keep_debug_symbols() {
  symbols="$1/Enigma.app.dSYM"
  [ -d "$symbols" ] || fail "the archive has no debug symbols for Enigma"
  binary_uuids=$(debug_uuids "$3")
  [ -n "$binary_uuids" ] && [ "$(debug_uuids "$symbols")" = "$binary_uuids" ] \
    || fail "the debug symbols don't belong to the built app"
  mkdir -p "$(dirname "$2")"
  rm -f "$2"
  ditto -c -k --keepParent "$1" "$2"
}

# MARK: Publishing

sha256_of() {
  shasum -a 256 "$1" | cut -d ' ' -f 1
}

# publish_release <worktree> <checkout> <base commit> <version> <zip> <dmg> <repository URL> <project file>
#
# Commits and tags in the detached worktree, so nothing the owner does in the
# checkout meanwhile can get into the release. The order never leaves the live
# feed (appcast.xml on main) pointing at a file that isn't there.
publish_release() {
  worktree_path=$1 checkout=$2 base=$3 version=$4 zip=$5 dmg=$6 url=$7 project_file=$8
  tag="v$version"
  release_notes="docs/release-notes/$version.md"

  [ "$(remote_main "$checkout")" = "$base" ] \
    || fail "origin/main moved during the build; pull and run the release again"
  git -C "$worktree_path" add -- "$project_file" appcast.xml "$release_notes"
  git -C "$worktree_path" commit --quiet -m "Release $version"
  release_commit=$(git -C "$worktree_path" rev-parse HEAD)
  git -C "$worktree_path" tag "$tag"
  # The tag keeps the commit after the worktree is gone, so these still work then.
  push_tag="git push origin refs/tags/$tag"
  create_release="gh release create $tag '$zip' '$dmg' --verify-tag --notes-file $release_notes --prerelease"
  push_main="git push origin $release_commit:refs/heads/main"

  # Printed first, because an interruption skips the messages below.
  say "from here on, if this is interrupted, finish with: $push_tag && $create_release && $push_main"
  say "pushing $tag"
  git -C "$worktree_path" push --quiet origin "refs/tags/$tag" \
    || fail "pushing $tag failed; nothing is published. Retry with: $push_tag && $create_release && $push_main. Or undo with: git tag -d $tag"

  say "creating the GitHub release"
  # Every release is a pre-release while Enigma is in early development. Sparkle
  # reads the feed from main and downloads by tag, so it doesn't need a "Latest" release.
  (cd "$worktree_path" && gh release create "$tag" "$zip" "$dmg" --verify-tag --notes-file "$release_notes" --prerelease) \
    || fail "gh release create failed. main and the live feed are unchanged. Retry with: $create_release && $push_main. Or delete the pushed tag."

  # The feed's signature covers the zip, so installed copies must get these exact bytes.
  say "checking the download"
  downloaded="$(dirname "$worktree_path")/downloaded.zip"
  curl -fsSL --retry 5 --retry-delay 5 -o "$downloaded" "$url/releases/download/$tag/$(basename "$zip")" \
    || fail "the published zip can't be downloaded. main and the live feed are unchanged. Once it can: $push_main"
  [ "$(sha256_of "$downloaded")" = "$(sha256_of "$zip")" ] \
    || fail "the published zip differs from the one that was signed. main and the live feed are unchanged. Replace it with: gh release upload $tag '$zip' --clobber, then: $push_main"

  say "pushing main"
  # Git refuses this when main has moved, because it isn't a fast-forward.
  git -C "$worktree_path" push --quiet origin HEAD:refs/heads/main \
    || fail "pushing main failed after the release was created. The live feed is unchanged and safe. If main hasn't moved, retry with: $push_main"
  [ "$(remote_main "$checkout")" = "$release_commit" ] \
    || fail "origin/main is not the release commit, so installed copies may not see $version. Check it on GitHub before retrying: $push_main"
  say "released $version. Installed copies pick it up at their next daily check."

  if [ "$(git -C "$checkout" rev-parse --abbrev-ref HEAD)" != main ] \
    || ! git -C "$checkout" merge --quiet --ff-only "$release_commit" >/dev/null 2>&1; then
    say "this checkout was left as it is; run git pull on main to get the release commit."
  fi
}

remote_main() {
  git -C "$1" ls-remote origin refs/heads/main | cut -f 1
}
