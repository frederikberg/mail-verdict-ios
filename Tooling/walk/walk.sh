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
  state 10 reminders /reminders/state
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
  local typed
  typed=$(value_of '.type == "TextField" or .type == "SearchField"')
  check 15 "the search field holds what was typed (planning; it holds '$typed')" test "$typed" = planning
  check 15 "searching planning finds Quarterly planning" wait_for "$(has_label 'Quarterly planning')" 10
}

# The calendar servers' state in Calendar settings.
step_16() {
  fresh
  tap_on "$(is_id shell-tab-calendar)"
  sleep 2
  tap_bar More "$BAR_TRAILING"
  check 16 "the calendar's More menu opens and offers Calendar settings" \
    wait_for "$(is_label 'Calendar settings')" 5
  tap 'Calendar settings'
  sleep 3
  shot 16 calendar-settings
  swipe 200 700 200 250 --duration 0.4
  sleep 1
  shot 16 calendar-settings-scrolled
  api /dav-accounts > "$OUT/16-dav-accounts.json"
  check 16 "the server's DAV account is active ($(jq -c '[.[] | .state]' "$OUT/16-dav-accounts.json" 2> /dev/null))" \
    test "$(jq -r '.[0].state' "$OUT/16-dav-accounts.json" 2> /dev/null)" = active
}

# Day, 3 Days, Week and Month with the real events, each with the grid's own account of itself.
step_17() {
  fresh
  tap_on "$(is_id shell-tab-calendar)"
  sleep 2
  local view
  for view in Day '3 Days' Week Month; do
    tap_bar View "$BAR_SECOND"
    if ! wait_for "$(is_label "$view")" 5; then
      note 17 FAIL "the view menu offers $view"
      fail=1
      shot 17 "view-menu-$view"
      continue
    fi
    tap "$view"
    sleep 3
    shot 17 "view-$(echo "$view" | tr ' ' '-')"
    state 17 "grid-$(echo "$view" | tr ' ' '-')" /calendar/grid/state
    note 17 ok "$view drew"
  done
  tap_bar View "$BAR_SECOND"
  wait_for "$(is_label List)" 5 && tap List
}

# An own event edited from its page: Team standup renamed Team sync and its start moved by the
# time wheel; the server holds both.
step_18() {
  local from to before
  from=$(date +%F)
  to=$(date -v+3d +%F)
  events_between "$from" "$to" > "$OUT/18-events-before.json"
  before=$(jq -r '[.events[] | select(.summary == "Team standup")][0].dtstart // empty' "$OUT/18-events-before.json")
  fresh
  tap_on "$(is_id shell-tab-calendar)"
  check 18 "Team standup is in the List (starts $before)" wait_for "$(has_label 'Team standup')" 15
  tap_on "$(has_label 'Team standup')"
  sleep 3
  tap_bar Edit "$BAR_SECOND"
  check 18 "Edit opens the form with the title" \
    wait_for '(.AXValue // "") | contains("Team standup")' 8
  shot 18 form
  clear_field '(.AXValue // "") | contains("Team standup")'
  type_text 'Team sync'
  sleep 1
  # The first time chip is the start's; its wheel opens under the row.
  tap_on '(.type == "Button") and ((.AXLabel // "") | test("^[0-9]{1,2}:[0-9]{2}"))'
  sleep 2
  shot 18 start-wheel
  local wheel
  wheel=$(ax | jq -r '[.[] | select((.type // "") | test("Picker"))][0].frame
    | select(. != null) | "\(.x + .width / 4 | floor) \(.y + .height / 2 | floor)"' 2> /dev/null)
  if [ -n "$wheel" ]; then
    set -- $wheel
    swipe "$1" "$2" "$1" $(($2 - 45)) --duration 0.6
    sleep 2
  else
    note 18 FAIL "no time wheel in the accessibility tree"
    fail=1
  fi
  shot 18 form-changed
  tap_bar Save "$SHEET_TRAILING"
  sleep 4
  shot 18 after-save
  events_between "$from" "$to" > "$OUT/18-events-after.json"
  local after
  after=$(jq -r '[.events[] | select(.summary == "Team sync")][0].dtstart // empty' "$OUT/18-events-after.json")
  check 18 "the server holds Team sync" test -n "$after"
  check 18 "its start moved ($before before, $after after)" test -n "$after" -a "$after" != "$before"
}

# An event deleted from its page: Undo brings it back on the server, and a delete left standing
# removes it there.
step_19() {
  local from to
  from=$(date +%F)
  to=$(date -v+3d +%F)
  lunches() { events_between "$from" "$to" | jq '[.events[] | select(.summary == "Lunch")] | length'; }
  check 19 "the server holds Lunch before ($(lunches))" test "$(lunches)" = 1
  delete_lunch() {
    fresh
    tap_on "$(is_id shell-tab-calendar)"
    wait_for "$(has_label 'Lunch')" 15 || return 1
    tap_on "$(has_label ', Lunch,')" || tap_on "$(has_label 'Lunch')"
    sleep 3
    tap_bar More "$BAR_TRAILING"
    wait_for "$(is_label 'Delete event')" 5 || return 1
    tap 'Delete event'
    sleep 2
    shot 19 delete-question
    tap 'Delete event'
  }
  check 19 "the page's More menu deletes Lunch" delete_lunch
  sleep 1
  shot 19 after-delete
  if wait_for "$(is_label Undo)" 5; then
    tap Undo
    sleep 4
    shot 19 after-undo
    check 19 "Undo brings Lunch back on the server ($(lunches))" test "$(lunches)" = 1
  else
    note 19 FAIL "no Undo after deleting an event"
    fail=1
  fi
  if delete_lunch; then
    sleep 10
    shot 19 deleted
    check 19 "a delete left standing removes Lunch on the server ($(lunches) left)" test "$(lunches)" = 0
  else
    note 19 FAIL "could not delete Lunch a second time"
    fail=1
  fi
}

# The calendars sheet.
step_20() {
  fresh
  tap_on "$(is_id shell-tab-calendar)"
  sleep 2
  tap_bar More "$BAR_TRAILING"
  check 20 "the More menu offers Calendars" wait_for "$(is_label Calendars)" 5
  tap Calendars
  sleep 3
  shot 20 calendars-sheet
  check 20 "the sheet lists Personal and Work" wait_for "$(has_label Personal)" 5
}

# A contact created, edited and deleted, each checked on the server.
step_21() {
  contact_json() { api '/contacts?limit=200' | jq -c "[.contacts[] | select(.summary == \"$1\")]"; }
  fresh
  check 21 "the Contacts tab is there" tap_on "$(is_id shell-tab-contacts)"
  sleep 2
  check 21 "the bar offers New Contact" tap 'New Contact'
  sleep 2
  local field
  for field in 'First name:Walk' 'Last name:Tester' 'Company:Walk Co'; do
    tap_on "((.AXLabel // \"\") == \"${field%%:*}\") or ((.title // \"\") == \"${field%%:*}\")" \
      || { note 21 FAIL "no ${field%%:*} field"; fail=1; }
    type_text "${field#*:}"
  done
  shot 21 new-contact-form
  tap_bar Save "$SHEET_TRAILING"
  sleep 4
  shot 21 after-create
  check 21 "the server holds Walk Tester ($(contact_json 'Walk Tester'))" \
    test "$(contact_json 'Walk Tester' | jq length)" = 1
  local id
  id=$(contact_json 'Walk Tester' | jq -r '.[0].id // empty')

  # Saving may leave the list or the new person's page on screen; the page names the company alone.
  wait_for "$(is_label 'Walk Co')" 3 || { tap_on "$(has_label 'Walk Tester')"; sleep 3; }
  tap_bar Edit "$BAR_SECOND"
  sleep 2
  shot 21 edit-form
  clear_field '(.AXValue // "") == "Walk Co"'
  type_text 'Walk Ltd'
  tap_bar Save "$SHEET_TRAILING"
  sleep 4
  shot 21 after-edit
  api "/contacts/$id" > "$OUT/21-contact-after-edit.json"
  check 21 "the server holds the new company (Walk Ltd)" grep -q 'Walk Ltd' "$OUT/21-contact-after-edit.json"

  tap_bar More "$BAR_TRAILING"
  check 21 "the person's More menu offers Delete Contact" wait_for "$(is_label 'Delete Contact')" 5
  tap 'Delete Contact'
  sleep 2
  shot 21 delete-question
  tap Delete
  sleep 4
  shot 21 after-delete
  check 21 "the server no longer holds Walk Tester" test "$(contact_json 'Walk Tester' | jq length)" = 0
}

# A person's page leads to their mail and their events.
step_22() {
  open_dana() {
    fresh
    tap_on "$(is_id shell-tab-contacts)"
    wait_for "$(has_label 'Dana Whitfield')" 15 || return 1
    tap_on "$(has_label 'Dana Whitfield')"
    sleep 3
  }
  open_dana
  check 22 "Dana's page lists the Design review mail" wait_for "$(has_label 'Design review')" 10
  tap_on "$(has_label 'Design review')"
  sleep 4
  shot 22 mail-from-person
  state 22 reader /reader/state
  check 22 "the mail opens in the reader" \
    test "$(jq -r 'if .unanswered then "" else "yes" end' "$OUT/22-reader.json" 2> /dev/null)" = yes
  open_dana
  tap_on "$(has_label 'Supplier lunch') and ((.AXLabel // \"\") | contains(\"Accepted\") | not)"
  sleep 3
  shot 22 event-from-person
  state 22 event /calendar/event/state
  check 22 "the event opens its page" \
    test "$(jq -r 'if .unanswered then "" else "yes" end' "$OUT/22-event.json" 2> /dev/null)" = yes
}

# The server unreachable mid-walk: what the calendar says, a quick add kept on the phone, and the
# add arriving once when the server is back.
step_23() {
  landlords() {
    events_between "$(date +%F)" "$(date -v+2d +%F)" \
      | jq '[.events[] | select(.summary == "Call the landlord")] | length'
  }
  fresh
  tap_on "$(is_id shell-tab-calendar)"
  sleep 3
  check 23 "the forward goes down" link down
  sleep 10
  shot 23 calendar-unreachable
  state 23 calendar /calendar/state
  state 23 shell /shell/state
  tap 'New Event'
  sleep 2
  type_text 'Call the landlord 20:30'
  press_return
  sleep 4
  shot 23 quick-add-unreachable
  state 23 edit /calendar/edit/state
  check 23 "the forward comes back" link up
  local count=""
  for _ in $(seq 1 12); do
    count=$(landlords)
    [ "$count" = 1 ] && break
    sleep 5
  done
  shot 23 after-reconnect
  check 23 "the queued add reaches the server once ($count)" test "$count" = 1
  state 23 reminders /reminders/state
}

# The same screens in light.
step_30() {
  xcrun simctl ui "$udid" appearance light
  fresh
  tap_on "$(is_id shell-tab-calendar)"
  sleep 3
  shot 30 light-calendar
  tap_on "$(has_label 'Quarterly planning')" && sleep 3 && shot 30 light-event
  fresh
  tap_on "$(is_id shell-tab-calendar)"
  sleep 2
  tap_bar View "$BAR_SECOND"
  wait_for "$(is_label Week)" 5 && tap Week && sleep 3 && shot 30 light-week
  tap_bar View "$BAR_SECOND"
  wait_for "$(is_label List)" 5 && tap List
  fresh
  tap_on "$(is_id shell-tab-calendar)"
  sleep 2
  tap_on "$(has_label invitation) and (.AXUniqueId // \"\") != \"shell-tab-calendar\"" && sleep 3 && shot 30 light-invitations
  fresh
  tap_on "$(is_id shell-tab-contacts)"
  sleep 3
  shot 30 light-contacts
  tap_on "$(has_label 'Dana Whitfield')" && sleep 3 && shot 30 light-person
  xcrun simctl ui "$udid" appearance "${APPEARANCE:-dark}"
  note 30 ok "light pictures taken"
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
