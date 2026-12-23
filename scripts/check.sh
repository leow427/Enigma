#!/bin/sh
# Decides whether the code passes. CI, the Stop hooks and people all run this.
#
#   scripts/check.sh             every check this machine can run
#   scripts/check.sh --fast      what works inside Claude Code's sandbox: the script checks, a
#                                build, and the tests that need neither the running app nor
#                                system services the sandbox blocks
#
# The app builds only on a Mac. On Linux this checks the scripts and says the app wasn't checked;
# CI's Mac jobs do that part.

# shellcheck disable=SC2317,SC2329 # check() calls the functions by name.
set -eu

# Test classes --fast leaves out besides those that show windows. They pass in the full run.
# Add a class only when it can't work there, never because it found a bug.
not_in_fast="
AppBundleTests AppUpdaterTests ArticleExtractorTests EnigmaIconTests LocalVisionTests
MessagesCoordinatorTests SourceQualityTests WhatsNewTests
ChatContextTests FileAgentTests LocalModelInstallationStoreTests NativeToolRequestTests
NativeToolsTests WorkspaceDocumentTests WorkspaceJournalTests WorkspaceTests
WorkspaceWritePolicyTests
LocalToolStreamingTests PageReaderTests ReplyFailureTests
MapCardTests ScreenOCRTests WeatherCardTests
"
# In order: needs the app around it; needs macOS's file-bookmark service; needs a local network
# port; needs the map or text-recognition services.

usage() {
  echo "Usage: $0 [--fast]" >&2
  exit 64
}

# In braces so the shell reads all of it first: sh reads as it goes, so editing this file during a
# check would otherwise change the running script.
{

case "$*" in
  '') mode=full ;;
  --fast) mode=fast ;;
  *) usage ;;
esac

# shellcheck disable=SC1007 # CDPATH is emptied for this cd only.
cd "$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
logs=$(mktemp -d "${TMPDIR:-/tmp}/enigma-check.XXXXXX")
trap 'rm -rf "$logs"' EXIT
trap 'exit 130' HUP INT TERM
: > "$logs/failed"

# Runs a check, says how it went and keeps its output for the end if it failed.
check() {
  name=$1
  shift
  if "$@" > "$logs/$name.log" 2>&1 < /dev/null; then
    echo "pass  $name"
  else
    echo "FAIL  $name"
    echo "$name" >> "$logs/failed"
  fi
}

shell_scripts() {
  if ! command -v shellcheck > /dev/null; then
    echo "shellcheck isn't installed (brew install shellcheck, or apt-get install shellcheck)."
    return 1
  fi
  # Ubuntu 24.04's older ShellCheck gives these two messages about correct code: SC2317 for
  # functions called by a trap, SC2015 for `a && b || fail`.
  shellcheck -e SC2015,SC2317 -s sh scripts/*.sh || return 1
  for hook in .claude/hooks/*.sh; do
    [ ! -e "$hook" ] || shellcheck "$hook" || return 1
  done
}

script_checks() {
  check shell-scripts shell_scripts &
  for test_file in scripts/tests/test_*.py; do
    test_module=$(basename "$test_file" .py)
    check "$test_module" python3 -I -B -m unittest discover -s scripts/tests -p "$test_module.py" &
  done
  wait
}

fast_build() {
  # The sandbox refuses writes to any .git folder's settings, so it can't download packages. They
  # live outside the checkout, one folder per set of versions, downloaded once and shared.
  packages="$HOME/Library/Caches/Enigma-Check/$(shasum < "$package_versions" | cut -c1-12)"
  if [ ! -e "$packages/workspace-state.json" ] && ! mkdir -p "$packages" 2> /dev/null; then
    echo "error: this checkout's Swift packages aren't downloaded yet, and the sandbox can't do it."
    echo "Ask the owner to run scripts/check.sh --fast once in Terminal."
    return 1
  fi
  # It also refuses the sandboxes Swift starts for packages and macros, so those are off.
  # The asset catalogue is left to the full run. Xcode compiles it in a helper that stays running, and
  # one started in the sandbox makes every later build on this Mac fail to write its files.
  # shellcheck disable=SC2016 # $(inherited) is for Xcode.
  xcodebuild build-for-testing -quiet -project Enigma.xcodeproj -scheme Enigma \
    -destination 'platform=macOS' -derivedDataPath "$products" -clonedSourcePackagesDirPath "$packages" \
    -IDEPackageSupportDisableManifestSandbox=1 -disableAutomaticPackageResolution -skipPackageUpdates \
    'OTHER_SWIFT_FLAGS=$(inherited) -disable-sandbox' \
    'EXCLUDED_SOURCE_FILE_NAMES=$(inherited) *.xcassets' \
    CODE_SIGNING_ALLOWED=NO REGISTER_WITH_LAUNCH_SERVICES=NO || return 1
  # As scripts/verify-xcode.sh does, so macOS never opens this copy in place of the installed one.
  # The sandbox refuses it, and refuses the registration too.
  for app in Enigma.app/Contents/Frameworks/Sparkle.framework/Versions/B/Updater.app Enigma.app; do
    /System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister \
      -u "$products/Build/Products/Debug/$app" > /dev/null 2>&1 || true
  done
}

# Every test class that never shows a window, less `not_in_fast`, one per line in $logs/classes.
choose_fast_classes() {
  grep -rhoE '^(@MainActor )?(final )?class [A-Za-z0-9_]+: *XCTestCase' EnigmaTests |
    sed 's/: *XCTestCase$//; s/.* //' | sort -u > "$logs/all"
  sed -n '/"skippedTests"/,/]/s/^ *"\([A-Za-z0-9_]*\)[\\"].*/\1/p' EnigmaHeadless.xctestplan |
    grep -vx skippedTests | sort -u > "$logs/windows"
  # shellcheck disable=SC2086 # One name per word.
  printf '%s\n' $not_in_fast | sort > "$logs/left-out"
  gone=$(comm -13 "$logs/all" "$logs/left-out")
  if [ -n "$gone" ]; then
    echo "scripts/check.sh leaves out test classes that no longer exist: $gone"
    return 1
  fi
  sort -u "$logs/windows" "$logs/left-out" | comm -23 "$logs/all" - > "$logs/classes"
}

# Runs the classes in file $1 without the app: a hosted run starts Enigma through launchd, which is
# outside any sandbox. macOS drops DYLD_ variables at its own tools, so they are set right here.
fast_tests() {
  bundle_products="$PWD/$products/Build/Products/Debug"
  DYLD_FRAMEWORK_PATH="$bundle_products" DYLD_LIBRARY_PATH="$bundle_products/Enigma.app/Contents/MacOS" \
    ENIGMA_BACKGROUND_TESTS=1 ENIGMA_HEADLESS_TESTS=1 LLVM_PROFILE_FILE="$logs/coverage" \
    "$(xcode-select -p)/Platforms/MacOSX.platform/Developer/Library/Xcode/Agents/xctest" \
    -XCTest "$(paste -sd, "$1")" "$bundle_products/Enigma.app/Contents/PlugIns/EnigmaTests.xctest" || return 1
}

# xctest reports success for a class it can't find, so each one must say it passed.
all_classes_ran() {
  while read -r class; do
    grep -q "^Test Suite '$class' passed" "$logs"/app-tests-*.log || { echo "$class didn't run. Is its file in Enigma.xcodeproj?"; return 1; }
  done < "$logs/classes"
}

fast_app_checks() {
  products=build/check.noindex
  package_versions=Enigma.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
  check app-test-list choose_fast_classes
  check app-build fast_build
  ! grep -q '^app-' "$logs/failed" || return 0
  awk -v logs="$logs" '{ print > (logs "/part-" NR % 4) }' "$logs/classes"
  for part in 0 1 2 3; do
    check "app-tests-$part" fast_tests "$logs/part-$part" &
  done
  wait
  grep -q '^app-' "$logs/failed" || check app-tests-all-ran all_classes_ran
  echo "      $(grep -c . "$logs/classes") of $(grep -c . "$logs/all") test classes; the full run and CI have the rest"
}

script_checks
if [ "$(uname)" != Darwin ]; then
  echo "skip  app: not built or tested, because that needs a Mac; the pull request's CI does both"
elif [ "$mode" = fast ]; then
  fast_app_checks
else
  check app scripts/verify-xcode.sh test
fi

while read -r name; do
  echo
  echo "--- $name"
  # The lines that say what's wrong, then the end of the output, less Xcode's simulator messages.
  grep -vE 'Sim[A-Z][A-Za-z]+|simdiskimaged|xcodebuild\[[0-9]+:' "$logs/$name.log" > "$logs/shown" || true
  grep -E 'error: |Fatal error' "$logs/shown" | sort -u | head -n 30 || true
  tail -n 25 "$logs/shown"
done < "$logs/failed"
[ ! -s "$logs/failed" ] || exit 1
# .claude/hooks/on-stop-local.sh looks for this line.
echo "All checks passed ($mode)."
exit 0

}
