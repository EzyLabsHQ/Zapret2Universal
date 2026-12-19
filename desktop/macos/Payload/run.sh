#!/bin/sh
# run.sh <user-data-dir> : started by launchd as root. Starts nfqws2, sends traffic to it through pf.
set -eu
DATA_ROOT=$1
DIR=$(/usr/bin/dirname "$0")
. "$DIR/common.sh"
check_data_root "$DATA_ROOT"
# files in the user's folder are read with the user's own rights, never as root
OWNER_UID=$(/usr/bin/stat -f %u "$DATA_ROOT" 2>/dev/null || echo 0)
case "$OWNER_UID" in ''|0|*[!0-9]*) echo 'bad owner of user data path' >&2; exit 1 ;; esac
read_user() { /usr/bin/sudo -n -u "#$OWNER_UID" /bin/cat -- "$1" 2>/dev/null; }
# small state files: read directly (values are validated/normalized before use, never copied out)
read_state() { [ -f "$1" ] && /usr/bin/head -c 64 "$1" 2>/dev/null | /usr/bin/tr -d '[:space:]'; }
lists_sig() { /usr/bin/stat -f '%N %m %z' "$DATA_ROOT"/lists/*.txt 2>/dev/null | /sbin/md5 -q; }
ENGINE_PID=
WATCHDOG_PID=

clear_intercept() {
    /sbin/pfctl -a "$ANCHOR" -F all >/dev/null 2>&1 || true
}

cleanup() {
    trap - EXIT INT TERM HUP
    clear_intercept
    hosts_clear
    if [ -n "$WATCHDOG_PID" ]; then kill "$WATCHDOG_PID" >/dev/null 2>&1 || true; fi
    if [ -n "$ENGINE_PID" ]; then kill "$ENGINE_PID" >/dev/null 2>&1 || true; fi
    if [ -n "$WATCHDOG_PID" ]; then wait "$WATCHDOG_PID" >/dev/null 2>&1 || true; fi
    if [ -n "$ENGINE_PID" ]; then wait "$ENGINE_PID" >/dev/null 2>&1 || true; fi
    release_pf_token
    state stopped
}

log() { echo "$(/bin/date '+%F %T') $*"; }
state() { echo "$1" > "$BASE/state" 2>/dev/null || true; }

trap cleanup EXIT INT TERM HUP
clear_intercept
hosts_clear
/usr/bin/pkill -9 -x $ENGINE >/dev/null 2>&1 || true

# --- network: real interface + router MAC (packets are written straight to the wire)
# While a full VPN (or no network) is active, zapret steps aside and waits: no rules, no engine.
WAITED=0
while :; do
    PHYSICAL_IFACE=$(/sbin/route -n get default 2>/dev/null | /usr/bin/awk '/interface:/{print $2; exit}')
    GATEWAY=$(/sbin/route -n get default 2>/dev/null | /usr/bin/awk '/gateway:/{print $2; exit}')
    case "$PHYSICAL_IFACE" in
        en*) [ -n "$GATEWAY" ] && break ;;
    esac
    if [ "$WAITED" = 0 ]; then
        log "paused: default route via ${PHYSICAL_IFACE:-none} (VPN or no network)"
        state paused
        WAITED=1
    fi
    sleep 3
done
[ "$WAITED" = 1 ] && log "resumed: network via $PHYSICAL_IFACE"
/sbin/ping -c 1 -t 1 "$GATEWAY" >/dev/null 2>&1 || true
GATEWAY_MAC=$(/usr/sbin/arp -n "$GATEWAY" | /usr/bin/awk '/ at /{print $4; exit}')
case "$GATEWAY_MAC" in
    *:*:*:*:*:*) ;;
    *) log "router MAC not found for $GATEWAY"; sleep 3; exit 1 ;;
esac

# --- strategy
STRATEGY=$(read_state "$DATA_ROOT/selected-strategy" || true)
valid_strategy "$STRATEGY" || STRATEGY=general
LINE=$(/usr/bin/awk -F '\t' -v id="$STRATEGY" '$1==id{print; exit}' "$BASE/strategies.tsv")
TCP_PORTS=$(printf '%s' "$LINE" | /usr/bin/awk -F '\t' '{print $3}' | /usr/bin/tr '-' ':')
UDP_PORTS=$(printf '%s' "$LINE" | /usr/bin/awk -F '\t' '{print $4}' | /usr/bin/tr '-' ':')
[ -n "$TCP_PORTS" ] || TCP_PORTS=80,443
[ -n "$UDP_PORTS" ] || UDP_PORTS=443

# --- lists: user copy -> root-owned runtime copy
RUNTIME_LISTS="$BASE/lists"
/bin/rm -rf "$RUNTIME_LISTS"
/bin/mkdir -p "$RUNTIME_LISTS"
LISTS_SIG=$(lists_sig)
for NAME in list-general.txt list-general-user.txt list-google.txt list-exclude.txt list-exclude-user.txt ipset-exclude.txt ipset-exclude-user.txt; do
    read_user "$DATA_ROOT/lists/$NAME" > "$RUNTIME_LISTS/$NAME" || : > "$RUNTIME_LISTS/$NAME"
done
IPSET_MODE=$(read_state "$DATA_ROOT/ipset-mode" || true)
case "$IPSET_MODE" in
    loaded) read_user "$DATA_ROOT/lists/ipset-all.txt" > "$RUNTIME_LISTS/ipset-all.txt" && [ -s "$RUNTIME_LISTS/ipset-all.txt" ] \
                || /bin/cp "$BASE/default-lists/ipset-all.txt" "$RUNTIME_LISTS/ipset-all.txt" ;;
    any) /bin/cp "$BASE/ipset-any.txt" "$RUNTIME_LISTS/ipset-all.txt"; IPSET_MODE=any ;;
    *) /bin/cp "$BASE/ipset-none.txt" "$RUNTIME_LISTS/ipset-all.txt"; IPSET_MODE=none ;;
esac
/bin/chmod 644 "$RUNTIME_LISTS"/*
# addresses never sent through zapret: defaults + user's own (VPN / proxy / DNS servers)
BYPASS="$RUNTIME_LISTS/bypass.txt"
{
    /usr/bin/grep -v '^[[:space:]]*#' "$BASE/bypass-default.txt"
    if :; then
        read_user "$DATA_ROOT/lists/bypass-user.txt" | /usr/bin/sed -e 's/#.*//' -e 's/[[:space:]]//g' | /usr/bin/grep -E '^[A-Za-z0-9.:/-]+$' | while read -r ITEM; do
            case "$ITEM" in
                *[a-zA-Z]*[a-zA-Z]*.*[a-zA-Z]) # domain name -> its current IPv4 addresses
                    /usr/bin/dig +short +time=2 +tries=1 A "$ITEM" 2>/dev/null | /usr/bin/grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' || true ;;
                *) printf '%s\n' "$ITEM" | /usr/bin/grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(/[0-9]+)?$' || true ;;
            esac
        done
    fi
} | /usr/bin/grep -v '^$' | /usr/bin/sort -u > "$BYPASS"

CONF=/var/run/zapret2mac.conf
{
    echo "--intercept=1"
    echo "--port=1"   # BSD build asks for a divert port; unused on macOS (utun is used instead)
    /usr/bin/sed -e "s|@BASE@|$BASE|g" -e "s|@LISTS@|$RUNTIME_LISTS|g" "$BASE/strategies/$STRATEGY.conf"
} > "$CONF"

# --- engine
log "start: strategy=$STRATEGY ipset=${IPSET_MODE:-none} iface=$PHYSICAL_IFACE gw=$GATEWAY tcp=$TCP_PORTS udp=$UDP_PORTS"
: > "$BASE/engine.log"
cd "$BASE/bin"
export EXEDIR="$BASE"
export ZAPRET_IFACE="$PHYSICAL_IFACE"
export ZAPRET_GATEWAY_MAC="$GATEWAY_MAC"
export ZAPRET_UTUN_UNIT=$UTUN_UNIT
"$BASE/bin/$ENGINE" @"$CONF" >>"$BASE/engine.log" 2>&1 &
ENGINE_PID=$!

I=0
while ! /sbin/ifconfig $UTUN_IF >/dev/null 2>&1; do
    I=$((I + 1))
    if ! kill -0 "$ENGINE_PID" 2>/dev/null || [ "$I" -gt 100 ]; then log "engine failed, see engine.log"; exit 1; fi
    sleep 0.1
done
/sbin/ifconfig $UTUN_IF 10.77.80.1 10.77.80.2 netmask 255.255.255.255 up
"$BASE/watchdog.sh" $$ "$ENGINE_PID" &
WATCHDOG_PID=$!

if /sbin/pfctl -s info 2>/dev/null | /usr/bin/grep -q '^Status: Disabled'; then
    TOKEN=$(/sbin/pfctl -E 2>&1 | /usr/bin/awk '/Token :/ { print $3 }')
    if [ -n "$TOKEN" ]; then /bin/echo "$TOKEN" >"$TOKEN_FILE"; fi
fi

# Only web traffic of normal users (not root = not the engine itself), only on the real
# network card (VPN tunnels and localhost are never touched), never to bypass addresses.
printf '%s\n' \
  "table <z2bypass> persist file \"$BYPASS\"" \
  "pass out quick on $PHYSICAL_IFACE route-to ($UTUN_IF 10.77.80.2) inet proto tcp from any to ! <z2bypass> port {$TCP_PORTS} user { >root } no state" \
  "pass out quick on $PHYSICAL_IFACE route-to ($UTUN_IF 10.77.80.2) inet proto udp from any to ! <z2bypass> port {$UDP_PORTS} user { >root } no state" \
  | /sbin/pfctl -a "$ANCHOR" -f - 2>&1 | /usr/bin/grep -v -e ALTQ -e 'flushing of rules' -e 'main ruleset' -e 'pf.conf' -e '^$' || true
if ! /sbin/pfctl -a "$ANCHOR" -s rules 2>/dev/null | /usr/bin/grep -q route-to; then log "firewall rules not loaded"; exit 1; fi
# thumbnails: point blocked image hosts to a working YouTube address (see common.sh)
YT_IP=$(youtube_ip)
if [ -n "$YT_IP" ]; then hosts_set "$YT_IP"; log "thumbnails via $YT_IP"; else log "thumbnails: www.youtube.com not resolved"; fi
log "running ($(/usr/bin/wc -l < "$BYPASS" | /usr/bin/tr -d ' ') bypass entries)"
echo "$STRATEGY" > "$BASE/active-strategy"
state running

# restart when the network changes (other Wi-Fi, cable, router)
TICK=0
while kill -0 "$ENGINE_PID" 2>/dev/null; do
    sleep 2
    # every 10 minutes: refresh the thumbnail address (Google rotates its front ends)
    TICK=$((TICK + 1))
    if [ "$TICK" -ge 300 ]; then
        TICK=0
        NEW_YT_IP=$(youtube_ip)
        if [ -n "$NEW_YT_IP" ] && ! /usr/bin/grep -q "^$NEW_YT_IP i.ytimg.com\$" "$HOSTS"; then
            hosts_set "$NEW_YT_IP"; log "thumbnails via $NEW_YT_IP"
        fi
    fi
    CURRENT_IFACE=$(/sbin/route -n get default 2>/dev/null | /usr/bin/awk '/interface:/{print $2; exit}')
    CURRENT_GATEWAY=$(/sbin/route -n get default 2>/dev/null | /usr/bin/awk '/gateway:/{print $2; exit}')
    if [ "$CURRENT_IFACE" != "$PHYSICAL_IFACE" ] || [ "$CURRENT_GATEWAY" != "$GATEWAY" ]; then log "network changed"; exit 1; fi
    # new strategy / IPSet mode chosen in the menu: restart with it (no password needed)
    NOW_STRATEGY=$(read_state "$DATA_ROOT/selected-strategy" || true)
    NOW_IPSET=$(read_state "$DATA_ROOT/ipset-mode" || true)
    case "$NOW_IPSET" in loaded|any) ;; *) NOW_IPSET=none ;; esac
    if [ "$NOW_STRATEGY" != "$STRATEGY" ] && valid_strategy "$NOW_STRATEGY"; then log "strategy changed to $NOW_STRATEGY"; exit 1; fi
    if [ "$NOW_IPSET" != "$IPSET_MODE" ]; then log "ipset changed to $NOW_IPSET"; exit 1; fi
    # lists edited by the user: reload
    if [ "$(lists_sig)" != "$LISTS_SIG" ]; then log "lists changed"; exit 1; fi
done
log "engine exited"
exit 1
