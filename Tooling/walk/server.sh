#!/usr/bin/env bash
# The server side of a walk, on a Linux runner: a seeded MailVerdict development stack, an sshd
# that only lets one key forward to its two ports, and a quick tunnel the phone job dials into.
#
#   server.sh start <mail-verdict checkout>   start the stack, sshd and the tunnel; test the tunnel
#   server.sh ready                           wait for the stack to finish seeding
#   server.sh admit <public key file>         let that key in
#   server.sh publish <dir>                   write what the phone job needs into <dir>: the tunnel,
#                                             the host key, the user, how to run server-ctl.sh
#   server.sh hold <job>                      wait for <job> of this run to finish
#   server.sh stop <dir>                      stop everything; the stack's log, tokens removed, into <dir>
#
# Nothing listens beyond loopback: the stack binds 127.0.0.1:18310 (the app) and :18311 (its
# sign-in issuer), sshd 127.0.0.1:2222, and the tunnel carries sshd alone. sshd takes public keys
# only, the phone job's (generated in that job, never leaving it) and this script's own for the
# self-test, and forwards to the stack's two ports and nowhere else. The stack prints throwaway
# tokens, so its output goes to a file, never to the public log.
set -o pipefail

STATE=${RUNNER_TEMP:?}/walk
SSH_DIR=$STATE/ssh
CLOUDFLARED=$STATE/cloudflared
APP_PORT=18310
ISSUER_PORT=18311
SSHD_PORT=2222
mkdir -p "$SSH_DIR"

# The stack's log without the lines carrying tokens.
redacted_log() { grep -v '^Token (' "$STATE/devstack.log" 2> /dev/null; }

stack_alive() { kill -0 "$(cat "$STATE/devstack.pid" 2> /dev/null)" 2> /dev/null; }

tunnel_ssh() {
  ssh -i "$1" -o BatchMode=yes -o ConnectTimeout=20 -o StrictHostKeyChecking=yes \
    -o UserKnownHostsFile="$SSH_DIR/known_hosts" -o HostKeyAlias=walk-server \
    -o ProxyCommand="$CLOUDFLARED access tcp --hostname $(cat "$STATE/tunnel-url")" \
    "$USER@walk-server" "${@:2}"
}

case "${1:-}" in
  start)
    checkout=${2:?usage: server.sh start <mail-verdict checkout>}
    # Unbuffered, or the line `ready` waits for sits in Python's buffer.
    cd "$checkout" || exit 1
    nohup python -u scripts/devstack.py --port "$APP_PORT" --issuer-port "$ISSUER_PORT" \
      > "$STATE/devstack.log" 2>&1 &
    echo $! > "$STATE/devstack.pid"
    cd - > /dev/null || exit 1
    echo "stack starting, pid $(cat "$STATE/devstack.pid")"

    ssh-keygen -q -t ed25519 -N '' -C walk-server -f "$SSH_DIR/host_key"
    ssh-keygen -q -t ed25519 -N '' -C walk-self-test -f "$SSH_DIR/self_test_key"
    cp "$SSH_DIR/self_test_key.pub" "$SSH_DIR/authorized_keys"
    chmod 600 "$SSH_DIR/authorized_keys"
    echo "walk-server $(cut -d' ' -f1,2 "$SSH_DIR/host_key.pub")" > "$SSH_DIR/known_hosts"
    cat > "$SSH_DIR/sshd_config" << EOF
ListenAddress 127.0.0.1
Port $SSHD_PORT
HostKey $SSH_DIR/host_key
PidFile $SSH_DIR/sshd.pid
AuthorizedKeysFile $SSH_DIR/authorized_keys
AllowUsers $USER
AuthenticationMethods publickey
PasswordAuthentication no
KbdInteractiveAuthentication no
UsePAM yes
StrictModes no
PermitRootLogin no
X11Forwarding no
AllowAgentForwarding no
AllowStreamLocalForwarding no
PermitTunnel no
GatewayPorts no
AllowTcpForwarding local
PermitOpen 127.0.0.1:$APP_PORT 127.0.0.1:$ISSUER_PORT
EOF
    # sshd refuses to start without its privilege separation directory, which only the
    # openssh-server package's own service creates.
    sudo mkdir -p /run/sshd
    [ -x /usr/sbin/sshd ] || sudo apt-get install -y -qq openssh-server > /dev/null
    /usr/sbin/sshd -t -f "$SSH_DIR/sshd_config" || exit 1
    /usr/sbin/sshd -f "$SSH_DIR/sshd_config" -E "$SSH_DIR/sshd.log" || exit 1
    echo "sshd listening on 127.0.0.1:$SSHD_PORT"

    curl -sSfL -o "$CLOUDFLARED" \
      "https://github.com/cloudflare/cloudflared/releases/download/${CLOUDFLARED_VERSION:?}/cloudflared-linux-amd64"
    chmod +x "$CLOUDFLARED"
    nohup "$CLOUDFLARED" tunnel --no-autoupdate --url "tcp://127.0.0.1:$SSHD_PORT" \
      > "$STATE/cloudflared.log" 2>&1 &
    echo $! > "$STATE/cloudflared.pid"
    for _ in $(seq 1 60); do
      url=$(grep -o 'https://[a-z0-9-]*\.trycloudflare\.com' "$STATE/cloudflared.log" | head -1)
      [ -n "$url" ] && break
      sleep 1
    done
    [ -n "$url" ] || { echo '::error::the quick tunnel never named its address'; cat "$STATE/cloudflared.log"; exit 1; }
    echo "$url" > "$STATE/tunnel-url"
    echo "tunnel: $url"

    # A quick tunnel's name takes a moment to resolve, and the TCP mode is the one Cloudflare's
    # documentation does not show; proving it here makes a failure the server job's, not a
    # mystery in the phone job.
    started=$SECONDS
    until tunnel_ssh "$SSH_DIR/self_test_key" true 2> "$STATE/self-test.err"; do
      if [ $((SECONDS - started)) -ge 180 ]; then
        echo '::error::ssh through the tunnel never answered'
        cat "$STATE/self-test.err" "$STATE/cloudflared.log"
        exit 1
      fi
      sleep 5
    done
    echo "ssh through the tunnel answered after $((SECONDS - started))s"
    ;;

  ready)
    started=$SECONDS
    until grep -q 'Ctrl-C, or a `kill` of this process' "$STATE/devstack.log" 2> /dev/null; do
      if ! stack_alive; then
        echo '::error::the development stack exited while starting'
        redacted_log | tail -60
        exit 1
      fi
      if [ $((SECONDS - started)) -ge 1200 ]; then
        echo '::error::the development stack was not ready within 20 minutes'
        redacted_log | tail -60
        exit 1
      fi
      sleep 5
    done
    redacted_log | sed -n '/^MailVerdict:/,/^Ctrl-C/p'
    curl -sSf "http://127.0.0.1:$APP_PORT/api/health" && echo
    ;;

  admit)
    key=${2:?usage: server.sh admit <public key file>}
    # One key, one line, ed25519: anything else is not what the phone job uploads.
    [ "$(wc -l < "$key")" -eq 1 ] && grep -q '^ssh-ed25519 ' "$key" \
      || { echo '::error::the phone key is not one ed25519 public key'; exit 1; }
    cat "$key" >> "$SSH_DIR/authorized_keys"
    echo "admitted $(ssh-keygen -l -f "$key")"
    ;;

  publish)
    out=${2:?usage: server.sh publish <dir>}
    mkdir -p "$out"
    cp "$STATE/tunnel-url" "$out/tunnel-url"
    cp "$SSH_DIR/known_hosts" "$out/known_hosts"
    echo "$USER" > "$out/user"
    # How the phone job runs `server-ctl.sh` here over the link.
    echo "$(cd "$(dirname "$0")" && pwd)/server-ctl.sh $STATE" > "$out/ctl"
    ;;

  hold)
    job=${2:?usage: server.sh hold <job>}
    while :; do
      status=$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/jobs" \
        --jq ".jobs[] | select(.name == \"$job\") | .status" 2> /dev/null | head -1)
      [ "$status" = completed ] && break
      stack_alive || { echo '::error::the development stack died during the walk'; redacted_log | tail -60; exit 1; }
      sleep 15
    done
    echo "$job finished; stopping"
    ;;

  stop)
    out=${2:?usage: server.sh stop <dir>}
    mkdir -p "$out"
    for name in cloudflared devstack; do
      pid=$(cat "$STATE/$name.pid" 2> /dev/null) && kill -TERM "$pid" 2> /dev/null
    done
    kill -TERM "$(cat "$SSH_DIR/sshd.pid" 2> /dev/null)" 2> /dev/null
    for _ in $(seq 1 60); do stack_alive || break; sleep 1; done
    redacted_log > "$out/devstack.log"
    cp "$SSH_DIR/sshd.log" "$out/sshd.log" 2> /dev/null
    cp "$STATE/cloudflared.log" "$out/cloudflared.log" 2> /dev/null
    ;;

  *)
    echo 'usage: server.sh start|ready|admit|publish|hold|stop' >&2
    exit 2
    ;;
esac
