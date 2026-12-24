#!/usr/bin/env bash
# Walks the app against the real server the forward reaches (`connect.sh`), one function per
# step, each leaving its pictures, the accessibility tree and the bridge's answers in $OUT and its
# checks in $OUT/walk.md. Every selected step runs even after one fails; the script fails at the
# end. A step that cannot reach its starting point says so and fails.
#
# Environment:
#   SIM_UDID  the booted simulator, the app installed
#   STEPS     comma-separated step numbers; a number with no step fails
#   OUT       where everything goes (default artifacts/walk)
set -o pipefail
# shellcheck source=lib.sh
. "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"

STEPS=${STEPS:?STEPS is required}
fail=0
check() { # check NN "what" <command...>
  local n=$1 what=$2
  shift 2
  if "$@"; then note "$n" ok "$what"; else note "$n" FAIL "$what"; fail=1; fi
}

# Step 0: connected, signed in through the app's own sign-in, and still signed in after a cold
# start; idb drives the app. Answers whether this lane works at all.
step_0() {
  curl -sS --max-time 10 "$SERVER/api/me" -o "$OUT/00-api-me.json"
  check 00 "the server answers /api/me through the forward" test -s "$OUT/00-api-me.json"

  terminate
  check 00 "the app launches with -MVWalk and its bridge answers" launch
  sleep 4
  shot 00 signed-out
  state 00 session-before /session/state
  check 00 "the session routes answer in a walk launch" \
    test "$(field "$OUT/00-session-before.json" .gate)" != ""

  bridge /session/sign-in -X POST -d "{\"backendURL\":\"$SERVER\",\"user\":\"owner\"}" > "$OUT/00-sign-in.txt" 2>&1
  local outcome=""
  for _ in $(seq 1 30); do
    state 00 session-after /session/state
    outcome=$(field "$OUT/00-session-after.json" .signIn)
    [ "$outcome" != running ] && [ -n "$outcome" ] && break
    sleep 2
  done
  echo "sign-in: $outcome; credential: $(jq -c .credential "$OUT/00-session-after.json" 2> /dev/null)"
  check 00 "the app's own sign-in reaches signed-in ($outcome)" test "$outcome" = signed-in
  check 00 "the Keychain kept the sign-in (status $(field "$OUT/00-session-after.json" .credential.lastKeychainWriteStatus))" \
    test "$(field "$OUT/00-session-after.json" .credential.lastKeychainWriteStatus)" = 0

  sleep 8
  shot 01 after-sign-in
  state 01 shell /shell/state
  state 01 mailboxes /mailboxes/state
  bridge "/logs?level=info&limit=300" -o "$OUT/01-logs.json" 2> /dev/null

  terminate
  launch
  sleep 8
  state 02 session-relaunch /session/state
  shot 02 after-relaunch
  check 02 "a cold start comes back signed in" \
    test "$(field "$OUT/02-session-relaunch.json" .connected)" = true

  idb ui describe-all --json --udid "$udid" > "$OUT/02-describe-all.json" 2>> "$OUT/idb-errors.log"
  check 02 "idb reads the accessibility tree" test -s "$OUT/02-describe-all.json"
  # The first labelled button on screen, whichever it is: proves a tap lands, nothing more.
  local label
  label=$(jq -r '[.[] | select(.type == "Button" and (.AXLabel // "") != "")][0].AXLabel // empty' \
    "$OUT/02-describe-all.json" 2> /dev/null)
  echo "tapping '$label'"
  check 02 "idb taps a button by its label ('$label')" tap "$label"
  sleep 3
  shot 03 after-tap
}

: > "$OUT/walk.md"
for n in $(echo "$STEPS" | tr ',' ' '); do
  if ! declare -F "step_$n" > /dev/null; then
    note "$n" FAIL "no such step"
    fail=1
    continue
  fi
  echo "::group::step $n"
  "step_$n"
  echo "::endgroup::"
done
bridge "/logs?level=info&limit=500" -o "$OUT/logs-end.json" 2> /dev/null

echo
cat "$OUT/walk.md"
[ "$fail" -eq 0 ] || { echo 'one or more checks failed — see walk.md'; exit 1; }
