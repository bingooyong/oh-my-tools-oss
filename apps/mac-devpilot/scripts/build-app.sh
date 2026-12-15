#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
APP_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
configuration=Debug
signing_profile=adhoc
while [[ $# -gt 0 ]]; do
  case "$1" in
    --configuration)
      [[ $# -ge 2 ]] || { printf '%s\n' 'Missing configuration.' >&2; exit 64; }
      configuration="$2"
      shift 2
      ;;
    --signing-profile)
      [[ $# -ge 2 ]] || { printf '%s\n' 'Missing signing profile.' >&2; exit 64; }
      signing_profile="$2"
      shift 2
      ;;
    --local) shift ;;
    --help)
      printf '%s\n' \
        'Usage: build-app.sh [--configuration Debug|Release] [--signing-profile adhoc|self-signed|developer-id] [--local]' \
        'Builds a local universal app with ToolDock web assets, then signs the Runner and the App.' \
        'The ToolDock build uses Node.js and the pnpm version pinned in apps/web/package.json.' \
        'Verifies the app bundle locally. No notarization or upload.' \
        'Signing profiles:' \
        '  adhoc         Default. Ad-hoc signature with no identity; the code identity changes on every rebuild.' \
        '  self-signed   Requires DEVPILOT_SIGN_IDENTITY. Signs with --options runtime and --timestamp=none.' \
        '  developer-id  Requires DEVPILOT_SIGN_IDENTITY. Signs with --options runtime and a secure --timestamp.' \
        'DEVPILOT_SIGN_IDENTITY names an existing codesign identity (certificate name or SHA-1 hash). This script' \
        'never creates, imports or reads certificates or keychains, and never prints the identity.'
      exit 0
      ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; exit 64 ;;
  esac
done
case "$configuration" in Debug|Release) ;; *) printf '%s\n' 'Expected Debug or Release.' >&2; exit 64 ;; esac
case "$signing_profile" in adhoc|self-signed|developer-id) ;; *)
  printf '%s\n' 'Expected adhoc, self-signed or developer-id signing profile.' >&2; exit 64 ;;
esac
identity="${DEVPILOT_SIGN_IDENTITY:-}"
if [[ "$signing_profile" != adhoc && -z "${identity//[[:space:]]/}" ]]; then
  printf 'Signing profile %s requires DEVPILOT_SIGN_IDENTITY (a codesign identity name or hash).\n' "$signing_profile" >&2
  exit 64
fi

cd "$APP_ROOT"
mkdir -p "$APP_ROOT/build"
stage="$(mktemp -d "$APP_ROOT/build/local-package.XXXXXX")"
python3 "$SCRIPT_DIR/record-command.py" "$APP_ROOT/build/evidence/local-$configuration-tooldock.json" -- \
  env -u DEVPILOT_SIGN_IDENTITY "$SCRIPT_DIR/build-tooldock.sh" "$stage/ToolDock"

derived="$APP_ROOT/build/Local-$configuration"
python3 "$SCRIPT_DIR/record-command.py" "$APP_ROOT/build/evidence/local-$configuration.json" -- \
  xcodebuild -project "$APP_ROOT/MacDevPilot.xcodeproj" -scheme MacDevPilot \
  -configuration "$configuration" -destination 'generic/platform=macOS' -derivedDataPath "$derived" \
  -clonedSourcePackagesDirPath "$APP_ROOT/build/SourcePackages" -skipPackageUpdates \
  'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO SDK_STAT_CACHE_ENABLE=NO build

ditto "$derived/Build/Products/$configuration/MacDevPilot.app" "$stage/MacDevPilot.app"
resources="$stage/MacDevPilot.app/Contents/Resources/ToolDock"
[[ ! -e "$resources" && ! -L "$resources" ]] || {
  printf '%s\n' 'Unexpected ToolDock resources in the Xcode product.' >&2
  exit 1
}
mv "$stage/ToolDock" "$resources"
runner="$stage/MacDevPilot.app/Contents/Helpers/DevPilotRunner"
if [[ "$signing_profile" == adhoc ]]; then
  codesign --force --sign - --timestamp=none "$runner"
  codesign --force --sign - --timestamp=none "$stage/MacDevPilot.app"
else
  # Only developer-id requests a secure timestamp from Apple's server; self-signed stays untimestamped.
  timestamp="--timestamp=none"
  if [[ "$signing_profile" == developer-id ]]; then timestamp="--timestamp"; fi
  codesign --force --sign "$identity" --options runtime "$timestamp" "$runner"
  codesign --force --sign "$identity" --options runtime "$timestamp" "$stage/MacDevPilot.app"
fi
codesign --verify --deep --strict "$stage/MacDevPilot.app"
if [[ -e "$APP_ROOT/build/MacDevPilot.app" ]]; then
  mv "$APP_ROOT/build/MacDevPilot.app" "$stage/previous-MacDevPilot.app"
fi
mv "$stage/MacDevPilot.app" "$APP_ROOT/build/MacDevPilot.app"
case "$signing_profile" in
  adhoc) signing_label='ad-hoc' ;;
  self-signed) signing_label='self-signed' ;;
  developer-id) signing_label='Developer ID' ;;
esac
printf 'Local %s app: %s\n' "$signing_label" "$APP_ROOT/build/MacDevPilot.app"
