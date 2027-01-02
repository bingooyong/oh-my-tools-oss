#!/bin/bash
# Bind an existing local MLX Whisper large-v3-turbo installation. No network or package manager.
set -euo pipefail
umask 077
here="$(cd "$(dirname "$0")" && pwd)"
parent="$HOME/Library/Application Support/MacDevPilot/Voice"
target="$parent/Whisper-v1"
cache="$HOME/.cache/huggingface/hub/models--mlx-community--whisper-large-v3-turbo"
python="$(python3 -I -c 'import sys; print(sys.executable)')"
model="${1:-$cache/snapshots/$(cat "$cache/refs/main")}"
[[ "$(uname -m)" == arm64 && -f "$model/config.json" && -f "$model/weights.safetensors" ]]
mkdir -p "$parent"
if [[ -e "$target" || -L "$target" ]]; then
  echo "Preserving existing installation at $target" >&2
  exit 1
fi
stage="$(mktemp -d "$parent/.whisper.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
ln -s "$python" "$stage/python3"
ln -s "$(cd "$model" && pwd -P)" "$stage/model"
tiny="$HOME/.cache/huggingface/hub/models--mlx-community--whisper-tiny"
if [[ -f "$tiny/refs/main" ]]; then
  snapshot="$(cat "$tiny/refs/main")"
  if [[ "$snapshot" =~ ^[0-9a-f]{40}$ && -f "$tiny/snapshots/$snapshot/config.json" && -f "$tiny/snapshots/$snapshot/weights.npz" ]]; then
    ln -s "$tiny/snapshots/$snapshot" "$stage/wake-model"
  fi
fi
cp "$here/companion-whisper.py" "$stage/recognize.py"
[[ "$(env -i HOME="$HOME" PATH=/usr/bin:/bin LC_CTYPE=UTF-8 "$stage/python3" -I -B "$stage/recognize.py" </dev/null)" == R ]]
touch "$stage/ready"
mv -n "$stage" "$target"
test ! -d "$stage"
trap - EXIT
echo "Installed $target"
