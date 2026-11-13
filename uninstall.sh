#!/usr/bin/env bash
# NanoSipeed IDE – Deinstallation (entfernt Starter, Icons, Schreibtisch-Icon)
set -euo pipefail

APP_ID="nanosipeed-ide"
rm -f "$HOME/.local/bin/$APP_ID"
rm -f "$HOME/.local/share/applications/$APP_ID.desktop"
rm -f "$HOME/.local/share/icons/hicolor/scalable/apps/$APP_ID.svg"
for sz in 64 128 256 512; do
  rm -f "$HOME/.local/share/icons/hicolor/${sz}x${sz}/apps/$APP_ID.png"
done
DESKTOP_DIR="$(xdg-user-dir DESKTOP 2>/dev/null || echo "$HOME/Desktop")"
rm -f "$DESKTOP_DIR/$APP_ID.desktop"

command -v update-desktop-database >/dev/null 2>&1 && \
  update-desktop-database "$HOME/.local/share/applications" 2>/dev/null || true
command -v gtk-update-icon-cache >/dev/null 2>&1 && \
  gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" 2>/dev/null || true

echo "NanoSipeed IDE wurde entfernt (die App-Dateien im Projektordner bleiben)."
