#!/bin/sh
# watchdog.sh <supervisor-pid> <engine-pid> : remove the firewall rule as soon as either dies,
# so traffic never goes into a dead tunnel
SUPERVISOR_PID=$1
ENGINE_PID=$2
DIR=$(/usr/bin/dirname "$0")
. "$DIR/common.sh"
while kill -0 "$SUPERVISOR_PID" 2>/dev/null && kill -0 "$ENGINE_PID" 2>/dev/null; do
    sleep 0.2
done
/sbin/pfctl -a "$ANCHOR" -F all >/dev/null 2>&1 || true
kill "$ENGINE_PID" >/dev/null 2>&1 || true
release_pf_token
