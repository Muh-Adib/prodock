#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_BUNDLE="$HOME/Applications/ProDock.app"
PLIST_PATH="$HOME/Library/LaunchAgents/com.prodock.app.plist"
OLD_PLIST_PATH="$HOME/Library/LaunchAgents/com.user.devssd-guard.plist"
PRODOCK_HOME="$HOME/.prodock"
CLI_INSTALL_DIR="$HOME/.local/bin"

echo "==> Build release ProDockApp & prodock CLI..."
cd "$PROJECT_DIR"
swift build -c release --product ProDockApp
swift build -c release --product prodock

APP_BIN="$PROJECT_DIR/.build/release/ProDockApp"
CLI_BIN="$PROJECT_DIR/.build/release/prodock"

if [ ! -x "$APP_BIN" ] || [ ! -x "$CLI_BIN" ]; then
  echo "ERROR: binary release tidak ditemukan" >&2
  exit 1
fi

echo "==> Pasang CLI ke $CLI_INSTALL_DIR/prodock..."
mkdir -p "$CLI_INSTALL_DIR"
cp -f "$CLI_BIN" "$CLI_INSTALL_DIR/prodock"
chmod +x "$CLI_INSTALL_DIR/prodock"

echo "==> Buat bundle $APP_BUNDLE..."
mkdir -p "$HOME/Applications"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp -f "$APP_BIN" "$APP_BUNDLE/Contents/MacOS/ProDock"
chmod +x "$APP_BUNDLE/Contents/MacOS/ProDock"

cat > "$APP_BUNDLE/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>id</string>
  <key>CFBundleExecutable</key><string>ProDock</string>
  <key>CFBundleIdentifier</key><string>com.prodock.app</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>ProDock</string>
  <key>CFBundleDisplayName</key><string>ProDock</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.6.0</string>
  <key>CFBundleVersion</key><string>6</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

echo "==> Codesign ad-hoc..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --verbose "$APP_BUNDLE"

echo "==> Hentikan prototipe DevSSDGuard lama (tanpa menghapus file lamanya)..."
if [ -f "$OLD_PLIST_PATH" ]; then
  launchctl unload "$OLD_PLIST_PATH" 2>/dev/null || true
fi
pkill -x DevSSDGuard 2>/dev/null || true

echo "==> Siapkan LaunchAgent auto-start ProDock..."
mkdir -p "$HOME/Library/LaunchAgents" "$PRODOCK_HOME"
cat > "$PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.prodock.app</string>
  <key>ProgramArguments</key>
  <array>
    <string>$APP_BUNDLE/Contents/MacOS/ProDock</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><false/>
  <key>StandardOutPath</key><string>$PRODOCK_HOME/launchagent.out</string>
  <key>StandardErrorPath</key><string>$PRODOCK_HOME/launchagent.err</string>
</dict>
</plist>
EOF
launchctl unload "$PLIST_PATH" 2>/dev/null || true
launchctl load "$PLIST_PATH" 2>/dev/null || true

echo "==> Restart dan jalankan ProDock..."
pkill -x ProDock 2>/dev/null || true
for i in {1..10}; do
  pgrep -x ProDock >/dev/null || break
  sleep 0.2
done
open -a "$APP_BUNDLE" || open "$APP_BUNDLE"
echo "==> Selesai: $APP_BUNDLE"
