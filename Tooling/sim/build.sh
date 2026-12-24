#!/usr/bin/env bash
# Build the app for the simulator into build/dd, the full log in /tmp/build.log.
#
#   build.sh <Debug|Release> <none|adhoc>
#
# `none` builds unsigned, which is all a compile check or a fixture sweep needs. An unsigned
# build carries no entitlements, so the Keychain refuses it (`errSecMissingEntitlement`) and a
# real sign-in cannot be stored. `adhoc` signs to run locally with the entitlements embedded,
# the team's prefix resolving the access groups, the way Xcode builds for a simulator by default.
set -o pipefail
# shellcheck source=lib.sh
. "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"

configuration=${1:?usage: build.sh <Debug|Release> <none|adhoc>}
case "${2:?usage: build.sh <Debug|Release> <none|adhoc>}" in
  none) signing=(CODE_SIGNING_ALLOWED=NO) ;;
  adhoc)
    signing=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- "DEVELOPMENT_TEAM=$TEAM_ID"
      "AppIdentifierPrefix=$TEAM_ID." PROVISIONING_PROFILE_SPECIFIER=)
    ;;
  *) echo "unknown signing '$2'" >&2; exit 2 ;;
esac

xcodebuild -project "$PROJECT" -scheme "$SCHEME" \
  -destination 'generic/platform=iOS Simulator' \
  -configuration "$configuration" -derivedDataPath build/dd \
  COMPILATION_CACHE_ENABLE_CACHING=YES \
  "${signing[@]}" build 2>&1 | tee /tmp/build.log | tail -20
