#!/bin/sh
# Zapret2Universal Linux installer. Usage: sudo ./install.sh [--upgrade [exe] | --uninstall]
# Installs the panel and the engine into /opt/Zapret2Universal (root-owned: the engine runs as root).
set -eu
DEST=/opt/Zapret2Universal
HERE=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
ACTION=${1:-install}

[ "$(id -u)" = 0 ] || { echo "Run with sudo: sudo $0" >&2; exit 1; }

if [ "$ACTION" = --uninstall ]; then
    rm -rf "$DEST" /usr/local/bin/zapret2universal /usr/share/applications/zapret2universal.desktop
    echo "Zapret2Universal removed"
    exit 0
fi

command -v nft >/dev/null || { echo "nftables (nft) is required: install the nftables package" >&2; exit 1; }
command -v pkexec >/dev/null || { echo "polkit (pkexec) is required: install the polkit package" >&2; exit 1; }
command -v python3 >/dev/null || { echo "python3 is required" >&2; exit 1; }
[ -x "$HERE/app/Zapret2Universal" ] || { echo "app/Zapret2Universal not found next to the installer" >&2; exit 1; }

umask 022
STAGE=$DEST.new
rm -rf "$STAGE" "$DEST.old"
cp -R "$HERE/app" "$STAGE"
chown -R root:root "$STAGE"
chmod -R go-w "$STAGE"
[ -e "$DEST" ] && mv "$DEST" "$DEST.old"
mv "$STAGE" "$DEST"
rm -rf "$DEST.old"

ln -sf "$DEST/Zapret2Universal" /usr/local/bin/zapret2universal
cat > /usr/share/applications/zapret2universal.desktop <<EOF
[Desktop Entry]
Type=Application
Name=Zapret 2 Universal
Comment=Zapret 2 control panel
Exec=$DEST/Zapret2Universal
Icon=$DEST/icon-1024.png
Terminal=false
Categories=Network;
EOF
echo "Installed to $DEST. Start 'zapret2universal' or find Zapret 2 Universal in the application menu."
