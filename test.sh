#!/bin/zsh
# Tests Memo. Run this after every change.
#   ./test.sh            everything
#   ./test.sh fast       only the Markdown and typing rules (about a second)
#   ./test.sh images     only the app tests whose area or name contains "images"
# The app tests run the real app on temporary folders, off screen. They don't touch Documents/Memos, the Trash,
# Downloads or the browser, and don't take the keyboard.
set -uo pipefail
cd "$(dirname "$0")"
WANT=${1:-}
BAD=0

[[ -d web/node_modules ]] || (cd web && npm ci --silent) || exit 1
if [[ -z $WANT || $WANT == fast ]]; then
  echo "Markdown and typing rules"
  RULES=$(cd web && npm test --silent 2>&1) || BAD=1
  if (( BAD )); then echo "$RULES" | sed -n '/failing tests/,$p'; else echo "  $(echo "$RULES" | awk '/^ℹ pass/ {print $3}') passed"; fi
  [[ $WANT == fast ]] && exit $BAD
fi

echo "Building the app for testing…"
(cd web && npm run -s build) >/dev/null || exit 1
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
[[ -d $SDK ]] || SDK=$(xcrun --show-sdk-path)
export SDKROOT=$SDK
LOG=$(mktemp)
# Kept apart from the real build: this copy contains the tests and uses its own identifier.
if ! swift build --scratch-path .build/tests -Xswiftc -DMEMO_TESTS >"$LOG" 2>&1; then grep -E "^/.*error:" "$LOG" | sort -u | head -30; echo "The app doesn't build."; exit 1; fi
APP=build/MemoTests.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
BIN=$(swift build --scratch-path .build/tests -Xswiftc -DMEMO_TESTS --show-bin-path)
cp "$BIN/Memo" "$APP/Contents/MacOS/Memo"
cp "$BIN/MemoConnector" "$APP/Contents/MacOS/memo-connector"
cp Resources/Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier io.github.sxwng.memo.tests" "$APP/Contents/Info.plist"
cp -R Resources/web Resources/kernels Resources/AppIcon.icns Resources/Assets.car "$APP/Contents/Resources/"
codesign --force --sign - "$APP/Contents/MacOS/memo-connector" 2>/dev/null
codesign --force --sign - "$APP" 2>/dev/null

OUT=$(mktemp -d)
ONLY=(); [[ -n $WANT ]] && ONLY=(--only "$WANT")
PARTS=8 # run at the same time, each with its own folders, clipboard and stored choices

# A part's number, or "alone" for the tests that measure how long something takes.
run_part() {
  local dir="$OUT/$1" results="$OUT/$1/results.txt" from=0 line last parts which=(--part $1/$PARTS)
  [[ $1 == alone ]] && which=(--alone)
  mkdir -p "$dir"; : >"$results"
  while true; do
    "$APP/Contents/MacOS/Memo" --tests "$dir" $which --from $from $ONLY 2>>"$dir/errors.txt" | while IFS= read -r line; do
      echo "$line" >>"$results"
      parts=("${(@s:	:)line}")
      case $parts[1] in
        pass) printf '  ok    %s: %s (%s s)\n' "$parts[3]" "$parts[4]" "$parts[5]" ;;
        fail) printf '  FAIL  %s: %s\n        %s\n' "$parts[3]" "$parts[4]" "$parts[5]" ;;
      esac
    done
    last=$(tail -1 "$results")
    [[ $last == end ]] && break
    # It stopped in the middle: blame the test it was on, and go on with the next.
    parts=("${(@s:	:)last}")
    if [[ -z $last || $parts[1] != (start|pass|fail) ]]; then echo "  FAIL  the app didn't start"; printf 'start\t-%s\tApp\tstart\nfail\t-%s\tApp\tstart\n' $1 $1 >>"$results"; break; fi
    printf '  FAIL  %s: %s\n        Memo crashed during this test.\n' "$parts[3]" "$parts[4]"
    printf 'fail\t%s\t%s\t%s\tcrashed\n' "$parts[2]" "$parts[3]" "$parts[4]" >>"$results"
    from=$(( parts[2] + 1 ))
  done
}
for part in {1..$PARTS}; do run_part $part & done
wait
run_part alone

RESULTS=("$OUT"/*/results.txt)
RAN=$(cat $RESULTS | grep -c '^start'); FAILED=$(awk -F'\t' '/^fail/ {print $2}' $RESULTS | sort -u | wc -l | tr -d ' ')
echo
if (( RAN == 0 )); then echo "No test matches “$WANT”."; exit 1; fi
if (( FAILED )); then echo "$FAILED of $RAN app tests failed. Their files are in $OUT"; BAD=1; else echo "All $RAN app tests passed."; rm -rf "$OUT"; fi
(( BAD )) && [[ -z $WANT ]] && echo "Something is broken: see FAIL above."
# A locked Mac shrinks pictures of windows a little, and tests that measure in them then fail.
(( BAD )) && ioreg -n Root -d1 | grep '"CGSSessionScreenIsLocked"=Yes' >/dev/null && echo "The screen is locked: run the Layout tests again when it isn't."
exit $BAD
