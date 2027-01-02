#!/bin/bash
# Upgrade only the original local pack's adapter. No downloads or changes to its model.
set -euo pipefail
umask 077
here="$(cd "$(dirname "$0")" && pwd)"
target="$HOME/Library/Application Support/MacDevPilot/Voice/Kokoro-v1"
test -d "$target" && test ! -L "$target" && test ! -L "$target/speak.py" || exit 1
if cmp -s "$here/companion-kokoro.py" "$target/speak.py" && [[ -f "$target/prosody-v2" ]]; then
  echo "Already up to date"
  exit 0
fi
original=639dc2a68cb91b72f6a45acf0b617ee672a7e94ca1d43c7980b21093371a0c80
check_original() {
  [[ "$(shasum -a 256 "$target/speak.py" | cut -d' ' -f1)" == "$original" && ! -e "$target/prosody-v2" ]]
}
check_original || { echo "Unrecognized adapter, keeping existing installation." >&2; exit 1; }
stage="$(mktemp -d "$target/.prosody.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
model=kokoro-int8-multi-lang-v1_1
ln -s "$target/$model" "$stage/$model"
cp "$here/companion-kokoro.py" "$stage/speak.py"
for sid in 3 4 5 6 8 21; do
  printf '你好，现在几点了？' | "$target/bin/python" -I -B "$stage/speak.py" "$sid" 0.97 > "$stage/test.pcm"
  "$target/bin/python" -I -B -c \
    'import numpy as np, sys; x = np.fromfile(sys.argv[1], dtype="<f4"); sys.exit(0 if 6000 < x.size <= 120 * 24000 and np.isfinite(x).all() and np.max(np.abs(x)) <= 1 and np.std(x) > 0.001 else 1)' \
    "$stage/test.pcm"
  echo "OK SID $sid"
done
check_original
cmp "$stage/speak.py" "$here/companion-kokoro.py"
backup="$(mktemp "$target/speak-v1.XXXXXXXX")"
cp -p "$target/speak.py" "$backup"
mv -f "$stage/speak.py" "$target/speak.py"
touch "$target/prosody-v2"
echo "Previous adapter saved at $backup"
