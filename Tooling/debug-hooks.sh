#!/usr/bin/env bash
# Whether a built app carries the debug-only hooks: the debug bridge's routes, the walk's session
# routes and its credential file. Every one is behind `#if DEBUG`, so the archive that ships must
# have none, and a debug build must have all; the Walk workflow checks the second, which is what
# shows the first check can find them at all.
#
#   debug-hooks.sh absent <.ipa or .app>
#   debug-hooks.sh present <.app>
#
# The markers are string literals of 16 bytes or more: Swift keeps shorter ones inside the code,
# where `strings` does not see them.
set -o pipefail

MARKERS=(
  '/session/sign-in'
  'walk-credential.json'
  '/reminders/state'
  'only in a walk launch (-MVWalk)'
)

mode=${1:?usage: debug-hooks.sh absent|present <.ipa or .app>}
target=${2:?usage: debug-hooks.sh absent|present <.ipa or .app>}

if [ "${target##*.}" = ipa ]; then
  unpacked=$(mktemp -d)
  unzip -q "$target" -d "$unpacked" || exit 1
  target=$(find "$unpacked/Payload" -maxdepth 1 -name '*.app' | head -1)
fi
binary="$target/$(plutil -extract CFBundleExecutable raw "$target/Info.plist")"
[ -f "$binary" ] || { echo "::error::no executable in $target"; exit 1; }
# A debug build keeps the app's code in a debug dylib beside a small launcher executable.
binaries=("$binary")
for dylib in "$target"/*.debug.dylib; do [ -f "$dylib" ] && binaries+=("$dylib"); done

found=$(strings -a "${binaries[@]}" | grep -F -o -f <(printf '%s\n' "${MARKERS[@]}") | sort -u)
case "$mode" in
  absent)
    if [ -n "$found" ]; then
      echo "::error::the build carries debug-only hooks: $(echo "$found" | tr '\n' ' ')"
      exit 1
    fi
    echo "none of the ${#MARKERS[@]} debug-only markers is in $(basename "$binary")"
    ;;
  present)
    count=$(printf '%s\n' "$found" | grep -c .)
    if [ "$count" -ne "${#MARKERS[@]}" ]; then
      echo "::error::a debug build should carry all ${#MARKERS[@]} markers, found $count: $(echo "$found" | tr '\n' ' ')"
      exit 1
    fi
    echo "all ${#MARKERS[@]} debug-only markers are in the debug build"
    ;;
  *)
    echo 'usage: debug-hooks.sh absent|present <.ipa or .app>' >&2
    exit 2
    ;;
esac
