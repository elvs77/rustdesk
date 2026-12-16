#!/bin/bash
# elvs IT-Support: Fernwartungs-Client auf dem Mac installieren
#
# Aufruf im Terminal:
#   curl -fsSL https://raw.githubusercontent.com/elvs77/rustdesk/elvs/elvs/mac/installieren.sh | bash
#
# Warum so: Ueber den Browser geladene Apps bekommen eine Sperrmarkierung
# (Quarantaene), und macOS blockiert nicht notarisierte Apps beim Oeffnen.
# Per curl geladene Dateien haben diese Markierung nicht.
# Die Freigaben fuer Bildschirmaufnahme und Bedienungshilfen kann kein
# Programm selbst setzen; das Skript oeffnet dafuer die richtigen Seiten.

set -euo pipefail

URL="https://github.com/elvs77/rustdesk/releases/latest/download/elvs-fernwartung-x86_64.dmg"
TMP="$(mktemp -d)"
MNT=""

aufraeumen() {
  if [ -n "$MNT" ]; then hdiutil detach "$MNT" -quiet 2>/dev/null || true; fi
  rm -rf "$TMP"
}
trap aufraeumen EXIT

echo ""
echo "=== elvs IT-Support: Installation der Fernwartung ==="
echo ""

# Apple-Chip: der Client braucht Rosetta
if [ "$(uname -m)" = "arm64" ] && ! /usr/bin/arch -x86_64 /usr/bin/true 2>/dev/null; then
  echo "Rosetta wird installiert (einmalig, bitte Mac-Passwort eingeben) ..."
  sudo /usr/sbin/softwareupdate --install-rosetta --agree-to-license
fi

echo "Client wird heruntergeladen ..."
curl -fL --progress-bar "$URL" -o "$TMP/elvs.dmg"

MNT="$(hdiutil attach -nobrowse -readonly "$TMP/elvs.dmg" | awk -F'\t' '/\/Volumes\//{print $NF; exit}')"
APP_SRC="$(ls -d "$MNT"/*.app | head -n 1)"
APP_NAME="$(basename "$APP_SRC")"
ZIEL="/Applications/$APP_NAME"

SUDO=""
if [ ! -w /Applications ] || { [ -e "$ZIEL" ] && [ ! -w "$ZIEL" ]; }; then
  echo "Fuer den Programme-Ordner wird das Mac-Passwort benoetigt."
  SUDO="sudo"
fi

# laufenden Client beenden, alte Version ersetzen
osascript -e "quit app \"${APP_NAME%.app}\"" >/dev/null 2>&1 || true
sleep 1
pkill -x "${APP_NAME%.app}" >/dev/null 2>&1 || true

echo "Client wird installiert ..."
$SUDO rm -rf "$ZIEL"
$SUDO ditto "$APP_SRC" "$ZIEL"
$SUDO xattr -dr com.apple.quarantine "$ZIEL" 2>/dev/null || true

hdiutil detach "$MNT" -quiet 2>/dev/null || true
MNT=""

echo "Client wird gestartet ..."
open "$ZIEL"
sleep 3

echo ""
echo "Fast fertig. Bitte jetzt einmalig zwei Haken setzen:"
echo "  1. Bildschirmaufnahme:  Haken bei \"${APP_NAME%.app}\""
echo "  2. Bedienungshilfen:    Haken bei \"${APP_NAME%.app}\""
echo "Die beiden Seiten in den Systemeinstellungen werden jetzt geoeffnet."
echo ""
open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture" || true
sleep 2
open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" || true

echo "Installation abgeschlossen. Vielen Dank, elvs IT-Service Consulting."
