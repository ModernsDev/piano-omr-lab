#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ -d /Library/Developer/CommandLineTools ]]; then
  export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi
exec cargo run
