"""One local session. JSON lines in, framed mono 24 kHz float32 out. No remote model lookup."""
import json
import os
from pathlib import Path
import re
import select
import struct
import sys

STYLES = {
    "warm": "年轻成年女性，普通话。和熟悉的人面对面聊天，带着笑意轻声回应，语气温柔自然，句尾放松，不要播音腔。",
    "bright": "成年女性，普通话。听到好消息，带着惊喜和笑意，轻快活泼地和朋友说话，重音有起伏，不要朗诵。",
    "calm": "成年女性，普通话。在安静的房间里轻声安慰朋友。语气沉静，语速稍慢，停一下再说后半句，收尾轻柔。",
}
SPEAKERS = {"vivian", "serena"}
MAX_FRAMES = 24000 * 120


def spoken_clock(text):
    # Only the local clock reply. Leave ratios, ports and quoted timestamps intact.
    match = re.fullmatch(r"现在是\s*([01]?[0-9]|2[0-3])[:：]([0-5][0-9])。?", text)
    if not match:
        return text

    def cardinal(value):
        digits = "零一二三四五六七八九"
        tens, ones = divmod(value, 10)
        if not tens:
            return digits[ones]
        return (digits[tens] if tens > 1 else "") + "十" + (digits[ones] if ones else "")

    hour, minute = map(int, match.groups())
    hours = "两" if hour == 2 else cardinal(hour)
    minutes = "整" if not minute else ("零" if minute < 10 else "") + cardinal(minute) + "分"
    return f"现在是{hours}点{minutes}。"


def request(line):
    if not line.endswith(b"\n") or len(line) > 16384:
        raise ValueError("invalid request size")
    data = json.loads(line)
    speaker, style, text = data["speaker"], data["style"], data["text"]
    if speaker not in SPEAKERS or style not in STYLES or not isinstance(text, str):
        raise ValueError("invalid voice request")
    if not text.strip() or len(text.encode()) > 8192 or "<|" in text or "|>" in text:
        raise ValueError("invalid speech text")
    return speaker, STYLES[style], spoken_clock(text.strip())


def parts(text):
    # Keep short exchanges in one context. Prefer punctuation for longer replies.
    while len(text) > 68:
        cut = max((m.end() for m in re.finditer(r"[。！？!?；;，,、\s]", text[:68]) if m.end() >= 24), default=68)
        yield text[:cut].strip()
        text = text[cut:].strip()
    if text:
        yield text


def main():
    os.environ.update(HF_HUB_OFFLINE="1", HF_HUB_DISABLE_TELEMETRY="1", TOKENIZERS_PARALLELISM="false")
    # Third-party loaders print status on stdout, including native extensions.
    sink = os.fdopen(os.dup(1), "wb")
    os.dup2(2, 1)
    source = sys.stdin.buffer
    import numpy as np
    import mlx.core as mx
    from mlx_audio.tts.utils import load_model
    path = Path(__file__).resolve().parent / "Qwen3-TTS-12Hz-1.7B-CustomVoice-4bit"
    if not (path / "model.safetensors").is_file():
        return 2
    model = load_model(str(path))
    while select.select([source], [], [], 60)[0]:
        line = source.readline(16385)
        if not line:
            break
        voice, prompt, text = request(line)
        total = 0
        for part in parts(text):
            if not part:
                continue
            for chunk in model.generate(
                text=part, voice=voice, instruct=prompt, lang_code="chinese", temperature=0.7,
                max_tokens=min(450, 55 + len(part) * 7), stream=True, streaming_interval=0.48,
            ):
                samples = np.asarray(chunk.audio, dtype="<f4").reshape(-1)
                if not samples.size:
                    continue
                total += samples.size
                if chunk.sample_rate != 24000 or total > MAX_FRAMES or not np.isfinite(samples).all():
                    return 3
                for start in range(0, samples.size, 12000):
                    block = samples[start:start + 12000]
                    if block.size > 1:
                        sink.write(struct.pack("<I", block.size))
                        sink.write(np.clip(block, -1, 1).tobytes())
                        sink.flush()
        if total < 2:
            return 4
        sink.write(struct.pack("<I", 0))
        sink.flush()
        mx.clear_cache()
    return 0


if __name__ == "__main__":
    sys.exit(main())
