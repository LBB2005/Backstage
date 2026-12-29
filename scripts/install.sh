#!/bin/bash
# Builds Backstage, tests it, and installs the app and the stand-in `open`. Safe to run again.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/startup-files.sh

app=/Applications/Backstage.app
bin="$HOME/.backstage/bin"
# macOS ties permissions to who signed the app, so use the Developer ID on this Mac if there is one.
# "-" signs for this Mac only. Never give a copy signed that way the Device Control permission.
identity="${BACKSTAGE_SIGN:-$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')}"
identity="${identity:--}"
[ "$identity" != - ] || echo "No Developer ID found. Don't give this copy the Device Control permission."
sign=(codesign --force --sign "$identity" --options runtime --timestamp=none)

# Test and build side by side, in separate folders so neither waits for the other.
release=(-c release --scratch-path .build/for-install)
swift test --quiet &
tests=$!
swift build "${release[@]}" --quiet
wait "$tests"
built=$(swift build "${release[@]}" --show-bin-path)

# The stand-in must give the same answer as the real `open` before it is put to use.
"${sign[@]}" "$built/BackstageOpen"
missing=/nonexistent-backstage/Demo.app
real=$(/usr/bin/open "$missing" 2>&1; echo $?) || true
ours=$(CLAUDE_CODE_CHILD_SESSION=1 "$built/BackstageOpen" "$missing" 2>&1; echo $?) || true
if [ "$real" != "$ours" ]; then
    echo "The stand-in doesn't behave like the real open. Nothing was installed."
    exit 1
fi

staged=$(mktemp -d)
trap 'rm -rf "$staged"' EXIT
mkdir -p "$staged/Backstage.app/Contents/MacOS"
cp Resources/Info.plist "$staged/Backstage.app/Contents/"
cp "$built/Backstage" "$staged/Backstage.app/Contents/MacOS/"
"${sign[@]}" "$staged/Backstage.app"
codesign --verify --strict "$staged/Backstage.app"

# Quit, replace, reopen: never overwrite a running copy.
pkill -f "^$app/Contents/MacOS/Backstage" && sleep 1 || true
rm -rf "$app"
mv "$staged/Backstage.app" "$app"

# macOS ties "Open at Login" to the exact copy, so renew it. Off stays off.
login=$("$app/Contents/MacOS/Backstage" --open-at-login status)
if [ "$login" = on ]; then login=$("$app/Contents/MacOS/Backstage" --open-at-login on) || true; fi

mkdir -p "$bin"
chmod 700 "$HOME/.backstage"
cp "$built/BackstageOpen" "$bin/open.new"
mv "$bin/open.new" "$bin/open"

add_block "$HOME/.zprofile"
add_block "$HOME/.zshrc"

/usr/bin/open -g "$app"
echo "Open at Login: $login"
echo "Installed. Look for the masks in the menu bar. Restart any open AI assistants so they pick it up."
