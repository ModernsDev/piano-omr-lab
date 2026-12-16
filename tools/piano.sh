#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p static/vendor
file=static/vendor/acoustic_grand_piano-mp3.js
if [[ ! -s "$file" ]]; then
  curl -fL https://gleitz.github.io/midi-js-soundfonts/MusyngKite/acoustic_grand_piano-mp3.js -o "$file.tmp"
  mv "$file.tmp" "$file"
fi
