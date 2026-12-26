#!/bin/sh
# Readiness check: connect to an SMTP port on localhost and require a 220
# greeting. Exits 0 when the server greets with 220, 1 for anything else: a
# 4xx/5xx greeting (421 4.3.2 from postscreen), no greeting before the
# timeout, or a refused connection.
#
# It speaks plain SMTP, so it fails on a port that expects a PROXY protocol
# header. QUIT is sent only after the greeting: Postfix drops clients that
# talk first.
#
# Usage: smtp-health.sh [port] [timeout-seconds]
# The timeout is how long to wait for each greeting line. After a good
# greeting the script waits up to one more second for the answer to QUIT.
port="${1:-25}"
timeout="${2:-3}"

dir=$(mktemp -d "${TMPDIR:-/tmp}/smtp-health.XXXXXX") || exit 1
nc_pid=""
trap 'if [ -n "$nc_pid" ]; then kill "$nc_pid" 2>/dev/null; fi; rm -rf "$dir"' EXIT
mkfifo "$dir/in" "$dir/out" || exit 1

# nc sends what is written to "in" and writes what the server says to "out".
# It runs in the background so it can be stopped when the check is over:
# neither nc -w nor BusyBox's timeout applet ends it at a set time.
nc 127.0.0.1 "$port" <"$dir/in" >"$dir/out" 2>/dev/null &
nc_pid=$!
# Open the fifos in the order the background shell does, or both sides block.
exec 3>"$dir/in" 4<"$dir/out"

rc=1
while IFS= read -r -t "$timeout" line <&4; do
  case "$line" in
    "220 "*)
      rc=0
      printf 'QUIT\r\n' >&3
      # let the server answer and close before nc is stopped, so it logs a
      # clean disconnect instead of a lost connection
      IFS= read -r -t 1 line <&4
      break
      ;;
    "220-"*) ;;
    *) break ;;
  esac
done
exit "$rc"
