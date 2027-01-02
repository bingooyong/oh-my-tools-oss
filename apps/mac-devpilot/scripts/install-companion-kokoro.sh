#!/bin/bash
# Optional user-local Mandarin voice pack. No download is triggered by app launch.
set -euo pipefail
umask 077
here="$(cd "$(dirname "$0")" && pwd)"
parent="$HOME/Library/Application Support/MacDevPilot/Voice"
target="$parent/Kokoro-v1"
model=kokoro-int8-multi-lang-v1_1
digest=6ea79a9e7384721688b715d0fd4075a057559ca98e82b17760ead993918c777c
mkdir -p "$parent"
if [[ -e "$target" || -L "$target" ]]; then
  echo "Voice pack already exists. Preserving $target" >&2
  exit 1
fi
stage="$(mktemp -d "$parent/.kokoro.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
archive="${1:-$stage/model.tar.bz2}"
if [[ $# == 0 ]]; then
  curl -fsSL --retry 2 --max-time 300 "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/$model.tar.bz2" -o "$archive"
fi
[[ "$(shasum -a 256 "$archive" | cut -d' ' -f1)" == "$digest" ]] || { echo "Invalid archive" >&2; exit 1; }
uv venv --relocatable --python 3.13 "$stage/runtime"
uv pip install --python "$stage/runtime/bin/python" --only-binary=:all: \
  sherpa-onnx==2.0.4 sherpa-onnx-core==2.0.4 numpy==2.6.0
tar -xjf "$archive" -C "$stage/runtime" "$model"
cp "$here/companion-kokoro.py" "$stage/runtime/speak.py"
# Preserve SID 3/4/5. New female audition candidates: 6=zf_004,
# 8=zf_006, 21=zf_032 (the pack's embedded speaker metadata).
for sid in 3 4 5 6 8 21; do
  printf '你好，现在是9:05，休息2分钟吧。' | \
    "$stage/runtime/bin/python" -I -B "$stage/runtime/speak.py" "$sid" 0.97 > "$stage/check.pcm"
  "$stage/runtime/bin/python" -I -B -c \
    'import numpy as np, sys; x = np.fromfile(sys.argv[1], dtype="<f4"); sys.exit(0 if 6000 < x.size <= 120 * 24000 and np.isfinite(x).all() and np.max(np.abs(x)) <= 1 and np.std(x) > 0.001 else 1)' \
    "$stage/check.pcm"
done
printf '%s\n' "$digest" > "$stage/runtime/ready"
touch "$stage/runtime/prosody-v2"
mv -n "$stage/runtime" "$target"
test ! -d "$stage/runtime"
echo "Installed $target"
echo 'Mandarin female SIDs: 3=zf_001, 4=zf_002, 5=zf_003, 6=zf_004, 8=zf_006, 21=zf_032'
