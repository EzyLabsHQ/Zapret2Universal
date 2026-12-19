#!/bin/sh
# stop.sh : stop the service and undo all system changes
DIR=$(/usr/bin/dirname "$0")
. "$DIR/common.sh"
/bin/launchctl disable system/$LABEL >/dev/null 2>&1 || true
/bin/launchctl bootout system/$LABEL >/dev/null 2>&1 || true
/sbin/pfctl -a "$ANCHOR" -F all >/dev/null 2>&1 || true
/usr/bin/pkill -9 -x $ENGINE >/dev/null 2>&1 || true
release_pf_token
hosts_clear
echo stopped > "$BASE/state" 2>/dev/null || true
if [ -s "$KEEPINIT_FILE" ]; then
    KEEPINIT=$(/bin/cat "$KEEPINIT_FILE" 2>/dev/null || true)
    case "$KEEPINIT" in
        *[!0-9]*|'') ;;
        *) /usr/sbin/sysctl -w "net.inet.tcp.keepinit=$KEEPINIT" >/dev/null 2>&1 || true ;;
    esac
    /bin/rm -f "$KEEPINIT_FILE"
fi
exit 0
