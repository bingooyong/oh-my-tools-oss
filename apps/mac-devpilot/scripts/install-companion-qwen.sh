#!/bin/bash
# Install an existing local MLX CustomVoice model without downloading or running remote code.
set -euo pipefail
umask 077
here="$(cd "$(dirname "$0")" && pwd)"
parent="$HOME/Library/Application Support/MacDevPilot/Voice"
target="$parent/Qwen-v1"
model="${1:?Supply the local MLX Qwen3-TTS-12Hz-1.7B-CustomVoice-4bit directory}"
name=Qwen3-TTS-12Hz-1.7B-CustomVoice-4bit
python="$(python3 -I -c 'import sys; print(sys.executable)')"
[[ "$(uname -m)" == arm64 && -f "$model/model.safetensors" && -f "$model/speech_tokenizer/model.safetensors" ]]
mkdir -p "$parent"
if [[ -e "$target" || -L "$target" ]]; then
  echo "Preserving existing installation at $target" >&2
  exit 1
fi
stage="$(mktemp -d "$parent/.qwen.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
ln -s "$python" "$stage/python3"
mkdir -p "$stage/$name/speech_tokenizer"
for file in config.json generation_config.json merges.txt model.safetensors model.safetensors.index.json preprocessor_config.json tokenizer_config.json vocab.json speech_tokenizer/{config.json,configuration.json,model.safetensors,preprocessor_config.json}; do
  /bin/cp -c "$model/$file" "$stage/$name/$file" || cp "$model/$file" "$stage/$name/$file"
done
cp "$here/companion-qwen.py" "$stage/speak.py"
printf '%s\n' '{"speaker":"vivian","style":"warm","text":"你好。"}' |
  env -i HOME="$HOME" PATH=/usr/bin:/bin LC_CTYPE=UTF-8 "$stage/python3" -I -B "$stage/speak.py" |
  python3 -I -c 'import sys,struct
stream=sys.stdin.buffer
total=0
while True:
    n,=struct.unpack("<I",stream.read(4))
    if n==0:break
    if not 2<=n<=12000 or len(stream.read(n*4))!=n*4:sys.exit(1)
    total+=n
if total<2400 or stream.read(1):sys.exit(1)
print("Local synthesis OK",total)'
touch "$stage/ready"
mv -n "$stage" "$target"
test ! -d "$stage"
trap - EXIT
echo "Installed $target"
