#!/usr/bin/env bash
# Build ToolDock as a macOS universal app (arm64 + x86_64).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

export PATH="${HOME}/.local/bin:${HOME}/.cargo/bin:${PATH}"
if command -v tooldock-pnpm >/dev/null 2>&1; then
  PNPM_BIN="$(command -v tooldock-pnpm)"
elif command -v pnpm >/dev/null 2>&1; then
  PNPM_BIN="$(command -v pnpm)"
else
  echo "pnpm not found" >&2
  exit 1
fi

echo "==> Ensuring Rust Apple targets"
rustup target add aarch64-apple-darwin x86_64-apple-darwin

echo "==> Using package manager: ${PNPM_BIN}"
"${PNPM_BIN}" install

echo "==> Frontend dist"
"${PNPM_BIN}" --filter it-tools exec vite build

echo "==> Building universal ToolDock (arm64 + x86_64)"
"${PNPM_BIN}" --filter @tooldock/desktop exec tauri build \
  --target universal-apple-darwin \
  --config '{"build":{"beforeBuildCommand":""}}' \
  --ci

echo "==> Artifacts"
find apps/desktop/src-tauri/target -path '*/bundle/*' \( -name '*.dmg' -o -name 'ToolDock.app' \) | sort
APP="apps/desktop/src-tauri/target/universal-apple-darwin/release/bundle/macos/ToolDock.app"
if [[ -x "${APP}/Contents/MacOS/tooldock" ]]; then
  lipo -info "${APP}/Contents/MacOS/tooldock" || true
  file "${APP}/Contents/MacOS/tooldock" || true
fi
echo "Done."
