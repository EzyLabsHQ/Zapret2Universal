#!/bin/sh
set -eu

NEW_APP=$1
TARGET_APP=$2
APP_PID=$3
WORK_ROOT=$4
WAS_RUNNING=$5
DATA_ROOT=$6
USER_UID=$7
USER_GID=$8

case "$NEW_APP:$TARGET_APP:$WORK_ROOT:$DATA_ROOT" in
    "$WORK_ROOT"/extracted/Zapret2Universal.app:*.app:*/Zapret2Mac-Update-*:/Users/*/'Library/Application Support/Zapret2Mac') ;;
    *) exit 1 ;;
esac
case "$APP_PID:$USER_UID:$USER_GID" in
    *[!0-9:]*) exit 1 ;;
esac
case "$WAS_RUNNING" in
    0|1) ;;
    *) exit 1 ;;
esac

[ -d "$NEW_APP" ]
[ -d "$TARGET_APP" ]
[ -f "$NEW_APP/Contents/Info.plist" ]
[ -x "$NEW_APP/Contents/MacOS/Zapret2Mac" ]

I=0
while /bin/kill -0 "$APP_PID" >/dev/null 2>&1; do
    I=$((I + 1))
    [ "$I" -le 300 ] || exit 1
    /bin/sleep 0.1
done

PARENT=$(/usr/bin/dirname "$TARGET_APP")
BACKUP="$PARENT/.Zapret2Mac.app.update-$$"
OWNER=$(/usr/bin/stat -f %u "$TARGET_APP")
GROUP=$(/usr/bin/stat -f %g "$TARGET_APP")
ERROR_FILE="$DATA_ROOT/update-error"

# `lipo -verify_arch` is broken on macOS 27: check the list of CPU types instead
has_both_archs() {
    A=" $(/usr/bin/lipo -archs "$1" 2>/dev/null) "
    case "$A" in *" x86_64 "*) ;; *) return 1 ;; esac
    case "$A" in *" arm64 "*) ;; *) return 1 ;; esac
}

reopen() {
    /bin/launchctl asuser "$USER_UID" /usr/bin/sudo -u "#$USER_UID" -H /usr/bin/open "$TARGET_APP"
}

/bin/mv "$TARGET_APP" "$BACKUP"
if ! /usr/bin/ditto "$NEW_APP" "$TARGET_APP"; then
    /bin/rm -rf "$TARGET_APP"
    /bin/mv "$BACKUP" "$TARGET_APP"
    reopen
    exit 1
fi
/usr/sbin/chown -R "$OWNER:$GROUP" "$TARGET_APP"
if ! /usr/bin/codesign --verify --deep --strict "$TARGET_APP" || ! has_both_archs "$TARGET_APP/Contents/MacOS/Zapret2Mac"; then
    /bin/rm -rf "$TARGET_APP"
    /bin/mv "$BACKUP" "$TARGET_APP"
    reopen
    exit 1
fi
/bin/rm -rf "$BACKUP"
/bin/rm -f "$ERROR_FILE"
if [ "$WAS_RUNNING" = 1 ]; then
    if ! /bin/sh "$TARGET_APP/Contents/Resources/Payload/install.sh" "$TARGET_APP/Contents/Resources/Payload" "$DATA_ROOT"; then
        echo 'Приложение обновлено, но не удалось перезапустить Zapret2Mac. Запустите его из меню ещё раз. / The app was updated but Zapret2Mac could not restart. Start it again from the menu.' > "$ERROR_FILE"
        /usr/sbin/chown "$USER_UID:$USER_GID" "$ERROR_FILE"
    fi
fi
reopen
/usr/sbin/chown "$USER_UID:$USER_GID" "$DATA_ROOT/update.log" >/dev/null 2>&1 || true
/bin/rm -rf "$WORK_ROOT"
