# Probe: every adaptive fixture body in the real reader, measured and photographed in both schemes.
# Sourced at the end of Tooling/sim/sweep.sh (so $udid, $bundle and terminate_and_wait are in scope):
#   gh workflow run mac.yml --ref <branch> -f script=Tooling/probes/mail-appearance.sh -f only=none
# and again with -f appearance=light for the light theme.
#
# Opens the reader on the first fixture (screen reader-appearance), then for each fixture: waits for
# the page, asks /reader/appearance for a measurement of every text run in both schemes
# (ReaderAppearanceProbe), photographs the page as it opens, switches it with the Options menu's
# per-message switch, photographs it again, switches it back, and turns to the next one. Fails when
# a body readable as written loses text in the dark drawing, when switching moves a box, or when a
# body that should be adaptive is not.
mkdir -p artifacts/appearance
xcrun simctl launch "$udid" "$bundle" -MVFixtureMode YES -MVFixtureScreen reader-appearance > /dev/null

screen_ready() {
  local want=$1 current
  for attempt in $(seq 1 15); do
    current=$(curl -sS --max-time 3 "http://127.0.0.1:8765/screen/current" 2>/dev/null \
      | python3 -c "import json,sys; print(json.load(sys.stdin).get('id') or '')" 2>/dev/null || echo "")
    [ "$current" = "$want" ] && return 0
    sleep 2
  done
  return 1
}

# The current page's row id once it has loaded, or nothing.
current_row() {
  curl -sS --max-time 3 "http://127.0.0.1:8765/reader/state" 2>/dev/null \
    | python3 -c "import json,sys; s=json.load(sys.stdin); print(s['currentId'] if s.get('pageLoaded') else '')" \
      2>/dev/null || echo ""
}

measure() {
  local out=$1
  curl -sS --max-time 3 "http://127.0.0.1:8765/reader/appearance/measure" > /dev/null 2>&1
  for attempt in $(seq 1 20); do
    if curl -sS --fail --max-time 3 "http://127.0.0.1:8765/reader/appearance" -o "$out" 2>/dev/null; then
      return 0
    fi
    sleep 0.5
  done
  return 1
}

if ! screen_ready reader-appearance; then
  echo "::error::reader-appearance never reported ready"
  fail=1
else
  count=$(python3 - <<'PY'
import re
text = open("MailVerdictKit/Sources/MailVerdictKit/Fixtures/AppearanceFixtureCorpus.swift").read()
print(len(re.findall(r'^\s*"name": ', text, re.M)))
PY
)
  echo "appearance fixtures: $count"
  previous=""
  for index in $(seq 1 "$count"); do
    row=""
    for attempt in $(seq 1 20); do
      row=$(current_row)
      [ -n "$row" ] && [ "$row" != "$previous" ] && break
      sleep 0.5
    done
    if [ -z "$row" ] || [ "$row" = "$previous" ]; then
      echo "::error::fixture $index never became the current page"
      fail=1
      break
    fi
    previous=$row
    sleep 1.5
    name=$(printf 'fixture-%02d' "$index")
    sim_screenshot "$udid" "artifacts/appearance/$name-a.png"
    if ! measure "artifacts/appearance/$name.json"; then
      echo "::error::$name: no measurement from /reader/appearance"
      fail=1
    fi
    switched=$(curl -sS --max-time 3 "http://127.0.0.1:8765/reader/scheme/toggle" 2>/dev/null)
    echo "$name: switch -> $switched"
    sleep 1
    sim_screenshot "$udid" "artifacts/appearance/$name-b.png"
    curl -sS --max-time 3 "http://127.0.0.1:8765/reader/scheme/toggle" > /dev/null 2>&1
    sleep 0.5
    [ "$index" -lt "$count" ] && curl -sS --max-time 3 "http://127.0.0.1:8765/reader/turn?direction=older" > /dev/null
  done
  python3 - <<'PY' || fail=1
import glob, json
problems = []
for path in sorted(glob.glob("artifacts/appearance/fixture-*.json")):
    report = json.load(open(path))
    if not report.get("lightDark"):
        problems.append(f"{path}: the engine does not support light-dark()")
    for body in report["bodies"]:
        if not body["adaptive"]:
            problems.append(f"{path}: {body['id']} is not drawn adaptive")
            continue
        print(f"{path}: flow={body['flow']} chars={body['chars']} belowLight={body['belowInLight']} "
              f"belowDark={body['belowInDark']} lost={body['lostInDark']} moved={body['boxesMoved']} "
              f"minDark={body['minDarkContrast']} host={body['hostBackground']}")
        if body["lostInDark"]:
            problems.append(f"{path}: {body['lostInDark']} characters readable as written fall below 3:1 in dark: {body['lost']}")
        if body["boxesMoved"]:
            problems.append(f"{path}: switching scheme moved {body['boxesMoved']} box edges")
        if not body["runsMatch"]:
            problems.append(f"{path}: different text runs visible in light and dark")
for p in problems:
    print("::error::" + p)
raise SystemExit(1 if problems else 0)
PY
fi
terminate_and_wait
