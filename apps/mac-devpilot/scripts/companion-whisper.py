"""Local-only Mandarin recognition. One process per session, no file or URL audio input."""
import os
from pathlib import Path
import struct
import sys

os.environ["HF_HUB_OFFLINE"] = "1"
os.environ["HF_HUB_DISABLE_TELEMETRY"] = "1"


def main():
    model = Path(__file__).resolve().parent / "model"
    if not (model / "config.json").is_file() or not (model / "weights.safetensors").is_file():
        return 2
    import mlx.core as mx
    import numpy as np
    from mlx_whisper.transcribe import ModelHolder, transcribe
    from scipy.signal import resample_poly
    import math

    # Older hosts only understand R. Enable W only when explicitly negotiated.
    wake = model.parent / "wake-model"
    standby = (os.environ.get("DEVPILOT_WHISPER_STANDBY") == "1"
               and (wake / "config.json").is_file() and (wake / "weights.npz").is_file())
    if standby:
        try:
            ModelHolder.get_model(str(wake), mx.float16)
        except (OSError, RuntimeError, ValueError, KeyError, TypeError):
            standby = False
    if not standby:
        ModelHolder.get_model(str(model), mx.float16)
    source = sys.stdin.buffer
    sink = sys.stdout.buffer
    sink.write(b"W" if standby else b"R")
    sink.flush()
    while header := source.read(8):
        if len(header) != 8:
            return 3
        rate, frames = struct.unpack("<II", header)
        if standby and rate == 0 and frames == 0:
            # One-way handoff. No audio or decoded words cross the boundary.
            standby = False
            ModelHolder.get_model(str(model), mx.float16)
            continue
        if not 8000 <= rate <= 192000 or not 0 < frames <= rate * 25:
            return 3
        raw = source.read(frames * 4)
        if len(raw) != frames * 4:
            return 3
        audio = np.frombuffer(raw, dtype="<f4")
        if not np.isfinite(audio).all() or np.max(np.abs(audio)) > 8:
            return 3
        text = ""
        if frames >= rate // 5 and np.max(np.abs(audio)) > 0.004:
            divisor = math.gcd(rate, 16000)
            pcm = resample_poly(audio, 16000 // divisor, rate // divisor)
            result = transcribe(
                pcm, path_or_hf_repo=str(wake if standby else model), language="zh", task="transcribe",
                temperature=0.0, verbose=None, condition_on_previous_text=False,
                # The host already segments speech and consumes only text. A short
                # noise burst must not occupy the decoder for an entire 30 s window.
                without_timestamps=True, sample_len=16 if standby else max(16, min(224, 14 * frames // rate)),
            )
            segments = result["segments"]
            text = "".join(s["text"] for s in segments if s["no_speech_prob"] < 0.65
                           and s["avg_logprob"] > -1.2 and s["compression_ratio"] < 2.4)
        encoded = text.strip()[:2048].encode("utf-8")
        sink.write(struct.pack("<I", len(encoded)) + encoded)
        sink.flush()
    return 0


if __name__ == "__main__":
    sys.exit(main())
