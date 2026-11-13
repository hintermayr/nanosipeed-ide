#!/usr/bin/env bash
# NanoSipeed IDE – Installation unter Ubuntu/Linux (Desktop-Icon + Menüeintrag)
# Richtet einen Starter im Anwendungsmenü und auf dem Schreibtisch ein, der die
# App aus diesem Projektordner startet. Kein root nötig (Installation ins
# Benutzerverzeichnis ~/.local).
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_ID="nanosipeed-ide"
APP_NAME="NanoSipeed IDE"
ELECTRON_BIN="$PROJECT_DIR/node_modules/electron/dist/electron"

BIN_DIR="$HOME/.local/bin"
APP_DIR="$HOME/.local/share/applications"
ICON_SCALABLE="$HOME/.local/share/icons/hicolor/scalable/apps"
DESKTOP_FILE="$APP_DIR/$APP_ID.desktop"
LAUNCHER="$BIN_DIR/$APP_ID"

echo "NanoSipeed IDE – Installation"
echo "  Projektordner: $PROJECT_DIR"

# 1) Abhängigkeiten sicherstellen
if [ ! -x "$ELECTRON_BIN" ]; then
  echo "  Electron fehlt – installiere npm-Abhängigkeiten ..."
  if command -v npm >/dev/null 2>&1; then
    (cd "$PROJECT_DIR" && npm install)
  else
    echo "  ✗ npm nicht gefunden. Bitte Node.js/npm installieren und erneut ausführen." >&2
    exit 1
  fi
fi

# 2) Icons erzeugen (falls noch nicht vorhanden)
if [ ! -f "$PROJECT_DIR/assets/icon-256.png" ] && command -v python3 >/dev/null 2>&1; then
  python3 "$PROJECT_DIR/assets/make-icon.py" || true
fi

# 3) Launcher-Wrapper
mkdir -p "$BIN_DIR"
cat > "$LAUNCHER" <<EOF
#!/usr/bin/env bash
# Startet die NanoSipeed IDE aus dem Projektordner
exec "$ELECTRON_BIN" "$PROJECT_DIR" "\$@"
EOF
chmod +x "$LAUNCHER"
echo "  ✓ Launcher: $LAUNCHER"

# 4) Icons installieren (SVG skalierbar + PNG-Größen)
mkdir -p "$ICON_SCALABLE"
cp -f "$PROJECT_DIR/assets/$APP_ID.svg" "$ICON_SCALABLE/$APP_ID.svg"
for sz in 64 128 256 512; do
  src="$PROJECT_DIR/assets/icon-$sz.png"
  if [ -f "$src" ]; then
    dst="$HOME/.local/share/icons/hicolor/${sz}x${sz}/apps"
    mkdir -p "$dst"
    cp -f "$src" "$dst/$APP_ID.png"
  fi
done
echo "  ✓ Icons installiert (hicolor-Theme)"

# 5) .desktop-Datei
mkdir -p "$APP_DIR"
cat > "$DESKTOP_FILE" <<EOF
[Desktop Entry]
Type=Application
Version=1.0
Name=$APP_NAME
GenericName=FPGA-Schaltplan-IDE
Comment=Grafische IDE für das Sipeed Tang Nano 20K (Yosys/nextpnr/apicula)
Exec=$LAUNCHER
Icon=$APP_ID
Terminal=false
Categories=Development;Electronics;IDE;
Keywords=FPGA;Verilog;Tang Nano;Sipeed;Gowin;RISC-V;
StartupNotify=true
StartupWMClass=$APP_ID
EOF
chmod +x "$DESKTOP_FILE"
echo "  ✓ Menüeintrag: $DESKTOP_FILE"

# 6) Verknüpfung auf dem Schreibtisch (falls vorhanden)
DESKTOP_DIR="$(xdg-user-dir DESKTOP 2>/dev/null || echo "$HOME/Desktop")"
if [ -d "$DESKTOP_DIR" ]; then
  cp -f "$DESKTOP_FILE" "$DESKTOP_DIR/$APP_ID.desktop"
  chmod +x "$DESKTOP_DIR/$APP_ID.desktop"
  # Unter GNOME als vertrauenswürdig markieren, sonst erscheint "nicht vertraut"
  gio set "$DESKTOP_DIR/$APP_ID.desktop" metadata::trusted true 2>/dev/null || true
  echo "  ✓ Schreibtisch-Icon: $DESKTOP_DIR/$APP_ID.desktop"
fi

# 7) Caches aktualisieren (best effort)
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$APP_DIR" 2>/dev/null || true
command -v gtk-update-icon-cache >/dev/null 2>&1 && \
  gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" 2>/dev/null || true

echo
echo "Fertig. Die „NanoSipeed IDE“ ist jetzt im Anwendungsmenü zu finden."
echo "Deinstallation: ./uninstall.sh"
