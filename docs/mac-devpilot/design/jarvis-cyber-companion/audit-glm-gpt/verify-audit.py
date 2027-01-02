#!/usr/bin/env python3
"""Verify frozen evidence, current design documents and the adjudication totals."""
from collections import Counter
import hashlib
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parent
LEDGER = (ROOT / "adversarial-audit-ledger.md").read_text(encoding="utf-8")
WEIGHT = {"high": 10, "medium": 5, "low": 1}


def check(condition, message):
    if not condition:
        raise SystemExit(message)


def verify_files(section, root, paths):
    table = LEDGER.split("## " + section + ". ", 1)[1].split("\n## ", 1)[0]
    pairs = re.findall(r"^\| `([\w./-]+\.md)` \| `([0-9a-f]{64})`", table, re.M)
    check(Counter(name for name, _ in pairs) == Counter(paths), f"§{section} inventory")
    for name, digest in pairs:
        actual = hashlib.sha256((root / name).read_bytes()).hexdigest()
        check(actual == digest, f"SHA-256 mismatch {name} {actual}")


def load(name):
    text = (ROOT / "rounds" / name).read_text(encoding="utf-8")
    return json.loads(re.search(r"```json\n(.*?)\n```", text, re.S)[1])


def indexed(rows, prefix, count, key="bug_id"):
    result = {row[key]: row for row in rows}
    expected = {f"{prefix}-{i:03d}" for i in range(1, count + 1)}
    check(len(rows) == count and set(result) == expected, f"{prefix} identifiers")
    return result


def severity(rows):
    return Counter(row["severity"] for row in rows)


def score(rows):
    return sum(WEIGHT[row["severity"]] for row in rows)


def main():
    frozen = [str(p.relative_to(ROOT)) for p in (ROOT / "rounds").glob("*.md")]
    docs = [p.name for p in ROOT.parent.glob("*.md")]
    check(len(frozen) == 9 and len(docs) == 7, "unexpected file count")
    verify_files("7", ROOT, frozen)
    verify_files("9", ROOT.parent, docs)
    original = indexed(load("03-round1-red.md")["findings"], "BF", 52)
    replies = indexed(load("04-round2-rebuttal.md")["rebuttals"], "BF", 52)
    audit = load("05-round2-audit.md")
    revised = indexed(audit["rebuttal_checks"], "BF", 52)
    blue = indexed(audit["blue_checks"], "BL", 36, "blue_id")
    new = indexed(audit["new_findings"], "BF-R2", 10)
    check(severity(original.values()) == dict(high=11, medium=38, low=3), "original mix")
    check(all(r["verdict"] == "confirmed" for r in replies.values()), "verdict")
    check(Counter(r["confidence"] for r in replies.values()) == dict(high=45, medium=7),
          "confidence")
    mapped = [r["mapped_blue_id"] for r in replies.values() if r["mapped_blue_id"]]
    check(len(mapped) == 20 and len(set(mapped)) == 17 and set(mapped) <= set(blue), "mapping")
    check(sum("[蓝方独立复现]" in str(r) for r in replies.values()) == 7, "reproductions")
    for key, row in revised.items():
        check(row["original_severity"] == original[key]["severity"], key)
        check(row["blue_confidence"] == replies[key]["confidence"], key)
        check(row["blue_verdict"] == replies[key]["verdict"], key)
        expected = "low" if key == "BF-025" else original[key]["severity"]
        check(row["severity"] == expected, key)
    verdicts = Counter()
    for key, row in blue.items():
        verdict = row["verdict"]
        if verdict.startswith("duplicate-of-"):
            check(verdict[len("duplicate-of-"):] in original, key)
            verdict = "duplicate"
        verdicts[verdict] += 1
    check(verdicts == {"valid": 15, "invalid": 3, "needs-decision": 5, "duplicate": 13},
          "blue verdicts")
    decisions = {key for key, row in blue.items() if row["verdict"] == "needs-decision"}
    check(decisions == {"BL-002", "BL-007", "BL-008", "BL-027", "BL-036"}, "decisions")
    valid = [row for row in blue.values() if row["verdict"] == "valid"]
    check(severity(valid) == dict(high=1, medium=10, low=4), "blue mix")
    check(severity(new.values()) == dict(medium=8, low=2), "second round")
    red = list(revised.values()) + list(new.values())
    total = red + valid
    check(len(total) == 77 and severity(total) == dict(high=12, medium=55, low=10), "mix")
    check(score(red) == 341 and score(total) == 405, "weighted totals")
    print(json.dumps(dict(frozen=9, documents=7, findings=len(total), severity=severity(total),
                          redScore=score(red), score=score(total), blue=verdicts), sort_keys=True))


if __name__ == "__main__":
    main()
