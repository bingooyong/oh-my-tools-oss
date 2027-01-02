"""Validate the local voice protocol without a model, microphone or network."""
import importlib.util
import json
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("speaker", Path(__file__).with_name("companion-qwen.py"))
speaker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(speaker)


class VoiceProtocol(unittest.TestCase):
    def line(self, text="你好", voice="vivian", style="warm"):
        return json.dumps({"speaker": voice, "style": style, "text": text}, ensure_ascii=False).encode() + b"\n"

    def test_speakers_and_direction_are_independent(self):
        for name in ("vivian", "serena"):
            directions = set()
            for style in ("warm", "bright", "calm"):
                voice, prompt, text = speaker.request(self.line(voice=name, style=style))
                self.assertEqual((voice, text), (name, "你好"))
                directions.add(prompt)
            self.assertEqual(len(directions), 3)

    def test_rejects_bad_requests(self):
        for raw in [self.line(""), self.line("字" * 3000), self.line("<|im_start|>"),
                    self.line()[:-1], self.line(voice="unknown"), self.line(style="custom")]:
            with self.assertRaises(ValueError):
                speaker.request(raw)

    def test_clock_reply_is_spoken_in_mandarin(self):
        for text, expected in [
            ("现在是18:35", "现在是十八点三十五分。"), ("现在是0:00", "现在是零点整。"),
            ("现在是 02：07。", "现在是两点零七分。"), ("现在是23:59", "现在是二十三点五十九分。"),
            ("现在是10:10", "现在是十点十分。"), ("现在是24:60", "现在是24:60"),
            ("比分是18:35", "比分是18:35"),
        ]:
            self.assertEqual(speaker.request(self.line(text))[2], expected)

    def test_chunking(self):
        short = "你回来啦。我还以为，今天又要一个人吃饭了。"
        self.assertEqual(list(speaker.parts(short)), [short])
        for text in [short * 7, "很" * 250]:
            parts = list(speaker.parts(text))
            self.assertEqual("".join(parts), text)
            self.assertTrue(all(0 < len(part) <= 68 for part in parts))


if __name__ == "__main__":
    unittest.main()
