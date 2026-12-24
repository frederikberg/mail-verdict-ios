#!/usr/bin/env bash
# Walks the app against the real server the forward reaches (`connect.sh`), one function per
# step, each leaving its pictures, the accessibility tree and the bridge's answers in $OUT and its
# checks in $OUT/walk.md. Every selected step runs even after one fails; the script fails at the
# end. A step that cannot reach its starting point says so and fails.
#
# Environment:
#   SIM_UDID  the booted simulator, the app installed
#   STEPS     comma-separated step numbers; a number with no step fails. Each step from 10 on
#             starts from a relaunch at the area's root; 0 signs in and comes first.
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

# The calendar area, opened the first time: the question whether this phone reminds, answered
# yes, iOS's permission alert allowed, then the List filled from the server.
step_10() {
  fresh
  check 10 "the Calendar tab is there" tap_on "$(is_id shell-tab-calendar)"
  sleep 3
  shot 10 calendar-first-open
  if wait_for "$(is_label 'Remind me on this phone')" 5; then
    tap 'Remind me on this phone'
    sleep 2
    shot 10 permission-alert
    check 10 "iOS asks to allow notifications, and Allow is tapped" tap Allow
    sleep 2
  else
    note 10 FAIL "no question whether this phone reminds on the first open"
    fail=1
  fi
  check 10 "the List shows the seeded events (Team standup)" wait_for "$(has_label 'Team standup')" 20
  shot 10 calendar-list
  state 10 calendar /calendar/state
  state 10 grid /calendar/grid/state
  state 10 shell /shell/state
}

# An event's page, opened from the List.
step_11() {
  fresh
  tap_on "$(is_id shell-tab-calendar)"
  check 11 "Quarterly planning is in the List" wait_for "$(has_label 'Quarterly planning')" 20
  tap_on "$(has_label 'Quarterly planning')"
  sleep 3
  shot 11 event-page
  state 11 event /calendar/event/state
  check 11 "the event's page opened (its state route answers)" \
    test "$(jq -r 'if .unanswered then "" else "yes" end' "$OUT/11-event.json" 2> /dev/null)" = yes
  check 11 "the page shows Room 4B" wait_for "$(has_label 'Room 4B')" 5
}

# An invitation answered from the invitations list: Accept, the reply sent, the count down by
# one on the server, and the organizer's copy in the stack's outgoing mail.
step_12() {
  local before after
  before=$(api /calendar/invitations/count | jq -r .count 2> /dev/null)
  fresh
  tap_on "$(is_id shell-tab-calendar)"
  sleep 3
  if ! tap_on "$(has_label invitation) and (.AXUniqueId // \"\") != \"shell-tab-calendar\""; then
    tap More && sleep 1 && tap_on "$(has_label Invitation)"
  fi
  sleep 3
  shot 12 invitations
  check 12 "the invitations list offers Accept" wait_for "$(is_label Accept)" 10
  tap Accept
  sleep 3
  shot 12 reply-confirmation
  check 12 "the reply confirmation offers Send" wait_for "$(has_label Send)" 10
  tap_on "$(has_label Send) and (.type == \"Button\")" || tap_on "$(has_label Send)"
  sleep 6
  shot 12 after-reply
  after=$(api /calendar/invitations/count | jq -r .count 2> /dev/null)
  check 12 "the server counts one invitation less ($before before, $after after)" \
    test -n "$after" -a "$after" = "$((before - 1))"
  srv mailpit-subjects > "$OUT/12-mailpit.txt" 2>&1
  check 12 "the stack sent a reply ($(head -1 "$OUT/12-mailpit.txt"))" \
    grep -qiE 'accepted|zugesagt' "$OUT/12-mailpit.txt"
}

# The quick sheet: "Lunch tomorrow 12:30", Return, the event on the server once.
step_13() {
  fresh
  tap_on "$(is_id shell-tab-calendar)"
  sleep 2
  check 13 "the bar offers New Event" tap 'New Event'
  sleep 2
  type_text 'Lunch tomorrow 12:30'
  sleep 1
  shot 13 quick-sheet-typed
  state 13 edit /calendar/edit/state
  press_return
  sleep 4
  shot 13 quick-sheet-added
  local from to
  from=$(date +%F)
  to=$(date -v+3d +%F)
  api "/calendar/events?start=$from&end=$to&tz=Europe%2FBerlin" > "$OUT/13-events.json"
  check 13 "the server holds one Lunch tomorrow at 12:30 ($(jq -c '[.events[] | select(.summary == "Lunch") | .dtstart]' "$OUT/13-events.json" 2> /dev/null))" \
    test "$(jq '[.events[] | select(.summary == "Lunch")] | length' "$OUT/13-events.json" 2> /dev/null)" = 1
}

# The contacts list, and a person's page.
step_14() {
  fresh
  check 14 "the Contacts tab is there" tap_on "$(is_id shell-tab-contacts)"
  check 14 "the list shows the seeded contacts (Anna Mueller)" wait_for "$(has_label 'Anna Mueller')" 15
  shot 14 contacts
  state 14 contacts /contacts/state
  tap_on "$(has_label 'Dana Whitfield')"
  sleep 3
  shot 14 person
  check 14 "Dana Whitfield's page shows her address" wait_for "$(has_label 'dana.whitfield@example.org')" 10
  swipe 200 700 200 250 --duration 0.4
  sleep 1
  shot 14 person-scrolled
}

# Searching the calendar.
step_15() {
  fresh
  tap_on "$(is_id shell-tab-calendar)"
  sleep 2
  check 15 "the bar offers Search calendar" tap 'Search calendar'
  sleep 2
  type_text planning
  sleep 3
  shot 15 calendar-search
  check 15 "searching planning finds Quarterly planning" wait_for "$(has_label 'Quarterly planning')" 10
}

# The calendar servers' state in Calendar settings.
step_16() {
  fresh
  tap_on "$(is_id shell-tab-calendar)"
  sleep 2
  check 16 "the calendar's More menu opens" tap More
  sleep 1
  check 16 "it offers Calendar settings" tap 'Calendar settings'
  sleep 3
  shot 16 calendar-settings
  swipe 200 700 200 250 --duration 0.4
  sleep 1
  shot 16 calendar-settings-scrolled
  api /dav-accounts > "$OUT/16-dav-accounts.json"
  check 16 "the server's DAV account is active ($(jq -c '[.[] | .state]' "$OUT/16-dav-accounts.json" 2> /dev/null))" \
    test "$(jq -r '.[0].state' "$OUT/16-dav-accounts.json" 2> /dev/null)" = active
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
