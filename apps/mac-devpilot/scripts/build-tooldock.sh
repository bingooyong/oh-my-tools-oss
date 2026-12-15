#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
[[ $# -eq 1 ]] || { printf '%s\n' 'Usage: build-tooldock.sh OUTPUT_DIRECTORY' >&2; exit 64; }
mkdir -p "$1"
output="$(cd -- "$1" && pwd -P)"
[[ -z "$(ls -A "$output")" ]] || {
  printf '%s\n' 'ToolDock output directory must be empty.' >&2
  exit 64
}

cd "$SCRIPT_DIR/../../web"
node --version
manager="$(node -p 'require("./package.json").packageManager')"
pnpm_command=(pnpm)
if [[ "$(pnpm --version 2>/dev/null || true)" != "${manager#pnpm@}" ]]; then
  pnpm_command=(corepack "$manager")
fi
printf 'pnpm %s\n' "$("${pnpm_command[@]}" --version)"
"${pnpm_command[@]}" install --filter it-tools --frozen-lockfile --prod=false
NODE_ENV=production NODE_OPTIONS=--max_old_space_size=4096 "${pnpm_command[@]}" exec vite build \
  --mode tooldock-bundled --outDir "$output"
python3 "$SCRIPT_DIR/verify-tooldock-assets.py" "$output" --copy-public-from public
