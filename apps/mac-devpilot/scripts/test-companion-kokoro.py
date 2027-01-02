#!/usr/bin/env python3
"""Standalone regressions and optional offline audition/benchmark.

No installs or downloads. --synthesize copies scripts into the evidence directory
and symlinks a read-only existing model; the installed runtime is never changed.
Only the synthetic fixture below is used for audition, never clipboard/user text.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import platform
import re
import shutil
import struct
import subprocess
import sys
import time
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import numpy as np

SCRIPT = Path(__file__).with_name("companion-kokoro.py")
FIXTURE = (
    "嗨，我是星璃。今天辛苦啦，先把手上的事情放一放，我们一起看看窗外，"
    "慢慢吸一口气，再轻轻呼出来，好吗？\n"
    "今天是2027年1月2日，现在9:05，电量还有86%。休息2分钟，再继续吧。"
)


def load_script(path):
    spec = importlib.util.spec_from_file_location("companion_kokoro_test_subject", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


subject = load_script(SCRIPT)


class KokoroTests(unittest.TestCase):
    def run_main(self, text, sid="3", speed="0.97", samples=None, sample_rate=24000):
        calls = []
        if samples is None:
            samples = (np.sin(np.arange(4800) * 0.1) * 0.15).astype("<f4")

        def generate(text, **kwargs):
            calls.append((text, kwargs))
            return SimpleNamespace(samples=samples, sample_rate=sample_rate)

        fake = SimpleNamespace(
            OfflineTtsKokoroModelConfig=lambda **kw: kw,
            OfflineTtsModelConfig=lambda **kw: kw,
            OfflineTtsConfig=lambda **kw: kw,
            OfflineTts=lambda config: SimpleNamespace(generate=generate),
        )
        output = io.BytesIO()
        with patch.object(sys, "argv", [str(SCRIPT), sid, speed]), \
             patch.object(sys, "stdin", SimpleNamespace(buffer=io.BytesIO(text))), \
             patch.object(sys, "stdout", SimpleNamespace(buffer=output)), \
             patch.dict(sys.modules, {"sherpa_onnx": fake}), patch.object(subject.os, "chdir"):
            code = subject.main()
        return code, output.getvalue(), calls

    def test_preserves_sentence_beyond_old_32_character_cut(self):
        text = "今天辛苦啦，先把手上的事情放一放，我们一起看看窗外，慢慢吸一口气，再轻轻呼出来，好吗？"
        code, data, calls = self.run_main(text.encode())
        self.assertEqual(code, 0)
        self.assertEqual([x[0] for x in calls], [text])
        self.assertEqual(len(data) % 4, 0)

    def test_existing_and_candidate_ids_reach_model_unchanged(self):
        for sid in (3, 4, 5, 6, 8, 21):
            with self.subTest(sid=sid):
                code, data, calls = self.run_main("你好。".encode(), str(sid))
                self.assertEqual(code, 0)
                self.assertEqual(calls[0][1], {"sid": sid, "speed": 0.97})
                self.assertTrue(np.isfinite(np.frombuffer(data, dtype="<f4")).all())

    def test_input_guards_produce_no_pcm(self):
        fixtures = [(b"", "3", "1"), (b"\xff", "3", "1"), (b"a" * 8193, "3", "1"),
                    ("。？！".encode(), "3", "1"), (b"hello", "58", "1"),
                    (b"hello", "3", "nan"), (b"hello", "3", "inf"),
                    (b"hello", "x", "1"), (b"hello", "3", "0.64")]
        for raw, sid, speed in fixtures:
            with self.subTest(raw_length=len(raw), sid=sid, speed=speed):
                code, data, calls = self.run_main(raw, sid, speed)
                self.assertEqual((code, data, calls), (2, b"", []))

    def test_numeric_readings(self):
        fixtures = {
            "2027-01-02 09:05": "二零二七年一月二日 九点零五分",
            "2027年1月2日": "二零二七年一月二日",
            "02:00，14:30:05": "两点整，十四点三十分零五秒",
            "电量86%，温度-3.5度": "电量百分之八十六，温度负三点五度",
            "休息２分钟，喝2杯水，第2次": "休息两分钟，喝两杯水，第二次",
            "端口8080，验证码001234，手机13800138000": "端口八零八零，验证码零零一二三四，手机一三八零零一三八零零零",
            "版本v1.2.3，地址192.168.1.1": "版本一点二点三，地址一九二点一六八点一点一",
            "12.50元，10010个": "十二点五零元，一万零一十个",
            "等待... 好的……": "等待…… 好的……",
            "３．５元，２０２７／０１／０２": "三点五元，二零二七年一月二日",
            "电话010-12345678，400-123-4567": "电话零一零，一二三四五六七八，四零零，一二三，四五六七",
            "2027-02-01和2月1日，休息2个月": "二零二七年二月一日和二月一日，休息两个月",
            "二月研究二次函数，第2次，3.2个": "二月研究二次函数，第二次，三点二个",
        }
        for raw, expected in fixtures.items():
            with self.subTest(raw=raw):
                self.assertEqual(subject.normalize_text(raw), expected)

    def test_sentence_quotes_paragraph_and_ellipsis(self):
        parts = list(subject.plan_utterance("她说：“你好！”\n稍等……现在出发。"))
        self.assertEqual([p[0] for p in parts], ["她说：“你好！”", "稍等……", "现在出发。"])
        self.assertGreaterEqual(parts[0][1], 0.3)
        self.assertGreaterEqual(parts[1][1], 0.3)
        self.assertGreaterEqual(list(subject.plan_utterance("先休息\n再继续"))[0][1], 0.3)

    def test_long_clauses_choose_punctuation_without_losing_text(self):
        raw = "今天我们先把手上的任务仔细整理一下，" * 8 + "然后慢慢继续。"
        normalized = subject.normalize_text(raw)
        parts = list(subject.plan_utterance(raw))
        self.assertEqual("".join(p[0] for p in parts), normalized)
        self.assertTrue(all(len(p[0]) <= subject.MAX_SEGMENT for p in parts))
        self.assertTrue(all(p[0].endswith(("，", "。")) for p in parts))

    def test_unpunctuated_safety_split_loses_no_characters(self):
        raw = "星璃陪你慢慢整理今天的工作" * 22
        parts = list(subject.plan_utterance(raw))
        self.assertEqual("".join(p[0].rstrip("，") for p in parts), raw)
        self.assertTrue(all(len(p[0]) <= subject.MAX_SEGMENT + 1 for p in parts))

    def test_edge_silence_retains_quiet_consonant_and_internal_pause(self):
        speech = np.concatenate((np.ones(1000) * .1, np.zeros(4800),
                                 np.ones(500) * .1, np.ones(600) * .0005))
        raw = np.concatenate((np.zeros(9000), speech, np.zeros(9000)))
        data, tail = subject.prepare_audio(raw, np)
        self.assertEqual(np.count_nonzero(data == np.float32(.0005)), 600)
        self.assertTrue(np.array_equal(data[1440:1440 + len(speech)], speech.astype("<f4")))
        self.assertAlmostEqual(tail, .1)
        self.assertEqual((data[0], data[-1]), (0, 0))

    def test_invalid_audio_and_wrong_rate_fail(self):
        for samples in ([], [float("nan")], [float("inf")], [0.] * 100):
            self.assertEqual(self.run_main("你好。".encode(), samples=samples)[0], 3)
        self.assertEqual(self.run_main("你好。".encode(), sample_rate=22050)[0], 3)

    def test_sentence_pause_and_total_pcm_cap(self):
        code, data, calls = self.run_main("你好。再见。".encode())
        self.assertEqual(code, 0)
        pcm = np.frombuffer(data, dtype="<f4")
        gap = len(pcm) - 9600
        self.assertGreaterEqual(gap, 24000 * .21)
        self.assertTrue((pcm[4800:4800 + gap] == 0).all())
        with patch.object(subject, "MAX_SAMPLES", 11000):
            code, data, calls = self.run_main("你好。再见。".encode())
        self.assertEqual(code, 3)
        self.assertLessEqual(len(data) // 4, 11000)


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def float_wav(path, raw):
    # IEEE float format 3: preserves exact stdout samples and the 24k mono ABI.
    fmt = struct.pack("<HHIIHH", 3, 1, 24000, 96000, 4, 32)
    chunks = b"fmt " + struct.pack("<I", len(fmt)) + fmt
    chunks += b"fact" + struct.pack("<II", 4, len(raw) // 4)
    chunks += b"data" + struct.pack("<I", len(raw)) + raw
    path.write_bytes(b"RIFF" + struct.pack("<I", len(chunks) + 4) + b"WAVE" + chunks)


def audition(args):
    runtime = args.runtime.resolve()
    output = args.evidence_dir.resolve()
    output.mkdir(parents=True, exist_ok=False)
    model_name = "kokoro-int8-multi-lang-v1_1"
    (output / model_name).symlink_to(runtime / model_name, target_is_directory=True)
    baseline, candidate = output / "before.py", output / "after.py"
    shutil.copyfile(args.baseline, baseline)
    shutil.copyfile(args.script, candidate)
    python = runtime / "bin/python"
    (output / "fixture.txt").write_text(FIXTURE, encoding="utf-8")
    receipt = {"utc": datetime.now(timezone.utc).isoformat(), "platform": platform.platform(),
               "python": str(python), "runtime": str(runtime), "speed": .97,
               "baseline_sha256": sha256(baseline), "candidate_sha256": sha256(candidate),
               "installed_script_sha256_before": sha256(runtime / "speak.py"),
               "model_sha256": sha256(runtime / model_name / "model.int8.onnx"),
               "fixture": FIXTURE, "normalized": subject.normalize_text(FIXTURE),
               "segments": list(subject.plan_utterance(FIXTURE)), "runs": []}
    runs = [] if args.after_only else [("before", baseline, sid) for sid in (3, 4, 5)]
    runs += [("after", candidate, sid) for sid in subject.VOICES]
    for label, script, sid in runs:
        name = f"{label}-sid{sid}"
        command = ["/usr/bin/time", "-lp", str(python), "-I", "-B", str(script), str(sid), ".97"]
        started = time.perf_counter()
        with (output / (name + ".stderr")).open("wb") as stderr:
            child = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=stderr)
            child.stdin.write(FIXTURE.encode("utf-8"))
            child.stdin.close()
            first = child.stdout.read(4)
            first_latency = time.perf_counter() - started
            raw = first + child.stdout.read()
            child.stdout.close()
            code = child.wait(timeout=120)
        elapsed = time.perf_counter() - started
        data = np.frombuffer(raw, dtype="<f4")
        if code or not data.size or not np.isfinite(data).all() or np.max(np.abs(data)) > 1:
            raise RuntimeError(f"Invalid synthesis {name}: exit {code}")
        wav = output / (name + ".wav")
        float_wav(wav, raw)
        log = (output / (name + ".stderr")).read_text()
        peak = re.search(r"(\d+)\s+maximum resident set size", log)
        duration = len(data) / 24000
        record = {"name": name, "sid": sid, "voice": subject.VOICES[sid], "exit_code": code,
                  "command": command, "first_pcm_seconds": first_latency, "wall_seconds": elapsed,
                  "audio_seconds": duration, "real_time_factor": elapsed / duration,
                  "peak_rss_bytes": int(peak[1]) if peak else None,
                  "peak": float(np.max(np.abs(data))), "rms": float(np.sqrt(np.mean(data ** 2))),
                  "samples": len(data), "wav": str(wav), "wav_sha256": sha256(wav)}
        receipt["runs"].append(record)
        print(json.dumps(record, ensure_ascii=False), flush=True)
        (output / "receipt.json").write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + "\n")
    receipt["installed_script_sha256_after"] = sha256(runtime / "speak.py")
    assert receipt["installed_script_sha256_after"] == receipt["installed_script_sha256_before"]
    (output / "receipt.json").write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--script", type=Path, default=SCRIPT)
    parser.add_argument("--synthesize", action="store_true")
    parser.add_argument("--after-only", action="store_true", help="Reuse a previously captured baseline")
    parser.add_argument("--runtime", type=Path)
    parser.add_argument("--baseline", type=Path)
    parser.add_argument("--evidence-dir", type=Path)
    args, unittest_args = parser.parse_known_args()
    subject = load_script(args.script)
    if args.synthesize:
        if not all((args.runtime, args.baseline, args.evidence_dir)):
            parser.error("--synthesize requires --runtime, --baseline and --evidence-dir")
        audition(args)
    else:
        unittest.main(argv=[sys.argv[0]] + unittest_args)
