#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DERIVED="$ROOT/build/DerivedData"
APP_BUILT="$DERIVED/Build/Products/Release/QuotaMonitor.app"
APP_DEST="/Applications/QuotaMonitor.app"
LOCAL_CFG="$ROOT/Local.xcconfig"

if [[ ! -f "$LOCAL_CFG" ]]; then
  echo "Local.xcconfig not found — detecting Apple Development Team ID from Keychain..."
  TEAM_ID="$(security find-certificate -c "Apple Development" -p 2>/dev/null \
    | openssl x509 -noout -subject 2>/dev/null \
    | sed -n 's/.*OU=\([A-Z0-9]*\).*/\1/p' \
    | head -n 1 || true)"

  if [[ -z "$TEAM_ID" ]]; then
    echo "Error: Could not find an 'Apple Development' signing certificate in your Keychain."
    echo "Create one in Xcode -> Settings -> Accounts, or create Local.xcconfig manually:"
    echo "  DEVELOPMENT_TEAM = YOUR_TEAM_ID"
    echo "  APP_BUNDLE_ID = dev.quotamonitor.QuotaMonitor"
    exit 1
  fi

  cat > "$LOCAL_CFG" <<EOF
// Auto-generated local signing overrides (gitignored)
DEVELOPMENT_TEAM = $TEAM_ID
APP_BUNDLE_ID = dev.quotamonitor.QuotaMonitor
APP_GROUP_SUFFIX = \$(APP_BUNDLE_ID).quota
APP_GROUP_ID = \$(DEVELOPMENT_TEAM).\$(APP_GROUP_SUFFIX)
EOF
  echo "Created Local.xcconfig with DEVELOPMENT_TEAM = $TEAM_ID"
fi

echo "Building QuotaMonitor (Release)..."
xcodebuild \
  -project "$ROOT/QuotaWidget.xcodeproj" \
  -scheme QuotaMonitor \
  -configuration Release \
  -derivedDataPath "$DERIVED" \
  build

echo "Stopping any running QuotaMonitor and WidgetKit extension..."
pkill -x QuotaMonitor 2>/dev/null || true
pkill -9 -x QuotaWidgetExtension 2>/dev/null || true

# Unregister the DerivedData build copy so macOS only loads the /Applications extension
pluginkit -r "$APP_BUILT/Contents/PlugIns/QuotaWidgetExtension.appex" 2>/dev/null || true

# Fingerprint the installed icon so we only flush icon caches when it actually changes
icon_hash() { shasum "$1/Contents/Resources/AppIcon.icns" 2>/dev/null | cut -d' ' -f1 || true; }
OLD_ICON_HASH="$(icon_hash "$APP_DEST")"

echo "Installing in-place to $APP_DEST..."
mkdir -p "$APP_DEST"
rsync -a --delete "$APP_BUILT/" "$APP_DEST/"
touch "$APP_DEST"

echo "Registering WidgetKit extension with LaunchServices..."
/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister -f -R "$APP_DEST"
pluginkit -a "$APP_DEST/Contents/PlugIns/QuotaWidgetExtension.appex" 2>/dev/null || true
pkill -9 -x QuotaWidgetExtension 2>/dev/null || true

# Refresh icon caches (Finder, Dock, Widget Gallery) only on first install, when the
# icon changed, or when forced with REFRESH_ICONS=1. Restarting NotificationCenter
# briefly hides desktop widgets, so avoid doing it on every install.
NEW_ICON_HASH="$(icon_hash "$APP_DEST")"
if [[ "${REFRESH_ICONS:-0}" == "1" || "$OLD_ICON_HASH" != "$NEW_ICON_HASH" ]]; then
  echo "App icon changed — refreshing icon caches..."
  APP_DEST="$APP_DEST" swift -e 'import AppKit; NSWorkspace.shared.noteFileSystemChanged(ProcessInfo.processInfo.environment["APP_DEST"]!)' 2>/dev/null || true
  killall -u "$USER" iconservicesagent NotificationCenter 2>/dev/null || true
fi

echo "Launching QuotaMonitor..."
open "$APP_DEST"

echo "Done! Add 'AI Kotaları' / 'AI Quotas' from macOS Desktop -> Edit Widgets."
