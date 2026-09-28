#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Exercise the exact packaging helper without rebuilding or signing the app.
source "$ROOT/scripts/install-resource-bundle.sh"
FIXTURE_DIR="$(mktemp -d)"
trap 'rm -rf "$FIXTURE_DIR"' EXIT

RESOURCE_BUNDLE="$FIXTURE_DIR/standard.bundle"
mkdir -p "$RESOURCE_BUNDLE/Contents/Resources"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIdentifier string test.standard' "$RESOURCE_BUNDLE/Contents/Info.plist" >/dev/null
touch "$RESOURCE_BUNDLE/Contents/Resources/icon.png"
install_resource_bundle "$FIXTURE_DIR/standard-copy.bundle"
test ! -e "$FIXTURE_DIR/standard-copy.bundle/Info.plist"
cmp "$RESOURCE_BUNDLE/Contents/Info.plist" "$FIXTURE_DIR/standard-copy.bundle/Contents/Info.plist"
test -f "$FIXTURE_DIR/standard-copy.bundle/Contents/Resources/icon.png"

RESOURCE_BUNDLE="$FIXTURE_DIR/flat.bundle"
mkdir -p "$RESOURCE_BUNDLE"
touch "$RESOURCE_BUNDLE/icon.png"
install_resource_bundle "$FIXTURE_DIR/flat-copy.bundle"
test -f "$FIXTURE_DIR/flat-copy.bundle/icon.png"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundlePackageType' "$FIXTURE_DIR/flat-copy.bundle/Info.plist")" = BNDL

/usr/libexec/PlistBuddy -c 'Add :CFBundleIdentifier string test.flat' "$RESOURCE_BUNDLE/Info.plist" >/dev/null
install_resource_bundle "$FIXTURE_DIR/existing-flat-copy.bundle"
cmp "$RESOURCE_BUNDLE/Info.plist" "$FIXTURE_DIR/existing-flat-copy.bundle/Info.plist"
echo 'Resource bundle packaging tests passed (standard, flat, existing metadata).'
