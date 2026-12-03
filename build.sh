#!/bin/bash
# Builds AssistBar.app without Xcode: SwiftPM release build, hand-assembled bundle, signed with the local cert (else ad-hoc).
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/AssistBar"

APP=AssistBar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/AssistBar"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/MenuBar "$APP/Contents/Resources/MenuBar"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"  # regenerate with: swift Tools/make-icon.swift
plutil -lint "$APP/Contents/Info.plist" >/dev/null
# Stable local identity (see Tools/make-signing-cert.sh) keeps macOS permissions across rebuilds; else ad-hoc.
ID="${SIGN_ID:-AssistBar Local Signing}"  # SIGN_ID=- forces ad-hoc (used by Tools/release.sh)
if [ "$ID" != "-" ] && ! security find-identity -v -p codesigning | grep -q "$ID"; then ID=-; echo "No local signing cert: ad-hoc signing (macOS will ask for mic permission again after each rebuild)."; fi
codesign --force --sign "$ID" "$APP"
codesign --verify --verbose "$APP"
echo "Built $PWD/$APP"
