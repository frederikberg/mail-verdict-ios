#!/usr/bin/env bash
# The phone side of a walk's link: forward the server's two ports to this Mac's loopback through
# the server job's quick tunnel, so the simulator reaches the app at 127.0.0.1:18310 and its
# sign-in issuer at 127.0.0.1:18311, the addresses the server itself knows them by.
#
#   connect.sh <key> <rendezvous dir>   download cloudflared, open the forward, check it carries
#   connect.sh down                     close the forward (the walk's "server unreachable")
#   connect.sh up                       open it again
#
# The rendezvous dir is what the server job published (`server.sh publish`). Bash 3.2.
set -o pipefail

STATE=${RUNNER_TEMP:?}/walk
CLOUDFLARED=$STATE/cloudflared
mkdir -p "$STATE"

open_forward() {
  ssh -i "$STATE/key" -f -N -o BatchMode=yes -o ConnectTimeout=20 -o ExitOnForwardFailure=yes \
    -o ServerAliveInterval=15 -o ServerAliveCountMax=4 -o StrictHostKeyChecking=yes \
    -o UserKnownHostsFile="$STATE/known_hosts" -o HostKeyAlias=walk-server \
    -o ProxyCommand="$CLOUDFLARED access tcp --hostname $(cat "$STATE/tunnel-url")" \
    -o ControlMaster=yes -o ControlPath="$STATE/link.sock" \
    -L 18310:127.0.0.1:18310 -L 18311:127.0.0.1:18311 \
    "$(cat "$STATE/user")@walk-server"
}

case "${1:-}" in
  down)
    ssh -o ControlPath="$STATE/link.sock" -O exit walk-server 2> /dev/null
    ;;
  up)
    open_forward
    ;;
  *)
    key=${1:?usage: connect.sh <key> <rendezvous dir> | down | up}
    dir=${2:?usage: connect.sh <key> <rendezvous dir> | down | up}
    cp "$key" "$STATE/key"
    chmod 600 "$STATE/key"
    cp "$dir/tunnel-url" "$dir/known_hosts" "$dir/user" "$dir/ctl" "$STATE/"
    curl -sSfL -o "$STATE/cloudflared.tgz" \
      "https://github.com/cloudflare/cloudflared/releases/download/${CLOUDFLARED_VERSION:?}/cloudflared-darwin-arm64.tgz"
    tar -xzf "$STATE/cloudflared.tgz" -C "$STATE"
    chmod +x "$CLOUDFLARED"
    started=$SECONDS
    until open_forward 2> "$STATE/connect.err"; do
      if [ $((SECONDS - started)) -ge 180 ]; then
        echo '::error::could not open the forward through the tunnel'
        cat "$STATE/connect.err"
        exit 1
      fi
      sleep 5
    done
    echo "forward open after $((SECONDS - started))s"
    curl -sSf --max-time 10 http://127.0.0.1:18310/api/health || { echo '::error::the app does not answer through the forward'; exit 1; }
    echo
    curl -sSf --max-time 10 http://127.0.0.1:18311/.well-known/openid-configuration > /dev/null \
      || { echo '::error::the issuer does not answer through the forward'; exit 1; }
    echo 'app and issuer answer through the forward'
    ;;
esac
