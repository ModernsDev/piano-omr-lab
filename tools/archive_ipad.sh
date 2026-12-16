#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
npm run ipad
xcodebuild -project ios/PianoLab.xcodeproj -scheme PianoLab -configuration Release \
  -destination 'generic/platform=iOS' -archivePath ios/build/PianoLab.xcarchive archive "$@"
echo 'Archive ready: ios/build/PianoLab.xcarchive'
