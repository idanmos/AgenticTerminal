#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT="$ROOT/ControlTower.xcodeproj"
SCHEME="ControlTower"

xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -destination 'platform=macOS' \
  build

APP="$HOME/Library/Developer/Xcode/DerivedData"
APP="$(find "$APP" -path '*/Build/Products/Debug/ControlTower.app' -print -quit)"

if [[ -z "$APP" ]]; then
  echo "ControlTower.app was not found in DerivedData." >&2
  exit 1
fi

open "$APP"
