#!/usr/bin/env bash
# What a walk step asks of the server runner beyond the app's API, run there over the walk's link
# (`lib.sh`'s `srv`).
#
#   server-ctl.sh <state dir> mailpit-subjects   the subjects of the mail the stack sent, newest first
set -o pipefail

state=${1:?usage: server-ctl.sh <state dir> <verb>}
mailpit=$(sed -n 's/^Mailpit: *\(http[^ ]*\).*/\1/p' "$state/devstack.log" | head -1)

case "${2:-}" in
  mailpit-subjects)
    [ -n "$mailpit" ] || { echo 'no Mailpit address in the stack log' >&2; exit 1; }
    curl -sS --max-time 10 "$mailpit/api/v1/messages?limit=50" | jq -r '.messages[].Subject'
    ;;
  *)
    echo 'usage: server-ctl.sh <state dir> mailpit-subjects' >&2
    exit 2
    ;;
esac
