#!/usr/bin/env bash
# Tests for the SMTP readiness probe: the probe script against fake servers,
# and what the chart renders for it. Needs bash, python3, nc and helm.
# Run from anywhere: tests/smtp-readiness.sh
set -u
repo=$(cd "$(dirname "$0")/.." && pwd)
probe="$repo/usr/local/bin/smtp-health.sh"
chart="$repo/charts/postfix"
work=$(mktemp -d)
export TMPDIR="$work"
server_pid=""
fails=0

cleanup() {
  [ -n "$server_pid" ] && kill "$server_pid" 2>/dev/null
  rm -rf "$work"
}
trap cleanup EXIT

ok() { echo "ok   - $1"; }
fail() { echo "FAIL - $1"; fails=$((fails + 1)); }
check() { # check <name> <want> <got>
  if [ "$2" = "$3" ]; then ok "$1"; else fail "$1: want '$2', got '$3'"; fi
}

# --- fake SMTP server -------------------------------------------------------
# Takes one connection. Waits half a second first, so a client that talks
# before the greeting is caught, then sends the greeting for the mode and
# records what the client sent before and after it.
cat > "$work/server.py" <<'EOF'
import socket, sys, time
mode, portfile, logfile = sys.argv[1:4]
greeting = {
    "ok": b"220 mx.example.org ESMTP Postfix\r\n",
    "slow": b"220 mx.example.org ESMTP Postfix\r\n",
    "multiline": b"220-mx.example.org ESMTP Postfix\r\n220 ready\r\n",
    "busy": b"421 4.3.2 No system resources\r\n",
    "silent": None,
}[mode]
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 0))
s.listen(1)
with open(portfile, "w") as f:
    f.write(str(s.getsockname()[1]))
c, _ = s.accept()
before = after = b""
c.settimeout(0.5)
try:
    before = c.recv(100)
except socket.timeout:
    pass
if greeting is None:
    time.sleep(30)
else:
    if mode == "slow":
        time.sleep(1.5)
    c.sendall(greeting)
    c.settimeout(3)
    try:
        after = c.recv(100)
    except socket.timeout:
        pass
with open(logfile, "w") as f:
    f.write("before=%r after=%r\n" % (before, after))
c.close()
EOF

start_server() { # start_server <mode>; sets $port
  rm -f "$work/port" "$work/log"
  python3 "$work/server.py" "$1" "$work/port" "$work/log" &
  server_pid=$!
  for _ in $(seq 50); do [ -s "$work/port" ] && break; sleep 0.1; done
  port=$(cat "$work/port")
}

stop_server() {
  for _ in $(seq 40); do [ -s "$work/log" ] && break; sleep 0.1; done
  kill "$server_pid" 2>/dev/null
  wait "$server_pid" 2>/dev/null
  server_pid=""
}

run_probe() { # run_probe <port> <timeout>; sets $rc and $elapsed
  local start=$SECONDS
  "$probe" "$1" "$2" >/dev/null 2>&1
  rc=$?
  elapsed=$((SECONDS - start))
}

# --- the probe script -------------------------------------------------------
start_server ok
run_probe "$port" 3
stop_server
check "a 220 greeting is healthy" 0 "$rc"
check "the probe waits for the greeting, then sends QUIT" \
  "before=b'' after=b'QUIT\r\n'" "$(cat "$work/log")"

start_server multiline
run_probe "$port" 3
stop_server
check "a multi-line 220 greeting is healthy" 0 "$rc"
check "QUIT is sent only after the last greeting line" \
  "before=b'' after=b'QUIT\r\n'" "$(cat "$work/log")"

start_server slow
run_probe "$port" 4
stop_server
check "a greeting that takes 2 seconds is healthy with a 4 second timeout" 0 "$rc"

start_server busy
run_probe "$port" 3
stop_server
check "421 4.3.2 No system resources is unhealthy" 1 "$rc"

start_server silent
run_probe "$port" 2
stop_server
check "a server that never greets is unhealthy" 1 "$rc"
if [ "$elapsed" -ge 2 ] && [ "$elapsed" -le 3 ]; then ok "a silent server fails when the timeout is up"
else fail "a silent server fails when the timeout is up: took ${elapsed}s for timeout 2"; fi
check "no nc process is left talking to a silent server" "" \
  "$(pgrep -f "nc 127.0.0.1 $port")"

start_server ok
stop_server # the port is now closed
run_probe "$port" 2
check "a refused connection is unhealthy" 1 "$rc"

check "no temporary files are left behind" "" "$(ls "$work" | grep smtp-health)"

# --- the chart --------------------------------------------------------------
probe_command() { # probe_command <readinessProbe|livenessProbe> <helm args...>
  local which=$1
  shift
  helm template postfix "$chart" "$@" 2>&1 |
    awk -v start="$which:" '
      $1 == start { on = 1; next }
      on && $1 == "initialDelaySeconds:" { exit }
      on && $1 == "-" { gsub(/"/, "", $2); printf "%s%s", sep, $2; sep = " " }'
}

for kind in statefulSet deployment; do
  t="--set postfix.deploymentType=$kind"
  check "$kind: readiness stays 'postfix health' by default" \
    "postfix health" "$(probe_command readinessProbe $t)"
  check "$kind: probes.readiness.smtp runs the SMTP probe on port 25" \
    "/usr/local/bin/smtp-health.sh 25 3" \
    "$(probe_command readinessProbe $t --set probes.readiness.smtp=true)"
  check "$kind: the probe finishes before the kubelet's timeoutSeconds" \
    "/usr/local/bin/smtp-health.sh 25 8" \
    "$(probe_command readinessProbe $t --set probes.readiness.smtp=true \
      --set probes.readiness.timeoutSeconds=10)"
  check "$kind: liveness stays 'postfix health' with the SMTP probe on" \
    "postfix health" \
    "$(probe_command livenessProbe $t --set probes.readiness.smtp=true)"
done

if out=$(helm template postfix "$chart" --set probes.readiness.smtp=true \
  --set postfix.proxy_protocol_inbound=true 2>&1); then
  fail "the SMTP probe with proxy_protocol_inbound is refused: it rendered"
else
  case "$out" in
    *proxy_protocol_inbound*) ok "the SMTP probe with proxy_protocol_inbound is refused" ;;
    *) fail "the SMTP probe with proxy_protocol_inbound is refused: wrong error: $out" ;;
  esac
fi

if [ -x "$probe" ]; then ok "the image ships the probe script the chart runs"
else fail "the image ships the probe script the chart runs: $probe is missing or not executable"; fi

echo
if [ "$fails" -eq 0 ]; then echo "all passed"; else echo "$fails failed"; exit 1; fi
