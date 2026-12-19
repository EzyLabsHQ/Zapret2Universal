#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
test -x bin/nfqws2
command -v nft >/dev/null
command -v pkexec >/dev/null
test "$(id -u)" = 0 || { echo "Use sudo to install the Linux helper"; exit 1; }
dest=/opt/Zapret2Universal
if [ -e "$dest" ]; then echo "Already installed: $dest"; exit 1; fi
umask 022
mkdir -p "$dest/qt"
cp -R bin lua strategies default-lists user-lists strategies.tsv ipset-none.txt "$dest/"
cp qt/engine.py "$dest/qt/"
chown -R root:root "$dest"
chmod -R go-w "$dest"
