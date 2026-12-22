#!/bin/sh

set -eu

# shellcheck disable=SC1007 # CDPATH is emptied for this cd only.
repository_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
# One derived data folder per checkout, so two worktrees verifying at once
# never build into or run each other's products.
checkout_id=$(printf '%s' "$repository_root" | shasum | cut -c1-8)
verification_derived_data="/tmp/Enigma-Verification-$checkout_id"
launch_services_tool="/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister"

unregister_verification_apps() {
  for build_configuration in Debug Release; do
    verification_app="$verification_derived_data/Build/Products/$build_configuration/Enigma.app"
    if [ -d "$verification_app" ]; then
      "$launch_services_tool" -u "$verification_app" >/dev/null 2>&1 || true
    fi
  done
}

usage() {
  echo "Usage: $0 build|test|analyze [--windows] [additional xcodebuild arguments]" >&2
  echo "  test: every test that shows no window; test --windows: every test, taking over the screen" >&2
  exit 64
}

[ "$#" -ge 1 ] || usage

verification_action=$1
shift

case "$verification_action" in
  build|test|analyze) ;;
  *) usage ;;
esac

# The tests in the window-free plan's skip list, one per line, as Class or Class/testMethod.
window_tests() {
  sed -n '/"skippedTests"/,/]/s/^ *"\([^"]*\)",\{0,1\}$/\1/p' "$repository_root/EnigmaHeadless.xctestplan" |
    sed 's/\\//g; s/()$//'
}

# xcodebuild runs nothing, and reports success, when asked for a test its plan skips.
refuse_window_test() {
  test_name=${1#EnigmaTests/}
  test_name=${test_name%"()"}
  if window_tests | grep -qxF -e "$test_name" -e "${test_name%%/*}"; then
    cat >&2 <<EOF
$test_name shows windows, so it doesn't run here by default. Push your branch and run it on GitHub:
  gh workflow run stress.yml --ref <branch> -f runners=1 -f runs=1 -f only-testing=EnigmaTests/$test_name
To run it on this Mac, taking over the screen and keyboard, add --windows after "test".
EOF
    exit 64
  fi
  left_out=$(window_tests | grep -c "^$test_name/" || true)
  [ "$left_out" = 0 ] || echo "Tests left out of $test_name because they show windows: $left_out (see docs/Testing.md)." >&2
}

# The scheme's default test plan is the window-free one, so Xcode's Test action shows nothing either.
if [ "${1:-}" = --windows ]; then
  [ "$verification_action" = test ] || usage
  shift
  set -- -testPlan Enigma "$@"
else
  previous_argument=
  for argument in "$@"; do
    case "$argument" in
      -only-testing:*) refuse_window_test "${argument#-only-testing:}" ;;
      *) [ "$previous_argument" != -only-testing ] || refuse_window_test "$argument" ;;
    esac
    previous_argument=$argument
  done
fi

# App-hosted tests can register their unsigned host even when ordinary product
# registration is disabled. Remove stale registrations before and after every
# verification action so Launch Services never chooses this copy for the user.
unregister_verification_apps
trap unregister_verification_apps EXIT HUP INT TERM

# Run the hosted test app in the background so local runs do not take focus.
# xcodebuild passes TEST_RUNNER_-prefixed variables to the host without the prefix.
# Set ENIGMA_FOREGROUND_TESTS=1 to reproduce CI's foreground host instead.
if [ "${ENIGMA_FOREGROUND_TESTS:-0}" != 1 ]; then
  export TEST_RUNNER_ENIGMA_BACKGROUND_TESTS=1
fi

cd "$repository_root"
xcodebuild "$verification_action" \
  -project Enigma.xcodeproj \
  -scheme Enigma \
  -destination 'platform=macOS' \
  -derivedDataPath "$verification_derived_data" \
  CODE_SIGNING_ALLOWED=NO \
  REGISTER_WITH_LAUNCH_SERVICES=NO \
  "$@"
