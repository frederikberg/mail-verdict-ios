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

# shot NN name: the picture plus the accessibility tree beside it.
shot() {
  sim_screenshot "$udid" "$OUT/$1-$2.png" > /dev/null 2>&1
  idb ui describe-all --json --udid "$udid" > "$OUT/$1-$2.ax.json" 2>> "$OUT/idb-errors.log" || true
}

# state NN name route: one bridge route's answer beside the pictures.
state() { bridge "$3" -o "$OUT/$1-$2.json" 2> /dev/null || echo '{"unanswered": true}' > "$OUT/$1-$2.json"; }

# field file filter: a jq filter's answer on a saved file, empty when it has none.
field() { jq -r "$2 // empty" "$1" 2> /dev/null; }

# frame label: "x y" of the centre of the first accessibility element with that label, in points.
frame() {
  idb ui describe-all --json --udid "$udid" 2>> "$OUT/idb-errors.log" | python3 -c "
import json, sys
want = sys.argv[1]
for e in json.load(sys.stdin):
    if (e.get('AXLabel') or '') == want:
        f = e['frame']; print(int(f['x'] + f['width'] / 2), int(f['y'] + f['height'] / 2)); break
" "$1"
}

# tap label: a real touch on the element; fails when nothing carries the label.
tap() {
  local at
  at=$(frame "$1")
  [ -n "$at" ] || return 1
  # shellcheck disable=SC2086
  idb ui tap $at --udid "$udid" 2>> "$OUT/idb-errors.log"
}
