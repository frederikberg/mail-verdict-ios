# Probe: does the assistant chat make room for the keyboard, and give it back once it hides?
# Sourced at the end of Tooling/sim/sweep.sh (so $udid, $bundle and terminate_and_wait are in scope):
#   gh workflow run mac.yml --ref <branch> -f script=Tooling/probes/assistant-keyboard.sh -f only=none
# Opens the fixture chat with the composer focused, reads /assistant/state with the keyboard up,
# hides the keyboard through the bridge and reads it again. Fails when the line under the title
# starts above the navigation bar's bottom in either state, or the room is wrong; a screenshot of
# each state shows whether any transcript row is cut off or blank with the keyboard up.
xcrun simctl launch "$udid" "$bundle" -MVFixtureMode YES -MVFixtureScreen assistant-chat-keyboard > /dev/null

reached=0
for attempt in $(seq 1 15); do
  current=$(curl -sS --max-time 3 "http://127.0.0.1:8765/screen/current" 2>/dev/null \
    | python3 -c "import json,sys; print(json.load(sys.stdin).get('id') or '')" 2>/dev/null || echo "")
  [ "$current" = "assistant-chat-keyboard" ] && { reached=1; break; }
  sleep 2
done
if [ "$reached" -ne 1 ]; then
  echo "::error::assistant-chat-keyboard never reported ready"
  fail=1
else
  sleep 1
  curl -sS --max-time 3 "http://127.0.0.1:8765/assistant/state" -o artifacts/assistant-keyboard-up.json
  sim_screenshot "$udid" artifacts/screen-assistant-keyboard-up.png
  curl -sS --max-time 3 -X POST "http://127.0.0.1:8765/assistant/keyboard/hide" > /dev/null
  sleep 2
  curl -sS --max-time 3 "http://127.0.0.1:8765/assistant/state" -o artifacts/assistant-keyboard-down.json
  sim_screenshot "$udid" artifacts/screen-assistant-keyboard-down.png
  python3 - <<'PY' || fail=1
import json
problems = []
for state in ("up", "down"):
    snap = json.load(open(f"artifacts/assistant-keyboard-{state}.json"))
    ask, bar = snap.get("askLine"), snap.get("navigationBar")
    print(f"keyboard {state}: room={snap.get('keyboardOverlap')} askLine={ask} navigationBar={bar} "
          f"window={snap.get('window')} safeTop={snap.get('windowSafeAreaTop')} "
          f"safeBottom={snap.get('windowSafeAreaBottom')} windows={snap.get('windowCount')}")
    if ask is None or bar is None:
        problems.append(f"keyboard {state}: the line under the title or the navigation bar was not found")
    elif ask["minY"] < bar["maxY"] - 1:
        problems.append(f"keyboard {state}: the line under the title starts at {ask['minY']}, "
                        f"{bar['maxY'] - ask['minY']:.1f}pt above the navigation bar's bottom ({bar['maxY']})")
up = json.load(open("artifacts/assistant-keyboard-up.json")).get("keyboardOverlap")
down = json.load(open("artifacts/assistant-keyboard-down.json")).get("keyboardOverlap")
if up is None or down is None:
    print("::warning::this build does not report the room it makes for the keyboard")
else:
    if up < 100:
        problems.append(f"with the composer focused the chat made {up}pt of room: no software keyboard came up")
    if down > 0.5:
        problems.append(f"after the keyboard hid the chat still keeps {down}pt of room above the bottom")
for problem in problems:
    print(f"::error::{problem}")
if problems:
    raise SystemExit(1)
PY
fi
terminate_and_wait
