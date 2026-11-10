#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
APP_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
configuration=Debug
while [[ $# -gt 0 ]]; do
  case "$1" in
    --configuration)
      [[ $# -ge 2 ]] || { printf '%s\n' 'Missing configuration.' >&2; exit 64; }
      configuration="$2"
      shift 2
      ;;
    --local) shift ;;
    --help)
      printf '%s\n' 'Usage: build-app.sh [--configuration Debug|Release] [--local]' \
        'Builds a local universal ad-hoc app. No signing credentials, notarization or upload.'
      exit 0
      ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; exit 64 ;;
  esac
done
case "$configuration" in Debug|Release) ;; *) printf '%s\n' 'Expected Debug or Release.' >&2; exit 64 ;; esac

cd "$APP_ROOT"
derived="$APP_ROOT/build/Local-$configuration"
python3 "$SCRIPT_DIR/record-command.py" "$APP_ROOT/build/evidence/local-$configuration.json" -- \
  xcodebuild -project "$APP_ROOT/MacDevPilot.xcodeproj" -scheme MacDevPilot \
  -configuration "$configuration" -destination 'generic/platform=macOS' -derivedDataPath "$derived" \
  -clonedSourcePackagesDirPath "$APP_ROOT/build/SourcePackages" -skipPackageUpdates \
  'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO SDK_STAT_CACHE_ENABLE=NO build

stage="$(mktemp -d "$APP_ROOT/build/local-package.XXXXXX")"
ditto "$derived/Build/Products/$configuration/MacDevPilot.app" "$stage/MacDevPilot.app"
codesign --force --sign - --timestamp=none "$stage/MacDevPilot.app/Contents/Helpers/DevPilotRunner"
codesign --force --sign - --timestamp=none "$stage/MacDevPilot.app"
codesign --verify --deep --strict "$stage/MacDevPilot.app"
if [[ -e "$APP_ROOT/build/MacDevPilot.app" ]]; then
  mv "$APP_ROOT/build/MacDevPilot.app" "$stage/previous-MacDevPilot.app"
fi
mv "$stage/MacDevPilot.app" "$APP_ROOT/build/MacDevPilot.app"
printf 'Local ad-hoc app: %s\n' "$APP_ROOT/build/MacDevPilot.app"
