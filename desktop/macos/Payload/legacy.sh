# Only invoked from install.sh. Never stop an unrelated process by name.
legacy_loaded() {
    /bin/launchctl print system/io.github.flowseal.zapretmac >/dev/null 2>&1
}

check_legacy() {
    if legacy_loaded; then
        if [ "$1" != "replace-legacy" ]; then
            echo "Служба ZapretMac 1 активна. Повторите запуск и подтвердите переход." >&2
            return 1
        fi
        /bin/launchctl disable system/io.github.flowseal.zapretmac || return 1
        /bin/launchctl bootout system/io.github.flowseal.zapretmac || {
            if legacy_loaded; then echo "Не удалось выгрузить службу ZapretMac 1." >&2; return 1; fi
        }
        attempts=0
        while legacy_loaded || /usr/bin/pgrep -x utunws >/dev/null; do
            attempts=$((attempts+1))
            if [ "$attempts" -ge 60 ]; then
                echo "Старая служба ещё не завершила работу. Повторите запуск позже." >&2
                return 1
            fi
            sleep 0.25
        done
        # The old service normally releases its own PF anchor and token on exit.
        /sbin/pfctl -a com.apple/zapret-macos -F all >/dev/null 2>&1 || return 1
        old_token=/var/run/zapret-macos.pf-token
        if [ -s "$old_token" ]; then
            token=$(/bin/cat "$old_token")
            case "$token" in *[!0-9]*|'') return 1 ;; esac
            /sbin/pfctl -X "$token" >/dev/null 2>&1 || true
            /bin/rm -f "$old_token"
        fi
        old_keep=/var/db/zapret-macos.keepinit
        if [ -s "$old_keep" ]; then
            value=$(/bin/cat "$old_keep")
            case "$value" in *[!0-9]*|'') return 1 ;; esac
            /usr/sbin/sysctl -w "net.inet.tcp.keepinit=$value" >/dev/null || return 1
            /bin/rm -f "$old_keep"
        fi
    fi
    if /usr/bin/pgrep -x utunws >/dev/null; then
        echo "Запущен отдельный utunws. Остановите его в запустившей программе." >&2
        return 1
    fi
}
