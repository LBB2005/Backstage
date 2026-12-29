#!/bin/bash
# Removes everything install.sh added, including the watch list.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/startup-files.sh

remove_block "$HOME/.zprofile"
remove_block "$HOME/.zshrc"
pkill -f "^/Applications/Backstage.app/Contents/MacOS/Backstage" || true
app=/Applications/Backstage.app
if [ -x "$app/Contents/MacOS/Backstage" ]; then "$app/Contents/MacOS/Backstage" --open-at-login off || true; fi
tccutil reset Accessibility com.liamblackshawbrown.Backstage >/dev/null 2>&1 || true
rm -rf "$app" "$HOME/.backstage"
echo "Backstage is gone. New terminals use the normal open."
