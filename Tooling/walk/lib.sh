# Sourced by walk.sh: the simulator, the app's bridge and idb, for steps against a real server.
# Bash 3.2.

WALK_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../sim/lib.sh
. "$WALK_DIR/../sim/lib.sh"

OUT=${OUT:-artifacts/walk}
SERVER=http://127.0.0.1:18310
udid=${SIM_UDID:?SIM_UDID is required}
mkdir -p "$OUT"

# One line per check into walk.md: `NN ok|FAIL what`, so the summary reads without the pictures.
note() { echo "$1 $2 $3" | tee -a "$OUT/walk.md"; }

bridge() { curl -sS --max-time 5 "$BRIDGE$1" "${@:2}"; }

# The app against the real server, launched the way every walk step launches it. A relaunch from
# the home screen would drop the flag, and with it the walk's session routes.
launch() {
  xcrun simctl launch "$udid" "$BUNDLE" -MVWalk YES "$@" > /dev/null || return 1
  for _ in $(seq 1 15); do
    bridge /health -o /dev/null 2> /dev/null && return 0
    sleep 2
  done
  return 1
}

# Terminated and gone, bridge port included (`sweep.sh` says why both).
terminate() {
  xcrun simctl terminate "$udid" "$BUNDLE" 2> /dev/null || true
  for _ in $(seq 1 10); do
    if ! xcrun simctl spawn "$udid" launchctl list 2> /dev/null | grep -q "$BUNDLE" \
      && ! curl -sS --max-time 1 "$BRIDGE/health" > /dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
}

# shot NN name: the picture plus the accessibility tree beside it, numbered in the order taken so
# a step's pictures sort as they happened.
shots=0
shot() {
  shots=$((shots + 1))
  local base
  base=$OUT/$1-$(printf %02d "$shots")-$2
  sim_screenshot "$udid" "$base.png" > /dev/null 2>&1
  ax > "$base.ax.json" || true
}

# state NN name route: one bridge route's answer beside the pictures.
state() { bridge "$3" -o "$OUT/$1-$2.json" 2> /dev/null || echo '{"unanswered": true}' > "$OUT/$1-$2.json"; }

# field file filter: a jq filter's answer on a saved file, empty when it has none.
field() { jq -r "$2 // empty" "$1" 2> /dev/null; }

# ax: the accessibility tree now, as JSON. A system alert over the app is in it too. The
# simulator's accessibility service sometimes answers nothing within idb's timeout; a read is
# tried three times before it counts as empty.
ax() {
  local tree
  for _ in 1 2 3; do
    tree=$(idb ui describe-all --json --udid "$udid" 2>> "$OUT/idb-errors.log") \
      && [ -n "$tree" ] && { printf '%s\n' "$tree"; return 0; }
    sleep 1
  done
  return 1
}

# find <jq condition on an element>: "x y" of the centre of the first element meeting it.
find_el() {
  ax | jq -r "[.[] | select($1)][0] | select(. != null)
    | \"\(.frame.x + .frame.width / 2 | floor) \(.frame.y + .frame.height / 2 | floor)\"" 2> /dev/null
}

# The conditions the steps use: a label equal to, a label containing, an identifier. A label is
# compared without the zero-width spaces the app puts into addresses so they wrap after "@" and ".".
LABEL='((.AXLabel // "") | gsub("\u200b"; ""))'
is_label() { printf '%s == "%s"' "$LABEL" "$1"; }
has_label() { printf '(%s | contains("%s"))' "$LABEL" "$1"; }
is_id() { printf '(.AXUniqueId // "") == "%s"' "$1"; }

# tap_on <condition>: a real touch on the first element meeting it; fails when none does.
tap_on() {
  local at
  at=$(find_el "$1")
  [ -n "$at" ] || return 1
  # shellcheck disable=SC2086
  idb ui tap $at --udid "$udid" 2>> "$OUT/idb-errors.log"
}

# tap label: the first element with exactly that label.
tap() { tap_on "$(is_label "$1")"; }

# wait_for <condition> [seconds]: until an element meets it.
wait_for() {
  local deadline=$((SECONDS + ${2:-15}))
  while [ "$SECONDS" -lt "$deadline" ]; do
    [ -n "$(find_el "$1")" ] && return 0
    sleep 1
  done
  return 1
}

type_text() { idb ui text "$1" --udid "$udid" 2>> "$OUT/idb-errors.log"; }

# The Return key, as a hardware keyboard sends it (HID usage 40).
press_return() { idb ui key 40 --udid "$udid" 2>> "$OUT/idb-errors.log"; }

swipe() { idb ui swipe "$@" --udid "$udid" 2>> "$OUT/idb-errors.log"; }

# Whatever iOS put over the app that a person would answer first: the notification permission
# alert. Answered with Allow, as the walk's owner would.
answer_alerts() {
  tap_on "$(is_label Allow)" 2> /dev/null && sleep 1
  return 0
}

# A fresh start of a step: the app relaunched, at its area's root, alerts answered.
fresh() {
  terminate
  launch || return 1
  sleep 3
  answer_alerts
  bridge /session/home -X POST -o /dev/null 2> /dev/null
  sleep 1
}

# The walk's own token for the server's API, signed in as the owner through the stack's issuer
# the way a phone signs in (authorize page, code, PKCE). The token the stack lends a request
# without one is minted when the stack starts and lives an hour, which a slow build alone uses
# up before the walk begins. Kept outside $OUT, which is uploaded, and fetched anew after 50
# minutes, before it ends.
ISSUER=http://127.0.0.1:18311
API_AUTH=${RUNNER_TEMP:?}/walk/api-auth
api_token() {
  if [ -s "$API_AUTH" ] && [ $(($(date +%s) - $(stat -f %m "$API_AUTH"))) -lt 3000 ]; then
    return 0
  fi
  local verifier challenge redirect=mailverdict-walk:/signed-in code token
  # The authorize page offers each user as one link on a single line; one tag per line, the
  # owner's link is the line ending in its text.
  verifier=$(openssl rand -hex 32)
  challenge=$(printf %s "$verifier" | openssl dgst -sha256 -binary | openssl base64 -A | tr '+/' '-_' | tr -d '=')
  code=$(curl -sS --max-time 15 -G "$ISSUER/authorize" \
    --data-urlencode response_type=code --data-urlencode client_id=mail-verdict-test-native \
    --data-urlencode "redirect_uri=$redirect" --data-urlencode code_challenge_method=S256 \
    --data-urlencode "code_challenge=$challenge" --data-urlencode state=walk \
    | tr '<' '\n' | grep 'Sign in as owner$' | sed -n 's/.*[?&;]code=\([A-Za-z0-9_-]*\).*/\1/p' | head -1)
  [ -n "$code" ] || { echo 'api_token: the issuer offered no code for owner' >&2; return 1; }
  token=$(curl -sS --max-time 15 "$ISSUER/token" -d grant_type=authorization_code \
    -d client_id=mail-verdict-test-native --data-urlencode "code=$code" \
    --data-urlencode "code_verifier=$verifier" --data-urlencode "redirect_uri=$redirect" \
    | jq -r '.access_token // empty')
  [ -n "$token" ] || { echo 'api_token: the issuer gave no token for the code' >&2; return 1; }
  (umask 077 && printf 'Authorization: Bearer %s\n' "$token" > "$API_AUTH")
}

# api <path>: the server's own answer, through the forward, as the owner. A refusal says so in
# the job's log, so an empty check reads as the server's answer only when there was one.
api() {
  api_token || return 1
  curl -sS --fail-with-body --max-time 15 -H 'Accept: application/json' -H @"$API_AUTH" \
    "$SERVER/api$1" || { echo "api $1: the server refused or did not answer" >&2; return 1; }
}

# srv <verb>: `server-ctl.sh` on the server runner, over the walk's link.
srv() {
  # shellcheck disable=SC2046
  ssh -o ControlPath="$RUNNER_TEMP/walk/link.sock" walk-server $(cat "$RUNNER_TEMP/walk/ctl") "$@"
}

# Buttons sharing one glass capsule in the navigation bar (List and More on the calendar, Edit
# and More on an event's or a person's page) are missing from idb's accessibility tree, while a
# bar button standing alone is in it. These tap the label where the tree has it and the
# capsule's place where it does not; the step then checks that what the tap opens is there.
BAR_TRAILING="363 84"
BAR_SECOND="298 84"
tap_bar() { # tap_bar <label> <"x y">
  tap "$1" && return 0
  # shellcheck disable=SC2086
  idb ui tap $2 --udid "$udid" 2>> "$OUT/idb-errors.log"
}

# A sheet's own bar sits lower than the screen's.
SHEET_TRAILING="363 100"

# clear_field <condition>: focus the field and delete everything in it, wherever the caret lands.
clear_field() {
  tap_on "$1" || return 1
  sleep 1
  # shellcheck disable=SC2046
  idb ui key-sequence $(printf '76 %.0s' $(seq 1 40)) --udid "$udid" 2>> "$OUT/idb-errors.log"
  # shellcheck disable=SC2046
  idb ui key-sequence $(printf '42 %.0s' $(seq 1 40)) --udid "$udid" 2>> "$OUT/idb-errors.log"
}

# The value an element holds now (a text field's text).
value_of() { ax | jq -r "[.[] | select($1)][0].AXValue // empty" 2> /dev/null; }

# events_between <from> <to>: the server's events of those days, in the owner's zone.
events_between() { api "/calendar/events?start=$1&end=$2&tz=Europe%2FBerlin"; }

# link down|up: the forward to the server, so a step can make the server unreachable.
link() { "$WALK_DIR/connect.sh" "$1"; }

# A search field, as the tree names its type.
SEARCH_FIELD='.type == "TextField" or .type == "SearchField"'

# type_slowly word: one key at a time, about a person's pace.
type_slowly() {
  local i
  for i in $(seq 0 $((${#1} - 1))); do
    type_text "${1:$i:1}"
    sleep 0.3
  done
}
