#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
APP_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

if [[ $# -eq 1 && "$1" == "--help" ]]; then
  printf '%s\n' 'Usage: verify-native-ui.sh'
  exit 0
fi
if [[ $# -ne 0 ]]; then
  printf '%s\n' 'Usage: verify-native-ui.sh' >&2
  exit 64
fi

cd "$APP_ROOT"
python3 "$SCRIPT_DIR/record-command.py" "$APP_ROOT/build/evidence/native-ui.json" -- \
  xcodebuild -project "$APP_ROOT/MacDevPilot.xcodeproj" -scheme MacDevPilot \
  -configuration Debug -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$APP_ROOT/build/DerivedData/native-ui" \
  -clonedSourcePackagesDirPath "$APP_ROOT/build/SourcePackages" \
  -skipPackageUpdates \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES SDK_STAT_CACHE_ENABLE=NO \
  -only-testing:MacDevPilotUITests test
