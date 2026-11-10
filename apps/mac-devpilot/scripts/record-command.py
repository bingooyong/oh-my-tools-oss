#!/usr/bin/env python3
"""Record local build/test evidence, preserving the command's actual exit code."""

import datetime
import hashlib
import json
import os
from pathlib import Path
import platform
import subprocess
import sys
import time


def main():
    if len(sys.argv) < 4 or sys.argv[2] != "--":
        print(
            "usage: record-command.py OUTPUT.json -- EXECUTABLE [ARG ...]",
            file=sys.stderr,
        )
        return 64
    destination = Path(sys.argv[1])
    destination.parent.mkdir(parents=True, exist_ok=True)
    log = destination.with_suffix(".txt")
    command = sys.argv[3:]
    started = datetime.datetime.now(datetime.timezone.utc).isoformat()
    clock = time.monotonic()
    print(f"Running: {command[0]} (evidence: {destination})", flush=True)
    with log.open("wb") as output:
        try:
            result = subprocess.run(
                command,
                stdin=subprocess.DEVNULL,
                stdout=output,
                stderr=subprocess.STDOUT,
            )
            code = result.returncode
        except OSError as error:
            output.write((str(error) + "\n").encode())
            code = 127
    body = log.read_bytes()
    evidence = {
        "command": command,
        "cwd": os.getcwd(),
        "startedAtUTC": started,
        "durationSeconds": round(time.monotonic() - clock, 3),
        "os": platform.mac_ver()[0] or platform.system(),
        "arch": platform.machine(),
        "exitCode": code,
        "result": "PASS" if code == 0 else "FAIL",
        "outputFile": str(log),
        "outputSHA256": hashlib.sha256(body).hexdigest(),
        "outputTail": body.decode(errors="replace").splitlines()[-20:],
    }
    destination.write_text(json.dumps(evidence, ensure_ascii=False, indent=2) + "\n")
    print(f"Exit: {code}", flush=True)
    if code:
        print("\n".join(evidence["outputTail"]), file=sys.stderr)
    return code if code >= 0 else 128 - code


if __name__ == "__main__":
    sys.exit(main())
