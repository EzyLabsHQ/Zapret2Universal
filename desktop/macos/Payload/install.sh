#!/bin/sh
# install.sh <payload-dir> <user-data-dir> : copy files to /Library/Zapret2Mac and start the service
set -eu
SOURCE=$1
DATA_ROOT=$2
. "$SOURCE/common.sh"
check_data_root "$DATA_ROOT"
. "$SOURCE/legacy.sh"
check_legacy "${3:-keep}"

/bin/launchctl bootout system/$LABEL >/dev/null 2>&1 || true
/bin/rm -f "$BASE/state"
/sbin/pfctl -a "$ANCHOR" -F all >/dev/null 2>&1 || true
/usr/bin/pkill -9 -x $ENGINE >/dev/null 2>&1 || true
# undo the TCP connect-timeout tweak of older versions
if [ -s "$KEEPINIT_FILE" ]; then
    KEEPINIT=$(/bin/cat "$KEEPINIT_FILE" 2>/dev/null || true)
    case "$KEEPINIT" in *[!0-9]*|'') ;; *) /usr/sbin/sysctl -w "net.inet.tcp.keepinit=$KEEPINIT" >/dev/null 2>&1 || true ;; esac
    /bin/rm -f "$KEEPINIT_FILE"
fi
/bin/mkdir -p "$BASE"
/usr/bin/rsync -a --delete --exclude engine.log --exclude zapret.log --exclude state "$SOURCE/" "$BASE/"
/usr/bin/touch "$BASE/ipset-any.txt"
/usr/sbin/chown -R root:wheel "$BASE"
/bin/chmod 755 "$BASE"/*.sh "$BASE/bin/$ENGINE"
/usr/bin/sed "s|@DATA_ROOT@|$DATA_ROOT|g" "$BASE/service.plist.in" > "$PLIST"
/usr/sbin/chown root:wheel "$PLIST"
/bin/chmod 644 "$PLIST"
/bin/launchctl enable system/$LABEL
I=0
while ! /bin/launchctl bootstrap system "$PLIST" 2>/dev/null; do
    I=$((I + 1))
    if [ "$I" -gt 10 ]; then /bin/sh "$BASE/stop.sh"; echo 'launchd refused the service' >&2; exit 1; fi
    sleep 0.5
done
/bin/launchctl kickstart -k system/$LABEL

I=0
while ! /sbin/pfctl -a "$ANCHOR" -s rules 2>/dev/null | /usr/bin/grep -q route-to && ! /usr/bin/grep -qx paused "$BASE/state" 2>/dev/null; do
    I=$((I + 1))
    if [ "$I" -gt 150 ]; then
        /bin/sh "$BASE/stop.sh"
        echo 'zapret2 did not start' >&2
        /usr/bin/tail -30 "$BASE/engine.log" >&2 2>/dev/null || true
        /usr/bin/tail -10 "$BASE/zapret.log" >&2 2>/dev/null || true
        exit 1
    fi
    sleep 0.1
done
