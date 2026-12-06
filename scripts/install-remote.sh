#!/usr/bin/env bash
set -euo pipefail

REPO_URL="https://github.com/ydnAkif/ai-quota-widget.git"
INSTALL_SRC="${AI_QUOTA_SRC_DIR:-$HOME/.local/src/ai-quota-widget}"

echo "Preparing AI Quota Monitor in $INSTALL_SRC..."
mkdir -p "$(dirname "$INSTALL_SRC")"

if [[ -d "$INSTALL_SRC/.git" ]]; then
  git -C "$INSTALL_SRC" fetch --depth=1 origin main
  git -C "$INSTALL_SRC" reset --hard origin/main
else
  rm -rf "$INSTALL_SRC"
  git clone --depth=1 "$REPO_URL" "$INSTALL_SRC"
fi

exec "$INSTALL_SRC/scripts/build-and-install.sh"
