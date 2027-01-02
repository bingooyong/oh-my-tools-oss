#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
APP_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
cd "$APP_ROOT"
suite="${1:-scaffold}"
if [[ $# -gt 1 ]]; then
  printf '%s\n' 'This verifier accepts one suite name.' >&2
  exit 64
fi

record() {
  local name="$1"
  shift
  python3 "$SCRIPT_DIR/record-command.py" "$APP_ROOT/build/evidence/$name.json" -- "$@"
}

unit() {
  record unit swift test --package-path "$APP_ROOT/Packages/DevPilotCore" -Xswiftc -warnings-as-errors --no-parallel
}

build() {
  local configuration architecture
  local failed=0
  for configuration in Debug Release; do
    for architecture in arm64 x86_64; do
      if ! record "build-$configuration-$architecture" xcodebuild \
        -project "$APP_ROOT/MacDevPilot.xcodeproj" -scheme MacDevPilot \
        -configuration "$configuration" -destination 'generic/platform=macOS' \
        -derivedDataPath "$APP_ROOT/build/DerivedData/$configuration-$architecture" \
        -clonedSourcePackagesDirPath "$APP_ROOT/build/SourcePackages" -skipPackageUpdates \
        "ARCHS=$architecture" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO SDK_STAT_CACHE_ENABLE=NO build; then
        failed=1
      fi
    done
  done
  return "$failed"
}

smoke() {
  local architecture
  architecture="$(uname -m)"
  record "${1:-smoke}" python3 "$SCRIPT_DIR/smoke.py" \
    "${@:2}" \
    "$APP_ROOT/build/DerivedData/Debug-$architecture/Build/Products/Debug/MacDevPilot.app"
}

case "$suite" in
  unit) unit ;;
  unit-parallel)
    record unit-parallel swift test --package-path "$APP_ROOT/Packages/DevPilotCore" \
      -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors --parallel --num-workers 4
    ;;
  build) build ;;
  bundle) smoke bundle --bundle-only ;;
  smoke) smoke ;;
  native-ui) "$SCRIPT_DIR/verify-native-ui.sh" ;;
  scaffold) unit; build; smoke ;;
  all|contract|integration|ui)
    printf '%s\n' "BLOCKED: '$suite' is not complete. Run 'unit', 'scaffold' or 'native-ui' for implemented checks." >&2
    exit 2
    ;;
  --help)
    printf '%s\n' 'Usage: verify.sh [scaffold|unit|unit-parallel|build|bundle|smoke|native-ui]' \
      'all/contract/integration/ui remain BLOCKED until their DP tasks are implemented.'
    ;;
  *) printf 'Unknown suite: %s\n' "$suite" >&2; exit 64 ;;
esac
