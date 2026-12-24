#!/bin/bash
# Local build: ./scripts/build-app.sh [release|debug]
# Distribution build: CODE_SIGN_IDENTITY='Developer ID Application: ...' ./scripts/build-app.sh
# This script signs locally. Notarization and stapling are separate release steps.
set -euo pipefail

cd "$(dirname "$0")/.."
configuration="${1:-release}"
if [[ "$#" -gt 1 || ( "$configuration" != release && "$configuration" != debug ) ]]; then
    echo "Usage: $0 [release|debug]" >&2
    exit 2
fi
name=Narr8
plist=Resources/Info.plist
destination="$PWD/dist/$name.app"
plutil -lint "$plist"
if [[ -L "$destination" ]] || { [[ -e "$destination" ]] &&
   [[ "$(plutil -extract CFBundleIdentifier raw "$destination/Contents/Info.plist" 2>/dev/null || true)" != "$(plutil -extract CFBundleIdentifier raw "$plist")" ]]; }; then
    echo "Refusing to replace an unrelated item at $destination" >&2
    exit 1
fi

swift build -c "$configuration" --product "$name"
binary="$(swift build -c "$configuration" --show-bin-path)/$name"
mkdir -p dist
work="$(mktemp -d "${TMPDIR:-/tmp}/Narr8-build.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
app="$work/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$binary" "$app/Contents/MacOS/$name"
if [[ "$configuration" == release ]]; then
    # Keep local object paths out of downloads. Sign the stripped copy below.
    /usr/bin/strip -S "$app/Contents/MacOS/$name"
fi
install -m 644 "$plist" "$app/Contents/Info.plist"
install -m 644 LICENSE "$app/Contents/Resources/LICENSE"
swift scripts/render-icon.swift "$work/$name.iconset"
iconutil --convert icns "$work/$name.iconset" --output "$app/Contents/Resources/$name.icns"

# Clear inherited Finder metadata in the staging bundle before signing.
xattr -cr "$app"
identity="${CODE_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
    ./scripts/sign-local.sh "$app"
elif [[ "$identity" == "-" ]]; then
    codesign --force --sign - "$app"
else
    codesign --force --options runtime --timestamp --sign "$identity" "$app"
fi
codesign --verify --strict --verbose=2 "$app"
# Archive outside synced directories to avoid Finder metadata on the app.
ditto -c -k --keepParent --norsrc --noextattr "$app" "$work/$name.zip"

# Keep the last good bundle in place until the replacement has passed verification.
if [[ -e "$destination" ]]; then
    mv "$destination" "$work/previous.app"
fi
if ! mv "$app" "$destination"; then
    if [[ -e "$work/previous.app" ]]; then
        mv "$work/previous.app" "$destination"
    fi
    exit 1
fi
mv "$work/$name.zip" "$PWD/dist/$name.zip"
codesign --verify --verbose=2 "$destination"
printf 'Built %s\n' "$destination"
