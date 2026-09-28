#!/usr/bin/env bash
# Copy either standard macOS or legacy flat SwiftPM resource bundles.
install_resource_bundle() {
  local dest="$1"
  rm -rf "$dest"
  cp -R "$RESOURCE_BUNDLE" "$dest"
  # Modern SwiftPM emits Contents/Info.plist. Adding a second plist at the
  # bundle root makes that standard macOS bundle fail strict code signing.
  if [[ ! -f "$dest/Contents/Info.plist" && ! -f "$dest/Info.plist" ]]; then
    /usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string app.lyrinotch.Lyrinotch.resources" "$dest/Info.plist"
    /usr/libexec/PlistBuddy -c "Add :CFBundleName string Lyrinotch_Lyrinotch" "$dest/Info.plist"
    /usr/libexec/PlistBuddy -c "Add :CFBundlePackageType string BNDL" "$dest/Info.plist"
    /usr/libexec/PlistBuddy -c "Add :CFBundleInfoDictionaryVersion string 6.0" "$dest/Info.plist"
  fi
}
