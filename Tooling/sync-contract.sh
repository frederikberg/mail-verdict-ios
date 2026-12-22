#!/usr/bin/env bash
# Vendor mail-verdict's published API contract snapshot at a given commit.
#
# The only writer of Tests/MailVerdictKitTests/Fixtures/api-contract/{openapi.json,sse-events.json,
# sse-payloads.json,SYNCED_AT} and of Sources/MailVerdictKit/Fixtures/AppearanceFixtureCorpus.swift
# — never hand-edit those files. `SYNCED_AT` records the sha so a later drift check, or a person
# reading the tree, knows exactly what this was last checked against.
#
# The appearance fixtures are bodies the server adapted for light and dark (`appearance-fixtures.json`).
# They are written into the package as a debug-only Swift source, so a fixture-mode build of the
# app can draw them and the package tests can read them, while a release build carries none.
#
# Usage: Tooling/sync-contract.sh <mail-verdict-sha>

set -euo pipefail

if [ $# -ne 1 ]; then
    echo "usage: $0 <mail-verdict-sha>" >&2
    exit 1
fi

sha="$1"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
dest="$root/MailVerdictKit/Tests/MailVerdictKitTests/Fixtures/api-contract"
base_url="https://raw.githubusercontent.com/frederikberg/mail-verdict/$sha/docs/api-contract"

mkdir -p "$dest"

for name in openapi.json sse-events.json sse-payloads.json; do
    echo "fetching $name @ $sha"
    curl -fsSL "$base_url/$name" -o "$dest/$name"
done

echo "fetching appearance-fixtures.json @ $sha"
corpus="$root/MailVerdictKit/Sources/MailVerdictKit/Fixtures/AppearanceFixtureCorpus.swift"
fixtures="$(curl -fsSL "$base_url/appearance-fixtures.json")"
case "$fixtures" in
    *'"""#'* | *'\#'*) echo "appearance-fixtures.json contains a raw string's delimiter" >&2; exit 1 ;;
esac
{
    printf '%s\n' '// Written by Tooling/sync-contract.sh from mail-verdict'"'"'s docs/api-contract/appearance-fixtures.json.'
    printf '%s\n' '// Never hand-edit; run the script again.'
    printf '%s\n' '#if DEBUG' '' '    extension AppearanceFixtures {' '        static let json = #"""'
    printf '%s\n' "$fixtures" | sed 's/^/            /'
    printf '%s\n' '            """#' '    }' '' '#endif'
} > "$corpus"

echo "$sha" > "$dest/SYNCED_AT"

echo "vendored $dest against $sha"
