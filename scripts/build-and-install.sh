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

echo "Installing in-place to $APP_DEST..."
mkdir -p "$APP_DEST"
rsync -a --delete "$APP_BUILT/" "$APP_DEST/"
touch "$APP_DEST"

echo "Registering WidgetKit extension with LaunchServices..."
/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister -f -R "$APP_DEST"
pluginkit -a "$APP_DEST/Contents/PlugIns/QuotaWidgetExtension.appex" 2>/dev/null || true
pkill -9 -x QuotaWidgetExtension 2>/dev/null || true
swift -e 'import AppKit; NSWorkspace.shared.noteFileSystemChanged("/Applications/QuotaMonitor.app")' 2>/dev/null || true
killall -u "$USER" iconservicesagent NotificationCenter 2>/dev/null || true

echo "Launching QuotaMonitor..."
open "$APP_DEST"

echo "Done! Add 'AI Kotaları' / 'AI Quotas' from macOS Desktop -> Edit Widgets."
