#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export TESSDATA_PREFIX="${TESSDATA_PREFIX:-$PWD/tools/tessdata}"
engine="${AUDIVERIS_BIN:-$PWD/tools/Audiveris.app/Contents/MacOS/Audiveris}"
[[ -s data/source.pdf ]] || { echo '请先准备 data/source.pdf'; exit 1; }
[[ -x "$engine" ]] || { echo '缺少 Audiveris，请先运行 tools/setup.sh 或设置 AUDIVERIS_BIN'; exit 1; }
[[ -s "$TESSDATA_PREFIX/eng.traineddata" ]] || { echo '缺少英语 OCR 模型'; exit 1; }
mkdir -p tmp
run_dir=$(mktemp -d "$PWD/tmp/omr.XXXXXX")
"$engine" -batch -transcribe -export -output "$run_dir" -- "$PWD/data/source.pdf"
python3 tools/extract_score.py "$run_dir/source.mxl"
cp "$run_dir/source.mxl" data/score.mxl
if [[ -f "$run_dir/source.omr" ]]; then cp "$run_dir/source.omr" data/score.omr; fi
