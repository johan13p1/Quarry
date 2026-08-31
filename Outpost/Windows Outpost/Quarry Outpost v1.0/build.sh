#!/bin/sh
# Baut die Windows-Programme. Von jedem Rechner aus, auf dem Go liegt —
# Go übersetzt für Windows, ohne dass ein Windows dabei sein muss.
#
#   ./build.sh
#
# Heraus kommen zwei Dateien in dist/. Beide laufen ohne Installation und
# ohne Laufzeitumgebung: kopieren, doppelklicken, fertig.
set -eu
cd "$(dirname "$0")"
mkdir -p dist

# -s -w lässt die Symboltabellen weg (kleiner), -H windowsgui lässt das
# Konsolenfenster weg (kein schwarzes Fenster beim Doppelklick).
flags="-s -w -H windowsgui"

echo "Windows (Intel/AMD) …"
GOOS=windows GOARCH=amd64 go build -trimpath -ldflags="$flags" -o dist/QuarryOutpost.exe .

echo "Windows (ARM) …"
GOOS=windows GOARCH=arm64 go build -trimpath -ldflags="$flags" -o dist/QuarryOutpost-arm64.exe .

# Zum Ausprobieren auf dem Entwicklungsrechner — mit Konsole, damit man das
# Protokoll sieht.
if [ "${1-}" = "--with-host" ]; then
  echo "Dieser Rechner …"
  go build -trimpath -o dist/quarry-outpost .
fi

ls -lh dist/
