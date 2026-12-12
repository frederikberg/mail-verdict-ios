# Probe: does the assistant chat make room for the keyboard, and give it back once it hides?
# Sourced at the end of Tooling/sim/sweep.sh (so $udid, $bundle and terminate_and_wait are in scope):
#   gh workflow run mac.yml --ref <branch> -f script=Tooling/probes/assistant-keyboard.sh -f only=none
# Opens the fixture chat with the composer focused, reads /assistant/state with the keyboard up,
# hides the keyboard through the bridge and reads it again; a screenshot of each state shows whether
# any transcript row is cut off or blank with the keyboard up.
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
up = json.load(open("artifacts/assistant-keyboard-up.json")).get("keyboardOverlap")
down = json.load(open("artifacts/assistant-keyboard-down.json")).get("keyboardOverlap")
print(f"room made for the keyboard: up={up} down={down}")
if up is None or down is None:
    raise SystemExit("::error::the chat never reported the room it makes for the keyboard")
if up < 100:
    raise SystemExit(f"::error::with the composer focused the chat made {up}pt of room: no software keyboard came up (a hardware keyboard connected?)")
if down > 0.5:
    raise SystemExit(f"::error::after the keyboard hid the chat still keeps {down}pt of room above the bottom")
PY
fi
terminate_and_wait
