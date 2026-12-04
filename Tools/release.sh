#!/bin/bash
# Builds a distributable zip plus a Homebrew cask file. Usage: Tools/release.sh
# Output: dist/AssistBar-<version>.zip and dist/assistbar.rb (copy it to your tap's Casks/ folder).
# Signed ad-hoc on purpose: a local self-signed cert means nothing on other Macs.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
ZIP="AssistBar-$VERSION.zip"

swift test 2>&1 | tail -60  # pipefail: a failing test stops the release
SIGN_ID=- ./build.sh
mkdir -p dist
rm -f "dist/$ZIP"
ditto -c -k --norsrc --keepParent AssistBar.app "dist/$ZIP"
SHA=$(shasum -a 256 "dist/$ZIP" | cut -d' ' -f1)

cat > dist/assistbar.rb <<CASK
cask "assistbar" do
  version "$VERSION"
  sha256 "$SHA"

  url "https://github.com/robsonke/AssistBar/releases/download/v#{version}/AssistBar-#{version}.zip"
  name "AssistBar"
  desc "Menu bar voice satellite for Home Assistant's Assist"
  homepage "https://github.com/robsonke/AssistBar"

  depends_on macos: ">= :sonoma"

  app "AssistBar.app"

  # The app is not notarized, so drop the quarantine flag that would make Gatekeeper block it.
  postflight do
    system_command "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "#{appdir}/AssistBar.app"]
  end

  zap trash: "~/Library/Preferences/nl.tigrou.AssistBar.plist"
end
CASK

echo
echo "Zip:  dist/$ZIP"
echo "SHA:  $SHA"
echo "Cask: dist/assistbar.rb"
echo
echo "Next: create the GitHub release v$VERSION with the zip, then copy the cask into your tap."
