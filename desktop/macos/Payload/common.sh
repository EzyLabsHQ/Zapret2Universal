# shared settings for Zapret2Mac service scripts
BASE=/Library/Zapret2Mac
LABEL=io.github.zapret2mac
PLIST=/Library/LaunchDaemons/$LABEL.plist
ANCHOR=com.apple/zapret2mac
TOKEN_FILE=/var/run/zapret2mac.pf-token
KEEPINIT_FILE=/var/db/zapret2mac.keepinit
UTUN_UNIT=81
UTUN_IF=utun80
ENGINE=nfqws2
DATA_ROOT_PATTERN='/Users/*/Library/Application Support/Zapret2Mac'

check_data_root() {
    case "$1" in
        */../*|*/./*) echo 'invalid user data path' >&2; exit 1 ;;
        /Users/*/'Library/Application Support/Zapret2Mac') ;;
        *) echo 'invalid user data path' >&2; exit 1 ;;
    esac
}

valid_strategy() {
    printf '%s\n' "$1" | /usr/bin/grep -Eq '^general(-[a-z0-9]+)*$' && [ -f "$BASE/strategies/$1.conf" ]
}

release_pf_token() {
    if [ -s "$TOKEN_FILE" ]; then
        TOKEN=$(/bin/cat "$TOKEN_FILE" 2>/dev/null || true)
        if [ -n "$TOKEN" ]; then /sbin/pfctl -X "$TOKEN" >/dev/null 2>&1 || true; fi
        /bin/rm -f "$TOKEN_FILE"
    fi
}

# YouTube thumbnails (i.ytimg.com and friends) live on Google addresses that are blocked
# by address, so no strategy helps. The same pictures are served by any YouTube front end,
# so while zapret runs these names point to the address of www.youtube.com (own block in
# /etc/hosts, removed when zapret stops or pauses; the user's own lines are never touched).
HOSTS=/private/etc/hosts
HOSTS_NAMES='i.ytimg.com i1.ytimg.com i2.ytimg.com i3.ytimg.com i4.ytimg.com i9.ytimg.com s.ytimg.com'

dns_flush() {
    /usr/bin/dscacheutil -flushcache >/dev/null 2>&1 || true
    /usr/bin/killall -HUP mDNSResponder >/dev/null 2>&1 || true
}

hosts_write() { # $1 = new content file; replaces /etc/hosts in one step (rename)
    /bin/chmod 644 "$1" && /usr/sbin/chown root:wheel "$1" && /bin/mv -f "$1" "$HOSTS"
}

hosts_without_block() { # prints /etc/hosts without our block
    /usr/bin/awk '/^# zapret2mac begin/{s=1;next} /^# zapret2mac end/{s=0;next} !s' "$HOSTS"
}

hosts_remove_block() {
    /usr/bin/grep -q '^# zapret2mac begin' "$HOSTS" 2>/dev/null || return 1
    HOSTS_TMP=$(/usr/bin/mktemp /private/etc/hosts.zapret2mac.XXXXXX) || return 1
    if hosts_without_block > "$HOSTS_TMP" && [ -s "$HOSTS_TMP" ]; then hosts_write "$HOSTS_TMP"; fi
    /bin/rm -f "$HOSTS_TMP"
    return 0
}

hosts_clear() {
    if hosts_remove_block; then dns_flush; fi
    return 0
}

hosts_set() { # $1 = IPv4 address of a YouTube front end
    printf '%s\n' "$1" | /usr/bin/grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' || return 0
    HOSTS_TMP=$(/usr/bin/mktemp /private/etc/hosts.zapret2mac.XXXXXX) || return 0
    if {
        hosts_without_block   # awk ends the last line with a newline
        echo '# zapret2mac begin (YouTube thumbnails, removed automatically when Zapret2Mac stops)'
        for N in $HOSTS_NAMES; do printf '%s %s\n' "$1" "$N"; done
        echo '# zapret2mac end'
    } > "$HOSTS_TMP" && /usr/bin/grep -q localhost "$HOSTS_TMP"; then
        hosts_write "$HOSTS_TMP"
        dns_flush
    fi
    /bin/rm -f "$HOSTS_TMP"
}

youtube_ip() {
    /usr/bin/dig +short +time=2 +tries=2 A www.youtube.com 2>/dev/null | /usr/bin/grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | /usr/bin/head -1 || true
}
