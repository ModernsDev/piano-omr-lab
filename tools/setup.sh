#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || { echo '此安装脚本针对 Apple Silicon macOS；其他系统请安装 Audiveris 并设置 AUDIVERIS_BIN。'; exit 1; }
mkdir -p tools/tessdata tmp data
if [[ ! -x tools/Audiveris.app/Contents/MacOS/Audiveris ]]; then
 curl -fL https://github.com/Audiveris/audiveris/releases/download/5.11.0/Audiveris-5.11.0-macosx-arm64.dmg -o tools/audiveris.dmg
 printf 'Y\n' | hdiutil attach tools/audiveris.dmg -nobrowse -mountpoint "$PWD/tools/audiveris-mount"
 ditto tools/audiveris-mount/Audiveris.app tools/Audiveris.app
 hdiutil detach tools/audiveris-mount
fi
if [[ ! -s tools/tessdata/eng.traineddata ]]; then
 curl -fL https://raw.githubusercontent.com/tesseract-ocr/tessdata/4.1.0/eng.traineddata -o tools/tessdata/eng.traineddata
fi
npm ci --no-audit --no-fund
npm run build
