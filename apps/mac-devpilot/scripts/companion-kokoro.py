"""One offline utterance: UTF-8 stdin -> mono float32 LE stdout, 24 kHz.

SID names come from this pack's ONNX speaker metadata. Existing IDs stay stable;
6/8/21 are additional Mandarin female audition candidates, not voice blends.
Only PCM enters stdout. No text, telemetry, network calls or persistent state.
"""
from datetime import date
import os
import re
import sys
from pathlib import Path

VOICES = {3: "zf_001", 4: "zf_002", 5: "zf_003", 6: "zf_004", 8: "zf_006", 21: "zf_032"}
SAMPLE_RATE = 24000
MAX_SAMPLES = 120 * SAMPLE_RATE
# Mandarin expands to several phonemes per character. Leave headroom below the
# model's token limit, while keeping normal sentences in one inference call.
MAX_SEGMENT = 72
DIGITS = "零一二三四五六七八九"
_DIGIT_TABLE = str.maketrans("0123456789", DIGITS)
_FULLWIDTH = str.maketrans("０１２３４５６７８９％．＋－／", "0123456789%.+-/")
_END = re.compile(r"(?:[。！？!?；;\n]+|…{2,})[”’\"』」）)]*\n*")
_SOFT = re.compile(r"[，,、：:]+[”’\"』」）)]*|\s+")
_TRANSITION = re.compile(r"(?=然后|但是|所以|同时|接下来|如果|因为|我们|你可以|请记得)")


def chinese_integer(value):
    """Cardinal for ordinary quantities; callers keep identifiers digit-wise."""
    value = int(value)
    if not value:
        return DIGITS[0]
    groups = []
    for divisor, suffix in ((100000000, "亿"), (10000, "万"), (1, "")):
        group, value = divmod(value, divisor)
        if not group:
            continue
        if groups and group < 1000:
            groups.append("零")
        part = ""
        zero = False
        for unit, name in ((1000, "千"), (100, "百"), (10, "十"), (1, "")):
            digit, group = divmod(group, unit)
            if digit:
                part += ("零" if zero else "") + DIGITS[digit] + name
                zero = False
            elif part and group:
                zero = True
        groups.append(part + suffix)
    result = "".join(groups)
    return result[1:] if result.startswith("一十") else result


def spoken_number(text):
    sign = "负" if text.startswith("-") else "正" if text.startswith("+") else ""
    whole, dot, fraction = text.lstrip("+-").partition(".")
    # Leading zeros, long IDs and phone numbers must not become quantities.
    cardinal = chinese_integer(whole) if len(whole) < 7 and not whole.startswith("0") else whole.translate(_DIGIT_TABLE)
    return sign + cardinal + ("点" + fraction.translate(_DIGIT_TABLE) if dot else "")


def normalize_text(text):
    text = text.translate(_FULLWIDTH).replace("\0", "").replace("\r\n", "\n").replace("\r", "\n")
    text = re.sub(r"\.{3,}|…+", "……", text)

    def calendar(match):
        year, month, day = map(int, match.groups())
        try:
            date(year, month, day)
        except ValueError:
            return match.group()
        return (str(year).translate(_DIGIT_TABLE) + "年" + chinese_integer(month)
                + "月" + chinese_integer(day) + "日")

    text = re.sub(r"(?<!\d)(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?!\d)", calendar, text)
    text = re.sub(r"(?<!\d)(\d{4})(?=年)", lambda m: m[1].translate(_DIGIT_TABLE), text)

    def clock(match):
        hour, minute = int(match[1]), int(match[2])
        second = int(match[3]) if match[3] else None
        if hour > 23 or minute > 59 or (second is not None and second > 59):
            return match.group()
        result = ("两" if hour == 2 else chinese_integer(hour)) + "点"
        if minute == 0 and second is None:
            return result + "整"
        result += ("零" if 0 < minute < 10 else "") + chinese_integer(minute) + "分"
        if second is not None:
            result += ("零" if 0 < second < 10 else "") + chinese_integer(second) + "秒"
        return result

    text = re.sub(r"(?<![\d:：])(\d{1,2})[:：](\d{2})(?:[:：](\d{2}))?(?![\d:：])", clock, text)
    text = re.sub(r"(?<![\d.])([+-]?\d+(?:\.\d+)?)\s*%", lambda m: "百分之" + spoken_number(m[1]), text)
    text = re.sub(r"(?<!\d)(?:0\d{2,3}[- ]\d{7,8}|[48]00[- ]\d{3}[- ]\d{4})(?!\d)",
                  lambda m: m[0].translate(_DIGIT_TABLE).replace("-", "，").replace(" ", "，"), text)
    text = re.sub(r"((?:端口|编号|工号|订单号|验证码|电话|手机|账号)[：:\s]*)(\d+)",
                  lambda m: m[1] + m[2].translate(_DIGIT_TABLE), text)
    # Versions/IPs are sequences, not decimal quantities. Handle before numbers.
    def version(match):
        prefix = "版本" if match[0][0].lower() == "v" and not text[:match.start()].rstrip().endswith("版本") else ""
        return prefix + match[0].lstrip("vV").translate(_DIGIT_TABLE).replace(".", "点")

    text = re.sub(r"(?i)(?<![A-Za-z0-9_.])(v\d+(?:\.\d+)+|\d+(?:\.\d+){2,})(?![A-Za-z0-9_.])",
                  version, text)
    # Apply 两 only to numeric quantities. Written 二 and calendar months keep
    # their reading (二月、二次函数); quantities use 2个月 -> 两个月.
    text = re.sub(r"(?<![第\d.])2(?=个|次|小时|分钟|秒|天|周|年|杯|瓶|份|条|件|本|支|位|只|台|张)", "两", text)
    text = re.sub(r"[+-]?\d+(?:\.\d+)?", lambda m: spoken_number(m[0]), text)
    return text.strip()


def pause_seconds(text):
    text = text.rstrip("”’\"』」）) \t")
    if "\n" in text[-2:]:
        return 0.34
    if text.endswith("……"):
        return 0.32
    if text.endswith(("?", "？")):
        return 0.26
    if text.endswith(("。", "!", "！")):
        return 0.22
    if text.endswith((";", "；")):
        return 0.18
    if text.endswith((":", "：")):
        return 0.14
    return 0.09


def plan_utterance(text):
    """Keep complete sentences, then prefer clauses/words for long input.

    The hard bound is only a final fallback for punctuation-free input. Nothing
    is discarded and fallback chunks receive a comma rather than an abrupt end.
    """
    text = normalize_text(text)
    start = 0
    sentences = []
    for match in _END.finditer(text):
        sentences.append(text[start:match.end()])
        start = match.end()
    sentences.append(text[start:])
    for sentence in sentences:
        sentence = sentence.strip(" \t")
        while len(sentence) > MAX_SEGMENT:
            window = sentence[:MAX_SEGMENT]
            points = [m.end() for m in _SOFT.finditer(window) if m.end() >= 20]
            if not points:
                points = [m.start() for m in _TRANSITION.finditer(window) if m.start() >= 20]
            cut = points[-1] if points else MAX_SEGMENT
            part, sentence = sentence[:cut].strip(), sentence[cut:].lstrip(" \t")
            if any(c.isalnum() for c in part):
                if part[-1].isalnum():
                    part += "，"
                yield part, pause_seconds(part)
        if any(c.isalnum() for c in sentence):
            yield sentence.strip(), pause_seconds(sentence)


def prepare_audio(samples, np):
    """Remove only excess edge silence, retaining breath/consonant margins.

    Do not trim at internal silences, normalize loudness, stretch or shift pitch.
    A short fade on the retained silent margins prevents discontinuities.
    """
    data = np.asarray(samples, dtype="<f4").reshape(-1).copy()
    if not data.size or not np.isfinite(data).all():
        raise ValueError("Invalid audio")
    active = np.flatnonzero(np.abs(data) > 0.002)
    if not active.size:
        raise ValueError("Silent audio")
    first, last = int(active[0]), int(active[-1]) + 1
    left = max(0, first - int(0.06 * SAMPLE_RATE))
    right = min(data.size, last + int(0.10 * SAMPLE_RATE))
    data = data[left:right].clip(-1, 1)
    # Never fade active speech, even if a model returns no surrounding silence.
    ramp = min(120, first - left, right - last)
    if ramp > 1:
        data[:ramp] *= np.linspace(0, 1, ramp, dtype="<f4")
        data[-ramp:] *= np.linspace(1, 0, ramp, dtype="<f4")
    return data, (right - last) / SAMPLE_RATE


def main():
    try:
        if len(sys.argv) != 3:
            return 2
        sid, speed = int(sys.argv[1]), float(sys.argv[2])
    except ValueError:
        return 2
    raw = sys.stdin.buffer.read(8193)
    if sid not in VOICES or not 0.65 <= speed <= 1.4 or len(raw) > 8192:
        return 2
    try:
        parts = list(plan_utterance(raw.decode("utf-8")))
    except UnicodeDecodeError:
        return 2
    if not parts:
        return 2
    import numpy as np
    import sherpa_onnx as sherpa

    os.chdir(Path(__file__).resolve().parent / "kokoro-int8-multi-lang-v1_1")
    model = sherpa.OfflineTtsKokoroModelConfig(
        model="model.int8.onnx", voices="voices.bin", tokens="tokens.txt",
        lexicon="lexicon-zh.txt,lexicon-us-en.txt", data_dir="espeak-ng-data",
        dict_dir="dict", lang="zh",
    )
    config = sherpa.OfflineTtsConfig(
        model=sherpa.OfflineTtsModelConfig(kokoro=model, num_threads=3, provider="cpu"),
        rule_fsts="phone-zh.fst,date-zh.fst,number-zh.fst", max_num_sentences=1,
    )
    tts = sherpa.OfflineTts(config)
    total, previous_pause, previous_tail = 0, 0, 0
    for part, pause in parts:
        audio = tts.generate(part, sid=sid, speed=speed)
        if audio.sample_rate != SAMPLE_RATE or len(audio.samples) > MAX_SAMPLES:
            return 3
        try:
            data, tail = prepare_audio(audio.samples, np)
        except ValueError:
            return 3
        # Account for the previous model tail and this segment's leading margin.
        lead = np.flatnonzero(np.abs(data) > 0.002)[0] / SAMPLE_RATE
        gap = int(max(0, previous_pause / speed - previous_tail - lead) * SAMPLE_RATE)
        total += gap + data.size
        if total > MAX_SAMPLES:
            return 3
        if gap:
            sys.stdout.buffer.write(np.zeros(gap, dtype="<f4").tobytes())
        sys.stdout.buffer.write(data.tobytes())
        sys.stdout.buffer.flush()
        previous_pause, previous_tail = pause, tail
    return 0 if total else 4


if __name__ == "__main__":
    sys.exit(main())
